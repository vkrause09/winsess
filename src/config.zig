const std = @import("std");
const windows = std.os.windows;
const winapi = @import("winapi.zig");
const vt = @import("vt.zig");
const layout = @import("layout.zig");

pub const Action = enum {
    new_tab,
    close_tab,
    list_panes,
    next_tab,
    prev_tab,
    split_vertical,
    split_horizontal,
    focus_left,
    focus_down,
    focus_up,
    focus_right,
    close_pane,
    merge_tab_into_split,
    break_pane_to_tab,
    reload_config,
    quit,
    send_prefix,
};

pub const Key = struct {
    ctrl: bool = false,
    alt: bool = false,
    code: u8, // lowercased ASCII / printable

    pub fn eql(a: Key, b: Key) bool {
        return a.ctrl == b.ctrl and
            a.alt == b.alt and
            a.code == b.code;
    }
};

pub const Binding = struct { key: Key, action: Action };

pub const StatusMode = enum { full, minimal, hidden };
pub const LabelMode = enum { full, number, off };

/// How much chrome the UI draws. Defaults are the minimal preset:
/// no outer pane border, only dividers between panes, a compact status
/// line, and a small global pane-number badge on each pane (no titles).
pub const Ui = struct {
    status: StatusMode = .minimal,
    borders: layout.BorderMode = .dividers,
    labels: LabelMode = .number,
};

/// Chrome colors. Every field accepts `default`, a 0-255 palette index, or `#RRGGBB`.
pub const Theme = struct {
    accent: vt.Color = .{ .rgb = .{ .r = 0x5f, .g = 0xa8, .b = 0xf5 } },
    border: vt.Color = .{ .index = 240 },
    status_fg: vt.Color = .{ .index = 252 },
    status_bg: vt.Color = .{ .index = 236 },
    tab_bg: vt.Color = .{ .index = 238 },
    tab_active_bg: vt.Color = .{ .index = 31 },
    tab_active_fg: vt.Color = .{ .index = 231 },
    prefix_bg: vt.Color = .{ .rgb = .{ .r = 0xf2, .g = 0xc1, .b = 0x4e } },
    prefix_fg: vt.Color = .{ .index = 16 },
    exited_bg: vt.Color = .{ .index = 88 },
    exited_fg: vt.Color = .{ .index = 231 },
};

fn rgb(r: u8, g: u8, b: u8) vt.Color {
    return .{ .rgb = .{ .r = r, .g = g, .b = b } };
}

