const std = @import("std");
const windows = std.os.windows;
const config = @import("config.zig");
const winapi = @import("winapi.zig");
const layout = @import("layout.zig");
const vt = @import("vt.zig");

const Pane = struct {
    id: layout.PaneId,
    io: std.Io,
    pty: winapi.Pty,
    screen: vt.Screen,
    pending: std.ArrayList(u8),
    mu: std.Io.Mutex = .init,
    stop: std.atomic.Value(bool) = .init(false),
    thread: ?std.Thread = null,
};

const Tab = struct {
    id: u32,
    tree: layout.Tree,
    focused: layout.PaneId,
};

pub const Session = struct {
    gpa: std.mem.Allocator,
    io: std.Io,
    cfg: config.Config,
    panes: std.ArrayList(*Pane),
    tabs: std.ArrayList(Tab),
    active: usize = 0,
    running: bool = true,
    prefix_armed: bool = false,
    hin: windows.HANDLE = undefined,
    hout: windows.HANDLE = undefined,
    old_in: windows.DWORD = 0,
    old_out: windows.DWORD = 0,
    dirty: bool = true,

    pub fn create(gpa: std.mem.Allocator, io: std.Io) !*Session {
        const self = try gpa.create(Session);
        self.* = .{
            .gpa = gpa,
            .io = io,
            .cfg = try config.load(gpa, io),
            .panes = .empty,
            .tabs = .empty,
        };
        try self.enableConsole();
        try self.newTab();
        return self;
    }

    pub fn destroy(self: *Session) void {
        self.restoreConsole();
        for (self.tabs.items) |*t| t.tree.deinit();
        self.tabs.deinit(self.gpa);
        for (self.panes.items) |p| self.destroyPane(p);
        self.panes.deinit(self.gpa);
        self.cfg.deinit();
        self.gpa.destroy(self);
    }

    pub fn run(self: *Session) !void {
        while (self.running) {
            self.drainReaders();
            if (self.dirty) {
                try self.relayout();
                try self.render();
                self.dirty = false;
            }
            try self.pollInput();
        }
        winapi.writeHost("\x1b[0m\x1b[?25h\x1b[2J\x1b[H");
    }

    fn nextAvailibleTabId(self: *Session) u32 {
        var candidate: u32 = 1;

        while (true) {
            var used = false;

            for (self.tabs.items) |t| {
                if (t.id == candidate) {
                    used = true;
                    break;
                }
            }

            if (!used) return candidate;

            candidate += 1;
        }
    }

    fn nextAvailiblePaneId(self: *Session) layout.PaneId {
        var candidate: layout.PaneId = 1;

        while (true) {
            var used = false;

            for (self.panes.items) |p| {
                if (p.id == candidate) {
                    used = true;
                    break;
                }
            }

            if (!used) return candidate;

            candidate += 1;
        }
    }

    fn enableConsole(self: *Session) !void {
        self.hin = winapi.GetStdHandle(winapi.STD_INPUT_HANDLE) orelse return error.NoStdin;
        self.hout = winapi.GetStdHandle(winapi.STD_OUTPUT_HANDLE) orelse return error.NoStdout;
        if (!winapi.winOk(winapi.GetConsoleMode(self.hin, &self.old_in))) return error.GetMode;
        if (!winapi.winOk(winapi.GetConsoleMode(self.hout, &self.old_out))) return error.GetMode;

        var im = self.old_in;
        im &= ~(winapi.ENABLE_ECHO_INPUT | winapi.ENABLE_LINE_INPUT | winapi.ENABLE_PROCESSED_INPUT);
        im |= winapi.ENABLE_WINDOW_INPUT;
        _ = winapi.SetConsoleMode(self.hin, im);

        var om = self.old_out;
        om |= winapi.ENABLE_PROCESSED_OUTPUT | winapi.ENABLE_WRAP_AT_EOL_OUTPUT | winapi.ENABLE_VIRTUAL_TERMINAL_PROCESSING;
        _ = winapi.SetConsoleMode(self.hout, om);
        winapi.writeHost("\x1b[?25l");
    }

    fn restoreConsole(self: *Session) void {
        _ = winapi.SetConsoleMode(self.hin, self.old_in);
        _ = winapi.SetConsoleMode(self.hout, self.old_out);
    }

    fn newTab(self: *Session) !void {
        const size = winapi.consoleSize();
        const rows: u16 = @intCast(@max(size.Y - 1, 1));
        const cols: u16 = @intCast(@max(size.X, 1));
        const pane = try self.spawnPane(cols, rows);
        var tree = layout.Tree.init(self.gpa);
        _ = try tree.makeLeaf(pane.id);
        try self.tabs.append(self.gpa, .{
            .id = self.nextAvailibleTabId(),
            .tree = tree,
            .focused = pane.id,
        });
        self.active = self.tabs.items.len - 1;
        self.dirty = true;
    }

    fn spawnPane(self: *Session, cols: u16, rows: u16) !*Pane {
        const p = try self.gpa.create(Pane);
        errdefer self.gpa.destroy(p);
        p.* = .{
            .id = self.nextAvailiblePaneId(),
            .io = self.io,
            .pty = try winapi.Pty.spawn(self.gpa, @intCast(cols), @intCast(rows), self.cfg.shell),
            .screen = try vt.Screen.init(self.gpa, cols, rows),
            .pending = .empty,
        };
        p.thread = try std.Thread.spawn(.{}, readerMain, .{p});
        try self.panes.append(self.gpa, p);
        return p;
    }

    fn readerMain(p: *Pane) void {
        var buf: [4096]u8 = undefined;

        while (!p.stop.load(.acquire)) {
            const n = p.pty.readAvail(&buf);

            if (n == 0) {
                winapi.Sleep(5);
                continue;
            }

            {
                p.mu.lockUncancelable(p.io);
                defer p.mu.unlock(p.io);

                p.pending.appendSlice(p.pty.gpa, buf[0..n]) catch {};
            }
        }
    }

    fn destroyPane(self: *Session, p: *Pane) void {
        // Stop and join the reader first, then close the PTY it reads from.
        p.stop.store(true, .release);
        if (p.thread) |t| t.join();
        p.pty.deinit();
        p.pending.deinit(self.gpa);
        p.screen.deinit();
        self.gpa.destroy(p);
    }

    fn findPane(self: *Session, id: layout.PaneId) ?*Pane {
        for (self.panes.items) |p| if (p.id == id) return p;
        return null;
    }

    fn drainReaders(self: *Session) void {
        for (self.panes.items) |p| {
            {
                p.mu.lockUncancelable(self.io);
                defer p.mu.unlock(self.io);

                if (p.pending.items.len != 0) {
                    p.screen.feed(p.pending.items);
                    p.pending.clearRetainingCapacity();
                    self.dirty = true;
                }
            }
        }
    }

    fn pollInput(self: *Session) !void {
        const w = winapi.WaitForSingleObject(self.hin, 25);
        if (w != winapi.WAIT_OBJECT_0) return;

        var recs: [16]winapi.INPUT_RECORD = undefined;
        var n: windows.DWORD = 0;
        if (!winapi.winOk(winapi.ReadConsoleInputW(self.hin, &recs, recs.len, &n))) return;

        var i: windows.DWORD = 0;
        while (i < n) : (i += 1) {
            const r = recs[i];

            if (r.EventType == winapi.WINDOW_BUFFER_SIZE_EVENT) {
                self.dirty = true;
                continue;
            }

            if (r.EventType != winapi.KEY_EVENT) continue;

            const ke = r.Event.KeyEvent;
            if (!winapi.winOk(ke.bKeyDown)) continue;

            const vk = ke.wVirtualKeyCode;

            // Ctrl modifier state.
            const ctrl_down = (ke.dwControlKeyState & 0x000c) != 0;

            // Alt modifier state.
            const alt_pressed = (ke.dwControlKeyState & 0x0002) != 0;

            // Alt + Escape.
            if (vk == 0x1B and alt_pressed) {
                try self.handleKey(.{
                    .alt = true,
                    .code = 0x1B,
                }, 0);
                continue;
            }

            // Standalone Escape or Ctrl + Escape.
            if (vk == 0x1B) {
                try self.handleKey(.{
                    .ctrl = ctrl_down,
                    .code = 0x1B,
                }, 0x1B);
                continue;
            }

            // Standalone Alt.
            if (vk == 0x12 or vk == 0xA4 or vk == 0xA5) {
                try self.handleKey(.{
                    .alt = true,
                    .code = 0,
                }, 0);
                continue;
            }

            // Detect Ctrl + letter.
            if (ctrl_down and vk >= 'A' and vk <= 'Z') {
                const code: u8 = std.ascii.toLower(@intCast(vk));
                const raw: u8 = @intCast(vk - 'A' + 1);

                try self.handleKey(.{
                    .ctrl = true,
                    .code = code,
                }, raw);
                continue;
            }

            // Handle number keys directly using their virtual key codes.
            if (vk >= '1' and vk <= '9') {
                const b: u8 = @intCast(vk);
                try self.handleKey(.{ .code = b }, b);
                continue;
            }

            const ch = ke.uChar.UnicodeChar;
            if (ch == 0 or ch > 127) continue;

            const b: u8 = @intCast(ch);
            try self.handleKey(config.keyFromByte(b), b);
        }
    }

    fn handleKey(self: *Session, key: config.Key, raw: u8) !void {
        if (self.prefix_armed) {
            self.prefix_armed = false;

            if (key.code >= '1' and key.code <= '9' and !key.ctrl and !key.alt) {
                const pane_id: layout.PaneId = @intCast(key.code - '0');

                // Check every tab for the requested pane.
                for (self.tabs.items, 0..) |*tab, tab_index| {
                    var ids: std.ArrayList(layout.PaneId) = .empty;
                    defer ids.deinit(self.gpa);

                    try tab.tree.collectPanes(&ids);

                    for (ids.items) |id| {
                        if (id == pane_id) {
                            tab.focused = id;
                            self.active = tab_index;
                            self.dirty = true;
                            return;
                        }
                    }
                }

                return;
            }

            if (self.cfg.lookup(key)) |action| {
                try self.dispatch(action);
            }
            return;
        }

        if (key.eql(self.cfg.prefix)) {
            self.prefix_armed = true;
            return;
        }

        if (self.findPane(self.tabs.items[self.active].focused)) |p| {
            p.pty.write(&[_]u8{raw});
        }
    }

    fn dispatch(self: *Session, action: config.Action) !void {
        switch (action) {
            .new_tab => try self.newTab(),
            .close_tab => try self.closeActiveTab(),
            .next_tab => self.cycleTab(1),
            .prev_tab => self.cycleTab(-1),
            .split_vertical => try self.split(.vertical),
            .split_horizontal => try self.split(.horizontal),
            .focus_left => self.focusGeom(.left),
            .focus_down => self.focusGeom(.down),
            .focus_up => self.focusGeom(.up),
            .focus_right => self.focusGeom(.right),
            .close_pane => try self.closeFocusedPane(),
            .merge_tab_into_split => try self.mergeNextTab(),
            .break_pane_to_tab => try self.breakPane(),
            .reload_config => {
                self.cfg.reload(self.io);
                self.dirty = true;
            },
            .quit => self.running = false,
            .send_prefix => {
                const raw: u8 = if (self.cfg.prefix.alt or self.cfg.prefix.code == 0x1B)
                    0x1B
                else if (self.cfg.prefix.ctrl)
                    self.cfg.prefix.code - 'a' + 1
                else
                    self.cfg.prefix.code;

                if (self.findPane(self.tabs.items[self.active].focused)) |p| {
                    p.pty.write(&[_]u8{raw});
                }
            },
        }
    }

    fn cycleTab(self: *Session, delta: i32) void {
        if (self.tabs.items.len == 0) return;
        const n: i32 = @intCast(self.tabs.items.len);
        var a: i32 = @intCast(self.active);
        a = @mod(a + delta, n);
        self.active = @intCast(a);
        self.dirty = true;
    }

    fn closeActiveTab(self: *Session) !void {
        if (self.tabs.items.len == 0) return;
        var tab = self.tabs.orderedRemove(self.active);
        var ids: std.ArrayList(layout.PaneId) = .empty;
        defer ids.deinit(self.gpa);
        try tab.tree.collectPanes(&ids);
        tab.tree.deinit();
        for (ids.items) |id| {
            if (self.takePane(id)) |p| self.destroyPane(p);
        }
        if (self.tabs.items.len == 0) {
            self.running = false;
            return;
        }
        if (self.active >= self.tabs.items.len) self.active = self.tabs.items.len - 1;
        self.dirty = true;
    }

    fn takePane(self: *Session, id: layout.PaneId) ?*Pane {
        for (self.panes.items, 0..) |p, i| {
            if (p.id == id) return self.panes.orderedRemove(i);
        }
        return null;
    }

    fn split(self: *Session, dir: layout.SplitDir) !void {
        const tab = &self.tabs.items[self.active];
        const host = self.findPane(tab.focused) orelse return;
        const cols = @max(host.screen.cols / 2, 1);
        const rows = @max(host.screen.rows / 2, 1);
        const neu = try self.spawnPane(cols, rows);
        try tab.tree.splitPane(tab.focused, dir, neu.id);
        tab.focused = neu.id;
        self.dirty = true;
    }

    /// Takes the next tab and attaches its whole layout as a split beside the focused pane.
    fn mergeNextTab(self: *Session) !void {
        if (self.tabs.items.len < 2) return;
        const src_i = (self.active + 1) % self.tabs.items.len;
        var src = self.tabs.orderedRemove(src_i);
        if (src_i < self.active) self.active -= 1;

        const dest = &self.tabs.items[self.active];
        const adopted = try dest.tree.adoptTree(&src.tree);
        try dest.tree.graftTreeAtPane(dest.focused, adopted);
        src.tree.deinit();
        self.dirty = true;
    }

    /// Pops the focused pane out of its split into its own new tab.
    fn breakPane(self: *Session) !void {
        const tab = &self.tabs.items[self.active];
        if (tab.tree.nodes.items[tab.tree.root].tag == .leaf) return;
        const id = tab.focused;
        _ = try tab.tree.extractPane(id);
        tab.focused = tab.tree.firstPane(tab.tree.root);

        var tree = layout.Tree.init(self.gpa);
        _ = try tree.makeLeaf(id);

        try self.tabs.append(self.gpa, .{
            .id = self.nextAvailibleTabId(),
            .tree = tree,
            .focused = id,
        });
        self.active = self.tabs.items.len - 1;
        self.dirty = true;
    }

    fn closeFocusedPane(self: *Session) !void {
        const tab = &self.tabs.items[self.active];
        const id = tab.focused;
        if (tab.tree.nodes.items[tab.tree.root].tag == .leaf) {
            try self.closeActiveTab();
            return;
        }
        const focus = try tab.tree.removePane(id);
        if (self.takePane(id)) |p| self.destroyPane(p);
        if (focus) |f| tab.focused = f;
        self.dirty = true;
    }

    fn focusGeom(self: *Session, dir: layout.Tree.Direction) void {
        const tab = &self.tabs.items[self.active];
        if (tab.tree.focusGeometric(tab.focused, dir)) |id| {
            tab.focused = id;
            self.dirty = true;
        }
    }

    fn relayout(self: *Session) !void {
        const size = winapi.consoleSize();
        const area = layout.Rect{ .x = 0, .y = 0, .w = size.X, .h = @max(size.Y - 1, 1) };
        if (self.tabs.items.len == 0) return;
        const tab = &self.tabs.items[self.active];
        try tab.tree.computeGeometry(area);
        for (tab.tree.leaf_rects.items) |e| {
            // Interior inside a 1-cell border.
            const iw = @max(e.rect.w - 2, 1);
            const ih = @max(e.rect.h - 2, 1);
            if (self.findPane(e.id)) |p| {
                if (p.screen.cols != iw or p.screen.rows != ih) {
                    p.mu.lockUncancelable(self.io);
                    defer p.mu.unlock(self.io);
                    try p.screen.resize(@intCast(iw), @intCast(ih));
                    p.pty.resize(@intCast(iw), @intCast(ih));
                }
            }
        }
    }

    fn render(self: *Session) !void {
        const size = winapi.consoleSize();

        if (self.tabs.items.len == 0) {
            winapi.writeHost("\x1b[H\x1b[J\x1b[?25l");
            return;
        }

        var out: std.ArrayList(u8) = .empty;
        defer out.deinit(self.gpa);

        try out.appendSlice(self.gpa, "\x1b[H\x1b[J");
        const tab = &self.tabs.items[self.active];

        for (tab.tree.leaf_rects.items) |e| {
            const focused = e.id == tab.focused;
            try drawBorder(&out, self.gpa, e.rect, focused, e.id);
            if (self.findPane(e.id)) |p| {
                try blitScreen(&out, self.gpa, &p.screen, e.rect.x + 1, e.rect.y + 1);
            }
        }

        // Tab / status bar
        try out.print(self.gpa, "\x1b[{d};1H\x1b[7m", .{size.Y});
        for (self.tabs.items, 0..) |t, i| {
            const mark: u8 = if (i == self.active) '*' else ' ';
            try out.print(self.gpa, " {c}T{d} ", .{ mark, t.id });
        }
        const src = if (self.cfg.loaded_from) |p| p else "defaults";
        try out.print(self.gpa, "| focus {d} | {s} \x1b[0m", .{ tab.focused, src });

        // Draw the focused pane's cursor.
        var cursor_drawn = false;

        for (tab.tree.leaf_rects.items) |e| {
            if (e.id != tab.focused) continue;

            if (self.findPane(e.id)) |p| {
                if (p.screen.cursor_visible) {
                    const cx = @min(p.screen.cx, p.screen.cols -| 1);
                    const cy = @min(p.screen.cy, p.screen.rows -| 1);

                    const terminal_x = e.rect.x + @as(i16, @intCast(cx)) + 2;
                    const terminal_y = e.rect.y + @as(i16, @intCast(cy)) + 2;

                    try out.print(
                        self.gpa,
                        "\x1b[{d};{d}H\x1b[?25h",
                        .{ terminal_y, terminal_x },
                    );

                    cursor_drawn = true;
                }
            }

            break;
        }

        if (!cursor_drawn) {
            try out.appendSlice(self.gpa, "\x1b[?25l");
        }

        winapi.writeHost(out.items);
    }
};

