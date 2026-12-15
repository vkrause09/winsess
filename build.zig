const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    // Lightweight by default: ReleaseSmall (.small) unless explicitly
    // overridden (e.g. `zig build -Doptimize=Debug` for debugging).
    const optimize = b.option(std.builtin.Optimize, "optimize", "Prioritize performance, safety, or binary size") orelse .small;

    const root = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .strip = optimize != .debug,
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

    // Install the starter config beside the binary so it is found on first run.
    b.getInstallStep().dependOn(
        &b.addInstallFile(b.path("defaultkeys.conf"), "bin/defaultkeys.conf").step,
    );

    const test_module = b.createModule(.{
        .root_source_file = b.path("src/tests.zig"),
        .target = target,
        .optimize = optimize,
    });
    const tests = b.addTest(.{ .root_module = test_module });
    const run_tests = b.addRunArtifact(tests);
    b.step("test", "Run unit tests").dependOn(&run_tests.step);
}