/// Named whole-chrome themes (`theme preset <name>`). Individual
/// `theme <color-name> <color>` lines after a preset override single fields.
pub fn applyThemePreset(t: *Theme, name: []const u8) !void {
    if (std.ascii.eqlIgnoreCase(name, "default")) {
        t.* = .{};
    } else if (std.ascii.eqlIgnoreCase(name, "mono")) {
        t.* = .{
            .accent = .{ .index = 255 },
            .border = .{ .index = 240 },
            .status_fg = .{ .index = 250 },
            .status_bg = .default,
            .tab_bg = .default,
            .tab_active_bg = .{ .index = 255 },
            .tab_active_fg = .{ .index = 16 },
            .prefix_bg = .{ .index = 255 },
            .prefix_fg = .{ .index = 16 },
            .exited_bg = .{ .index = 238 },
            .exited_fg = .{ .index = 255 },
        };
    } else if (std.ascii.eqlIgnoreCase(name, "nord")) {
        t.* = .{
            .accent = rgb(0x88, 0xc0, 0xd0),
            .border = rgb(0x4c, 0x56, 0x6a),
            .status_fg = rgb(0xd8, 0xde, 0xe9),
            .status_bg = rgb(0x2e, 0x34, 0x40),
            .tab_bg = rgb(0x3b, 0x42, 0x52),
            .tab_active_bg = rgb(0x5e, 0x81, 0xac),
            .tab_active_fg = rgb(0xec, 0xef, 0xf4),
            .prefix_bg = rgb(0xeb, 0xcb, 0x8b),
            .prefix_fg = rgb(0x2e, 0x34, 0x40),
            .exited_bg = rgb(0xbf, 0x61, 0x6a),
            .exited_fg = rgb(0xec, 0xef, 0xf4),
        };
    } else if (std.ascii.eqlIgnoreCase(name, "gruvbox")) {
        t.* = .{
            .accent = rgb(0xfe, 0x80, 0x19),
            .border = rgb(0x50, 0x49, 0x45),
            .status_fg = rgb(0xeb, 0xdb, 0xb2),
            .status_bg = rgb(0x28, 0x28, 0x28),
            .tab_bg = rgb(0x3c, 0x38, 0x36),
            .tab_active_bg = rgb(0xfe, 0x80, 0x19),
            .tab_active_fg = rgb(0x28, 0x28, 0x28),
            .prefix_bg = rgb(0xfa, 0xbd, 0x2f),
            .prefix_fg = .{ .index = 16 },
            .exited_bg = rgb(0xcc, 0x24, 0x1d),
            .exited_fg = rgb(0xfb, 0xf5, 0xe7),
        };
    } else if (std.ascii.eqlIgnoreCase(name, "solarized") or std.ascii.eqlIgnoreCase(name, "solarized-dark")) {
        t.* = .{
            .accent = rgb(0x26, 0x8b, 0xd2),
            .border = rgb(0x07, 0x36, 0x42),
            .status_fg = rgb(0x83, 0x94, 0x96),
            .status_bg = rgb(0x00, 0x2b, 0x36),
            .tab_bg = rgb(0x07, 0x36, 0x42),
            .tab_active_bg = rgb(0x26, 0x8b, 0xd2),
            .tab_active_fg = rgb(0xfd, 0xf6, 0xe3),
            .prefix_bg = rgb(0xb5, 0x89, 0x00),
            .prefix_fg = rgb(0x00, 0x2b, 0x36),
            .exited_bg = rgb(0xdc, 0x32, 0x2f),
            .exited_fg = rgb(0xfd, 0xf6, 0xe3),
        };
    } else if (std.ascii.eqlIgnoreCase(name, "light")) {
        t.* = .{
            .accent = rgb(0x00, 0x5f, 0xd7),
            .border = .{ .index = 250 },
            .status_fg = .{ .index = 238 },
            .status_bg = .{ .index = 255 },
            .tab_bg = .{ .index = 254 },
            .tab_active_bg = .{ .index = 33 },
            .tab_active_fg = .{ .index = 231 },
            .prefix_bg = rgb(0xf2, 0xc1, 0x4e),
            .prefix_fg = .{ .index = 16 },
            .exited_bg = .{ .index = 160 },
            .exited_fg = .{ .index = 231 },
        };
    } else return error.UnknownThemePreset;
}

/// UI chrome presets (`ui preset <name>`); granular `ui ...` lines after a
/// preset override individual parts.
pub fn applyUiPreset(ui: *Ui, name: []const u8) !void {
    if (std.ascii.eqlIgnoreCase(name, "minimal")) {
        ui.* = .{ .status = .minimal, .borders = .dividers, .labels = .number };
    } else if (std.ascii.eqlIgnoreCase(name, "full")) {
        ui.* = .{ .status = .full, .borders = .full, .labels = .full };
    } else if (std.ascii.eqlIgnoreCase(name, "bare")) {
        ui.* = .{ .status = .hidden, .borders = .none, .labels = .off };
    } else return error.UnknownUiPreset;
}

// Direct Win32 so we don't depend on std's changing env/fs APIs.
extern "kernel32" fn GetEnvironmentVariableW(name: [*:0]const u16, buf: ?[*]u16, size: u32) callconv(.winapi) u32;
extern "kernel32" fn GetModuleFileNameW(module: ?*anyopaque, buf: [*]u16, size: u32) callconv(.winapi) u32;
extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, sa: ?*anyopaque, disp: u32, flags: u32, tmpl: ?*anyopaque) callconv(.winapi) usize;
extern "kernel32" fn SearchPathW(
    path: ?[*:0]const u16,
    file: [*:0]const u16,
    extension: ?[*:0]const u16,
    buf_len: u32,
    buf: [*]u16,
    file_part: ?*?[*]u16,
) callconv(.winapi) u32;
extern "kernel32" fn GetFileAttributesW(name: [*:0]const u16) callconv(.winapi) u32;

