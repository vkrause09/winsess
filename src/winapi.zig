//! ConPTY + console helpers. CreatePseudoConsole is not in Zig std (0.17.x).
const std = @import("std");
const windows = std.os.windows;

pub const FALSE: windows.BOOL = @enumFromInt(0);
pub const TRUE: windows.BOOL = @enumFromInt(1);

pub fn winOk(b: windows.BOOL) bool {
    return @intFromEnum(b) != 0;
}

pub const HPCON = *anyopaque;
pub const HRESULT = i32;
pub const COORD = extern struct {
    X: i16,
    Y: i16,
};

pub const PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE: usize = 0x00020016;
pub const EXTENDED_STARTUPINFO_PRESENT: windows.DWORD = 0x00080000;
pub const HANDLE_FLAG_INHERIT: windows.DWORD = 0x00000001;

pub const ENABLE_PROCESSED_INPUT: windows.DWORD = 0x0001;
pub const ENABLE_LINE_INPUT: windows.DWORD = 0x0002;
pub const ENABLE_ECHO_INPUT: windows.DWORD = 0x0004;
pub const ENABLE_WINDOW_INPUT: windows.DWORD = 0x0008;
pub const ENABLE_VIRTUAL_TERMINAL_INPUT: windows.DWORD = 0x0200;

pub const ENABLE_PROCESSED_OUTPUT: windows.DWORD = 0x0001;
pub const ENABLE_WRAP_AT_EOL_OUTPUT: windows.DWORD = 0x0002;
pub const ENABLE_VIRTUAL_TERMINAL_PROCESSING: windows.DWORD = 0x0004;

pub const KEY_EVENT: windows.WORD = 0x0001;
pub const WINDOW_BUFFER_SIZE_EVENT: windows.WORD = 0x0004;

pub const STARTUPINFOEXW = extern struct {
    StartupInfo: windows.STARTUPINFOW,
    lpAttributeList: ?*anyopaque,
};

pub const SMALL_RECT = extern struct {
    Left: i16,
    Top: i16,
    Right: i16,
    Bottom: i16,
};

pub const CONSOLE_SCREEN_BUFFER_INFO = extern struct {
    dwSize: COORD,
    dwCursorPosition: COORD,
    wAttributes: windows.WORD,
    srWindow: SMALL_RECT,
    dwMaximumWindowSize: COORD,
};

pub const KEY_EVENT_RECORD = extern struct {
    bKeyDown: windows.BOOL,
    wRepeatCount: windows.WORD,
    wVirtualKeyCode: windows.WORD,
    wVirtualScanCode: windows.WORD,
    uChar: extern union {
        UnicodeChar: u16,
        AsciiChar: u8,
    },
    dwControlKeyState: windows.DWORD,
};

pub const WINDOW_BUFFER_SIZE_RECORD = extern struct {
    dwSize: COORD,
};

pub const INPUT_RECORD = extern struct {
    EventType: windows.WORD,
    Event: extern union {
        KeyEvent: KEY_EVENT_RECORD,
        WindowBufferSizeEvent: WINDOW_BUFFER_SIZE_RECORD,
        _pad: [16]u8,
    },
};

pub extern "kernel32" fn CreatePseudoConsole(
    size: COORD,
    hInput: windows.HANDLE,
    hOutput: windows.HANDLE,
    dwFlags: windows.DWORD,
    phPC: *HPCON,
) callconv(.winapi) HRESULT;

pub extern "kernel32" fn ResizePseudoConsole(
    hPC: HPCON,
    size: COORD,
) callconv(.winapi) HRESULT;

pub extern "kernel32" fn ClosePseudoConsole(
    hPC: HPCON,
) callconv(.winapi) void;

