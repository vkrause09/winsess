const std = @import("std");
const vt = @import("vt.zig");
const layout = @import("layout.zig");
const config = @import("config.zig");
const session = @import("session.zig");
const winapi = @import("winapi.zig");

fn newScreen(cols: u16, rows: u16) !vt.Screen {
    return vt.Screen.init(std.testing.allocator, cols, rows);
}

test "OSC title is consumed without printing" {
    var scr = try newScreen(20, 4);
    defer scr.deinit();
    scr.feed("\x1b]0;hello title\x07AB");
    try std.testing.expectEqualStrings("hello title", scr.title_buf[0..scr.title_len]);
    try std.testing.expectEqual(@as(u21, 'A'), scr.cells[0].ch);
    try std.testing.expectEqual(@as(u21, 'B'), scr.cells[1].ch);
}

test "OSC terminated by ST" {
    var scr = try newScreen(20, 4);
    defer scr.deinit();
    scr.feed("\x1b]2;st title\x1b\\Z");
    try std.testing.expectEqualStrings("st title", scr.title_buf[0..scr.title_len]);
    try std.testing.expectEqual(@as(u21, 'Z'), scr.cells[0].ch);
}

test "charset designation is consumed" {
    var scr = try newScreen(20, 4);
    defer scr.deinit();
    scr.feed("\x1b(BA");
    try std.testing.expectEqual(@as(u21, 'A'), scr.cells[0].ch);
    try std.testing.expectEqual(@as(u21, ' '), scr.cells[1].ch);
}

test "wide characters occupy two cells" {
    var scr = try newScreen(10, 2);
    defer scr.deinit();
    scr.feed("\u{4f60}x");
    try std.testing.expectEqual(@as(u21, 0x4f60), scr.cells[0].ch);
    try std.testing.expectEqual(@as(u2, 2), scr.cells[0].width);
    try std.testing.expectEqual(@as(u2, 0), scr.cells[1].width);
    try std.testing.expectEqual(@as(u21, 'x'), scr.cells[2].ch);
}

test "combining marks attach to previous cell" {
    var scr = try newScreen(10, 2);
    defer scr.deinit();
    scr.feed("e\u{0301}");
    try std.testing.expectEqual(@as(u21, 'e'), scr.cells[0].ch);
    try std.testing.expectEqual(@as(u3, 1), scr.cells[0].comb_len);
    try std.testing.expectEqual(@as(u21, 0x0301), scr.cells[0].comb[0]);
}

test "SGR indexed and truecolor" {
    var scr = try newScreen(20, 2);
    defer scr.deinit();
    scr.feed("\x1b[31;44mA\x1b[38;2;10;20;30;48;5;200mB\x1b[0mC");
    try std.testing.expectEqual(@as(u8, 1), scr.cells[0].fg.index);
    try std.testing.expectEqual(@as(u8, 4), scr.cells[0].bg.index);
    try std.testing.expectEqual(@as(u8, 10), scr.cells[1].fg.rgb.r);
    try std.testing.expectEqual(@as(u8, 20), scr.cells[1].fg.rgb.g);
    try std.testing.expectEqual(@as(u8, 30), scr.cells[1].fg.rgb.b);
    try std.testing.expectEqual(@as(u8, 200), scr.cells[1].bg.index);
    try std.testing.expect(scr.cells[2].fg == .default);
}

test "alternate screen restores main buffer" {
    var scr = try newScreen(10, 3);
    defer scr.deinit();
    scr.feed("main");
    scr.feed("\x1b[?1049h");
    try std.testing.expect(scr.using_alt);
    scr.feed("alt");
    scr.feed("\x1b[?1049l");
    try std.testing.expect(!scr.using_alt);
    try std.testing.expectEqual(@as(u21, 'm'), scr.cells[0].ch);
    try std.testing.expectEqual(@as(u21, 'a'), scr.cells[1].ch);
}

test "cursor position report is queued" {
    var scr = try newScreen(10, 3);
    defer scr.deinit();
    scr.feed("\x1b[6n");
    try std.testing.expectEqualStrings("\x1b[1;1R", scr.responses.items);
}

test "erase display and save/restore cursor" {
    var scr = try newScreen(10, 3);
    defer scr.deinit();
    scr.feed("\x1b[2;3H\x1b7\x1b[1;1H\x1b[2J\x1b8X");
    try std.testing.expectEqual(@as(u16, 1), scr.cy);
    try std.testing.expectEqual(@as(u21, 'X'), scr.cells[1 * 10 + 2].ch);
    try std.testing.expectEqual(@as(u16, 3), scr.cx);
}

