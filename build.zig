const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const sdk = b.option([]const u8, "macos-sdk", "macOS SDK root for explicit macOS deployment targets");
    const clap = bundle(b, target, optimize, sdk, false);
    const vst3 = bundle(b, target, optimize, sdk, true);

    const preview = b.addExecutable(.{
        .name = "grain-preview",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/preview.zig"),
            .target = b.graph.host,
            .optimize = optimize,
        }),
    });
    const preview_run = b.addRunArtifact(preview);
    const screen = preview_run.addOutputFileArg("Grain.bmp");
    preview_run.addPassthruArgs();
    b.step("preview", "Render the editor to zig-out/Grain.bmp with an optional tab number (0-8). Add the word live to show it playing").dependOn(&b.addInstallFile(screen, "Grain.bmp").step);

    const test_step = b.step("test", "Test CLAP and VST3 processing");
    for ([_]*std.Build.Module{ clap, vst3 }) |module| {
        const tests = b.addTest(.{ .root_module = module });
        test_step.dependOn(&b.addRunArtifact(tests).step);
    }
}

fn bundle(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode, sdk: ?[]const u8, comptime vst: bool) *std.Build.Module {
    const plugin = b.createModule(.{
        .root_source_file = b.path(if (vst) "src/vst3.zig" else "src/clap_entry.zig"),
        .target = target,
        .optimize = optimize,
    });
    const lib = b.addLibrary(.{ .name = if (vst) "GrainVST3" else "Grain", .linkage = .dynamic, .root_module = plugin });
    const os = target.result.os.tag;
    const dir = if (vst) "Grain.vst3" else "Grain.clap";
    const step = b.step(if (vst) "vst3" else "clap", "Build " ++ dir);
    b.getInstallStep().dependOn(step);
    const binary = if (os == .macos) dir ++ "/Contents/MacOS/Grain" else if (!vst) dir else switch (os) {
        .windows => if (target.result.cpu.arch == .aarch64) dir ++ "/Contents/arm64-win/Grain.vst3" else dir ++ "/Contents/x86_64-win/Grain.vst3",
        .linux => b.fmt(dir ++ "/Contents/{s}-linux/Grain.so", .{@tagName(target.result.cpu.arch)}),
        else => dir ++ "/Grain.so",
    };
    const install = b.addInstallFile(lib.getEmittedBin(), binary);
    if (vst) {
        const license = b.addInstallFile(b.path("docs/VST3-LICENSE.txt"), dir ++ "/Contents/Resources/VST3-LICENSE.txt");
        install.step.dependOn(&license.step);
    }
    if (vst or os == .macos) {
        const fonts = b.addInstallFile(b.path("docs/FONT-LICENSE.txt"), dir ++ "/Contents/Resources/FONT-LICENSE.txt");
        install.step.dependOn(&fonts.step);
    }
    if (os == .macos) {
        if (sdk) |root| {
            plugin.addFrameworkPath(.{ .cwd_relative = b.pathJoin(&.{ root, "System/Library/Frameworks" }) });
            plugin.addLibraryPath(.{ .cwd_relative = b.pathJoin(&.{ root, "usr/lib" }) });
        }
        plugin.linkFramework("AppKit", .{});
        plugin.linkFramework("AudioToolbox", .{});
        plugin.linkFramework("CoreFoundation", .{});
        plugin.linkFramework("Foundation", .{});
        plugin.linkFramework("CoreGraphics", .{});
        plugin.linkSystemLibrary("objc", .{});
        const plist = b.addInstallFile(b.path(if (vst) "VST3.plist" else "Info.plist"), dir ++ "/Contents/Info.plist");
        install.step.dependOn(&plist.step);
    }
    if (os == .macos and @import("builtin").os.tag == .macos) {
        const sign = b.addSystemCommand(&.{ "/usr/bin/codesign", "--force", "--sign", "-", "--timestamp=none" });
        sign.addDirectoryArg(.{ .relative = .{ .base = .install_prefix, .sub_path = dir } });
        sign.step.dependOn(&install.step);
        step.dependOn(&sign.step);
    } else step.dependOn(&install.step);
    return plugin;
}
