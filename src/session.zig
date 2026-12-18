const std = @import("std");
const windows = std.os.windows;
const config = @import("config.zig");
const winapi = @import("winapi.zig");
const layout = @import("layout.zig");
const vt = @import("vt.zig");

const max_pending_bytes: usize = 2 * 1024 * 1024;

const Pane = struct {
    id: layout.PaneId,
    io: std.Io,
    pty: winapi.Pty,
    screen: vt.Screen,
    pending: std.ArrayList(u8),
    mu: std.Io.Mutex = .init,
    stop: std.atomic.Value(bool) = .init(false),
    reader_done: std.atomic.Value(bool) = .init(false),
    thread: ?std.Thread = null,
    exited: bool = false,
    exit_code: u32 = 0,
    exit_seen_ms: ?u64 = null,
    exit_check_ms: u64 = 0,
};

const Tab = struct {
    id: u32,
    tree: layout.Tree,
    focused: layout.PaneId,
};

const TabHit = struct {
    x0: u16,
    x1: u16,
    index: usize,
};

const PickerHit = struct {
    y: i16,
    index: usize,
};

const PickerEntry = struct {
    pane: *Pane,
    tab_index: usize,
    tab_no: usize, // displayed tab number = lowest global pane number in that tab
    global_no: usize,
};

const border_left: u4 = 1;
const border_right: u4 = 2;
const border_up: u4 = 4;
const border_down: u4 = 8;

const CanvasCell = struct {
    ch: u21 = ' ',
    fg: vt.Color = .default,
    bg: vt.Color = .default,
    attrs: vt.Attrs = .{},
    comb: [4]u21 = .{ 0, 0, 0, 0 },
    comb_len: u3 = 0,
    width: u2 = 1,
    border: u4 = 0,
    border_focus: bool = false,
};