test "scroll region up/down by n" {
    var scr = try newScreen(5, 3);
    defer scr.deinit();
    scr.feed("AAA\r\nBBB\r\nCCC");
    scr.feed("\x1b[1S"); // scroll up 1
    try std.testing.expectEqual(@as(u21, 'B'), scr.cells[0].ch);
    try std.testing.expectEqual(@as(u21, 'C'), scr.cells[1 * 5].ch);
    try std.testing.expectEqual(@as(u21, ' '), scr.cells[2 * 5].ch);

    var scr2 = try newScreen(5, 3);
    defer scr2.deinit();
    scr2.feed("AAA\r\nBBB\r\nCCC");
    scr2.feed("\x1b[2T"); // scroll down 2
    try std.testing.expectEqual(@as(u21, ' '), scr2.cells[0].ch);
    try std.testing.expectEqual(@as(u21, ' '), scr2.cells[1 * 5].ch);
    try std.testing.expectEqual(@as(u21, 'A'), scr2.cells[2 * 5].ch);
}

test "insert/delete chars and lines" {
    var scr = try newScreen(10, 3);
    defer scr.deinit();
    scr.feed("ABCDE");
    scr.feed("\x1b[1;2H"); // cursor on B
    scr.feed("\x1b[2@"); // insert 2 blanks
    try std.testing.expectEqual(@as(u21, 'A'), scr.cells[0].ch);
    try std.testing.expectEqual(@as(u21, ' '), scr.cells[1].ch);
    try std.testing.expectEqual(@as(u21, ' '), scr.cells[2].ch);
    try std.testing.expectEqual(@as(u21, 'B'), scr.cells[3].ch);
    try std.testing.expectEqual(@as(u21, 'C'), scr.cells[4].ch);
    try std.testing.expectEqual(@as(u21, 'E'), scr.cells[6].ch);

    scr.feed("\x1b[1;2H");
    scr.feed("\x1b[2P"); // delete the 2 blank chars
    try std.testing.expectEqual(@as(u21, 'B'), scr.cells[1].ch);
    try std.testing.expectEqual(@as(u21, 'C'), scr.cells[2].ch);
    try std.testing.expectEqual(@as(u21, 'E'), scr.cells[4].ch);

    var scr2 = try newScreen(5, 3);
    defer scr2.deinit();
    scr2.feed("AAA\r\nBBB\r\nCCC");
    scr2.feed("\x1b[2;1H"); // row 2
    scr2.feed("\x1b[L"); // insert line
    try std.testing.expectEqual(@as(u21, 'A'), scr2.cells[0].ch);
    try std.testing.expectEqual(@as(u21, ' '), scr2.cells[1 * 5].ch);
    try std.testing.expectEqual(@as(u21, 'B'), scr2.cells[2 * 5].ch);

    scr2.feed("\x1b[1;1H");
    scr2.feed("\x1b[M"); // delete line at row 1
    try std.testing.expectEqual(@as(u21, ' '), scr2.cells[0].ch);
    try std.testing.expectEqual(@as(u21, 'B'), scr2.cells[1 * 5].ch);
}

test "erase operations fill with current background color (BCE)" {
    var scr = try newScreen(10, 2);
    defer scr.deinit();
    scr.feed("\x1b[48;2;8;8;8mABCDE");
    scr.feed("\x1b[2;1H\x1b[K"); // EL 0 to end of line
    try std.testing.expectEqual(@as(u8, 8), scr.cells[10].bg.rgb.r);
    try std.testing.expectEqual(@as(u8, 8), scr.cells[19].bg.rgb.r);

    scr.feed("\x1b[1;2H\x1b[3X"); // ECH 3
    var x: usize = 1;
    while (x < 4) : (x += 1) {
        try std.testing.expectEqual(@as(u8, 8), scr.cells[x].bg.rgb.r);
    }

    scr.feed("\x1b[2J"); // ED 2
    try std.testing.expectEqual(@as(u8, 8), scr.cells[0].bg.rgb.r);
    try std.testing.expectEqual(@as(u8, 8), scr.cells[19].bg.rgb.r);

    // Reset SGR restores default-background erase.
    scr.feed("\x1b[0m\x1b[2J");
    try std.testing.expect(scr.cells[0].bg == .default);

    // Scroll/insert blank lines also use the active background.
    var scr2 = try newScreen(4, 2);
    defer scr2.deinit();
    scr2.feed("\x1b[48;5;4m\x1b[1S");
    try std.testing.expectEqual(@as(u8, 4), scr2.cells[1 * 4].bg.index);
}