const GENERIC_READ: u32 = 0x80000000;
const FILE_SHARE_READ: u32 = 1;
const OPEN_EXISTING: u32 = 3;
const FILE_ATTRIBUTE_NORMAL: u32 = 0x80;
const INVALID_HANDLE: usize = std.math.maxInt(usize);

fn getEnv(gpa: std.mem.Allocator, name_w: [*:0]const u16) ?[]u8 {
    const n = GetEnvironmentVariableW(name_w, null, 0);
    if (n == 0) return null;
    const buf = gpa.alloc(u16, n) catch return null;
    defer gpa.free(buf);
    const got = GetEnvironmentVariableW(name_w, buf.ptr, n);
    if (got == 0 or got >= n) return null;
    return std.unicode.utf16LeToUtf8Alloc(gpa, buf[0..got]) catch null;
}

fn getEnvName(gpa: std.mem.Allocator, name: []const u8) ?[]u8 {
    const name_w = std.unicode.utf8ToUtf16LeAllocZ(gpa, name) catch return null;
    defer gpa.free(name_w);
    return getEnv(gpa, name_w.ptr);
}

/// Expands `%NAME%` references. Unknown variables are left untouched.
fn expandEnv(gpa: std.mem.Allocator, s: []const u8) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);

    var i: usize = 0;
    while (i < s.len) {
        if (s[i] == '%') {
            if (std.mem.indexOfScalarPos(u8, s, i + 1, '%')) |end| {
                const name = s[i + 1 .. end];
                if (name.len != 0) {
                    if (getEnvName(gpa, name)) |value| {
                        defer gpa.free(value);
                        try out.appendSlice(gpa, value);
                        i = end + 1;
                        continue;
                    }
                }
            }
        }
        try out.append(gpa, s[i]);
        i += 1;
    }
    return out.toOwnedSlice(gpa);
}

/// Reads the whole file into `out`. Returns false if it can't be opened.
fn tryReadFile(gpa: std.mem.Allocator, path: []const u8, out: *std.ArrayList(u8)) bool {
    const path_w = std.unicode.utf8ToUtf16LeAllocZ(gpa, path) catch return false;
    defer gpa.free(path_w);
    const raw = CreateFileW(path_w.ptr, GENERIC_READ, FILE_SHARE_READ, null, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, null);
    if (raw == INVALID_HANDLE or raw == 0) return false;
    const h: windows.HANDLE = @ptrFromInt(raw);
    defer _ = winapi.CloseHandle(h);

    var buf: [4096]u8 = undefined;
    while (true) {
        var got: windows.DWORD = 0;
        if (!winapi.winOk(winapi.ReadFile(h, &buf, buf.len, &got, null))) break;
        if (got == 0) break;
        out.appendSlice(gpa, buf[0..got]) catch return false;
    }
    return true;
}

pub const Config = struct {
    gpa: std.mem.Allocator,
    prefix: Key = .{ .ctrl = true, .code = 'a' },
    shell: []u8, // owned
    theme: Theme = .{},
    ui: Ui = .{},
    bindings: std.ArrayList(Binding),
    loaded_from: ?[]u8 = null, // owned path or null = defaults

    pub fn defaults(gpa: std.mem.Allocator) !Config {
        var c = Config{
            .gpa = gpa,
            .shell = try defaultShell(gpa),
            .bindings = .empty,
        };
        const pairs = [_]struct { Key, Action }{
            .{ .{ .code = 'c' }, .new_tab },
            .{ .{ .code = '&' }, .close_tab },
            .{ .{ .code = 'w' }, .list_panes },
            .{ .{ .code = 'n' }, .next_tab },
            .{ .{ .code = 'p' }, .prev_tab },
            .{ .{ .code = '%' }, .split_vertical },
            .{ .{ .code = '"' }, .split_horizontal },
            .{ .{ .code = 'h' }, .focus_left },
            .{ .{ .code = 'j' }, .focus_down },
            .{ .{ .code = 'k' }, .focus_up },
            .{ .{ .code = 'l' }, .focus_right },
            .{ .{ .code = 'x' }, .close_pane },
            .{ .{ .code = 'm' }, .merge_tab_into_split },
            .{ .{ .code = '!' }, .break_pane_to_tab },
            .{ .{ .code = 'r' }, .reload_config },
            .{ .{ .code = 'q' }, .quit },
            .{ .{ .ctrl = true, .code = 'a' }, .send_prefix },
        };
        for (pairs) |pair| try c.bindings.append(gpa, .{ .key = pair[0], .action = pair[1] });
        return c;
    }

    pub fn deinit(self: *Config) void {
        self.gpa.free(self.shell);
        self.bindings.deinit(self.gpa);
        if (self.loaded_from) |p| self.gpa.free(p);
    }

    pub fn lookup(self: *const Config, key: Key) ?Action {
        for (self.bindings.items) |b| if (b.key.eql(key)) return b.action;
        return null;
    }

    /// Replace self with a freshly loaded config (or defaults).
    pub fn reload(self: *Config, io: std.Io) void {
        const next = load(self.gpa, io) catch {
            std.log.warn("reload failed; keeping previous config", .{});
            return;
        };
        self.deinit();
        self.* = next;
    }
};

