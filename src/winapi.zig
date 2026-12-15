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
pub const CREATE_SUSPENDED: windows.DWORD = 0x00000004;
pub const HANDLE_FLAG_INHERIT: windows.DWORD = 0x00000001;
const GENERIC_READ: windows.DWORD = 0x80000000;
const GENERIC_WRITE: windows.DWORD = 0x40000000;
const FILE_SHARE_READ: windows.DWORD = 1;
const FILE_SHARE_WRITE: windows.DWORD = 2;
const OPEN_EXISTING: windows.DWORD = 3;
pub const JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE: windows.DWORD = 0x00002000;
pub const JOB_OBJECT_EXTENDED_LIMIT_INFORMATION: windows.DWORD = 9;

pub const JOBOBJECT_BASIC_LIMIT_INFORMATION = extern struct {
    PerProcessUserTimeLimit: i64,
    PerJobUserTimeLimit: i64,
    LimitFlags: windows.DWORD,
    MinimumWorkingSetSize: usize,
    MaximumWorkingSetSize: usize,
    ActiveProcessLimit: windows.DWORD,
    Affinity: usize,
    PriorityClass: windows.DWORD,
    SchedulingClass: windows.DWORD,
};

pub const IO_COUNTERS = extern struct {
    ReadOperationCount: u64,
    WriteOperationCount: u64,
    OtherOperationCount: u64,
    ReadTransferCount: u64,
    WriteTransferCount: u64,
    OtherTransferCount: u64,
};

pub const JOBOBJECT_EXTENDED_LIMIT_INFORMATION = extern struct {
    BasicLimitInformation: JOBOBJECT_BASIC_LIMIT_INFORMATION,
    IoInfo: IO_COUNTERS,
    ProcessMemoryLimit: usize,
    JobMemoryLimit: usize,
    PeakProcessMemoryUsed: usize,
    PeakJobMemoryUsed: usize,
};

pub const ENABLE_PROCESSED_INPUT: windows.DWORD = 0x0001;
pub const ENABLE_LINE_INPUT: windows.DWORD = 0x0002;
pub const ENABLE_ECHO_INPUT: windows.DWORD = 0x0004;
pub const ENABLE_WINDOW_INPUT: windows.DWORD = 0x0008;
pub const ENABLE_QUICK_EDIT_MODE: windows.DWORD = 0x0040;
pub const ENABLE_EXTENDED_FLAGS: windows.DWORD = 0x0080;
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

pub const MOUSE_EVENT_RECORD = extern struct {
    dwMousePosition: COORD,
    dwButtonState: windows.DWORD,
    dwControlKeyState: windows.DWORD,
    dwEventFlags: windows.DWORD,
};

pub const FOCUS_EVENT_RECORD = extern struct {
    bSetFocus: windows.BOOL,
};

pub const MOUSE_EVENT: windows.WORD = 0x0002;
pub const FOCUS_EVENT: windows.WORD = 0x0010;

pub const MOUSE_MOVED: windows.DWORD = 0x0001;
pub const DOUBLE_CLICK: windows.DWORD = 0x0002;
pub const MOUSE_WHEELED: windows.DWORD = 0x0004;
pub const MOUSE_HWHEELED: windows.DWORD = 0x0008;

pub const FROM_LEFT_1ST_BUTTON_PRESSED: windows.DWORD = 0x0001;
pub const RIGHTMOST_BUTTON_PRESSED: windows.DWORD = 0x0002;
pub const FROM_LEFT_2ND_BUTTON_PRESSED: windows.DWORD = 0x0004;

