const std = @import("std");
const builtin = @import("builtin");
const session = @import("session.zig");

pub fn main(init: std.process.Init) !void {
    if (builtin.os.tag != .windows) @compileError("winsess is Windows-only (ConPTY)");

    var sess = try session.Session.create(init.gpa, init.io);
    defer sess.destroy();

    try sess.run();
}