fn findExecutable(gpa: std.mem.Allocator, name: []const u8) ?[]u8 {
    const name_w = std.unicode.utf8ToUtf16LeAllocZ(gpa, name) catch return null;
    defer gpa.free(name_w);

    var buf: [1024]u16 = undefined;
    const n = SearchPathW(null, name_w.ptr, null, buf.len, &buf, null);
    if (n == 0 or n >= buf.len) return null;
    return std.unicode.utf16LeToUtf8Alloc(gpa, buf[0..n]) catch null;
}

fn defaultShell(gpa: std.mem.Allocator) ![]u8 {
    // Prefer PowerShell 7 when it is installed, then Windows PowerShell, and
    // finally fall back to the platform command interpreter.
    if (findExecutable(gpa, "pwsh.exe")) |p| return p;
    if (findExecutable(gpa, "powershell.exe")) |p| return p;
    if (getEnvName(gpa, "COMSPEC")) |p| {
        if (p.len != 0) return p;
        gpa.free(p);
    }
    return gpa.dupe(u8, "cmd.exe");
}

fn fileExists(gpa: std.mem.Allocator, path: []const u8) bool {
    const path_w = std.unicode.utf8ToUtf16LeAllocZ(gpa, path) catch return false;
    defer gpa.free(path_w);
    return GetFileAttributesW(path_w) != std.math.maxInt(u32);
}

/// Resolve a configured shell command line to an executable that actually
/// exists, so a typo (or `pwsh.exe` when only Windows PowerShell is
/// installed) degrades to the default shell instead of making the app fail
/// to start. Handles `name args...`, quoted paths, bare names (searched on
/// PATH, with `.exe` appended when extensionless), and explicit paths.
/// The returned slice is owned; on any allocation failure it falls back to
/// a plain `cmd.exe` dupe (and ultimately propagates only that failure).
pub fn resolveShell(gpa: std.mem.Allocator, requested: []const u8) ![]u8 {
    const req = trim(requested);
    if (req.len == 0) return defaultShell(gpa);

    // Split into first token + remainder (arguments).
    var token_end: usize = req.len;
    var rest: []const u8 = "";
    for (req, 0..) |ch, i| {
        if (ch == ' ' or ch == '\t') {
            token_end = i;
            rest = trim(req[i..]);
            break;
        }
    }
    const raw_token = req[0..token_end];
    const quoted = raw_token.len >= 2 and raw_token[0] == '"' and raw_token[raw_token.len - 1] == '"';
    const token = if (quoted) raw_token[1 .. raw_token.len - 1] else raw_token;

    var resolved: ?[]u8 = null;
    if (std.mem.indexOfAny(u8, token, "\\/:") != null) {
        // Explicit path (absolute or relative): keep as-is if it exists.
        if (fileExists(gpa, token)) resolved = try gpa.dupe(u8, token);
    } else {
        if (findExecutable(gpa, token)) |p| {
            resolved = p;
        } else if (std.mem.indexOfScalar(u8, token, '.') == null) {
            const with_exe = try std.mem.concat(gpa, u8, &.{ token, ".exe" });
            defer gpa.free(with_exe);
            if (findExecutable(gpa, with_exe)) |p| resolved = p;
        }
    }

    if (resolved == null) {
        std.log.warn("shell '{s}' not found; falling back to the default shell", .{token});
        const fallback = try defaultShell(gpa);
        if (rest.len == 0) return fallback;
        defer gpa.free(fallback);
        return std.mem.concat(gpa, u8, &.{ fallback, " ", rest });
    }

    const owned = resolved.?;
    if (rest.len == 0) return owned;
    defer gpa.free(owned);
    return std.mem.concat(gpa, u8, &.{ owned, " ", rest });
}