pub extern "kernel32" fn CreatePipe(
    hReadPipe: *windows.HANDLE,
    hWritePipe: *windows.HANDLE,
    lpPipeAttributes: ?*windows.SECURITY_ATTRIBUTES,
    nSize: windows.DWORD,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn SetHandleInformation(
    hObject: windows.HANDLE,
    dwMask: windows.DWORD,
    dwFlags: windows.DWORD,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn InitializeProcThreadAttributeList(
    lpAttributeList: ?*anyopaque,
    dwAttributeCount: windows.DWORD,
    dwFlags: windows.DWORD,
    lpSize: *usize,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn UpdateProcThreadAttribute(
    lpAttributeList: *anyopaque,
    dwFlags: windows.DWORD,
    Attribute: usize,
    lpValue: *anyopaque,
    cbSize: usize,
    lpPreviousValue: ?*anyopaque,
    lpReturnSize: ?*usize,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn DeleteProcThreadAttributeList(
    lpAttributeList: *anyopaque,
) callconv(.winapi) void;

pub extern "kernel32" fn CreateProcessW(
    lpApplicationName: ?[*:0]const u16,
    lpCommandLine: ?[*:0]u16,
    lpProcessAttributes: ?*windows.SECURITY_ATTRIBUTES,
    lpThreadAttributes: ?*windows.SECURITY_ATTRIBUTES,
    bInheritHandles: windows.BOOL,
    dwCreationFlags: windows.DWORD,
    lpEnvironment: ?*anyopaque,
    lpCurrentDirectory: ?[*:0]const u16,
    lpStartupInfo: *windows.STARTUPINFOW,
    lpProcessInformation: *windows.PROCESS.INFORMATION,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn PeekNamedPipe(
    hNamedPipe: windows.HANDLE,
    lpBuffer: ?*anyopaque,
    nBufferSize: windows.DWORD,
    lpBytesRead: ?*windows.DWORD,
    lpTotalBytesAvail: ?*windows.DWORD,
    lpBytesLeftThisMessage: ?*windows.DWORD,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn ReadFile(
    hFile: windows.HANDLE,
    lpBuffer: [*]u8,
    nNumberOfBytesToRead: windows.DWORD,
    lpNumberOfBytesRead: *windows.DWORD,
    lpOverlapped: ?*anyopaque,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn WriteFile(
    hFile: windows.HANDLE,
    lpBuffer: [*]const u8,
    nNumberOfBytesToWrite: windows.DWORD,
    lpNumberOfBytesWritten: *windows.DWORD,
    lpOverlapped: ?*anyopaque,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn GetConsoleMode(
    h: windows.HANDLE,
    m: *windows.DWORD,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn SetConsoleMode(
    h: windows.HANDLE,
    m: windows.DWORD,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn GetStdHandle(
    n: windows.DWORD,
) callconv(.winapi) ?windows.HANDLE;

pub extern "kernel32" fn GetConsoleScreenBufferInfo(
    h: windows.HANDLE,
    info: *CONSOLE_SCREEN_BUFFER_INFO,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn PeekConsoleInputW(
    h: windows.HANDLE,
    buf: [*]INPUT_RECORD,
    len: windows.DWORD,
    nread: *windows.DWORD,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn ReadConsoleInputW(
    h: windows.HANDLE,
    buf: [*]INPUT_RECORD,
    len: windows.DWORD,
    nread: *windows.DWORD,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn WaitForSingleObject(
    h: windows.HANDLE,
    ms: windows.DWORD,
) callconv(.winapi) windows.DWORD;

pub extern "kernel32" fn CloseHandle(
    h: windows.HANDLE,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn TerminateProcess(
    h: windows.HANDLE,
    code: windows.UINT,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn Sleep(
    ms: windows.DWORD,
) callconv(.winapi) void;

pub const STD_INPUT_HANDLE: windows.DWORD =
    std.math.maxInt(windows.DWORD) - 10 + 1;

pub const STD_OUTPUT_HANDLE: windows.DWORD =
    std.math.maxInt(windows.DWORD) - 11 + 1;

pub const WAIT_OBJECT_0: windows.DWORD = 0;
pub const WAIT_TIMEOUT: windows.DWORD = 0x00000102;

pub const Pty = struct {
    hpc: HPCON,
    in_write: windows.HANDLE,
    out_read: windows.HANDLE,
    attr: []u8,
    gpa: std.mem.Allocator,
    pi: windows.PROCESS.INFORMATION,
    alive: bool = true,

    pub fn spawn(
        gpa: std.mem.Allocator,
        cols: i16,
        rows: i16,
        cmdline: []const u8,
    ) !Pty {
        var sa = windows.SECURITY_ATTRIBUTES{
            .nLength = @sizeOf(windows.SECURITY_ATTRIBUTES),
            .lpSecurityDescriptor = null,
            .bInheritHandle = TRUE,
        };

        var in_r: windows.HANDLE = undefined;
        var in_w: windows.HANDLE = undefined;

        if (!winOk(CreatePipe(&in_r, &in_w, &sa, 0))) {
            return error.CreatePipeFailed;
        }

        errdefer {
            _ = CloseHandle(in_r);
            _ = CloseHandle(in_w);
        }

        if (!winOk(SetHandleInformation(in_w, HANDLE_FLAG_INHERIT, 0))) {
            return error.SetHandleInfo;
        }

        var out_r: windows.HANDLE = undefined;
        var out_w: windows.HANDLE = undefined;

        if (!winOk(CreatePipe(&out_r, &out_w, &sa, 0))) {
            return error.CreatePipeFailed;
        }

        errdefer {
            _ = CloseHandle(out_r);
            _ = CloseHandle(out_w);
        }

        if (!winOk(SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0))) {
            return error.SetHandleInfo;
        }

        var hpc: HPCON = undefined;

        if (CreatePseudoConsole(
            .{ .X = cols, .Y = rows },
            in_r,
            out_w,
            0,
            &hpc,
        ) < 0) {
            return error.CreatePseudoConsoleFailed;
        }

        errdefer ClosePseudoConsole(hpc);

        var need: usize = 0;
        _ = InitializeProcThreadAttributeList(null, 1, 0, &need);

        const attr = try gpa.alloc(u8, need);
        errdefer gpa.free(attr);

        if (!winOk(InitializeProcThreadAttributeList(
            attr.ptr,
            1,
            0,
            &need,
        ))) {
            return error.InitAttrList;
        }

        errdefer DeleteProcThreadAttributeList(attr.ptr);

        if (!winOk(UpdateProcThreadAttribute(
            attr.ptr,
            0,
            PROC_THREAD_ATTRIBUTE_PSEUDOCONSOLE,
            hpc,
            @sizeOf(HPCON),
            null,
            null,
        ))) {
            return error.UpdateAttr;
        }

        const cmd_w = try std.unicode.utf8ToUtf16LeAllocZ(gpa, cmdline);
        defer gpa.free(cmd_w);

        var si: STARTUPINFOEXW = std.mem.zeroes(STARTUPINFOEXW);
        si.StartupInfo.cb = @sizeOf(STARTUPINFOEXW);
        si.lpAttributeList = attr.ptr;

        var pi: windows.PROCESS.INFORMATION = undefined;

        if (!winOk(CreateProcessW(
            null,
            cmd_w.ptr,
            null,
            null,
            FALSE,
            EXTENDED_STARTUPINFO_PRESENT,
            null,
            null,
            &si.StartupInfo,
            &pi,
        ))) {
            return error.CreateProcessFailed;
        }

        _ = CloseHandle(in_r);
        _ = CloseHandle(out_w);

        return .{
            .hpc = hpc,
            .in_write = in_w,
            .out_read = out_r,
            .attr = attr,
            .gpa = gpa,
            .pi = pi,
        };
    }

    pub fn resize(self: *Pty, cols: i16, rows: i16) void {
        _ = ResizePseudoConsole(
            self.hpc,
            .{ .X = cols, .Y = rows },
        );
    }

    pub fn write(self: *Pty, bytes: []const u8) void {
        if (!self.alive or bytes.len == 0) return;

        var n: windows.DWORD = 0;
        _ = WriteFile(
            self.in_write,
            bytes.ptr,
            @intCast(bytes.len),
            &n,
            null,
        );
    }

    pub fn readAvail(self: *Pty, buf: []u8) usize {
        if (!self.alive or buf.len == 0) return 0;

        var avail: windows.DWORD = 0;

        if (!winOk(PeekNamedPipe(
            self.out_read,
            null,
            0,
            null,
            &avail,
            null,
        )) or avail == 0) {
            return 0;
        }

        var got: windows.DWORD = 0;
        const want: windows.DWORD = @intCast(@min(buf.len, avail));

        if (!winOk(ReadFile(
            self.out_read,
            buf.ptr,
            want,
            &got,
            null,
        ))) {
            return 0;
        }

        return got;
    }

    pub fn deinit(self: *Pty) void {
        if (self.alive) {
            _ = TerminateProcess(self.pi.hProcess, 1);
            _ = CloseHandle(self.pi.hProcess);
            _ = CloseHandle(self.pi.hThread);
            self.alive = false;
        }

        ClosePseudoConsole(self.hpc);
        _ = CloseHandle(self.in_write);
        _ = CloseHandle(self.out_read);

        DeleteProcThreadAttributeList(self.attr.ptr);
        self.gpa.free(self.attr);
    }
};

pub fn consoleSize() COORD {
    const h = GetStdHandle(STD_OUTPUT_HANDLE) orelse {
        return .{ .X = 80, .Y = 24 };
    };

    var info: CONSOLE_SCREEN_BUFFER_INFO = undefined;

    if (!winOk(GetConsoleScreenBufferInfo(h, &info))) {
        return .{ .X = 80, .Y = 24 };
    }

    return .{
        .X = info.srWindow.Right - info.srWindow.Left + 1,
        .Y = info.srWindow.Bottom - info.srWindow.Top + 1,
    };
}

pub fn writeHost(bytes: []const u8) void {
    if (bytes.len == 0) return;

    const h = GetStdHandle(STD_OUTPUT_HANDLE) orelse return;

    var n: windows.DWORD = 0;
    _ = WriteFile(
        h,
        bytes.ptr,
        @intCast(bytes.len),
        &n,
        null,
    );
}
