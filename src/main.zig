const std = @import("std");
const builtin = @import("builtin");
const session = @import("session.zig");
const log = @import("log.zig");

pub const std_options: std.Options = .{
    .logFn = log.logFn,
};

pub const panic = std.debug.FullPanic(panicHandler);

fn panicHandler(msg: []const u8, first_trace_addr: ?usize) noreturn {
    @import("winapi.zig").restoreHostEmergency();
    std.debug.defaultPanic(msg, first_trace_addr);
}

const version = "0.1.0";

const help_text =
    \\winsess - Windows terminal multiplexer (ConPTY)
    \\
    \\Usage: winsess [options]
    \\
    \\Options:
    \\  -h, --help          Show this help
    \\  -V, --version       Show version
    \\      --check-config  Load the key config, report it, and exit
    \\
    \\Config search order:
    \\  %APPDATA%\winsess\keys.conf
    \\  %LOCALAPPDATA%\winsess\keys.conf
    \\  <exe_dir>\keys.conf
    \\  <exe_dir>\defaultkeys.conf
    \\  built-in defaults
    \\
    \\Prefix defaults to ctrl-a. Press prefix then q to quit.
    \\
;

pub fn main(init: std.process.Init) !void {
    if (builtin.os.tag != .windows) @compileError("winsess is Windows-only (ConPTY)");

    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, init.gpa);
    defer args.deinit();
    _ = args.next(); // program name

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "-h") or std.mem.eql(u8, arg, "--help")) {
            log.writeOut(help_text);
            return;
        }
        if (std.mem.eql(u8, arg, "-V") or std.mem.eql(u8, arg, "--version")) {
            log.writeOut("winsess " ++ version ++ "\n");
            return;
        }
        if (std.mem.eql(u8, arg, "--check-config")) {
            var cfg = try @import("config.zig").load(init.gpa, init.io);
            defer cfg.deinit();

            var buf: [512]u8 = undefined;
            const src = cfg.loaded_from orelse "built-in defaults";
            const msg = try std.fmt.bufPrint(
                &buf,
                "config: {s}\nbinds: {d}\nshell: {s}\nui: status={s} borders={s} labels={s}\nlog: %LOCALAPPDATA%\\winsess\\winsess.log\n",
                .{ src, cfg.bindings.items.len, cfg.shell, @tagName(cfg.ui.status), @tagName(cfg.ui.borders), @tagName(cfg.ui.labels) },
            );
            log.writeOut(msg);
            return;
        }
        log.writeOut("winsess: unknown option; see --help\n");
        std.process.exit(2);
    }

    var sess = try session.Session.create(init.gpa, init.io);
    defer sess.destroy();

    try sess.run();
}