pub fn load(gpa: std.mem.Allocator, io: std.Io) !Config {
    _ = io;
    var cfg = try Config.defaults(gpa);
    errdefer cfg.deinit();

    var data: std.ArrayList(u8) = .empty;
    defer data.deinit(gpa);

    // First, search user configuration locations and executable directory.
    if (try findAndRead(gpa, &data)) |path| {
        errdefer gpa.free(path);

        try parseInto(&cfg, data.items, path);
        // Resolve now so a missing shell can't brick startup (the first
        // pane spawn would otherwise fail and exit the app).
        const resolved_shell = try resolveShell(gpa, cfg.shell);
        gpa.free(cfg.shell);
        cfg.shell = resolved_shell;
        cfg.loaded_from = path;
        return cfg;
    }

    return cfg;
}

/// Tries each candidate location in order; on success returns the owned path with `data` filled.
fn findAndRead(gpa: std.mem.Allocator, data: *std.ArrayList(u8)) !?[]u8 {
    const envs = [_][*:0]const u16{
        std.unicode.utf8ToUtf16LeStringLiteral("APPDATA"),
        std.unicode.utf8ToUtf16LeStringLiteral("LOCALAPPDATA"),
    };
    for (envs) |name_w| {
        const base = getEnv(gpa, name_w) orelse continue;
        defer gpa.free(base);
        const full = try std.mem.concat(gpa, u8, &.{ base, "\\winsess\\keys.conf" });
        data.clearRetainingCapacity();
        if (tryReadFile(gpa, full, data)) return full;
        gpa.free(full);
    }

    // Next to the executable.
    var wbuf: [1024]u16 = undefined;
    const n = GetModuleFileNameW(null, &wbuf, wbuf.len);
    if (n == 0 or n >= wbuf.len) return null;

    const exe_path = std.unicode.utf16LeToUtf8Alloc(gpa, wbuf[0..n]) catch return null;
    defer gpa.free(exe_path);

    const slash = std.mem.lastIndexOfScalar(u8, exe_path, '\\') orelse return null;
    const exe_dir = exe_path[0..slash];

    // First: keys.conf beside the executable.
    const user_config = try std.mem.concat(
        gpa,
        u8,
        &.{ exe_dir, "\\keys.conf" },
    );

    data.clearRetainingCapacity();

    if (tryReadFile(gpa, user_config, data)) {
        return user_config;
    }

    gpa.free(user_config);

    // Second: defaultkeys.conf beside the executable.
    const default_config = try std.mem.concat(
        gpa,
        u8,
        &.{ exe_dir, "\\defaultkeys.conf" },
    );

    data.clearRetainingCapacity();

    if (tryReadFile(gpa, default_config, data)) {
        return default_config;
    }

    gpa.free(default_config);

    return null;
}

/// Parse a `ui <option> <value>` pair. Returns false on an unknown option/value.
pub fn parseUiInto(ui: *Ui, sub: []const u8, val: []const u8) bool {
    var buf: [32]u8 = undefined;
    if (val.len > buf.len) return false;
    const lower = std.ascii.lowerString(&buf, val);
    if (std.ascii.eqlIgnoreCase(sub, "preset")) {
        applyUiPreset(ui, val) catch return false;
    } else if (std.ascii.eqlIgnoreCase(sub, "status") or std.ascii.eqlIgnoreCase(sub, "status-line")) {
        ui.status = std.meta.stringToEnum(StatusMode, lower) orelse return false;
    } else if (std.ascii.eqlIgnoreCase(sub, "borders") or std.ascii.eqlIgnoreCase(sub, "border")) {
        ui.borders = std.meta.stringToEnum(layout.BorderMode, lower) orelse return false;
    } else if (std.ascii.eqlIgnoreCase(sub, "labels") or std.ascii.eqlIgnoreCase(sub, "label")) {
        ui.labels = std.meta.stringToEnum(LabelMode, lower) orelse return false;
    } else return false;
    return true;
}

