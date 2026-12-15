//! Minimal file logger used instead of stderr, which would corrupt the TUI.
const std = @import("std");
const windows = std.os.windows;
const winapi = @import("winapi.zig");

extern "kernel32" fn GetEnvironmentVariableW(name: [*:0]const u16, buf: ?[*]u16, size: u32) callconv(.winapi) u32;
extern "kernel32" fn CreateDirectoryW(path: [*:0]const u16, sa: ?*anyopaque) callconv(.winapi) windows.BOOL;
extern "kernel32" fn CreateFileW(name: [*:0]const u16, access: u32, share: u32, sa: ?*anyopaque, disp: u32, flags: u32, tmpl: ?*anyopaque) callconv(.winapi) usize;
extern "kernel32" fn WriteFile(h: windows.HANDLE, buf: [*]const u8, len: u32, written: *u32, overlapped: ?*anyopaque) callconv(.winapi) windows.BOOL;

const SYSTEMTIME = extern struct {
    wYear: u16,
    wMonth: u16,
    wDayOfWeek: u16,
    wDay: u16,
    wHour: u16,
    wMinute: u16,
    wSecond: u16,
    wMilliseconds: u16,
};
extern "kernel32" fn GetLocalTime(t: *SYSTEMTIME) callconv(.winapi) void;

/// Cached log handle: 0 = uninitialized, 1 = initializing, INVALID_HANDLE =
/// unavailable, otherwise the open append handle (kept for process lifetime).
var log_handle: std.atomic.Value(usize) = .init(0);

fn cachedLogHandle() ?windows.HANDLE {
    var cur = log_handle.load(.acquire);
    if (cur == 0) {
        // One thread initializes; others spin briefly (init is a few syscalls).
        if (log_handle.cmpxchgStrong(0, 1, .acq_rel, .acquire) == null) {
            var path_buf: [640]u16 = undefined;
            const path_z = logPath(&path_buf) orelse {
                log_handle.store(INVALID_HANDLE, .release);
                return null;
            };
            const raw = CreateFileW(
                path_z,
                FILE_APPEND_DATA,
                FILE_SHARE_READ_WRITE,
                null,
                OPEN_ALWAYS,
                FILE_ATTRIBUTE_NORMAL,
                null,
            );
            const stored: usize = if (raw == INVALID_HANDLE or raw == 0) INVALID_HANDLE else raw;
            log_handle.store(stored, .release);
            cur = stored;
        } else {
            while (cur == 1) {
                std.Thread.yield() catch {};
                cur = log_handle.load(.acquire);
            }
        }
    }
    if (cur == INVALID_HANDLE or cur == 1 or cur == 0) return null;
    return @ptrFromInt(cur);
}

const FILE_APPEND_DATA: u32 = 0x0004;
const FILE_SHARE_READ_WRITE: u32 = 0x0003;
const OPEN_ALWAYS: u32 = 4;
const FILE_ATTRIBUTE_NORMAL: u32 = 0x80;
const INVALID_HANDLE: usize = std.math.maxInt(usize);

fn logPath(buf: []u16) ?[*:0]const u16 {
    var base: [512]u16 = undefined;
    const n = GetEnvironmentVariableW(
        std.unicode.utf8ToUtf16LeStringLiteral("LOCALAPPDATA"),
        &base,
        base.len,
    );
    if (n == 0 or n >= base.len) return null;

    const suffix = std.unicode.utf8ToUtf16LeStringLiteral("\\winsess");
    if (n + suffix.len + 1 > buf.len) return null;
    @memcpy(buf[0..n], base[0..n]);
    @memcpy(buf[n..][0..suffix.len], suffix);
    const dir_len = n + suffix.len;
    buf[dir_len] = 0;
    _ = CreateDirectoryW(@ptrCast(buf.ptr), null);

    const file_suffix = std.unicode.utf8ToUtf16LeStringLiteral("\\winsess.log");
    if (dir_len + file_suffix.len + 1 > buf.len) return null;
    @memcpy(buf[dir_len..][0..file_suffix.len], file_suffix);
    const total = dir_len + file_suffix.len;
    buf[total] = 0;
    return @ptrCast(buf.ptr);
}

/// Plain stdout output for CLI modes (never used once the TUI takes over).
pub fn writeOut(bytes: []const u8) void {
    winapi.writeHost(bytes);
}

pub fn logFn(
    comptime message_level: std.log.Level,
    comptime scope: @TypeOf(.enum_literal),
    comptime format: []const u8,
    args: anytype,
) void {
    const h = cachedLogHandle() orelse return;

    var body_buf: [1024]u8 = undefined;
    const body = std.fmt.bufPrint(&body_buf, format, args) catch "<log message too long>";

    var t: SYSTEMTIME = undefined;
    GetLocalTime(&t);
    const level = switch (message_level) {
        .err => "error",
        .warn => "warn",
        .info => "info",
        .debug => "debug",
    };

    var line_buf: [1400]u8 = undefined;
    const line = if (scope == .default)
        std.fmt.bufPrint(
            &line_buf,
            "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2} [{s}] {s}\n",
            .{ t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond, level, body },
        ) catch return
    else
        std.fmt.bufPrint(
            &line_buf,
            "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2} [{s}] ({s}) {s}\n",
            .{ t.wYear, t.wMonth, t.wDay, t.wHour, t.wMinute, t.wSecond, level, @tagName(scope), body },
        ) catch return;

    var off: usize = 0;
    while (off < line.len) {
        var written: u32 = 0;
        if (!winapi.winOk(WriteFile(h, line.ptr + off, @intCast(line.len - off), &written, null)) or written == 0) break;
        off += written;
    }
}
