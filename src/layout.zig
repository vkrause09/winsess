const std = @import("std");

pub const PaneId = u32;
pub const NULL: u32 = std.math.maxInt(u32);

pub const SplitDir = enum { vertical, horizontal }; // vertical = L|R, horizontal = T/B

/// How pane chrome affects geometry:
///  full     - 1-cell border around every pane and the whole window (legacy)
///  dividers - no outer border; a single 1-cell divider between sibling panes
///  none     - panes tile the area exactly, no chrome cells at all
pub const BorderMode = enum { full, dividers, none };

/// A 1-cell divider segment between sibling panes (dividers mode only).
/// Segments are extended by one cell at both ends when recorded so that
/// junctions with a perpendicular parent divider resolve in the canvas.
pub const Divider = struct { x: i16, y: i16, w: i16, h: i16, vertical: bool };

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
    /// Cached leaf *interior* geometry after last `computeGeometry`
    /// (content area only; borders/dividers live outside these rects).
    leaf_rects: std.ArrayList(struct { id: PaneId, rect: Rect }),
    /// Divider segments from the last `computeGeometry` (dividers mode).
    dividers: std.ArrayList(Divider),

    pub const Direction = enum {
        left,
        right,
        up,
        down,
    };

    pub fn init(gpa: std.mem.Allocator) Tree {
        return .{ .gpa = gpa, .nodes = .empty, .leaf_rects = .empty, .dividers = .empty };
    }

    pub fn deinit(self: *Tree) void {
        self.nodes.deinit(self.gpa);
        self.leaf_rects.deinit(self.gpa);
        self.dividers.deinit(self.gpa);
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
            self.nodes.clearRetainingCapacity();
            return null;
        }
        const parent = self.findParent(self.root, null, pane) orelse return error.PaneNotFound;
        const pnode = &self.nodes.items[parent.idx];
        const keep = if (parent.child_is_left) pnode.right else pnode.left;
        const focus = firstPane(self, keep);
        // Promote `keep` into `parent.idx`, then drop abandoned nodes.
        self.nodes.items[parent.idx] = self.nodes.items[keep];
        self.compact();
        return focus;
    }

    /// Rebuild the node array into a dense, reachable-only form.
    fn compact(self: *Tree) void {
        if (self.root == NULL) {
            self.nodes.clearRetainingCapacity();
            return;
        }
        var next: std.ArrayList(Node) = .empty;
        const root = cloneNode(self, self.root, &next) catch {
            next.deinit(self.gpa);
            return;
        };
        self.nodes.deinit(self.gpa);
        self.nodes = next;
        self.root = root;
    }

    fn cloneNode(tree: *Tree, idx: u32, out: *std.ArrayList(Node)) !u32 {
        const n = tree.nodes.items[idx];
        return switch (n.tag) {
            .leaf => blk: {
                const i: u32 = @intCast(out.items.len);
                try out.append(tree.gpa, .{ .tag = .leaf, .pane = n.pane });
                break :blk i;
            },
            .split => blk: {
                const i: u32 = @intCast(out.items.len);
                try out.append(tree.gpa, .{ .tag = .split, .dir = n.dir, .ratio = n.ratio });
                const left = try cloneNode(tree, n.left, out);
                const right = try cloneNode(tree, n.right, out);
                out.items[i].left = left;
                out.items[i].right = right;
                break :blk i;
            },
        };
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

    pub fn hasPane(self: *const Tree, pane: PaneId) bool {
        if (self.root == NULL) return false;
        return self.hasPaneRec(self.root, pane);
    }

    fn hasPaneRec(self: *const Tree, idx: u32, pane: PaneId) bool {
        if (idx == NULL) return false;
        const n = self.nodes.items[idx];
        return switch (n.tag) {
            .leaf => n.pane == pane,
            .split => self.hasPaneRec(n.left, pane) or self.hasPaneRec(n.right, pane),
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

    /// Legacy entry point: full borders. `leaf_rects` are interiors.
    pub fn computeGeometry(self: *Tree, area: Rect) !void {
        try self.computeGeometryMode(area, .full);
    }

    pub fn computeGeometryMode(self: *Tree, area: Rect, mode: BorderMode) !void {
        self.leaf_rects.clearRetainingCapacity();
        self.dividers.clearRetainingCapacity();
        if (self.root == NULL) return;
        try self.geomRec(self.root, area, mode);
    }

    fn interiorOf(area: Rect, mode: BorderMode) Rect {
        if (mode != .full) {
            return .{ .x = area.x, .y = area.y, .w = @max(area.w, 1), .h = @max(area.h, 1) };
        }
        return .{
            .x = area.x + 1,
            .y = area.y + 1,
            .w = @max(area.w - 2, 1),
            .h = @max(area.h - 2, 1),
        };
    }

    /// Split `len` into (first, rest) for `mode`; records a divider in dividers mode.
    /// `vertical` splits along x. `area` is this node's region.
    fn splitSizes(self: *Tree, area: Rect, vertical: bool, ratio: f32, mode: BorderMode) !struct { first: Rect, second: Rect } {
        const len: i16 = if (vertical) area.w else area.h;
        switch (mode) {
            .full => {
                // Bordered regions overlap by one cell: the shared border is drawn once.
                const raw = @as(i16, @intFromFloat(@as(f32, @floatFromInt(@max(len, 0))) * ratio));
                const fl = std.math.clamp(raw, 1, @max(len - 1, 1));
                const sl = @max(len - fl + 1, 1);
                if (vertical) {
                    return .{
                        .first = .{ .x = area.x, .y = area.y, .w = fl, .h = area.h },
                        .second = .{ .x = area.x + fl - 1, .y = area.y, .w = sl, .h = area.h },
                    };
                }
                return .{
                    .first = .{ .x = area.x, .y = area.y, .w = area.w, .h = fl },
                    .second = .{ .x = area.x, .y = area.y + fl - 1, .w = area.w, .h = sl },
                };
            },
            .none => {
                const raw = @as(i16, @intFromFloat(@as(f32, @floatFromInt(@max(len, 0))) * ratio));
                const fl = std.math.clamp(raw, 1, @max(len - 1, 1));
                const sl = @max(len - fl, 1);
                if (vertical) {
                    return .{
                        .first = .{ .x = area.x, .y = area.y, .w = fl, .h = area.h },
                        .second = .{ .x = area.x + fl, .y = area.y, .w = sl, .h = area.h },
                    };
                }
                return .{
                    .first = .{ .x = area.x, .y = area.y, .w = area.w, .h = fl },
                    .second = .{ .x = area.x, .y = area.y + fl, .w = area.w, .h = sl },
                };
            },
            .dividers => {
                if (len < 3) {
                    // Too narrow for a divider cell; tile exactly.
                    const fl = @as(i16, 1);
                    const sl = @max(len - fl, 1);
                    if (vertical) {
                        return .{
                            .first = .{ .x = area.x, .y = area.y, .w = fl, .h = area.h },
                            .second = .{ .x = area.x + fl, .y = area.y, .w = sl, .h = area.h },
                        };
                    }
                    return .{
                        .first = .{ .x = area.x, .y = area.y, .w = area.w, .h = fl },
                        .second = .{ .x = area.x, .y = area.y + fl, .w = area.w, .h = sl },
                    };
                }
                const usable = len - 1; // one cell reserved for the divider
                const raw = @as(i16, @intFromFloat(@as(f32, @floatFromInt(usable)) * ratio));
                const fl = std.math.clamp(raw, 1, usable - 1);
                const sl = usable - fl;
                if (vertical) {
                    // Extended 1 cell at both ends for junction resolution.
                    try self.dividers.append(self.gpa, .{
                        .x = area.x + fl,
                        .y = area.y - 1,
                        .w = 1,
                        .h = area.h + 2,
                        .vertical = true,
                    });
                    return .{
                        .first = .{ .x = area.x, .y = area.y, .w = fl, .h = area.h },
                        .second = .{ .x = area.x + fl + 1, .y = area.y, .w = sl, .h = area.h },
                    };
                }
                try self.dividers.append(self.gpa, .{
                    .x = area.x - 1,
                    .y = area.y + fl,
                    .w = area.w + 2,
                    .h = 1,
                    .vertical = false,
                });
                return .{
                    .first = .{ .x = area.x, .y = area.y, .w = area.w, .h = fl },
                    .second = .{ .x = area.x, .y = area.y + fl + 1, .w = area.w, .h = sl },
                };
            },
        }
    }

    fn geomRec(self: *Tree, idx: u32, area: Rect, mode: BorderMode) !void {
        const n = self.nodes.items[idx];
        switch (n.tag) {
            .leaf => try self.leaf_rects.append(self.gpa, .{ .id = n.pane, .rect = interiorOf(area, mode) }),
            .split => {
                const parts = try self.splitSizes(area, n.dir == .vertical, n.ratio, mode);
                try self.geomRec(n.left, parts.first, mode);
                try self.geomRec(n.right, parts.second, mode);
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