fn drawBorder(out: *std.ArrayList(u8), gpa: std.mem.Allocator, r: layout.Rect, focused: bool, id: layout.PaneId) !void {
    const style: []const u8 = if (focused) "\x1b[1;36m" else "\x1b[90m";
    try out.appendSlice(gpa, style);
    try out.print(gpa, "\x1b[{d};{d}H+", .{ r.y + 1, r.x + 1 });
    var x: i16 = 1;
    while (x < r.w - 1) : (x += 1) try out.append(gpa, '-');
    try out.append(gpa, '+');
    try out.print(gpa, "\x1b[{d};{d}H pane {d} ", .{ r.y + 1, r.x + 3, id });
    var y: i16 = 1;
    while (y < r.h - 1) : (y += 1) {
        try out.print(gpa, "\x1b[{d};{d}H|", .{ r.y + y + 1, r.x + 1 });
        try out.print(gpa, "\x1b[{d};{d}H|", .{ r.y + y + 1, r.x + r.w });
    }
    try out.print(gpa, "\x1b[{d};{d}H+", .{ r.y + r.h, r.x + 1 });
    x = 1;
    while (x < r.w - 1) : (x += 1) try out.append(gpa, '-');
    try out.appendSlice(gpa, "+\x1b[0m");
}

fn appendUtf8(
    out: *std.ArrayList(u8),
    gpa: std.mem.Allocator,
    cp: u21,
) !void {
    if (cp <= 0x7f) {
        try out.append(gpa, @intCast(cp));
    } else if (cp <= 0x7ff) {
        try out.append(gpa, @intCast(0xc0 | (cp >> 6)));
        try out.append(gpa, @intCast(0x80 | (cp & 0x3f)));
    } else if (cp <= 0xffff and !(cp >= 0xd800 and cp <= 0xdfff)) {
        try out.append(gpa, @intCast(0xe0 | (cp >> 12)));
        try out.append(gpa, @intCast(0x80 | ((cp >> 6) & 0x3f)));
        try out.append(gpa, @intCast(0x80 | (cp & 0x3f)));
    } else if (cp <= 0x10ffff) {
        try out.append(gpa, @intCast(0xf0 | (cp >> 18)));
        try out.append(gpa, @intCast(0x80 | ((cp >> 12) & 0x3f)));
        try out.append(gpa, @intCast(0x80 | ((cp >> 6) & 0x3f)));
        try out.append(gpa, @intCast(0x80 | (cp & 0x3f)));
    } else {
        try out.appendSlice(gpa, "\xef\xbf\xbd");
    }
}