test "erase from continuation clears wide base" {
    var scr = try newScreen(5, 1);
    defer scr.deinit();
    scr.feed("\u{4f60}AB");
    scr.feed("\x1b[1;2H"); // cursor on the continuation cell
    scr.feed("\x1b[K"); // erase to end of line
    try std.testing.expectEqual(@as(u21, ' '), scr.cells[0].ch);
    try std.testing.expectEqual(@as(u2, 1), scr.cells[0].width);
    try std.testing.expectEqual(@as(u21, ' '), scr.cells[1].ch);
}

test "layout split overlaps border by one cell and compacts on remove" {
    var tree = layout.Tree.init(std.testing.allocator);
    defer tree.deinit();
    _ = try tree.makeLeaf(1);
    try tree.splitPane(1, .vertical, 2);
    try tree.splitPane(2, .horizontal, 3);
    try tree.computeGeometry(.{ .x = 0, .y = 0, .w = 20, .h = 10 });

    var ids: std.ArrayList(layout.PaneId) = .empty;
    defer ids.deinit(std.testing.allocator);
    try tree.collectPanes(&ids);
    try std.testing.expectEqualSlices(layout.PaneId, &.{ 1, 2, 3 }, ids.items);

    try std.testing.expectEqual(@as(usize, 3), tree.leaf_rects.items.len);
    // Panes stay inside the area and keep at least a 1x1 interior.
    for (tree.leaf_rects.items) |e| {
        try std.testing.expect(e.rect.w >= 3 and e.rect.h >= 3);
        try std.testing.expect(e.rect.x >= 0 and e.rect.y >= 0);
        try std.testing.expect(e.rect.x + e.rect.w <= 20);
        try std.testing.expect(e.rect.y + e.rect.h <= 10);
    }

    const focused = try tree.removePane(2);
    try std.testing.expectEqual(@as(?layout.PaneId, 3), focused);
    // Dead nodes are dropped by compaction (one split + two leaves).
    try std.testing.expectEqual(@as(usize, 3), tree.nodes.items.len);
    ids.clearRetainingCapacity();
    try tree.collectPanes(&ids);
    try std.testing.expectEqualSlices(layout.PaneId, &.{ 1, 3 }, ids.items);
}

test "layout dividers mode tiles with one divider cell and no outer border" {
    var tree = layout.Tree.init(std.testing.allocator);
    defer tree.deinit();
    _ = try tree.makeLeaf(1);
    try tree.splitPane(1, .vertical, 2);
    try tree.computeGeometryMode(.{ .x = 0, .y = 0, .w = 20, .h = 10 }, .dividers);

    try std.testing.expectEqual(@as(usize, 2), tree.leaf_rects.items.len);
    // Interiors touch the window edges (no outer border) and leave 1 cell between them.
    try std.testing.expectEqual(@as(i16, 0), tree.leaf_rects.items[0].rect.x);
    try std.testing.expectEqual(@as(i16, 9), tree.leaf_rects.items[0].rect.w);
    try std.testing.expectEqual(@as(i16, 10), tree.leaf_rects.items[0].rect.x + tree.leaf_rects.items[0].rect.w + 1);
    try std.testing.expectEqual(@as(i16, 10), tree.leaf_rects.items[1].rect.w);
    try std.testing.expectEqual(@as(i16, 10), tree.leaf_rects.items[1].rect.h);

    try std.testing.expectEqual(@as(usize, 1), tree.dividers.items.len);
    try std.testing.expectEqual(@as(i16, 9), tree.dividers.items[0].x);
    try std.testing.expect(tree.dividers.items[0].vertical);
}

test "layout none mode tiles exactly with no dividers" {
    var tree = layout.Tree.init(std.testing.allocator);
    defer tree.deinit();
    _ = try tree.makeLeaf(1);
    try tree.splitPane(1, .horizontal, 2);
    try tree.computeGeometryMode(.{ .x = 0, .y = 0, .w = 20, .h = 10 }, .none);

    try std.testing.expectEqual(@as(usize, 2), tree.leaf_rects.items.len);
    try std.testing.expectEqual(@as(i16, 0), tree.leaf_rects.items[0].rect.y);
    try std.testing.expectEqual(@as(i16, 5), tree.leaf_rects.items[0].rect.h);
    try std.testing.expectEqual(@as(i16, 5), tree.leaf_rects.items[1].rect.y);
    try std.testing.expectEqual(@as(usize, 0), tree.dividers.items.len);
}

