const std = @import("std");

pub const PaneId = u32;
pub const NULL: u32 = std.math.maxInt(u32);

pub const SplitDir = enum { vertical, horizontal }; // vertical = L|R, horizontal = T/B

pub const Rect = struct {
    x: i16,
    y: i16,
    w: i16,
    h: i16,

    pub fn contains(self: Rect, px: i16, py: i16) bool {
        return px >= self.x and py >= self.y and px < self.x + self.w and py < self.y + self.h;
    }

    pub fn center(self: Rect) struct { x: i16, y: i16 } {
        return .{ .x = self.x + @divTrunc(self.w, 2), .y = self.y + @divTrunc(self.h, 2) };
    }
};

pub const Node = struct {
    tag: enum { leaf, split },
    pane: PaneId = 0,
    dir: SplitDir = .vertical,
    left: u32 = NULL,
    right: u32 = NULL,
    ratio: f32 = 0.5,
};

pub const Tree = struct {
    gpa: std.mem.Allocator,
    nodes: std.ArrayList(Node),
    root: u32 = NULL,
    /// Cached leaf geometry after last `computeGeometry`.
    leaf_rects: std.ArrayList(struct { id: PaneId, rect: Rect }),

    pub const Direction = enum {
        left,
        right,
        up,
        down,
    };

    pub fn init(gpa: std.mem.Allocator) Tree {
        return .{ .gpa = gpa, .nodes = .empty, .leaf_rects = .empty };
    }

    pub fn deinit(self: *Tree) void {
        self.nodes.deinit(self.gpa);
        self.leaf_rects.deinit(self.gpa);
    }

    fn alloc(self: *Tree, n: Node) !u32 {
        const i: u32 = @intCast(self.nodes.items.len);
        try self.nodes.append(self.gpa, n);
        return i;
    }

    pub fn makeLeaf(self: *Tree, pane: PaneId) !u32 {
        const i = try self.alloc(.{ .tag = .leaf, .pane = pane });
        self.root = i;
        return i;
    }

    /// Split the leaf that holds `pane` in place: node becomes split(old, new).
    pub fn splitPane(self: *Tree, pane: PaneId, dir: SplitDir, new_pane: PaneId) !void {
        const leaf_i = self.findLeaf(self.root, pane) orelse return error.PaneNotFound;
        const old_pane = self.nodes.items[leaf_i].pane;
        const left = try self.alloc(.{ .tag = .leaf, .pane = old_pane });
        const right = try self.alloc(.{ .tag = .leaf, .pane = new_pane });
        self.nodes.items[leaf_i] = .{
            .tag = .split,
            .dir = dir,
            .left = left,
            .right = right,
            .ratio = 0.5,
        };
    }

    /// Remove leaf `pane`; collapse its parent split. Returns sibling pane to focus, or null if tree emptied.
    pub fn removePane(self: *Tree, pane: PaneId) !?PaneId {
        if (self.root == NULL) return null;
        if (self.nodes.items[self.root].tag == .leaf) {
            if (self.nodes.items[self.root].pane != pane) return error.PaneNotFound;
            self.root = NULL;
            return null;
        }
        const parent = self.findParent(self.root, null, pane) orelse return error.PaneNotFound;
        const pnode = &self.nodes.items[parent.idx];
        const keep = if (parent.child_is_left) pnode.right else pnode.left;
        const focus = firstPane(self, keep);
        // Promote `keep` into `parent.idx` (copy node, abandon old keep index).
        self.nodes.items[parent.idx] = self.nodes.items[keep];
        return focus;
    }

    /// Replace leaf `pane` with a split(leaf(pane), other_root). `other_root` must already
    /// live in this.nodes (use `adoptTree`).
    pub fn graftTreeAtPane(self: *Tree, pane: PaneId, other_root: u32) !void {
        const leaf_i = self.findLeaf(self.root, pane) orelse return error.PaneNotFound;
        const old = self.nodes.items[leaf_i].pane;
        const left = try self.alloc(.{ .tag = .leaf, .pane = old });
        self.nodes.items[leaf_i] = .{
            .tag = .split,
            .dir = .vertical,
            .left = left,
            .right = other_root,
            .ratio = 0.5,
        };
    }

    /// Detach leaf `pane` into a brand-new root index (still in this.nodes). Old tree collapses.
    pub fn extractPane(self: *Tree, pane: PaneId) !u32 {
        if (self.nodes.items[self.root].tag == .leaf) {
            if (self.nodes.items[self.root].pane != pane) return error.PaneNotFound;
            const r = self.root;
            self.root = NULL;
            return r;
        }
        _ = try self.removePane(pane);
        return try self.alloc(.{ .tag = .leaf, .pane = pane });
    }

    /// Move all nodes from `other` into `self`, returning the remapped root index. `other` is left empty.
    pub fn adoptTree(self: *Tree, other: *Tree) !u32 {
        const base: u32 = @intCast(self.nodes.items.len);
        try self.nodes.ensureUnusedCapacity(self.gpa, other.nodes.items.len);
        for (other.nodes.items) |n| {
            var m = n;
            if (m.left != NULL) m.left += base;
            if (m.right != NULL) m.right += base;
            self.nodes.appendAssumeCapacity(m);
        }
        const new_root = if (other.root == NULL) NULL else other.root + base;
        other.nodes.clearRetainingCapacity();
        other.root = NULL;
        return new_root;
    }

    pub fn firstPane(self: *Tree, idx: u32) PaneId {
        const n = self.nodes.items[idx];
        return switch (n.tag) {
            .leaf => n.pane,
            .split => firstPane(self, n.left),
        };
    }

    pub fn collectPanes(self: *Tree, out: *std.ArrayList(PaneId)) !void {
        out.clearRetainingCapacity();
        if (self.root == NULL) return;
        try self.collectPanesRec(self.root, out);
    }

    fn collectPanesRec(self: *Tree, idx: u32, out: *std.ArrayList(PaneId)) !void {
        const n = self.nodes.items[idx];
        switch (n.tag) {
            .leaf => try out.append(self.gpa, n.pane),
            .split => {
                try self.collectPanesRec(n.left, out);
                try self.collectPanesRec(n.right, out);
            },
        }
    }

    pub fn computeGeometry(self: *Tree, area: Rect) !void {
        self.leaf_rects.clearRetainingCapacity();
        if (self.root == NULL) return;
        try self.geomRec(self.root, area);
    }

    fn geomRec(self: *Tree, idx: u32, area: Rect) !void {
        const n = self.nodes.items[idx];
        switch (n.tag) {
            .leaf => try self.leaf_rects.append(self.gpa, .{ .id = n.pane, .rect = area }),
            .split => {
                if (n.dir == .vertical) {
                    const lw = @max(@as(i16, @intFromFloat(@as(f32, @floatFromInt(area.w)) * n.ratio)), 1);
                    const rw = @max(area.w - lw, 1);
                    try self.geomRec(n.left, .{ .x = area.x, .y = area.y, .w = lw, .h = area.h });
                    try self.geomRec(n.right, .{ .x = area.x + lw, .y = area.y, .w = rw, .h = area.h });
                } else {
                    const th = @max(@as(i16, @intFromFloat(@as(f32, @floatFromInt(area.h)) * n.ratio)), 1);
                    const bh = @max(area.h - th, 1);
                    try self.geomRec(n.left, .{ .x = area.x, .y = area.y, .w = area.w, .h = th });
                    try self.geomRec(n.right, .{ .x = area.x, .y = area.y + th, .w = area.w, .h = bh });
                }
            },
        }
    }

    pub fn rectOf(self: *const Tree, pane: PaneId) ?Rect {
        for (self.leaf_rects.items) |e| if (e.id == pane) return e.rect;
        return null;
    }

    pub fn focusGeometric(self: *const Tree, from: PaneId, want: Direction) ?PaneId {
        const src = self.rectOf(from) orelse return null;
        const sc = src.center();
        var best: ?PaneId = null;
        var best_dist: i32 = std.math.maxInt(i32);

        for (self.leaf_rects.items) |e| {
            if (e.id == from) continue;
            const rc = e.rect.center();
            const dx: i32 = @as(i32, rc.x) - sc.x;
            const dy: i32 = @as(i32, rc.y) - sc.y;
            const ok = switch (want) {
                .left => dx < 0 and @abs(dx) >= @abs(dy),
                .right => dx > 0 and @abs(dx) >= @abs(dy),
                .up => dy < 0 and @abs(dy) >= @abs(dx),
                .down => dy > 0 and @abs(dy) >= @abs(dx),
            };
            if (!ok) continue;
            const dist = dx * dx + dy * dy;
            if (dist < best_dist) {
                best_dist = dist;
                best = e.id;
            }
        }
        return best;
    }

    fn findLeaf(self: *Tree, idx: u32, pane: PaneId) ?u32 {
        if (idx == NULL) return null;
        const n = self.nodes.items[idx];
        return switch (n.tag) {
            .leaf => if (n.pane == pane) idx else null,
            .split => self.findLeaf(n.left, pane) orelse self.findLeaf(n.right, pane),
        };
    }

    const ParentHit = struct { idx: u32, child_is_left: bool };

    fn findParent(self: *Tree, idx: u32, _: ?u32, pane: PaneId) ?ParentHit {
        const n = self.nodes.items[idx];
        if (n.tag != .split) return null;
        const L = self.nodes.items[n.left];
        const R = self.nodes.items[n.right];
        if (L.tag == .leaf and L.pane == pane) return .{ .idx = idx, .child_is_left = true };
        if (R.tag == .leaf and R.pane == pane) return .{ .idx = idx, .child_is_left = false };
        return self.findParent(n.left, idx, pane) orelse self.findParent(n.right, idx, pane);
    }
};