fn blitScreen(out: *std.ArrayList(u8), gpa: std.mem.Allocator, scr: *vt.Screen, ox: i16, oy: i16) !void {
    var y: u16 = 0;
    while (y < scr.rows) : (y += 1) {
        try out.print(gpa, "\x1b[{d};{d}H", .{ oy + @as(i16, @intCast(y)) + 1, ox + 1 });
        var x: u16 = 0;
        var last_fg: u8 = 255;
        var last_bg: u8 = 255;
        var last_bold: bool = false;
        while (x < scr.cols) : (x += 1) {
            const c = scr.cells[@as(usize, y) * scr.cols + x];
            if (c.fg != last_fg or c.bg != last_bg or c.bold != last_bold) {
                try out.appendSlice(gpa, "\x1b[0m");
                if (c.bold) try out.appendSlice(gpa, "\x1b[1m");
                try out.print(gpa, "\x1b[{d}m\x1b[{d}m", .{ 30 + (c.fg % 8), 40 + (c.bg % 8) });
                last_fg = c.fg;
                last_bg = c.bg;
                last_bold = c.bold;
            }
            // const ch: u8 = if (c.ch < 128) @intCast(c.ch) else '?';
            // try out.append(gpa, ch);
            try appendUtf8(out, gpa, c.ch);
        }
    }
}
