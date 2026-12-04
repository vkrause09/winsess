const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const root = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
    });

    if (target.result.os.tag == .windows) {
        root.addWin32ResourceFile(.{
            .file = b.path("src/resources.rc"),
        });
    }

    const exe = b.addExecutable(.{
        .name = "winsess",
        .root_module = root,
    });


    b.installArtifact(exe);

    const run = b.addRunArtifact(exe);
    run.step.dependOn(b.getInstallStep());
    run.addPassthruArgs();
    b.step("run", "Run winsess").dependOn(&run.step);

    // Install a starter config next to the binary (optional convenience).
    b.getInstallStep().dependOn(
        &b.addInstallFile(b.path("defaultkeys.conf"), "defaultkeys.conf").step,
    );
}