test "layout full mode rects are interiors inside the border" {
    var tree = layout.Tree.init(std.testing.allocator);
    defer tree.deinit();
    _ = try tree.makeLeaf(1);
    try tree.splitPane(1, .vertical, 2);
    try tree.computeGeometryMode(.{ .x = 0, .y = 0, .w = 20, .h = 10 }, .full);

    // Left bordered region w=10 -> interior x=1 w=8; right interior starts past the shared border.
    try std.testing.expectEqual(@as(i16, 1), tree.leaf_rects.items[0].rect.x);
    try std.testing.expectEqual(@as(i16, 8), tree.leaf_rects.items[0].rect.w);
    try std.testing.expectEqual(@as(i16, 1), tree.leaf_rects.items[0].rect.y);
    try std.testing.expectEqual(@as(i16, 8), tree.leaf_rects.items[0].rect.h);
    try std.testing.expectEqual(@as(i16, 10), tree.leaf_rects.items[1].rect.x);
    try std.testing.expectEqual(@as(usize, 0), tree.dividers.items.len);
}

test "config ui defaults are minimal and parse ui/theme directives" {
    var cfg = try config.Config.defaults(std.testing.allocator);
    defer cfg.deinit();

    try std.testing.expectEqual(config.StatusMode.minimal, cfg.ui.status);
    try std.testing.expectEqual(layout.BorderMode.dividers, cfg.ui.borders);
    try std.testing.expectEqual(config.LabelMode.number, cfg.ui.labels);

    try config.parseInto(&cfg,
        \\ui status hidden
        \\ui borders full
        \\ui labels number
        \\theme preset nord
        \\theme accent #ff0000
    , "test.conf");

    try std.testing.expectEqual(config.StatusMode.hidden, cfg.ui.status);
    try std.testing.expectEqual(layout.BorderMode.full, cfg.ui.borders);
    try std.testing.expectEqual(config.LabelMode.number, cfg.ui.labels);
    // Preset applied, then the individual line overrode accent.
    try std.testing.expectEqual(@as(u8, 0xff), cfg.theme.accent.rgb.r);
    try std.testing.expectEqual(@as(u8, 0x00), cfg.theme.accent.rgb.g);
    try std.testing.expectEqual(@as(u8, 0x5e), cfg.theme.tab_active_bg.rgb.r);
}

test "config ui preset bare and full" {
    var cfg = try config.Config.defaults(std.testing.allocator);
    defer cfg.deinit();

    try config.parseInto(&cfg, "ui preset bare\n", "test.conf");
    try std.testing.expectEqual(config.StatusMode.hidden, cfg.ui.status);
    try std.testing.expectEqual(layout.BorderMode.none, cfg.ui.borders);
    try std.testing.expectEqual(config.LabelMode.off, cfg.ui.labels);

    try config.parseInto(&cfg, "ui preset full\nui status minimal\n", "test.conf");
    try std.testing.expectEqual(layout.BorderMode.full, cfg.ui.borders);
    try std.testing.expectEqual(config.LabelMode.full, cfg.ui.labels);
    // Granular line after the preset wins.
    try std.testing.expectEqual(config.StatusMode.minimal, cfg.ui.status);
}

test "config list_panes binding defaults and parses" {
    var cfg = try config.Config.defaults(std.testing.allocator);
    defer cfg.deinit();

    try std.testing.expectEqual(config.Action.list_panes, cfg.lookup(.{ .code = 'w' }).?);

    try config.parseInto(&cfg, "bind o list_panes\n", "test.conf");
    try std.testing.expectEqual(config.Action.list_panes, cfg.lookup(.{ .code = 'o' }).?);
}

test "picker move wraps and window follows selection" {
    try std.testing.expectEqual(@as(usize, 3), session.pickerMoveIndex(0, -1, 4));
    try std.testing.expectEqual(@as(usize, 0), session.pickerMoveIndex(3, 1, 4));
    try std.testing.expectEqual(@as(usize, 2), session.pickerMoveIndex(1, 1, 4));
    try std.testing.expectEqual(@as(usize, 0), session.pickerMoveIndex(5, 1, 0));

    var win = session.pickerWindow(0, 10, 4);
    try std.testing.expectEqual(@as(usize, 0), win.start);
    try std.testing.expectEqual(@as(usize, 4), win.end);

    win = session.pickerWindow(5, 10, 4);
    try std.testing.expectEqual(@as(usize, 3), win.start);
    try std.testing.expectEqual(@as(usize, 7), win.end);

    win = session.pickerWindow(9, 10, 4);
    try std.testing.expectEqual(@as(usize, 6), win.start);
    try std.testing.expectEqual(@as(usize, 10), win.end);

    win = session.pickerWindow(2, 3, 10);
    try std.testing.expectEqual(@as(usize, 0), win.start);
    try std.testing.expectEqual(@as(usize, 3), win.end);
}