pub fn parseInto(cfg: *Config, text: []const u8, path: []const u8) !void {
    // Bindings from the file replace the defaults when at least one bind succeeds.
    var new_binds: std.ArrayList(Binding) = .empty;
    errdefer new_binds.deinit(cfg.gpa);
    var saw_bind = false;
    var line_no: u32 = 0;

    var it = std.mem.splitScalar(u8, text, '\n');
    while (it.next()) |raw| {
        line_no += 1;
        const line = trim(stripComment(raw));
        if (line.len == 0) continue;

        var words = std.mem.tokenizeAny(u8, line, " \t");
        const cmd = words.next() orelse continue;

        if (std.ascii.eqlIgnoreCase(cmd, "prefix")) {
            const ks = words.next() orelse {
                std.log.warn("{s}:{d}: prefix needs a key", .{ path, line_no });
                continue;
            };
            cfg.prefix = parseKey(ks) catch {
                std.log.warn("{s}:{d}: bad key '{s}'", .{ path, line_no, ks });
                continue;
            };
        } else if (std.ascii.eqlIgnoreCase(cmd, "shell")) {
            const s = trim(words.rest());
            if (s.len == 0) continue; // empty => default shell already set
            const expanded = try expandEnv(cfg.gpa, s);
            defer cfg.gpa.free(expanded);
            const owned = try cfg.gpa.dupe(u8, expanded);
            cfg.gpa.free(cfg.shell);
            cfg.shell = owned;
        } else if (std.ascii.eqlIgnoreCase(cmd, "ui")) {
            const sub = words.next() orelse {
                std.log.warn("{s}:{d}: ui needs an option and a value", .{ path, line_no });
                continue;
            };
            const val = words.next() orelse {
                std.log.warn("{s}:{d}: ui {s} needs a value", .{ path, line_no, sub });
                continue;
            };
            if (!parseUiInto(&cfg.ui, sub, val)) {
                std.log.warn("{s}:{d}: bad ui setting '{s} {s}'", .{ path, line_no, sub, val });
            }
        } else if (std.ascii.eqlIgnoreCase(cmd, "theme")) {
            const name = words.next() orelse {
                std.log.warn("{s}:{d}: theme needs a name and color", .{ path, line_no });
                continue;
            };
            const color_s = words.next() orelse {
                std.log.warn("{s}:{d}: theme needs a color", .{ path, line_no });
                continue;
            };
            if (std.ascii.eqlIgnoreCase(name, "preset")) {
                applyThemePreset(&cfg.theme, color_s) catch {
                    std.log.warn("{s}:{d}: unknown theme preset '{s}'", .{ path, line_no, color_s });
                };
                continue;
            }
            const color = parseColor(color_s) catch {
                std.log.warn("{s}:{d}: bad color '{s}'", .{ path, line_no, color_s });
                continue;
            };
            setThemeColor(&cfg.theme, name, color) catch {
                std.log.warn("{s}:{d}: unknown theme color '{s}'", .{ path, line_no, name });
                continue;
            };
        } else if (std.ascii.eqlIgnoreCase(cmd, "bind")) {
            const ks = words.next() orelse {
                std.log.warn("{s}:{d}: bind needs key and action", .{ path, line_no });
                continue;
            };
            const as = words.next() orelse {
                std.log.warn("{s}:{d}: bind needs an action", .{ path, line_no });
                continue;
            };
            const key = parseKey(ks) catch {
                std.log.warn("{s}:{d}: bad key '{s}'", .{ path, line_no, ks });
                continue;
            };
            const action = parseAction(as) catch {
                std.log.warn("{s}:{d}: unknown action '{s}'", .{ path, line_no, as });
                continue;
            };
            try new_binds.append(cfg.gpa, .{ .key = key, .action = action });
            saw_bind = true;
        } else {
            std.log.warn("{s}:{d}: unknown directive '{s}'", .{ path, line_no, cmd });
        }
    }

    if (saw_bind) {
        cfg.bindings.deinit(cfg.gpa);
        cfg.bindings = new_binds;
    } else {
        new_binds.deinit(cfg.gpa);
    }
}