const Canvas = struct {
    cells: []CanvasCell,
    w: u16,
    h: u16,

    fn at(self: *Canvas, x: u16, y: u16) *CanvasCell {
        return &self.cells[@as(usize, y) * self.w + x];
    }

    fn clear(self: *Canvas) void {
        @memset(self.cells, .{});
    }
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
    high_surrogate: u16 = 0,
    saved_title: ?[]u8 = null,
    canvas: []CanvasCell = &.{},
    prev_canvas: []CanvasCell = &.{},
    canvas_w: u16 = 0,
    canvas_h: u16 = 0,
    force_full: bool = true,
    ui_theme: config.Theme = .{},
    key_buf: std.ArrayList(u8) = .empty,
    key_target: layout.PaneId = 0,
    tab_hits: std.ArrayList(TabHit) = .empty,
    picker_open: bool = false,
    picker_sel: usize = 0,
    picker_hits: std.ArrayList(PickerHit) = .empty,
    // Retained-capacity scratch buffers (avoid per-frame alloc/free).
    out_buf: std.ArrayList(u8) = .empty,
    info_buf: std.ArrayList(u8) = .empty,
    tab_nos_buf: std.ArrayList(usize) = .empty,
    pane_tab_buf: std.ArrayList(usize) = .empty,
    picker_entries_buf: std.ArrayList(PickerEntry) = .empty,
    ids_buf: std.ArrayList(layout.PaneId) = .empty,
    // Relayout cache: geometry is recomputed only when size/borders/trees change.
    layout_gen: u64 = 1,
    layout_cache_gen: u64 = 0,
    layout_cache_w: i16 = -1,
    layout_cache_h: i16 = -1,
    layout_cache_borders: layout.BorderMode = .dividers,
    mouse_buttons: windows.DWORD = 0,
    focus_pane: layout.PaneId = 0,
    // Last bracketed-paste state forwarded to the host terminal (?2004).
    host_bracketed_paste: bool = false,
    host_focused: bool = true,
    console_owned: bool = false,

    pub fn create(gpa: std.mem.Allocator, io: std.Io) !*Session {
        const self = try gpa.create(Session);
        self.* = .{
            .gpa = gpa,
            .io = io,
            .cfg = try config.load(gpa, io),
            .panes = .empty,
            .tabs = .empty,
        };
        self.ui_theme = self.cfg.theme;
        try self.enableConsole();
        errdefer {
            self.restoreConsole();
            winapi.setHostOutput(null);
            if (self.console_owned) {
                _ = winapi.CloseHandle(self.hin);
                _ = winapi.CloseHandle(self.hout);
            }
        }
        try self.newTab();
        return self;
    }

    pub fn destroy(self: *Session) void {
        self.restoreConsole();
        winapi.setHostOutput(null);
        if (self.console_owned) {
            _ = winapi.CloseHandle(self.hin);
            _ = winapi.CloseHandle(self.hout);
        }
        for (self.tabs.items) |*t| t.tree.deinit();
        self.tabs.deinit(self.gpa);
        for (self.panes.items) |p| self.destroyPane(p);
        self.panes.deinit(self.gpa);
        if (self.canvas.len != 0) self.gpa.free(self.canvas);
        if (self.prev_canvas.len != 0) self.gpa.free(self.prev_canvas);
        self.key_buf.deinit(self.gpa);
        self.tab_hits.deinit(self.gpa);
        self.picker_hits.deinit(self.gpa);
        self.out_buf.deinit(self.gpa);
        self.info_buf.deinit(self.gpa);
        self.tab_nos_buf.deinit(self.gpa);
        self.pane_tab_buf.deinit(self.gpa);
        self.picker_entries_buf.deinit(self.gpa);
        self.ids_buf.deinit(self.gpa);
        self.cfg.deinit();
        self.gpa.destroy(self);
    }

    pub fn run(self: *Session) !void {
        // Coalesce output: parse everything available, then draw at most ~60 fps.
        const frame_ms: u64 = 16;
        var last_render: u64 = 0;

        while (self.running) {
            self.drainReaders();

            if (self.dirty and winapi.GetTickCount64() - last_render >= frame_ms) {
                try self.relayout();
                try self.render();
                self.dirty = false;
                last_render = winapi.GetTickCount64();
            }

            try self.pollInput();
            self.flushInput();
            self.syncFocus();
            self.syncHostModes();
        }
        winapi.writeHost("\x1b[0m\x1b[?25h");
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
        var in_ok = winapi.winOk(winapi.GetConsoleMode(self.hin, &self.old_in));
        var out_ok = winapi.winOk(winapi.GetConsoleMode(self.hout, &self.old_out));
        if (!in_ok and !out_ok) {
            // Stdio is piped but the process may still be attached to a real
            // console (e.g. running inside another terminal/ConPTY). Fall back
            // to the console device handles.
            const cin = winapi.openConsole("CONIN$");
            const cout = winapi.openConsole("CONOUT$");
            if (cin != null and cout != null and
                winapi.winOk(winapi.GetConsoleMode(cin.?, &self.old_in)) and
                winapi.winOk(winapi.GetConsoleMode(cout.?, &self.old_out)))
            {
                self.hin = cin.?;
                self.hout = cout.?;
                in_ok = true;
                out_ok = true;
                self.console_owned = true;
            } else {
                if (cin) |h| _ = winapi.CloseHandle(h);
                if (cout) |h| _ = winapi.CloseHandle(h);
            }
        }
        if (!in_ok or !out_ok) return error.GetMode;
        winapi.setHostOutput(self.hout);

        var im = self.old_in;
        im &= ~(winapi.ENABLE_ECHO_INPUT | winapi.ENABLE_LINE_INPUT | winapi.ENABLE_PROCESSED_INPUT);
        im |= winapi.ENABLE_WINDOW_INPUT | winapi.ENABLE_EXTENDED_FLAGS;
        im &= ~winapi.ENABLE_QUICK_EDIT_MODE;
        if (!winapi.winOk(winapi.SetConsoleMode(self.hin, im))) return error.SetInputMode;
        errdefer _ = winapi.SetConsoleMode(self.hin, self.old_in);

        var om = self.old_out;
        om |= winapi.ENABLE_PROCESSED_OUTPUT | winapi.ENABLE_WRAP_AT_EOL_OUTPUT | winapi.ENABLE_VIRTUAL_TERMINAL_PROCESSING;
        if (!winapi.winOk(winapi.SetConsoleMode(self.hout, om))) return error.SetOutputMode;

        self.saved_title = winapi.getConsoleTitle(self.gpa);
        winapi.setConsoleTitle(self.gpa, "winsess");
        winapi.writeHost("\x1b[?1049h\x1b[0m\x1b[2J\x1b[H\x1b[?25l\x1b[?1000h\x1b[?1002h\x1b[?1006h\x1b[?2004l");
    }

    fn restoreConsole(self: *Session) void {
        winapi.writeHost("\x1b[0m\x1b[?25h\x1b[0 q\x1b[?7h\x1b[?2026l\x1b[?2004l\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?1049l");
        self.host_bracketed_paste = false;
        _ = winapi.SetConsoleMode(self.hin, self.old_in);
        _ = winapi.SetConsoleMode(self.hout, self.old_out);
        if (self.saved_title) |title| {
            winapi.setConsoleTitle(self.gpa, title);
            self.gpa.free(title);
            self.saved_title = null;
        }
    }

    fn statusRows(self: *const Session) i16 {
        return if (self.cfg.ui.status == .hidden) 0 else 1;
    }

    fn newTab(self: *Session) !void {
        const size = winapi.consoleSize();
        const rows: u16 = @intCast(@max(size.Y - self.statusRows(), 1));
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
        self.layout_gen += 1;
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
        defer p.reader_done.store(true, .release);
        var buf: [16384]u8 = undefined;

        while (!p.stop.load(.acquire)) {
            // Blocking read: no polling delay on output.
            const n = p.pty.readBlocking(&buf);
            if (n == 0) break;

            // Backpressure: stop reading while the consumer is behind so a
            // noisy child blocks instead of growing memory without bound.
            while (!p.stop.load(.acquire)) {
                p.mu.lockUncancelable(p.io);
                const full = p.pending.items.len >= max_pending_bytes;
                if (!full) p.pending.appendSlice(p.pty.gpa, buf[0..n]) catch {};
                p.mu.unlock(p.io);
                if (!full) break;
                winapi.Sleep(2);
            }
        }
    }

    fn destroyPane(self: *Session, p: *Pane) void {
        // Terminate, then close the pseudoconsole so the blocking reader sees EOF.
        p.stop.store(true, .release);
        p.pty.terminate();
        p.pty.closePseudoConsole();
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

    /// Global pane order: all tabs in order, panes in layout order within each tab.
    fn globalPaneList(self: *Session) !std.ArrayList(layout.PaneId) {
        var ids: std.ArrayList(layout.PaneId) = .empty;
        errdefer ids.deinit(self.gpa);
        try ids.ensureUnusedCapacity(self.gpa, self.panes.items.len);
        var one: std.ArrayList(layout.PaneId) = .empty;
        defer one.deinit(self.gpa);
        for (self.tabs.items) |*t| {
            // collectPanes clears `one` at entry, so it can be reused per tab.
            try t.tree.collectPanes(&one);
            try ids.appendSlice(self.gpa, one.items);
        }
        return ids;
    }

    /// Fill the retained `ids_buf` with the global pane order. Returns the slice.
    fn fillGlobalIds(self: *Session) ![]const layout.PaneId {
        self.ids_buf.clearRetainingCapacity();
        try self.ids_buf.ensureUnusedCapacity(self.gpa, self.panes.items.len);
        var one: std.ArrayList(layout.PaneId) = .empty;
        defer one.deinit(self.gpa);
        for (self.tabs.items) |*t| {
            try t.tree.collectPanes(&one);
            try self.ids_buf.appendSlice(self.gpa, one.items);
        }
        return self.ids_buf.items;
    }

    /// 1-based global number of a pane in the global order.
    fn globalPaneIndexOf(self: *Session, id: layout.PaneId) usize {
        var ids = self.globalPaneList() catch return 0;
        defer ids.deinit(self.gpa);
        for (ids.items, 0..) |pid, i| {
            if (pid == id) return i + 1;
        }
        return 0;
    }

    /// Displayed tab numbers: tab i is numbered by its lowest global pane
    /// number, so tab numbers always match pane numbers and `prefix + N`
    /// simply jumps to pane N.
    fn derivedTabNumbers(self: *Session, out: *std.ArrayList(usize)) !void {
        out.clearRetainingCapacity();
        const pane_tab = &self.pane_tab_buf;
        pane_tab.clearRetainingCapacity();
        try pane_tab.ensureUnusedCapacity(self.gpa, self.panes.items.len);
        var one: std.ArrayList(layout.PaneId) = .empty;
        defer one.deinit(self.gpa);
        // Single pass over tabs in order: record each pane's tab index.
        for (self.tabs.items, 0..) |*t, ti| {
            try t.tree.collectPanes(&one);
            for (one.items) |_| try pane_tab.append(self.gpa, ti);
        }
        for (self.tabs.items, 0..) |_, ti| {
            try out.append(self.gpa, derivedTabNumber(pane_tab.items, ti));
        }
    }

    /// Switch to the tab containing `id` and focus it. Returns false if no tab has it.
    fn focusPaneId(self: *Session, id: layout.PaneId) bool {
        for (self.tabs.items, 0..) |*t, i| {
            if (t.tree.hasPane(id)) {
                t.focused = id;
                if (self.active != i) self.active = i;
                self.dirty = true;
                return true;
            }
        }
        return false;
    }

    fn pickerEntries(self: *Session, out: *std.ArrayList(PickerEntry)) !void {
        out.clearRetainingCapacity();
        var global_no: usize = 0;
        var one: std.ArrayList(layout.PaneId) = .empty;
        defer one.deinit(self.gpa);
        for (self.tabs.items, 0..) |*t, ti| {
            try t.tree.collectPanes(&one);
            const tab_no = global_no + 1; // first (lowest) pane number in this tab
            for (one.items) |id| {
                global_no += 1;
                if (self.findPane(id)) |p| {
                    try out.append(self.gpa, .{ .pane = p, .tab_index = ti, .tab_no = tab_no, .global_no = global_no });
                }
            }
        }
    }

    fn openPicker(self: *Session) void {
        if (self.tabs.items.len == 0) return;
        self.picker_open = true;
        const cur = self.globalPaneIndexOf(self.tabs.items[self.active].focused);
        self.picker_sel = if (cur == 0) 0 else cur - 1;
        self.dirty = true;
    }

    fn closePicker(self: *Session) void {
        if (!self.picker_open) return;
        self.picker_open = false;
        self.dirty = true;
    }

    fn paneVisible(self: *Session, id: layout.PaneId) bool {
        if (self.tabs.items.len == 0) return false;
        return self.tabs.items[self.active].tree.hasPane(id);
    }

    fn drainReaders(self: *Session) void {
        for (self.panes.items) |p| {
            {
                p.mu.lockUncancelable(self.io);
                defer p.mu.unlock(self.io);

                if (p.pending.items.len != 0) {
                    p.screen.feed(p.pending.items);
                    p.pending.clearRetainingCapacity();
                    if (p.screen.responses.items.len != 0) {
                        p.pty.write(p.screen.responses.items);
                        p.screen.responses.clearRetainingCapacity();
                    }
                    // Background-tab output still feeds (screen stays current
                    // for when the tab is shown) but must not force frames.
                    if (self.paneVisible(p.id)) self.dirty = true;
                }
            }

            if (!p.exited and !p.reader_done.load(.acquire)) {
                // Throttled: hasExited is a syscall; checking every ~50ms is
                // plenty (overlay latency grows by at most that interval).
                const now = winapi.GetTickCount64();
                if (now -| p.exit_check_ms >= 50) {
                    p.exit_check_ms = now;
                    if (p.pty.hasExited()) {
                        if (p.exit_seen_ms == null) {
                            p.exit_seen_ms = now;
                        } else if (now - p.exit_seen_ms.? >= 40) {
                            // ConPTY keeps the output writer open after child exit;
                            // close it so the reader drains remaining output and EOFs.
                            p.pty.closePseudoConsole();
                        }
                    }
                }
            }

            if (!p.exited and p.reader_done.load(.acquire)) {
                p.exited = true;
                p.exit_code = p.pty.exitCode();
                p.pty.closePseudoConsole();
                if (self.paneVisible(p.id)) self.dirty = true;
            }
        }
    }

    fn pollInput(self: *Session) !void {
        const w = winapi.WaitForSingleObject(self.hin, 10);
        if (w != winapi.WAIT_OBJECT_0) return;

        var recs: [64]winapi.INPUT_RECORD = undefined;
        var paste_open = false;

        while (true) {
            var n: windows.DWORD = 0;
            if (!winapi.winOk(winapi.ReadConsoleInputW(self.hin, &recs, recs.len, &n))) break;
            if (n == 0) break;

            // Clipboard pastes arrive as a burst of synthesized key events.
            // conhost strips ESC[200~/ESC[201~ before ReadConsoleInputW sees
            // them, so re-wrap the burst for children that enabled ?2004.
            if (!paste_open and isPasteBurst(recs[0..n]) and
                !self.picker_open and !self.prefix_armed)
            {
                if (self.focusedPane()) |p| {
                    if (p.screen.bracketed_paste and !p.exited) {
                        self.queueInput("\x1b[200~");
                        paste_open = true;
                    }
                }
            }

            var i: windows.DWORD = 0;
            while (i < n) : (i += 1) {
                const r = recs[i];

                if (r.EventType == winapi.WINDOW_BUFFER_SIZE_EVENT) {
                    self.dirty = true;
                    continue;
                }

                if (r.EventType == winapi.MOUSE_EVENT) {
                    try self.handleMouse(r.Event.MouseEvent);
                    continue;
                }

                if (r.EventType == winapi.FOCUS_EVENT) {
                    const now_focused = winapi.winOk(r.Event.FocusEvent.bSetFocus);
                    if (now_focused != self.host_focused) {
                        self.host_focused = now_focused;
                        if (self.focusedPane()) |p| {
                            if (p.screen.focus_events and !p.exited) {
                                p.pty.write(if (now_focused) "\x1b[I" else "\x1b[O");
                            }
                        }
                    }
                    continue;
                }

                if (r.EventType != winapi.KEY_EVENT) continue;

                const ke = r.Event.KeyEvent;
                if (!winapi.winOk(ke.bKeyDown)) continue;

                const vk = ke.wVirtualKeyCode;
                const ch16 = ke.uChar.UnicodeChar;
                const state = ke.dwControlKeyState;
                var repeat: u16 = ke.wRepeatCount;
                if (repeat == 0) repeat = 1;
                if (repeat > 64) repeat = 64;

                const shift = (state & 0x0010) != 0;
                const right_alt = (state & 0x0001) != 0;
                const ctrl = (state & 0x000c) != 0;
                const alt_raw = (state & 0x0003) != 0;

                // AltGr arrives as Ctrl+Alt; if it produced a printable character it is
                // a text modifier, not a control chord.
                const altgr = alt_raw and ctrl and
                    (right_alt or (ch16 >= 0x20 and ch16 != 0x7f));
                const ctrl_eff = ctrl and !altgr;
                const alt_eff = alt_raw and !altgr;

                // UTF-16 surrogate pair from Unicode/IME input.
                if (ch16 >= 0xd800 and ch16 <= 0xdbff) {
                    self.high_surrogate = ch16;
                    continue;
                }
                if (ch16 >= 0xdc00 and ch16 <= 0xdfff) {
                    var cp: u21 = 0xfffd;
                    if (self.high_surrogate != 0) {
                        const hi: u21 = self.high_surrogate - 0xd800;
                        const lo: u21 = ch16 - 0xdc00;
                        cp = 0x10000 + (hi << 10) + lo;
                    }
                    self.high_surrogate = 0;
                    var tmp: [4]u8 = undefined;
                    const len = std.unicode.utf8Encode(cp, &tmp) catch continue;
                    try self.emitKey(.{ .code = 0, .alt = alt_eff and !ctrl_eff }, tmp[0..len], repeat);
                    continue;
                }
                if (self.high_surrogate != 0) {
                    // An unpaired high surrogate; emit a replacement and process this key.
                    self.high_surrogate = 0;
                    try self.emitKey(.{ .code = 0 }, "\u{fffd}", 1);
                }

                // Standalone Alt (AltGr is reported as Ctrl+Alt).
                if ((vk == 0x12 or vk == 0xA4 or vk == 0xA5) and ch16 == 0 and !ctrl) {
                    try self.emitKey(.{ .alt = true, .code = 0 }, "", repeat);
                    continue;
                }

                // Escape.
                if (vk == 0x1b) {
                    if (ctrl_eff) {
                        try self.emitKey(.{ .ctrl = true, .alt = alt_eff, .code = 0x1b }, "\x1b", repeat);
                    } else {
                        try self.emitKey(.{ .alt = alt_eff, .code = 0x1b }, if (alt_eff) "\x1b\x1b" else "\x1b", repeat);
                    }
                    continue;
                }

                // Enter.
                if (vk == 0x0d) {
                    try self.emitKey(.{ .alt = alt_eff, .code = '\r' }, if (alt_eff) "\x1b\r" else "\r", repeat);
                    continue;
                }

                // Tab (Shift+Tab is the standard back-tab sequence).
                if (vk == 0x09) {
                    if (shift) {
                        const mod: u8 = 1 + @as(u8, if (alt_eff) 2 else 0) + @as(u8, if (ctrl_eff) 4 else 0);
                        if (mod == 2) {
                            try self.emitKey(.{ .code = special_key }, "\x1b[Z", repeat);
                        } else {
                            var buf: [16]u8 = undefined;
                            const seq = std.fmt.bufPrint(&buf, "\x1b[1;{d}Z", .{mod}) catch continue;
                            try self.emitKey(.{ .ctrl = ctrl_eff, .alt = alt_eff, .code = special_key }, seq, repeat);
                        }
                    } else {
                        try self.emitKey(.{ .alt = alt_eff, .code = '\t' }, if (alt_eff) "\x1b\t" else "\t", repeat);
                    }
                    continue;
                }

                // Backspace sends DEL (Ctrl+Backspace sends BS).
                if (vk == 0x08) {
                    const seq: []const u8 = if (alt_eff)
                        (if (ctrl_eff) "\x1b\x08" else "\x1b\x7f")
                    else if (ctrl_eff) "\x08" else "\x7f";
                    try self.emitKey(.{ .ctrl = ctrl_eff, .alt = alt_eff, .code = 0x7f }, seq, repeat);
                    continue;
                }

                // Ctrl+letter and other control chords.
                if (ctrl_eff) {
                    if (ctrlByte(vk, ch16)) |b| {
                        const code: u8 = if (b >= 1 and b <= 26)
                            'a' + (b - 1)
                        else if (b == 0)
                            ' '
                        else
                            special_key;
                        if (alt_eff) {
                            var buf: [2]u8 = .{ 0x1b, b };
                            try self.emitKey(.{ .ctrl = true, .alt = true, .code = code }, &buf, repeat);
                        } else {
                            var buf: [1]u8 = .{b};
                            try self.emitKey(.{ .ctrl = true, .code = code }, &buf, repeat);
                        }
                        continue;
                    }
                }

                // Navigation, editing, and function keys.
                var special_vk = vk;
                if (ch16 == 0) special_vk = numpadToSpecial(vk);
                if (isSpecial(special_vk)) {
                    const mod: u8 = 1 +
                        @as(u8, if (shift) 1 else 0) +
                        @as(u8, if (alt_eff) 2 else 0) +
                        @as(u8, if (ctrl_eff) 4 else 0);
                    const app_cursor = if (self.focusedPane()) |p| p.screen.app_cursor else false;
                    try self.emitSpecial(special_vk, mod, app_cursor, .{
                        .ctrl = ctrl_eff,
                        .alt = alt_eff,
                        .code = special_key,
                    }, repeat);
                    continue;
                }

                // Control characters that arrive without a virtual key (e.g. ESC in
                // bracketed-paste markers or pasted LF) are forwarded verbatim.
                if (ch16 != 0 and ch16 < 0x20 and !ctrl_eff and !alt_eff) {
                    const b: u8 = @intCast(ch16);
                    try self.emitKey(.{ .code = b }, &[_]u8{b}, repeat);
                    continue;
                }
                if (ch16 == 0x7f and vk == 0 and !ctrl_eff and !alt_eff) {
                    try self.emitKey(.{ .code = 0x7f }, &[_]u8{0x7f}, repeat);
                    continue;
                }

                // Printable text (including Unicode and shifted symbols).
                if (ch16 >= 0x20 and ch16 != 0x7f and !ctrl_eff) {
                    var tmp: [4]u8 = undefined;
                    const cp: u21 = ch16;
                    const len = std.unicode.utf8Encode(cp, &tmp) catch continue;
                    const code: u8 = if (ch16 < 0x80) std.ascii.toLower(@intCast(ch16)) else 0;
                    if (alt_eff) {
                        var buf: [5]u8 = undefined;
                        buf[0] = 0x1b;
                        @memcpy(buf[1..][0..len], tmp[0..len]);
                        try self.emitKey(.{ .alt = true, .code = code }, buf[0 .. 1 + len], repeat);
                    } else {
                        try self.emitKey(.{ .code = code }, tmp[0..len], repeat);
                    }
                    continue;
                }
            }

            // Drain records already queued by the same paste burst so the
            // closing marker is not emitted mid-paste. A short grace wait
            // bridges host-side streaming of large clipboards.
            if (winapi.WaitForSingleObject(self.hin, if (paste_open) 5 else 0) != winapi.WAIT_OBJECT_0) break;
        }

        if (paste_open) self.queueInput("\x1b[201~");
    }

    fn focusedPane(self: *Session) ?*Pane {
        if (self.tabs.items.len == 0) return null;
        return self.findPane(self.tabs.items[self.active].focused);
    }

    const PaneHit = struct { pane: *Pane, rect: layout.Rect };

    fn paneAt(self: *Session, x: i16, y: i16) ?PaneHit {
        if (self.tabs.items.len == 0) return null;
        const tab = &self.tabs.items[self.active];
        for (tab.tree.leaf_rects.items) |e| {
            // In full mode the 1-cell border belongs to the pane for hit-testing.
            const hit = if (self.cfg.ui.borders == .full)
                layout.Rect{ .x = e.rect.x - 1, .y = e.rect.y - 1, .w = e.rect.w + 2, .h = e.rect.h + 2 }
            else
                e.rect;
            if (hit.contains(x, y)) {
                if (self.findPane(e.id)) |p| return .{ .pane = p, .rect = e.rect };
            }
        }
        return null;
    }

    fn forwardMouse(
        self: *Session,
        p: *Pane,
        r: layout.Rect,
        px: i16,
        py: i16,
        code: u8,
        press: bool,
    ) void {
        _ = self;
        if (p.exited) return;
        const rx: i32 = std.math.clamp(@as(i32, px) - @as(i32, r.x) + 1, 1, @max(r.w, 1));
        const ry: i32 = std.math.clamp(@as(i32, py) - @as(i32, r.y) + 1, 1, @max(r.h, 1));
        var buf: [32]u8 = undefined;
        if (p.screen.mouse_sgr) {
            const seq = std.fmt.bufPrint(&buf, "\x1b[<{d};{d};{d}{c}", .{
                code, rx, ry, if (press) @as(u8, 'M') else @as(u8, 'm'),
            }) catch return;
            p.pty.write(seq);
        } else {
            if (rx > 223 or ry > 223) return;
            const enc: u8 = if (!press) 3 else @min(code, 190);
            buf[0] = 0x1b;
            buf[1] = '[';
            buf[2] = 'M';
            buf[3] = 32 + enc;
            buf[4] = @intCast(32 + rx);
            buf[5] = @intCast(32 + ry);
            p.pty.write(buf[0..6]);
        }
    }

    fn handleMouse(self: *Session, m: winapi.MOUSE_EVENT_RECORD) !void {
        const wr = winapi.consoleWindow();
        const cx: i32 = @as(i32, m.dwMousePosition.X) - @as(i32, wr.left);
        const cy: i32 = @as(i32, m.dwMousePosition.Y) - @as(i32, wr.top);
        if (cx < 0 or cy < 0 or cx >= @as(i32, wr.cols) or cy >= @as(i32, wr.rows)) return;
        const px: i16 = @intCast(cx);
        const py: i16 = @intCast(cy);
        const flags = m.dwEventFlags;
        const state = m.dwButtonState;
        const prev = self.mouse_buttons;

        if (self.picker_open) {
            self.mouse_buttons = state;
            if (flags & winapi.MOUSE_WHEELED != 0) {
                const delta: i16 = @bitCast(@as(u16, @truncate(state >> 16)));
                if (delta != 0) {
                    const entries = &self.picker_entries_buf;
                    try self.pickerEntries(entries);
                    if (entries.items.len != 0) {
                        self.picker_sel = pickerMoveIndex(self.picker_sel, if (delta > 0) -1 else 1, entries.items.len);
                        self.dirty = true;
                    }
                }
                return;
            }
            const left_down = state & winapi.FROM_LEFT_1ST_BUTTON_PRESSED != 0;
            const left_was_down = prev & winapi.FROM_LEFT_1ST_BUTTON_PRESSED != 0;
            if (flags & winapi.MOUSE_MOVED == 0 and left_down and !left_was_down) {
                var jumped = false;
                for (self.picker_hits.items) |hit| {
                    if (py == hit.y) {
                        const entries = &self.picker_entries_buf;
                        try self.pickerEntries(entries);
                        if (hit.index < entries.items.len) {
                            const id = entries.items[hit.index].pane.id;
                            self.closePicker();
                            _ = self.focusPaneId(id);
                            jumped = true;
                        }
                        break;
                    }
                }
                if (!jumped) self.closePicker();
            }
            return;
        }

        var mods: u8 = 0;
        if (m.dwControlKeyState & 0x0010 != 0) mods += 4;
        if (m.dwControlKeyState & 0x0003 != 0) mods += 8;
        if (m.dwControlKeyState & 0x000c != 0) mods += 16;

        if (flags & winapi.MOUSE_WHEELED != 0) {
            const delta: i16 = @bitCast(@as(u16, @truncate(state >> 16)));
            if (delta == 0) return;
            const btn: u8 = if (delta > 0) 64 else 65;
            if (self.paneAt(px, py)) |hit| {
                if (hit.pane.screen.mouse_mode != 0) {
                    self.forwardMouse(hit.pane, hit.rect, px, py, btn + mods, true);
                }
            }
            return;
        }

        self.mouse_buttons = state;

        if (flags & winapi.MOUSE_MOVED != 0) {
            if (self.paneAt(px, py)) |hit| {
                const mode = hit.pane.screen.mouse_mode;
                const held: u8 = if (prev & winapi.FROM_LEFT_1ST_BUTTON_PRESSED != 0)
                    0
                else if (prev & winapi.FROM_LEFT_2ND_BUTTON_PRESSED != 0)
                    1
                else if (prev & winapi.RIGHTMOST_BUTTON_PRESSED != 0)
                    2
                else
                    3;
                if (mode == 1003 or (mode == 1002 and held != 3)) {
                    const code: u8 = if (held == 3) 35 else 32 + held;
                    self.forwardMouse(hit.pane, hit.rect, px, py, code + mods, true);
                }
            }
            return;
        }

        const changed = state ^ prev;
        if (changed == 0) return;

        const buttons = [_]struct { mask: windows.DWORD, code: u8 }{
            .{ .mask = winapi.FROM_LEFT_1ST_BUTTON_PRESSED, .code = 0 },
            .{ .mask = winapi.FROM_LEFT_2ND_BUTTON_PRESSED, .code = 1 },
            .{ .mask = winapi.RIGHTMOST_BUTTON_PRESSED, .code = 2 },
        };

        for (buttons) |b| {
            if (changed & b.mask == 0) continue;
            const pressed = state & b.mask != 0;

            if (self.cfg.ui.status != .hidden and pressed and b.code == 0 and py == @as(i16, @intCast(@max(wr.rows, 1) - 1))) {
                for (self.tab_hits.items) |hit| {
                    if (px >= hit.x0 and px <= hit.x1 and hit.index < self.tabs.items.len) {
                        self.active = hit.index;
                        self.dirty = true;
                    }
                }
                continue;
            }

            if (self.paneAt(px, py)) |hit| {
                if (pressed and b.code == 0) {
                    const tab = &self.tabs.items[self.active];
                    if (tab.focused != hit.pane.id) {
                        tab.focused = hit.pane.id;
                        self.dirty = true;
                    }
                }
                if (hit.pane.screen.mouse_mode != 0) {
                    self.forwardMouse(hit.pane, hit.rect, px, py, b.code + mods, pressed);
                }
            }
        }
    }

    fn syncFocus(self: *Session) void {
        const cur: layout.PaneId = if (self.focusedPane()) |p| p.id else 0;
        if (cur == self.focus_pane) return;

        if (self.focus_pane != 0) {
            if (self.findPane(self.focus_pane)) |old| {
                if (old.screen.focus_events and !old.exited) old.pty.write("\x1b[O");
            }
        }
        self.focus_pane = cur;
        if (cur != 0 and self.host_focused) {
            if (self.focusedPane()) |p| {
                if (p.screen.focus_events and !p.exited) p.pty.write("\x1b[I");
            }
        }
    }

    /// Mirror the focused pane's bracketed-paste state to the host terminal.
    /// Without this the host pastes raw characters, which reach the child as
    /// ordinary keystrokes: editors like Neovim then run auto-indent on every
    /// newline and compound the pasted indentation.
    fn syncHostModes(self: *Session) void {
        var want = false;
        if (self.focusedPane()) |p| want = p.screen.bracketed_paste and !p.exited;
        if (want == self.host_bracketed_paste) return;
        self.host_bracketed_paste = want;
        winapi.writeHost(if (want) "\x1b[?2004h" else "\x1b[?2004l");
    }

    fn emitKey(self: *Session, key: config.Key, bytes: []const u8, repeat: u16) !void {
        var i: u16 = 0;
        while (i < repeat) : (i += 1) try self.handleKey(key, bytes);
    }

    fn emitSpecial(
        self: *Session,
        vk: u16,
        mod: u8,
        app_cursor: bool,
        key: config.Key,
        repeat: u16,
    ) !void {
        var buf: [32]u8 = undefined;
        var seq: []const u8 = "";
        switch (vk) {
            0x25 => seq = if (mod == 1)
                (if (app_cursor) "\x1bOD" else "\x1b[D")
            else
                std.fmt.bufPrint(&buf, "\x1b[1;{d}D", .{mod}) catch return,
            0x26 => seq = if (mod == 1)
                (if (app_cursor) "\x1bOA" else "\x1b[A")
            else
                std.fmt.bufPrint(&buf, "\x1b[1;{d}A", .{mod}) catch return,
            0x27 => seq = if (mod == 1)
                (if (app_cursor) "\x1bOC" else "\x1b[C")
            else
                std.fmt.bufPrint(&buf, "\x1b[1;{d}C", .{mod}) catch return,
            0x28 => seq = if (mod == 1)
                (if (app_cursor) "\x1bOB" else "\x1b[B")
            else
                std.fmt.bufPrint(&buf, "\x1b[1;{d}B", .{mod}) catch return,
            0x24 => seq = if (mod == 1)
                (if (app_cursor) "\x1bOH" else "\x1b[H")
            else
                std.fmt.bufPrint(&buf, "\x1b[1;{d}H", .{mod}) catch return,
            0x23 => seq = if (mod == 1)
                (if (app_cursor) "\x1bOF" else "\x1b[F")
            else
                std.fmt.bufPrint(&buf, "\x1b[1;{d}F", .{mod}) catch return,
            0x2d, 0x2e, 0x21, 0x22 => {
                const base: u16 = switch (vk) {
                    0x2d => 2,
                    0x2e => 3,
                    0x21 => 5,
                    0x22 => 6,
                    else => unreachable,
                };
                seq = if (mod == 1)
                    std.fmt.bufPrint(&buf, "\x1b[{d}~", .{base}) catch return
                else
                    std.fmt.bufPrint(&buf, "\x1b[{d};{d}~", .{ base, mod }) catch return;
            },
            0x70...0x73 => {
                const final: u8 = 'P' + @as(u8, @intCast(vk - 0x70));
                if (mod == 1) {
                    buf[0] = 0x1b;
                    buf[1] = 'O';
                    buf[2] = final;
                    seq = buf[0..3];
                } else {
                    seq = std.fmt.bufPrint(&buf, "\x1b[1;{d}{c}", .{ mod, final }) catch return;
                }
            },
            0x74...0x7b => {
                const base: u16 = switch (vk) {
                    0x74 => 15,
                    0x75 => 17,
                    0x76 => 18,
                    0x77 => 19,
                    0x78 => 20,
                    0x79 => 21,
                    0x7a => 23,
                    0x7b => 24,
                    else => unreachable,
                };
                seq = if (mod == 1)
                    std.fmt.bufPrint(&buf, "\x1b[{d}~", .{base}) catch return
                else
                    std.fmt.bufPrint(&buf, "\x1b[{d};{d}~", .{ base, mod }) catch return;
            },
            else => return,
        }
        try self.emitKey(key, seq, repeat);
    }

    fn handleKey(self: *Session, key: config.Key, raw: []const u8) !void {
        // The pane picker is modal: it sees keys before prefix handling
        // (matters when the prefix itself is Esc).
        if (self.picker_open) {
            try self.handlePickerKey(key, raw);
            return;
        }

        if (self.prefix_armed) {
            self.prefix_armed = false;
            self.dirty = true;

            // Numbered prefix: jump to pane N in the global pane list
            // (all tabs in order, panes in layout order within each tab;
            // 0 = 10th). Tab numbers in the status bar are derived as the
            // lowest pane number in each tab, so this also lands on the
            // tab showing N when N is a tab's first pane. No pane N: no-op.
            if (key.code >= '0' and key.code <= '9' and !key.ctrl) {
                if (self.tabs.items.len == 0) return;
                const want: usize = if (key.code == '0') 9 else key.code - '1';
                var ids = try self.globalPaneList();
                defer ids.deinit(self.gpa);
                if (want < ids.items.len) {
                    _ = self.focusPaneId(ids.items[want]);
                    self.dirty = true;
                }
                return;
            }

            if (self.cfg.lookup(key)) |action| {
                try self.dispatch(action);
                return;
            }
            // For a pure-modifier prefix (e.g. `prefix alt`), the next key
            // still carries that modifier while it is held: match bindings
            // without it, so Alt+c acts as prefix+c.
            if (self.cfg.prefix.code == 0 and
                ((key.alt and self.cfg.prefix.alt) or (key.ctrl and self.cfg.prefix.ctrl)))
            {
                var bare = key;
                if (self.cfg.prefix.alt) bare.alt = false;
                if (self.cfg.prefix.ctrl) bare.ctrl = false;
                if (self.cfg.lookup(bare)) |action| {
                    try self.dispatch(action);
                    return;
                }
            }
            // Escape prefix + an unbound key is almost always an editor
            // leaving insert mode and then typing. Forward both instead of
            // swallowing the key.
            if (!self.cfg.prefix.ctrl and !self.cfg.prefix.alt and
                self.cfg.prefix.code == 0x1b and raw.len != 0)
            {
                var buf: [16]u8 = undefined;
                buf[0] = 0x1b;
                const n = @min(raw.len, buf.len - 1);
                @memcpy(buf[1..][0..n], raw[0..n]);
                self.queueInput(buf[0 .. 1 + n]);
            }
            return;
        }

        if (key.eql(self.cfg.prefix)) {
            self.prefix_armed = true;
            self.dirty = true;
            return;
        }

        self.queueInput(raw);
    }

    fn handlePickerKey(self: *Session, key: config.Key, raw: []const u8) !void {
        const entries = &self.picker_entries_buf;
        try self.pickerEntries(entries);
        if (entries.items.len == 0) {
            self.closePicker();
            return;
        }
        if (self.picker_sel >= entries.items.len) self.picker_sel = entries.items.len - 1;

        const is_down = std.mem.endsWith(u8, raw, "B") and raw.len >= 3 and raw[0] == 0x1b;
        const is_up = std.mem.endsWith(u8, raw, "A") and raw.len >= 3 and raw[0] == 0x1b;

        // Digit: jump straight to global pane N (1-9, 0 = 10th).
        if (!key.ctrl and !key.alt and key.code >= '0' and key.code <= '9') {
            const want: usize = if (key.code == '0') 9 else key.code - '1';
            if (want < entries.items.len) {
                const id = entries.items[want].pane.id;
                self.closePicker();
                _ = self.focusPaneId(id);
            }
            self.dirty = true;
            return;
        }

        if (key.code == '\r' or key.code == '\n') {
            const id = entries.items[self.picker_sel].pane.id;
            self.closePicker();
            _ = self.focusPaneId(id);
            self.dirty = true;
            return;
        }

        if (key.code == 0x1b or (!key.ctrl and !key.alt and key.code == 'q')) {
            self.closePicker();
            return;
        }

        var delta: i32 = 0;
        if ((!key.ctrl and !key.alt and key.code == 'j') or is_down or (key.ctrl and key.code == 'n')) {
            delta = 1;
        } else if ((!key.ctrl and !key.alt and key.code == 'k') or is_up or (key.ctrl and key.code == 'p')) {
            delta = -1;
        } else if (!key.ctrl and !key.alt and key.code == 'g') {
            self.picker_sel = 0;
            self.dirty = true;
            return;
        }
        if (delta != 0) {
            self.picker_sel = pickerMoveIndex(self.picker_sel, delta, entries.items.len);
            self.dirty = true;
        }
        // All other keys are swallowed while the picker is open.
    }

    /// Buffer keystrokes for the focused pane and write them in one batch:
    /// paste and held-key bursts no longer cost one syscall per character.
    fn queueInput(self: *Session, bytes: []const u8) void {
        if (bytes.len == 0) return;
        const p = self.focusedPane() orelse return;
        if (p.exited) return;
        if (self.key_target != p.id) {
            self.flushInput();
            self.key_target = p.id;
        }
        self.key_buf.appendSlice(self.gpa, bytes) catch {};
    }

    fn flushInput(self: *Session) void {
        if (self.key_buf.items.len == 0) {
            self.key_target = 0;
            return;
        }
        if (self.findPane(self.key_target)) |p| p.pty.write(self.key_buf.items);
        self.key_buf.clearRetainingCapacity();
        self.key_target = 0;
    }

    fn dispatch(self: *Session, action: config.Action) !void {
        // Deliver pending keystrokes before an action can change focus or layout.
        self.flushInput();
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
            .list_panes => self.openPicker(),
            .reload_config => {
                self.cfg.reload(self.io);
                self.ui_theme = self.cfg.theme;
                self.dirty = true;
            },
            .quit => self.running = false,
            .send_prefix => {
                var buf: [4]u8 = undefined;
                var len: usize = 0;
                const pfx = self.cfg.prefix;
                if (pfx.alt) {
                    buf[len] = 0x1b;
                    len += 1;
                }
                if (pfx.code != 0 and !(pfx.alt and pfx.code == 0)) {
                    if (pfx.ctrl and pfx.code >= 'a' and pfx.code <= 'z') {
                        buf[len] = pfx.code - 'a' + 1;
                        len += 1;
                    } else if (pfx.ctrl and pfx.code >= 'A' and pfx.code <= 'Z') {
                        buf[len] = pfx.code - 'A' + 1;
                        len += 1;
                    } else {
                        buf[len] = pfx.code;
                        len += 1;
                    }
                }
                if (len == 0) {
                    buf[0] = 0x1b;
                    len = 1;
                }
                self.queueInput(buf[0..len]);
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
        self.layout_gen += 1;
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
        self.layout_gen += 1;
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
        self.layout_gen += 1;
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
        self.layout_gen += 1;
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
        self.layout_gen += 1;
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
        const area = layout.Rect{ .x = 0, .y = 0, .w = size.X, .h = @max(size.Y - self.statusRows(), 1) };
        if (self.tabs.items.len == 0) return;
        // Geometry only depends on the area, border mode, and tree shapes
        // (layout_gen, bumped on every structural change). Skip otherwise.
        if (self.layout_cache_gen == self.layout_gen and
            self.layout_cache_w == area.w and self.layout_cache_h == area.h and
            self.layout_cache_borders == self.cfg.ui.borders) return;
        self.layout_cache_gen = self.layout_gen;
        self.layout_cache_w = area.w;
        self.layout_cache_h = area.h;
        self.layout_cache_borders = self.cfg.ui.borders;
        for (self.tabs.items) |*tab| {
            try tab.tree.computeGeometryMode(area, self.cfg.ui.borders);
            for (tab.tree.leaf_rects.items) |e| {
                // leaf_rects are interiors in every border mode.
                const iw = @max(e.rect.w, 1);
                const ih = @max(e.rect.h, 1);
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
    }

    fn ensureCanvas(self: *Session, w: u16, h: u16) !void {
        const n = @as(usize, w) * h;
        if (self.canvas.len == n and self.canvas_w == w and self.canvas_h == h) return;

        const next = try self.gpa.alloc(CanvasCell, n);
        errdefer self.gpa.free(next);
        const prev = try self.gpa.alloc(CanvasCell, n);
        errdefer self.gpa.free(prev);

        if (self.canvas.len != 0) self.gpa.free(self.canvas);
        if (self.prev_canvas.len != 0) self.gpa.free(self.prev_canvas);
        self.canvas = next;
        self.prev_canvas = prev;
        self.canvas_w = w;
        self.canvas_h = h;
        self.force_full = true;
    }

    fn render(self: *Session) !void {
        const size = winapi.consoleSize();
        const w: u16 = @intCast(@max(size.X, 0));
        const h: u16 = @intCast(@max(size.Y, 0));

        if (self.tabs.items.len == 0 or w == 0 or h == 0) {
            winapi.writeHost("\x1b[?2026h\x1b[?7l\x1b[0m\x1b[H\x1b[2J\x1b[?25l\x1b[?7h\x1b[?2026l");
            self.force_full = true;
            return;
        }

        try self.ensureCanvas(w, h);
        var canvas = Canvas{ .cells = self.canvas, .w = w, .h = h };
        canvas.clear();

        const tab = &self.tabs.items[self.active];

        // Pane contents (and exited overlays).
        for (tab.tree.leaf_rects.items) |e| {
            if (self.findPane(e.id)) |p| {
                drawPaneContent(&canvas, &p.screen, e.rect);
                if (p.exited) drawExitedOverlay(&canvas, e.rect, p.exit_code, &self.ui_theme);
            }
        }

        // Chrome: full per-pane borders, divider lines only, or nothing.
        switch (self.cfg.ui.borders) {
            .full => {
                for (tab.tree.leaf_rects.items) |e| {
                    // leaf_rects are interiors; expand by the 1-cell border.
                    const bordered = layout.Rect{ .x = e.rect.x - 1, .y = e.rect.y - 1, .w = e.rect.w + 2, .h = e.rect.h + 2 };
                    addPaneBorder(&canvas, bordered, e.id == tab.focused);
                }
                applyBorders(&canvas, &self.ui_theme);
            },
            .dividers => {
                drawDividers(&canvas, tab);
                applyBorders(&canvas, &self.ui_theme);
            },
            .none => {},
        }

        // Global pane order built once per frame (retained scratch buffer).
        const frame_ids = self.fillGlobalIds() catch &.{};
        const focused_index: usize = blk: {
            for (frame_ids, 0..) |pid, i| {
                if (pid == tab.focused) break :blk i + 1;
            }
            break :blk 0;
        };

        // Pane numbers: on the top border in full mode, as a small badge in
        // the pane's bottom-right corner in dividers/none modes (geometry is
        // unchanged there; the badge overwrites the last cells of the final line).
        if (self.cfg.ui.labels != .off) {
            for (tab.tree.leaf_rects.items) |e| {
                const title = if (self.cfg.ui.labels == .full) blk: {
                    if (self.findPane(e.id)) |p| break :blk p.screen.title_buf[0..p.screen.title_len];
                    break :blk "";
                } else "";
                var global_no: usize = 0;
                for (frame_ids, 0..) |pid, i| {
                    if (pid == e.id) {
                        global_no = i + 1;
                        break;
                    }
                }
                if (self.cfg.ui.borders == .full) {
                    const bordered = layout.Rect{ .x = e.rect.x - 1, .y = e.rect.y - 1, .w = e.rect.w + 2, .h = e.rect.h + 2 };
                    drawPaneLabel(&canvas, bordered, global_no, title, e.id == tab.focused, &self.ui_theme);
                } else {
                    drawPaneBadge(&canvas, e.rect, global_no, title, e.id == tab.focused, &self.ui_theme);
                }
            }
        }

        try self.drawStatusBar(&canvas, tab, focused_index);

        if (self.picker_open) try self.drawPicker(&canvas);

        const out = &self.out_buf;
        out.clearRetainingCapacity();
        try out.ensureUnusedCapacity(self.gpa, @as(usize, w) * h * 2);

        try out.appendSlice(self.gpa, "\x1b[?2026h\x1b[?7l");
        const full = self.force_full;
        if (full) try out.appendSlice(self.gpa, "\x1b[0m\x1b[H\x1b[2J");

        var y: u16 = 0;
        while (y < h) : (y += 1) {
            if (full or !rowEqual(&canvas, &self.prev_canvas, y)) {
                try emitCanvasRow(out, self.gpa, &canvas, y);
            }
        }

        // Focused pane cursor.
        var cursor_drawn = false;
        for (tab.tree.leaf_rects.items) |e| {
            if (self.picker_open) break;
            if (e.id != tab.focused) continue;
            if (self.findPane(e.id)) |p| {
                if (p.screen.cursor_visible and !p.exited and p.screen.cols > 0 and p.screen.rows > 0) {
                    const cx = @min(p.screen.cx, p.screen.cols - 1);
                    const cy = @min(p.screen.cy, p.screen.rows - 1);
                    const terminal_x = @as(i32, e.rect.x) + @as(i32, cx) + 1;
                    const terminal_y = @as(i32, e.rect.y) + @as(i32, cy) + 1;
                    if (terminal_x >= 1 and terminal_y >= 1 and
                        terminal_x <= w and terminal_y <= h)
                    {
                        const shape: u8 = if (p.screen.cursor_style <= 6) p.screen.cursor_style else 0;
                        try out.print(
                            self.gpa,
                            "\x1b[{d};{d}H\x1b[{d} q\x1b[?25h",
                            .{ terminal_y, terminal_x, shape },
                        );
                        cursor_drawn = true;
                    }
                }
            }
            break;
        }

        if (!cursor_drawn) try out.appendSlice(self.gpa, "\x1b[?25l");
        try out.appendSlice(self.gpa, "\x1b[?7h\x1b[?2026l");
        winapi.writeHost(out.items);

        const tmp = self.canvas;
        self.canvas = self.prev_canvas;
        self.prev_canvas = tmp;
        self.force_full = false;
    }

    fn drawStatusBar(self: *Session, canvas: *Canvas, tab: *const Tab, focused_index: usize) !void {
        if (canvas.h == 0) return;
        switch (self.cfg.ui.status) {
            .hidden => {
                self.tab_hits.clearRetainingCapacity();
                return;
            },
            .minimal => return self.drawStatusMinimal(canvas, tab, focused_index),
            .full => {},
        }
        const y = canvas.h - 1;

        var x: u16 = 0;
        while (x < canvas.w) : (x += 1) {
            canvas.at(x, y).* = .{
                .ch = ' ',
                .fg = self.ui_theme.status_fg,
                .bg = self.ui_theme.status_bg,
            };
        }

        const tab_nos = &self.tab_nos_buf;
        self.derivedTabNumbers(tab_nos) catch {};

        self.tab_hits.clearRetainingCapacity();
        var col: u16 = 0;
        for (self.tabs.items, 0..) |_, i| {
            var buf: [24]u8 = undefined;
            // Tab number = lowest pane number in the tab (matches pane badges).
            const tn: usize = if (i < tab_nos.items.len) tab_nos.items[i] else i + 1;
            const pill = std.fmt.bufPrint(&buf, " T{d} ", .{tn}) catch continue;
            if (col + pill.len > canvas.w) {
                if (col < canvas.w) canvas.at(col, y).* = .{
                    .ch = 0x2026,
                    .fg = self.ui_theme.status_fg,
                    .bg = self.ui_theme.status_bg,
                };
                break;
            }
            const active = i == self.active;
            const start = col;
            col = drawText(
                canvas,
                col,
                y,
                pill,
                if (active) self.ui_theme.tab_active_fg else self.ui_theme.status_fg,
                if (active) self.ui_theme.tab_active_bg else self.ui_theme.tab_bg,
                active,
            );
            self.tab_hits.append(self.gpa, .{
                .x0 = start,
                .x1 = col -| 1,
                .index = i,
            }) catch {};
        }

        const prefix_pill = " PREFIX ";
        const prefix_len: u16 = if (self.prefix_armed and canvas.w >= prefix_pill.len)
            prefix_pill.len
        else
            0;
        if (prefix_len != 0) {
            _ = drawText(
                canvas,
                canvas.w - prefix_len,
                y,
                prefix_pill,
                self.ui_theme.prefix_fg,
                self.ui_theme.prefix_bg,
                true,
            );
        }
        const right_end = canvas.w - prefix_len;

        const info = &self.info_buf;
        info.clearRetainingCapacity();
        try info.print(self.gpa, " pane {d}", .{focused_index});
        if (self.findPane(tab.focused)) |fp| {
            if (fp.exited) try info.print(self.gpa, " | exited ({d})", .{fp.exit_code});
        }
        const src = if (self.cfg.loaded_from) |p| p else "defaults";
        try info.print(self.gpa, " | {s} ", .{src});

        if (right_end > col and info.items.len != 0) {
            var start: u16 = 0;
            if (info.items.len <= right_end) {
                start = right_end - @as(u16, @intCast(info.items.len));
            }
            if (start < col) start = col;
            const avail = right_end - start;
            if (avail > 0) {
                const text = if (info.items.len <= avail)
                    info.items
                else
                    info.items[info.items.len - avail ..];
                _ = drawText(canvas, start, y, text, self.ui_theme.status_fg, self.ui_theme.status_bg, false);
            }
        }
    }

    /// Compact status line: `[active] other tabs` on the left, `T<tab> P<pane>`
    /// on the right, `+` at the far right while the prefix is armed.
    /// No config path, no pill padding.
    fn drawStatusMinimal(self: *Session, canvas: *Canvas, tab: *const Tab, focused_index: usize) !void {
        const y = canvas.h - 1;

        var x: u16 = 0;
        while (x < canvas.w) : (x += 1) {
            canvas.at(x, y).* = .{
                .ch = ' ',
                .fg = self.ui_theme.status_fg,
                .bg = self.ui_theme.status_bg,
            };
        }

        const prefix_len: u16 = if (self.prefix_armed and canvas.w >= 3) 3 else 0;
        const right_end = canvas.w - prefix_len;

        const tab_nos = &self.tab_nos_buf;
        self.derivedTabNumbers(tab_nos) catch {};

        self.tab_hits.clearRetainingCapacity();
        var col: u16 = 1;
        for (self.tabs.items, 0..) |_, i| {
            var buf: [24]u8 = undefined;
            const active = i == self.active;
            // Tab number = lowest pane number in the tab (matches pane badges).
            const tn: usize = if (i < tab_nos.items.len) tab_nos.items[i] else i + 1;
            const pill = if (active)
                std.fmt.bufPrint(&buf, "[{d}]", .{tn}) catch continue
            else
                std.fmt.bufPrint(&buf, "{d}", .{tn}) catch continue;
            if (col + pill.len + 1 > right_end) break;
            const start = col;
            col = drawText(
                canvas,
                col,
                y,
                pill,
                if (active) self.ui_theme.tab_active_fg else self.ui_theme.status_fg,
                if (active) self.ui_theme.tab_active_bg else self.ui_theme.status_bg,
                active,
            );
            self.tab_hits.append(self.gpa, .{ .x0 = start, .x1 = col -| 1, .index = i }) catch {};
            col += 1; // single-space separator
        }

        const info = &self.info_buf;
        info.clearRetainingCapacity();
        const active_tn: usize = if (self.active < tab_nos.items.len) tab_nos.items[self.active] else self.active + 1;
        try info.print(self.gpa, "T{d} P{d}", .{ active_tn, focused_index });
        if (self.findPane(tab.focused)) |fp| {
            if (fp.exited) try info.print(self.gpa, " exited({d})", .{fp.exit_code});
        }
        if (right_end > col and info.items.len != 0) {
            var start: u16 = 0;
            if (info.items.len <= right_end) {
                start = right_end - @as(u16, @intCast(info.items.len));
            }
            if (start < col) start = col;
            const avail = right_end - start;
            if (avail > 0) {
                const text = if (info.items.len <= avail)
                    info.items
                else
                    info.items[info.items.len - avail ..];
                _ = drawText(canvas, start, y, text, self.ui_theme.status_fg, self.ui_theme.status_bg, false);
            }
        }

        if (prefix_len != 0) {
            _ = drawText(canvas, canvas.w - prefix_len, y, " + ", self.ui_theme.prefix_fg, self.ui_theme.prefix_bg, true);
        }
    }

    /// Centered Harpoon-style pane list. Rows are global pane order; the
    /// selected row is highlighted. Keys/mouse are handled in
    /// handlePickerKey/handleMouse; hits are rebuilt here each frame.
    fn drawPicker(self: *Session, canvas: *Canvas) !void {
        const entries = &self.picker_entries_buf;
        try self.pickerEntries(entries);
        self.picker_hits.clearRetainingCapacity();
        if (entries.items.len == 0) return;
        if (self.picker_sel >= entries.items.len) self.picker_sel = entries.items.len - 1;

        const W: i16 = @intCast(canvas.w);
        const H: i16 = @intCast(canvas.h);
        if (W < 8 or H < 5) return;

        const panel_w: i16 = @min(@as(i16, 72), W - 4);
        const max_panel_h: i16 = @min(H - 2, @as(i16, 24));
        const want_panel_h: i16 = @intCast(entries.items.len + 4);
        const panel_h: i16 = @max(@min(want_panel_h, max_panel_h), 5);
        const x0: i16 = @divTrunc(W - panel_w, 2);
        const y0: i16 = @divTrunc(H - panel_h, 2);
        const x1: i16 = x0 + panel_w - 1;
        const y1: i16 = y0 + panel_h - 1;
        const inner_x: u16 = @intCast(x0 + 1);
        const visible: usize = @intCast(@max(panel_h - 4, 1));
        const win = pickerWindow(self.picker_sel, entries.items.len, visible);

        const fg = self.ui_theme.status_fg;
        const bg = self.ui_theme.status_bg;
        const border = self.ui_theme.border;

        // Fill panel.
        var yy: i16 = y0;
        while (yy <= y1) : (yy += 1) {
            var xx: i16 = x0;
            while (xx <= x1) : (xx += 1) {
                canvasPut(canvas, xx, yy, .{ .ch = ' ', .fg = fg, .bg = bg, .width = 1 });
            }
        }
        // Box border.
        const putb = struct {
            fn f(c: *Canvas, x: i16, y: i16, ch: u21, col: vt.Color, bgc: vt.Color) void {
                canvasPut(c, x, y, .{ .ch = ch, .fg = col, .bg = bgc, .width = 1, .attrs = .{ .bold = true } });
            }
        }.f;
        putb(canvas, x0, y0, 0x250c, border, bg);
        putb(canvas, x1, y0, 0x2510, border, bg);
        putb(canvas, x0, y1, 0x2514, border, bg);
        putb(canvas, x1, y1, 0x2518, border, bg);
        var bx: i16 = x0 + 1;
        while (bx < x1) : (bx += 1) {
            putb(canvas, bx, y0, 0x2500, border, bg);
            putb(canvas, bx, y1, 0x2500, border, bg);
        }
        var by: i16 = y0 + 1;
        while (by < y1) : (by += 1) {
            putb(canvas, x0, by, 0x2502, border, bg);
            putb(canvas, x1, by, 0x2502, border, bg);
        }

        // Title + footer.
        _ = drawTextMax(canvas, inner_x, @intCast(y0 + 1), @intCast(x1), "Panes", self.ui_theme.accent, bg, true);
        var counter_buf: [32]u8 = undefined;
        const counter = std.fmt.bufPrint(&counter_buf, " {d}/{d} ", .{ self.picker_sel + 1, entries.items.len }) catch "";
        if (counter.len != 0) {
            const cx0: u16 = @intCast(@max(x1 - @as(i16, @intCast(counter.len)), x0 + 1));
            _ = drawTextMax(canvas, cx0, @intCast(y0 + 1), @intCast(x1), counter, fg, bg, false);
        }
        _ = drawTextMax(canvas, inner_x, @intCast(y1 - 1), @intCast(x1), "1-9/0, Enter jump | j/k move | q/Esc close", fg, bg, false);

        // Entry rows.
        var row_y = y0 + 2;
        var idx = win.start;
        while (idx < win.end) : (idx += 1) {
            const e = entries.items[idx];
            const selected = idx == self.picker_sel;
            const row_fg = if (selected) self.ui_theme.tab_active_fg else fg;
            const row_bg = if (selected) self.ui_theme.tab_active_bg else bg;
            if (selected) {
                var xx: i16 = x0 + 1;
                while (xx < x1) : (xx += 1) {
                    canvasPut(canvas, xx, row_y, .{ .ch = ' ', .fg = row_fg, .bg = row_bg, .width = 1, .attrs = .{ .bold = true } });
                }
            }
            var title_s: []const u8 = e.pane.screen.title_buf[0..e.pane.screen.title_len];
            if (std.mem.startsWith(u8, title_s, "title")) title_s = title_s[5..];
            var line_buf: [512]u8 = undefined;
            const marker: []const u8 = if (selected) "> " else "  ";
            const line = if (e.pane.exited)
                std.fmt.bufPrint(&line_buf, "{s}{d}. T{d} [exited {d}] {s}", .{ marker, e.global_no, e.tab_no, e.pane.exit_code, title_s }) catch ""
            else
                std.fmt.bufPrint(&line_buf, "{s}{d}. T{d} {s}", .{ marker, e.global_no, e.tab_no, title_s }) catch "";
            _ = drawTextMax(canvas, inner_x, @intCast(row_y), @intCast(x1), line, row_fg, row_bg, selected);
            self.picker_hits.append(self.gpa, .{ .y = row_y, .index = idx }) catch {};
            row_y += 1;
        }
    }
};

/// Picker selection movement with wraparound. `count == 0` stays at 0.
pub fn pickerMoveIndex(sel: usize, delta: i32, count: usize) usize {
    if (count == 0) return 0;
    var s: i32 = @intCast(@min(sel, count - 1));
    s = @mod(s + delta, @as(i32, @intCast(count)));
    return @intCast(s);
}

/// Displayed number for tab `tab_index`: the lowest global pane number in
/// that tab (1-based), i.e. the first pane belonging to it in `pane_tab`.
/// A tab with no panes falls back to its position+1. This keeps tab
/// numbers matching pane numbers, so `prefix + N` is simply pane N.
pub fn derivedTabNumber(pane_tab: []const usize, tab_index: usize) usize {
    for (pane_tab, 0..) |ti, i| {
        if (ti == tab_index) return i + 1;
    }
    return tab_index + 1;
}

/// Visible window `[start, end)` of `max_visible` rows containing `sel`.
pub fn pickerWindow(sel: usize, count: usize, max_visible: usize) struct { start: usize, end: usize } {
    if (count == 0 or max_visible == 0) return .{ .start = 0, .end = 0 };
    const visible = @min(count, max_visible);
    const s = @min(sel, count - 1);
    var start = s -| (visible / 2);
    if (start + visible > count) start = count - visible;
    if (start > s) start = s;
    return .{ .start = start, .end = start + visible };
}

fn canvasPut(canvas: *Canvas, x: i16, y: i16, c: CanvasCell) void {
    if (x < 0 or y < 0) return;
    const ux: u16 = @intCast(x);
    const uy: u16 = @intCast(y);
    if (ux >= canvas.w or uy >= canvas.h) return;
    canvas.at(ux, uy).* = c;
}

fn drawPaneContent(canvas: *Canvas, scr: *vt.Screen, r: layout.Rect) void {
    if (r.w < 1 or r.h < 1) return;
    // r is the pane interior in every border mode.
    const ox = r.x;
    const oy = r.y;
    const iw: u16 = @intCast(@max(r.w, 1));
    const ih: u16 = @intCast(@max(r.h, 1));

    var y: u16 = 0;
    while (y < ih and y < scr.rows) : (y += 1) {
        var x: u16 = 0;
        while (x < iw and x < scr.cols) : (x += 1) {
            const src = scr.cells[@as(usize, y) * scr.cols + x];
            if (src.width == 0) continue;
            if (src.width == 2 and x + 1 >= iw) {
                canvasPut(canvas, ox + @as(i16, @intCast(x)), oy + @as(i16, @intCast(y)), .{
                    .ch = ' ',
                    .fg = src.fg,
                    .bg = src.bg,
                    .attrs = src.attrs,
                });
                continue;
            }
            canvasPut(canvas, ox + @as(i16, @intCast(x)), oy + @as(i16, @intCast(y)), .{
                .ch = if (src.ch == 0) ' ' else src.ch,
                .fg = src.fg,
                .bg = src.bg,
                .attrs = src.attrs,
                .comb = src.comb,
                .comb_len = src.comb_len,
                .width = src.width,
            });
            if (src.width == 2) {
                const cx = ox + @as(i16, @intCast(x)) + 1;
                const cy = oy + @as(i16, @intCast(y));
                if (cx >= 0 and cy >= 0 and @as(u16, @intCast(cx)) < canvas.w and @as(u16, @intCast(cy)) < canvas.h) {
                    canvas.at(@intCast(cx), @intCast(cy)).* = .{
                        .ch = 0,
                        .width = 0,
                        .fg = src.fg,
                        .bg = src.bg,
                    };
                }
            }
        }
    }
}

fn drawExitedOverlay(canvas: *Canvas, r: layout.Rect, code: u32, t: *const config.Theme) void {
    if (r.w < 8 or r.h < 1) return;
    const iw: u16 = @intCast(@max(r.w, 1));
    var buf: [64]u8 = undefined;
    const full = std.fmt.bufPrint(&buf, " process exited (code {d}) ", .{code}) catch return;
    const msg = full[0..@min(full.len, iw)];
    const pad: u16 = (iw - @as(u16, @intCast(msg.len))) / 2;
    const ox = r.x + @as(i16, @intCast(pad));
    const oy = r.y + @divTrunc(@as(i16, @intCast(@max(r.h, 1))), 2);

    var x: u16 = 0;
    while (x < msg.len) : (x += 1) {
        canvasPut(canvas, ox + @as(i16, @intCast(x)), oy, .{
            .ch = msg[x],
            .fg = t.exited_fg,
            .bg = t.exited_bg,
        });
    }
}

/// Mark divider segments (dividers mode). A segment next to the focused
/// pane gets the accent color via border_focus; junctions resolve in applyBorders.
fn drawDividers(canvas: *Canvas, tab: *Tab) void {
    const mark = struct {
        fn f(canvas_: *Canvas, x: i16, y: i16, bit: u4, focus: bool) void {
            if (x < 0 or y < 0) return;
            const ux: u16 = @intCast(x);
            const uy: u16 = @intCast(y);
            if (ux >= canvas_.w or uy >= canvas_.h) return;
            const cell = canvas_.at(ux, uy);
            cell.border |= bit;
            if (focus) cell.border_focus = true;
        }
    }.f;

    for (tab.tree.dividers.items) |seg| {
        var focused = false;
        for (tab.tree.leaf_rects.items) |e| {
            if (e.id != tab.focused) continue;
            if (seg.vertical) {
                if (e.rect.x + e.rect.w == seg.x or e.rect.x - 1 == seg.x) focused = true;
            } else {
                if (e.rect.y + e.rect.h == seg.y or e.rect.y - 1 == seg.y) focused = true;
            }
        }
        if (seg.vertical) {
            var y = seg.y;
            while (y < seg.y + seg.h) : (y += 1) mark(canvas, seg.x, y, border_up | border_down, focused);
        } else {
            var x = seg.x;
            while (x < seg.x + seg.w) : (x += 1) mark(canvas, x, seg.y, border_left | border_right, focused);
        }
    }
}

fn addPaneBorder(canvas: *Canvas, r: layout.Rect, focused: bool) void {
    if (r.w <= 0 or r.h <= 0) return;
    const left = r.x;
    const top = r.y;
    const right = r.x + r.w - 1;
    const bottom = r.y + r.h - 1;

    const mark = struct {
        fn f(canvas_: *Canvas, x: i16, y: i16, bit: u4, focus: bool) void {
            if (x < 0 or y < 0) return;
            const ux: u16 = @intCast(x);
            const uy: u16 = @intCast(y);
            if (ux >= canvas_.w or uy >= canvas_.h) return;
            const cell = canvas_.at(ux, uy);
            cell.border |= bit;
            if (focus) cell.border_focus = true;
        }
    }.f;

    var x = left;
    while (x <= right) : (x += 1) {
        mark(canvas, x, top, border_left | border_right, focused);
        mark(canvas, x, bottom, border_left | border_right, focused);
    }
    var y = top;
    while (y <= bottom) : (y += 1) {
        mark(canvas, left, y, border_up | border_down, focused);
        mark(canvas, right, y, border_up | border_down, focused);
    }
}

fn applyBorders(canvas: *Canvas, t: *const config.Theme) void {
    for (canvas.cells) |*cell| {
        if (cell.border == 0) continue;
        const b = cell.border;
        const l = b & border_left != 0;
        const r = b & border_right != 0;
        const u = b & border_up != 0;
        const d = b & border_down != 0;
        cell.ch = if (l and r and u and d)
            0x253c // ┼
        else if (l and r and u)
            0x2534 // ┴
        else if (l and r and d)
            0x252c // ┬
        else if (l and u and d)
            0x2524 // ┤
        else if (r and u and d)
            0x251c // ├
        else if (l and r or l or r)
            0x2500 // ─
        else if (u and d or u or d)
            0x2502 // │
        else
            ' ';
        cell.width = 1;
        cell.fg = if (cell.border_focus) t.accent else t.border;
        cell.bg = .default;
        cell.attrs = .{ .bold = cell.border_focus };
    }
}

fn drawPaneLabel(canvas: *Canvas, r: layout.Rect, index: usize, title: []const u8, focused: bool, t: *const config.Theme) void {
    if (r.w < 6 or r.h < 2) return;

    var buf: [512]u8 = undefined;
    // Skip xterm-style "title" prefixes some apps set.
    var title_s = title;
    if (std.mem.startsWith(u8, title_s, "title")) title_s = title_s[5..];
    const text = std.fmt.bufPrint(&buf, " {d}:{s} ", .{ index, title_s }) catch return;

    const max_cells: u16 = @intCast(r.w - 2);
    const fg = if (focused) t.accent else vt.Color{ .index = 250 };
    const ox = r.x + 2;

    var x: u16 = 0;
    var view = std.unicode.Utf8View.init(text) catch {
        var i: usize = 0;
        while (i < text.len and x < max_cells) : (i += 1) {
            canvasPut(canvas, ox + @as(i16, @intCast(x)), r.y, .{
                .ch = text[i],
                .fg = fg,
                .bg = .default,
                .attrs = .{ .bold = focused },
            });
            x += 1;
        }
        return;
    };
    var it = view.iterator();
    while (it.nextCodepoint()) |cp| {
        if (x >= max_cells) break;
        canvasPut(canvas, ox + @as(i16, @intCast(x)), r.y, .{
            .ch = cp,
            .fg = fg,
            .bg = .default,
            .attrs = .{ .bold = focused },
        });
        x += 1;
    }
}

fn drawText(canvas: *Canvas, x0: u16, y: u16, text: []const u8, fg: vt.Color, bg: vt.Color, bold: bool) u16 {
    return drawTextMax(canvas, x0, y, canvas.w, text, fg, bg, bold);
}

/// Like drawText but stops before `x_max` (exclusive).
fn drawTextMax(canvas: *Canvas, x0: u16, y: u16, x_max: u16, text: []const u8, fg: vt.Color, bg: vt.Color, bold: bool) u16 {
    var x = x0;
    const limit = @min(x_max, canvas.w);
    var view = std.unicode.Utf8View.init(text) catch return x;
    var it = view.iterator();
    while (it.nextCodepoint()) |cp| {
        if (x >= limit) break;
        canvas.at(x, y).* = .{
            .ch = cp,
            .fg = fg,
            .bg = bg,
            .attrs = .{ .bold = bold },
            .width = 1,
        };
        x += 1;
    }
    return x;
}

fn textCells(s: []const u8) usize {
    var view = std.unicode.Utf8View.init(s) catch return s.len;
    var it = view.iterator();
    var n: usize = 0;
    while (it.nextCodepoint()) |_| n += 1;
    return n;
}

/// Small pane-number badge in a pane's bottom-right interior corner (used
/// when there is no border row), right-aligned so it only covers the last
/// cells of the pane's final line. In number mode it is just the digits.
/// `title` is only non-empty for labels=full.
fn drawPaneBadge(canvas: *Canvas, r: layout.Rect, index: usize, title: []const u8, focused: bool, t: *const config.Theme) void {
    if (r.w < 1 or r.h < 1 or index == 0) return;

    var buf: [512]u8 = undefined;
    var title_s = title;
    if (std.mem.startsWith(u8, title_s, "title")) title_s = title_s[5..];
    const text = if (title_s.len != 0)
        std.fmt.bufPrint(&buf, " {d}:{s} ", .{ index, title_s }) catch return
    else
        std.fmt.bufPrint(&buf, "{d}", .{index}) catch return;

    const fg = if (focused) t.tab_active_fg else t.status_fg;
    const bg = if (focused) t.tab_active_bg else t.status_bg;
    const right: i32 = @as(i32, r.x) + @as(i32, r.w); // exclusive
    const x_max_i: i32 = @min(right, @as(i32, canvas.w));
    const y_i: i32 = @as(i32, r.y) + @as(i32, r.h) - 1;
    if (y_i < 0 or y_i >= @as(i32, canvas.h) or x_max_i <= @as(i32, r.x)) return;
    const tw: i32 = @intCast(@min(textCells(text), std.math.maxInt(i32)));
    var x0_i: i32 = x_max_i - tw;
    if (x0_i < r.x) x0_i = r.x;
    if (x0_i < 0) x0_i = 0;
    _ = drawTextMax(canvas, @intCast(x0_i), @intCast(y_i), @intCast(x_max_i), text, fg, bg, focused);
}

fn cellEqual(a: CanvasCell, b: CanvasCell) bool {
    return a.ch == b.ch and
        std.meta.eql(a.fg, b.fg) and
        std.meta.eql(a.bg, b.bg) and
        std.meta.eql(a.attrs, b.attrs) and
        std.mem.eql(u21, &a.comb, &b.comb) and
        a.comb_len == b.comb_len and
        a.width == b.width and
        a.border == b.border and
        a.border_focus == b.border_focus;
}

fn rowEqual(a: *const Canvas, b: *const []CanvasCell, y: u16) bool {
    const start = @as(usize, y) * a.w;
    const end = start + a.w;
    if (b.len < end) return false;
    for (a.cells[start..end], b.*[start..end]) |ca, cb| {
        if (!cellEqual(ca, cb)) return false;
    }
    return true;
}

fn emitCanvasRow(out: *std.ArrayList(u8), gpa: std.mem.Allocator, canvas: *const Canvas, y: u16) !void {
    try out.print(gpa, "\x1b[{d};1H", .{y + 1});
    var last: ?Style = null;
    var x: u16 = 0;
    while (x < canvas.w) : (x += 1) {
        const cell = canvas.cells[@as(usize, y) * canvas.w + x];
        if (cell.width == 0) continue;
        const st = Style{ .fg = cell.fg, .bg = cell.bg, .attrs = cell.attrs };
        if (last == null or !std.meta.eql(last.?, st)) {
            try appendStyle(out, gpa, st);
            last = st;
        }
        const ch: u21 = if (cell.ch == 0) ' ' else cell.ch;
        try appendUtf8(out, gpa, ch);
        var ci: usize = 0;
        while (ci < @as(usize, cell.comb_len)) : (ci += 1) {
            try appendUtf8(out, gpa, cell.comb[ci]);
        }
    }
    if (last != null) try out.appendSlice(gpa, "\x1b[0m");
}

const special_key: u8 = 0xff;

/// A single console read containing two or more key-down events is a
/// host-injected clipboard paste, not physical typing.
pub fn isPasteBurst(records: []const winapi.INPUT_RECORD) bool {
    var downs: usize = 0;
    for (records) |r| {
        if (r.EventType == winapi.KEY_EVENT and winapi.winOk(r.Event.KeyEvent.bKeyDown)) {
            downs += 1;
            if (downs >= 2) return true;
        }
    }
    return false;
}

fn isSpecial(vk: u16) bool {
    return switch (vk) {
        0x21...0x28, 0x2d, 0x2e, 0x70...0x7b => true,
        else => false,
    };
}

fn numpadToSpecial(vk: u16) u16 {
    return switch (vk) {
        0x60 => 0x2d, // Insert
        0x61 => 0x23, // End
        0x62 => 0x28, // Down
        0x63 => 0x22, // PgDn
        0x64 => 0x25, // Left
        0x66 => 0x27, // Right
        0x67 => 0x24, // Home
        0x68 => 0x26, // Up
        0x69 => 0x21, // PgUp
        else => vk,
    };
}

fn ctrlByte(vk: u16, ch: u16) ?u8 {
    if (vk >= 'A' and vk <= 'Z') return @intCast(vk - 'A' + 1);
    switch (vk) {
        0x20, 0x32 => return 0x00, // Ctrl+Space, Ctrl+@ / Ctrl+2
        0xdb => return 0x1b, // Ctrl+[
        0xdc => return 0x1c, // Ctrl+\
        0xdd => return 0x1d, // Ctrl+]
        0x36 => return 0x1e, // Ctrl+^ / Ctrl+6
        0xbd, 0xbf, 0x37 => return 0x1f, // Ctrl+-, Ctrl+/, Ctrl+_
        0x38 => return 0x7f, // Ctrl+?
        else => {},
    }
    if (ch >= 1 and ch <= 31) return @intCast(ch);
    if (ch == 0x7f) return 0x7f;
    return null;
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

const Style = struct {
    fg: vt.Color,
    bg: vt.Color,
    attrs: vt.Attrs,
};

fn appendStyle(out: *std.ArrayList(u8), gpa: std.mem.Allocator, st: Style) !void {
    try out.appendSlice(gpa, "\x1b[0");
    if (st.attrs.bold) try out.appendSlice(gpa, ";1");
    if (st.attrs.dim) try out.appendSlice(gpa, ";2");
    if (st.attrs.italic) try out.appendSlice(gpa, ";3");
    if (st.attrs.underline) try out.appendSlice(gpa, ";4");
    if (st.attrs.blink) try out.appendSlice(gpa, ";5");
    if (st.attrs.reverse) try out.appendSlice(gpa, ";7");
    if (st.attrs.hidden) try out.appendSlice(gpa, ";8");
    if (st.attrs.strike) try out.appendSlice(gpa, ";9");
    try out.append(gpa, 'm');
    try appendColor(out, gpa, st.fg, true); // Normalize before output
    try appendColor(out, gpa, st.bg, false); // Normalize before output
}

fn appendColor(out: *std.ArrayList(u8), gpa: std.mem.Allocator, c: vt.Color, is_fg: bool) !void {
    switch (c) {
        .default => {},
        .index => |n| {
            if (n < 8) {
                const base: u16 = if (is_fg) 30 else 40;
                try out.print(gpa, "\x1b[{d}m", .{base + n});
            } else if (n < 16) {
                const base: u16 = if (is_fg) 90 else 100;
                try out.print(gpa, "\x1b[{d}m", .{base + (n - 8)});
            } else {
                try out.print(gpa, "\x1b[{d};5;{d}m", .{ if (is_fg) @as(u8, 38) else 48, n });
            }
        },
        .rgb => |v| try out.print(gpa, "\x1b[{d};2;{d};{d};{d}m", .{ if (is_fg) @as(u8, 38) else 48, v.r, v.g, v.b }),
    }
}