test "tab numbers are the lowest pane number in each tab" {
    // Layout: tabs in order with panes T_a:[1] T_b:[2,3] T_c:[4] T_d:[5]
    // (pane_tab = tab index per global pane). Displayed tab numbers must
    // be 1, 2, 4, 5 so `prefix + N` (pane N) matches the tab showing N
    // whenever N is that tab's first pane.
    const pane_tab = [_]usize{ 0, 1, 1, 2, 3 };

    try std.testing.expectEqual(@as(usize, 1), session.derivedTabNumber(&pane_tab, 0));
    try std.testing.expectEqual(@as(usize, 2), session.derivedTabNumber(&pane_tab, 1));
    try std.testing.expectEqual(@as(usize, 4), session.derivedTabNumber(&pane_tab, 2));
    try std.testing.expectEqual(@as(usize, 5), session.derivedTabNumber(&pane_tab, 3));
    // Tab with no panes falls back to position+1.
    try std.testing.expectEqual(@as(usize, 5), session.derivedTabNumber(&pane_tab, 4));
}

test "resolveShell finds powershell and falls back for missing shells" {
    const gpa = std.testing.allocator;

    // Installed Windows shell resolves to a full path ending in its exe name.
    const ps = try config.resolveShell(gpa, "powershell.exe");
    defer gpa.free(ps);
    try std.testing.expect(std.mem.endsWith(u8, ps, "powershell.exe"));

    // Missing shell (e.g. pwsh when only Windows PowerShell is installed):
    // must fall back to an installed shell instead of returning the bad name.
    const fb = try config.resolveShell(gpa, "definitely-not-a-shell-winsess-xyz.exe");
    defer gpa.free(fb);
    try std.testing.expect(!std.mem.eql(u8, fb, "definitely-not-a-shell-winsess-xyz.exe"));
    try std.testing.expect(std.mem.endsWith(u8, fb, "powershell.exe") or std.mem.endsWith(u8, fb, "cmd.exe"));

    // Empty request -> default shell.
    const dflt = try config.resolveShell(gpa, "");
    defer gpa.free(dflt);
    try std.testing.expect(dflt.len != 0);
}

test "layout clamps tiny panes" {
    var tree = layout.Tree.init(std.testing.allocator);
    defer tree.deinit();
    _ = try tree.makeLeaf(1);
    try tree.splitPane(1, .horizontal, 2);
    try tree.computeGeometry(.{ .x = 0, .y = 0, .w = 2, .h = 2 });
    for (tree.leaf_rects.items) |e| {
        // Interiors clamp to at least 1x1 even when the border does not fit.
        try std.testing.expect(e.rect.w >= 1 and e.rect.h >= 1);
    }
}

test "bracketed paste mode (DECSET 2004) is tracked" {
    var scr = try newScreen(10, 2);
    defer scr.deinit();
    try std.testing.expect(!scr.bracketed_paste);
    scr.feed("\x1b[?2004h");
    try std.testing.expect(scr.bracketed_paste);
    scr.feed("\x1b[?2004l");
    try std.testing.expect(!scr.bracketed_paste);
}

test "paste burst detection requires multiple key-down events" {
    var recs: [4]winapi.INPUT_RECORD = undefined;
    for (&recs) |*r| r.* = std.mem.zeroes(winapi.INPUT_RECORD);

    // One key press (down + up) is typing, not a paste.
    recs[0].EventType = winapi.KEY_EVENT;
    recs[0].Event.KeyEvent.bKeyDown = winapi.TRUE;
    recs[1].EventType = winapi.KEY_EVENT;
    recs[1].Event.KeyEvent.bKeyDown = winapi.FALSE;
    try std.testing.expect(!session.isPasteBurst(&recs));

    // Two key-downs in one read indicate a paste burst.
    recs[2].EventType = winapi.KEY_EVENT;
    recs[2].Event.KeyEvent.bKeyDown = winapi.TRUE;
    try std.testing.expect(session.isPasteBurst(recs[0..3]));

    // Non-key records alone are never a paste.
    var mouse: [1]winapi.INPUT_RECORD = [_]winapi.INPUT_RECORD{std.mem.zeroes(winapi.INPUT_RECORD)};
    mouse[0].EventType = winapi.MOUSE_EVENT;
    try std.testing.expect(!session.isPasteBurst(&mouse));
}