pub const INPUT_RECORD = extern struct {
    EventType: windows.WORD,
    Event: extern union {
        KeyEvent: KEY_EVENT_RECORD,
        MouseEvent: MOUSE_EVENT_RECORD,
        WindowBufferSizeEvent: WINDOW_BUFFER_SIZE_RECORD,
        FocusEvent: FOCUS_EVENT_RECORD,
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

pub extern "kernel32" fn CreateFileW(
    lpFileName: [*:0]const u16,
    dwDesiredAccess: windows.DWORD,
    dwShareMode: windows.DWORD,
    lpSecurityAttributes: ?*anyopaque,
    dwCreationDisposition: windows.DWORD,
    dwFlagsAndAttributes: windows.DWORD,
    hTemplateFile: ?windows.HANDLE,
) callconv(.winapi) ?windows.HANDLE;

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

pub extern "kernel32" fn WriteConsoleW(
    hConsoleOutput: windows.HANDLE,
    lpBuffer: [*]const u16,
    nNumberOfCharsToWrite: windows.DWORD,
    lpNumberOfCharsWritten: *windows.DWORD,
    lpReserved: ?*anyopaque,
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

pub extern "kernel32" fn GetConsoleTitleW(
    buf: [*]u16,
    size: windows.DWORD,
) callconv(.winapi) windows.DWORD;

pub extern "kernel32" fn SetConsoleTitleW(
    title: [*:0]const u16,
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

pub extern "kernel32" fn GetExitCodeProcess(
    process: windows.HANDLE,
    exit_code: *windows.DWORD,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn CreateJobObjectW(
    attributes: ?*windows.SECURITY_ATTRIBUTES,
    name: ?[*:0]const u16,
) callconv(.winapi) ?windows.HANDLE;

pub extern "kernel32" fn AssignProcessToJobObject(
    job: windows.HANDLE,
    process: windows.HANDLE,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn SetInformationJobObject(
    job: windows.HANDLE,
    class: windows.DWORD,
    info: *anyopaque,
    len: windows.DWORD,
) callconv(.winapi) windows.BOOL;

pub extern "kernel32" fn ResumeThread(
    thread: windows.HANDLE,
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

pub extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;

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
    job: ?windows.HANDLE = null,
    alive: bool = true,
    pc_closed: bool = false,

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
        // STARTF_USESTDHANDLES with null std handles: otherwise the child
        // inherits the parent's (possibly piped) stdio and bypasses the
        // pseudoconsole.
        si.StartupInfo.dwFlags = 0x00000100; // STARTF_USESTDHANDLES

        // Keep descendants in a job so they die with the pane.
        var job: ?windows.HANDLE = CreateJobObjectW(null, null);
        if (job) |j| {
            var limits = std.mem.zeroes(JOBOBJECT_EXTENDED_LIMIT_INFORMATION);
            limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
            if (!winOk(SetInformationJobObject(
                j,
                JOB_OBJECT_EXTENDED_LIMIT_INFORMATION,
                &limits,
                @sizeOf(JOBOBJECT_EXTENDED_LIMIT_INFORMATION),
            ))) {
                _ = CloseHandle(j);
                job = null;
            }
        }

        var pi: windows.PROCESS.INFORMATION = undefined;

        if (!winOk(CreateProcessW(
            null,
            cmd_w.ptr,
            null,
            null,
            FALSE,
            EXTENDED_STARTUPINFO_PRESENT | CREATE_SUSPENDED,
            null,
            null,
            &si.StartupInfo,
            &pi,
        ))) {
            if (job) |j| _ = CloseHandle(j);
            return error.CreateProcessFailed;
        }

        if (job) |j| {
            if (!winOk(AssignProcessToJobObject(j, pi.hProcess))) {
                _ = CloseHandle(j);
                job = null;
            }
        }

        if (ResumeThread(pi.hThread) == std.math.maxInt(windows.DWORD)) {
            _ = TerminateProcess(pi.hProcess, 1);
            _ = CloseHandle(pi.hProcess);
            _ = CloseHandle(pi.hThread);
            if (job) |j| _ = CloseHandle(j);
            return error.ResumeThreadFailed;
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
            .job = job,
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

        var off: usize = 0;
        while (off < bytes.len) {
            var n: windows.DWORD = 0;
            if (!winOk(WriteFile(
                self.in_write,
                bytes.ptr + off,
                @intCast(bytes.len - off),
                &n,
                null,
            )) or n == 0) return;
            off += n;
        }
    }

    pub fn hasExited(self: *Pty) bool {
        if (!self.alive) return true;
        return WaitForSingleObject(self.pi.hProcess, 0) == WAIT_OBJECT_0;
    }

    pub fn exitCode(self: *Pty) windows.DWORD {
        var code: windows.DWORD = 0;
        if (!winOk(GetExitCodeProcess(self.pi.hProcess, &code))) return 0;
        return code;
    }

    /// Blocking read. Returns 0 at EOF (writer closed) or on error.
    pub fn readBlocking(self: *Pty, buf: []u8) usize {
        if (buf.len == 0) return 0;

        var got: windows.DWORD = 0;
        if (!winOk(ReadFile(
            self.out_read,
            buf.ptr,
            @intCast(buf.len),
            &got,
            null,
        ))) {
            return 0;
        }
        return got;
    }

    /// Close the pseudoconsole, which closes the output writer and lets a
    /// blocked reader observe EOF. Safe to call more than once.
    pub fn closePseudoConsole(self: *Pty) void {
        if (!self.pc_closed) {
            ClosePseudoConsole(self.hpc);
            self.pc_closed = true;
        }
    }

    /// Stop the root process and its job so a blocked reader can drain and exit.
    pub fn terminate(self: *Pty) void {
        if (self.alive) {
            _ = TerminateProcess(self.pi.hProcess, 1);
            self.alive = false;
        }
        if (self.job) |j| {
            _ = CloseHandle(j);
            self.job = null;
        }
    }

    pub fn deinit(self: *Pty) void {
        if (self.alive) {
            _ = TerminateProcess(self.pi.hProcess, 1);
            self.alive = false;
        }

        // Closing the job kills any descendants started in the pane.
        if (self.job) |j| {
            _ = CloseHandle(j);
            self.job = null;
        }

        self.closePseudoConsole();
        _ = CloseHandle(self.in_write);
        _ = CloseHandle(self.out_read);
        _ = CloseHandle(self.pi.hProcess);
        _ = CloseHandle(self.pi.hThread);

        DeleteProcThreadAttributeList(self.attr.ptr);
        self.gpa.free(self.attr);
    }
};

/// Console output handle used by host writes and size queries. Usually the
/// process stdout, but a session can override it with CONOUT$ when stdout is
/// redirected (notably when running inside a pseudoconsole).
var host_output: ?windows.HANDLE = null;
/// Cached GetConsoleMode result for the current host handle (probed once;
/// a handle's type cannot change at runtime). Reset by setHostOutput.
var host_is_console: bool = false;
var host_is_console_for: ?windows.HANDLE = null;

pub fn setHostOutput(h: ?windows.HANDLE) void {
    host_output = h;
    host_is_console_for = null;
    host_is_console = false;
}

pub fn hostOut() ?windows.HANDLE {
    if (host_output) |h| return h;
    return GetStdHandle(STD_OUTPUT_HANDLE);
}

pub fn openConsole(name: []const u8) ?windows.HANDLE {
    var buf: [32]u16 = undefined;
    const len = std.unicode.utf8ToUtf16Le(buf[0 .. buf.len - 1], name) catch return null;
    buf[len] = 0;
    return CreateFileW(
        @ptrCast(&buf),
        GENERIC_READ | GENERIC_WRITE,
        FILE_SHARE_READ | FILE_SHARE_WRITE,
        null,
        OPEN_EXISTING,
        0,
        null,
    );
}

pub fn consoleSize() COORD {
    const h = hostOut() orelse {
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

pub const WindowRect = struct {
    left: i16 = 0,
    top: i16 = 0,
    cols: u16 = 80,
    rows: u16 = 24,
};

/// Visible console window origin (for translating mouse coordinates) and size.
pub fn consoleWindow() WindowRect {
    const h = hostOut() orelse return .{};
    var info: CONSOLE_SCREEN_BUFFER_INFO = undefined;
    if (!winOk(GetConsoleScreenBufferInfo(h, &info))) return .{};
    return .{
        .left = info.srWindow.Left,
        .top = info.srWindow.Top,
        .cols = @intCast(@max(info.srWindow.Right - info.srWindow.Left + 1, 0)),
        .rows = @intCast(@max(info.srWindow.Bottom - info.srWindow.Top + 1, 0)),
    };
}

fn writeConsoleUtf16(h: windows.HANDLE, text: []const u16) void {
    var off: usize = 0;
    while (off < text.len) {
        var n: windows.DWORD = 0;
        if (!winOk(WriteConsoleW(
            h,
            text.ptr + off,
            @intCast(text.len - off),
            &n,
            null,
        )) or n == 0) return;
        off += n;
    }
}

/// Writes UTF-8 to the host. Console handles get UTF-16 through WriteConsoleW
/// so non-ASCII text is independent of the console code page; redirected
/// handles get plain UTF-8 bytes.
pub fn writeHost(bytes: []const u8) void {
    if (bytes.len == 0) return;

    const h = hostOut() orelse return;

    if (host_is_console_for == null or host_is_console_for.? != h) {
        var mode: windows.DWORD = 0;
        host_is_console = winOk(GetConsoleMode(h, &mode));
        host_is_console_for = h;
    }
    if (!host_is_console) {
        var off: usize = 0;
        while (off < bytes.len) {
            var n: windows.DWORD = 0;
            if (!winOk(WriteFile(
                h,
                bytes.ptr + off,
                @intCast(bytes.len - off),
                &n,
                null,
            )) or n == 0) return;
            off += n;
        }
        return;
    }

    var wide: [2048]u16 = undefined;
    var wlen: usize = 0;
    var i: usize = 0;
    while (i < bytes.len) {
        var cp: u21 = 0xfffd;
        var step: usize = 1;
        if (bytes[i] < 0x80) {
            // ASCII fast path (the overwhelming majority of frame bytes).
            cp = bytes[i];
        } else {
            const seq_len = std.unicode.utf8ByteSequenceLength(bytes[i]) catch 1;
            if (i + seq_len <= bytes.len) {
                if (std.unicode.utf8Decode(bytes[i .. i + seq_len])) |decoded| {
                    cp = decoded;
                    step = seq_len;
                } else |_| {}
            }
        }
        const need: usize = if (cp >= 0x10000) 2 else 1;
        if (wlen + need > wide.len) {
            writeConsoleUtf16(h, wide[0..wlen]);
            wlen = 0;
        }
        if (cp >= 0x10000) {
            const v = cp - 0x10000;
            wide[wlen] = @intCast(0xd800 + (v >> 10));
            wide[wlen + 1] = @intCast(0xdc00 + (v & 0x3ff));
            wlen += 2;
        } else {
            wide[wlen] = @intCast(cp);
            wlen += 1;
        }
        i += step;
    }
    if (wlen != 0) writeConsoleUtf16(h, wide[0..wlen]);
}

/// Best-effort terminal reset for panic/abnormal-exit paths. Does not rely on
/// any session state because the panic may happen at any point.
pub fn restoreHostEmergency() void {
    writeHost("\x1b[0m\x1b[?25h\x1b[0 q\x1b[?7h\x1b[?1004l\x1b[?2004l\x1b[?1000l\x1b[?1002l\x1b[?1003l\x1b[?1006l\x1b[?2026l\x1b[?1049l");
}

pub fn getConsoleTitle(gpa: std.mem.Allocator) ?[]u8 {
    var buf: [1024]u16 = undefined;
    const n = GetConsoleTitleW(&buf, buf.len);
    if (n == 0 or n >= buf.len) return null;
    return std.unicode.utf16LeToUtf8Alloc(gpa, buf[0..n]) catch null;
}

pub fn setConsoleTitle(gpa: std.mem.Allocator, title: []const u8) void {
    const title_w = std.unicode.utf8ToUtf16LeAllocZ(gpa, title) catch return;
    defer gpa.free(title_w);
    _ = SetConsoleTitleW(title_w.ptr);
}