fn parseColor(s: []const u8) !vt.Color {
    if (std.ascii.eqlIgnoreCase(s, "default")) return .default;
    if (s.len == 7 and s[0] == '#') {
        const r = std.fmt.parseInt(u8, s[1..3], 16) catch return error.BadColor;
        const g = std.fmt.parseInt(u8, s[3..5], 16) catch return error.BadColor;
        const b = std.fmt.parseInt(u8, s[5..7], 16) catch return error.BadColor;
        return .{ .rgb = .{ .r = r, .g = g, .b = b } };
    }
    const n = std.fmt.parseInt(u8, s, 10) catch return error.BadColor;
    return .{ .index = n };
}

fn setThemeColor(t: *Theme, name: []const u8, color: vt.Color) !void {
    if (std.ascii.eqlIgnoreCase(name, "accent")) {
        t.accent = color;
    } else if (std.ascii.eqlIgnoreCase(name, "border")) {
        t.border = color;
    } else if (std.ascii.eqlIgnoreCase(name, "status-fg")) {
        t.status_fg = color;
    } else if (std.ascii.eqlIgnoreCase(name, "status-bg")) {
        t.status_bg = color;
    } else if (std.ascii.eqlIgnoreCase(name, "tab-bg")) {
        t.tab_bg = color;
    } else if (std.ascii.eqlIgnoreCase(name, "tab-active-bg")) {
        t.tab_active_bg = color;
    } else if (std.ascii.eqlIgnoreCase(name, "tab-active-fg")) {
        t.tab_active_fg = color;
    } else if (std.ascii.eqlIgnoreCase(name, "prefix-bg")) {
        t.prefix_bg = color;
    } else if (std.ascii.eqlIgnoreCase(name, "prefix-fg")) {
        t.prefix_fg = color;
    } else if (std.ascii.eqlIgnoreCase(name, "exited-bg")) {
        t.exited_bg = color;
    } else if (std.ascii.eqlIgnoreCase(name, "exited-fg")) {
        t.exited_fg = color;
    } else return error.UnknownThemeColor;
}

fn stripComment(s: []const u8) []const u8 {
    // Comments occupy their own line; this keeps `#RRGGBB` theme colors usable.
    const t = trim(s);
    if (t.len != 0 and t[0] == '#') return "";
    return s;
}

fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, " \t\r");
}

fn parseKey(s: []const u8) !Key {
    var t = trim(s);
    var key = Key{ .code = 0 };

    while (true) {
        if (std.ascii.startsWithIgnoreCase(t, "ctrl-")) {
            if (key.ctrl) return error.BadKey;
            key.ctrl = true;
            t = t["ctrl-".len..];
        } else if (std.ascii.startsWithIgnoreCase(t, "alt-")) {
            if (key.alt) return error.BadKey;
            key.alt = true;
            t = t["alt-".len..];
        } else if (std.ascii.startsWithIgnoreCase(t, "c-")) {
            if (key.ctrl) return error.BadKey;
            key.ctrl = true;
            t = t[2..];
        } else if (std.ascii.startsWithIgnoreCase(t, "m-")) {
            if (key.alt) return error.BadKey;
            key.alt = true;
            t = t[2..];
        } else {
            break;
        }
    }

    if (std.ascii.eqlIgnoreCase(t, "esc") or
        std.ascii.eqlIgnoreCase(t, "escape"))
    {
        key.code = 0x1b;
        return key;
    }

    if (std.ascii.eqlIgnoreCase(t, "alt")) {
        if (key.alt or key.ctrl) return error.BadKey;
        key.alt = true;
        return key;
    }

    if (t.len == 1) {
        key.code = std.ascii.toLower(t[0]);
        return key;
    }

    return error.BadKey;
}

fn parseAction(s: []const u8) !Action {
    var buf: [32]u8 = undefined;
    if (s.len > buf.len) return error.BadAction;
    const lower = std.ascii.lowerString(&buf, s);
    return std.meta.stringToEnum(Action, lower) orelse error.BadAction;
}

