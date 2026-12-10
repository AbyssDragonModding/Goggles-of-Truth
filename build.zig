//! Build script for the Goggles of Truth Randomizer.
//!
//!   zig build                         a debug build of the window and the command-line tool in zig-out/<system>,
//!                                     with the Raven library beside them (the window has the Test Seeds tab)
//!   zig build --release               a release build (ReleaseFast), as the GitHub builds are made
//!                                     (-Doptimize=ReleaseFast); no Test Seeds tab
//!   zig build cli                     the command-line tool only (no window, no Raven needed)
//!   zig build launcher                the launcher only (goggles_launcher: updates from GitHub, starts the window)
//!   zig build run-launcher -- ARGS    build and start the launcher (e.g. -- --check-only --pretend-version 0.8.0)
//!   zig build run                     build and start the window
//!   zig build test                    unit tests of the engine (no game files needed)
//!   zig build overlay                 the in-game checklist overlay only (Windows: zig-out/windows/overlay)
//!   zig build -Dtarget=x86_64-linux   cross-compile (x86_64/aarch64 for windows, linux and macos; the window needs a
//!                                     prebuilt Raven library, so aarch64 windows/linux get the command-line tool only)
//!
//! One folder per system: zig-out/windows, zig-out/linux, zig-out/macos (Intel) and zig-out/macos-aarch64 (Apple
//! Silicon), so builds for several systems can share one zig-out. Ship a folder as it is: the program finds the
//! Raven library next to itself.
//!
//! The engine (src/engine.zig: formats, world scan, logic, generator) has no Raven dependency, so the command-line
//! tool and the tests build for every target. zstd is compiled from vendor/zstd (C) for the target, so the program
//! has no runtime dependency other than the Raven shared library the window needs.

const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    // A plain `zig build` makes a debug build: local builds are debug builds (asked for by the project's owner,
    // 2026-11-26; they have the window's Test Seeds tab). The released programs are release builds: the GitHub
    // workflow builds with -Doptimize=ReleaseFast. `--release` (= fast), `--release=safe` / `--release=small` choose
    // those modes.
    const optimize: std.lang.Optimize = b.option(
        std.lang.Optimize,
        "optimize",
        "Debug (the default), ReleaseSafe, ReleaseFast or ReleaseSmall",
    ) orelse switch (b.graph.release_mode) {
        .off => .debug,
        .any, .fast => .fast,
        .safe => .safe,
        .small => .small,
    };
    const t = target.result;

    // Release builds are the ones shipped: without debug information, which holds the source paths of the machine
    // that built them (the folder of this project and of Zig). Debug builds keep it for stack traces.
    const strip = b.option(bool, "strip", "Leave debug information out of the programs (default: on for release builds)") orelse
        (optimize != .debug);

    // ---- the engine: everything except the window
    const engine = engineModule(b, target, optimize);

    // ---- command-line tool (headless: generate, check, scan, vanilla test)
    const cli = b.addExecutable(.{
        .name = "goggles_cli",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/cli.zig"),
            .target = target,
            .optimize = optimize,
            .strip = strip,
            .imports = &.{.{ .name = "engine", .module = engine }},
        }),
    });
    // one folder per system, so cross-compiled builds don't overwrite each other
    const os_dir = if (t.cpu.arch == .x86_64) @tagName(t.os.tag) else b.fmt("{s}-{s}", .{ @tagName(t.os.tag), @tagName(t.cpu.arch) });
    const install_cli = b.addInstallArtifact(cli, .{
        .dest_dir = .{ .override = .{ .custom = os_dir } },
    });
    b.getInstallStep().dependOn(&install_cli.step);
    const cli_step = b.step("cli", "Build only the command-line tool");
    cli_step.dependOn(&install_cli.step);

    // ---- the launcher's tests (src/launcher_flow.zig, the console front-end, the updater and elevation). The
    // launcher program itself is made with the window below (addLauncher): a splash screen where Raven has a
    // library, the console elsewhere.
    const launcher_test_module = launcherModule(b, target, optimize, strip, "src/launcher.zig", null);
    // `-Dconsole=true`: on Windows, the window and the splash launcher open a console too (debug prints)
    const console = b.option(bool, "console", "Windows: open a console window next to the randomizer window (for debugging)") orelse false;

    // ---- the window (needs the prebuilt Raven library for the *target*, not the host)
    const raven_lib = ravenLibraryFor(t);
    if (raven_lib) |lib| {
        // The window links the prebuilt Raven library, so it uses the ABI that library was built for; the
        // command-line tool stays as asked.
        // - Linux: Zig's default target is musl, but Raven is built against glibc (it loads libX11 and the Vulkan
        //   driver of the system), so the window is always a glibc program (a static musl CLI runs on any Linux).
        // - Windows: raven.lib is a MinGW (GNU) import library, which the MSVC ABI can't link ("raven.dll: bad file
        //   type"): with -Dtarget=x86_64-windows-msvc only the CLI was built. The window is always a GNU-ABI program.
        const window_needs_gnu_abi = (t.os.tag == .linux and t.abi.isMusl()) or (t.os.tag == .windows and t.abi != .gnu);
        const window_target = if (window_needs_gnu_abi) blk: {
            var query = target.query;
            query.abi = .gnu;
            break :blk b.resolveTargetQuery(query);
        } else target;
        const window_engine = if (window_target.result.abi == t.abi) engine else engineModule(b, window_target, optimize);
        const string = b.dependency("string", .{ .target = window_target, .optimize = optimize });

        // No `lib-dir` is given to the Raven package: it would also write that folder (a path on this machine) into
        // the program as a library search path. The program is linked against vendor/Raven/lib here instead, and
        // finds the library next to itself when it runs.
        const raven = b.dependency("raven", .{ .target = window_target, .optimize = optimize });
        const exe = b.addExecutable(.{
            .name = "goggles_of_truth_rando",
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/main.zig"),
                .target = window_target,
                .optimize = optimize,
                .strip = strip,
                .imports = &.{
                    .{ .name = "engine", .module = window_engine },
                    .{ .name = "raven", .module = raven.module("raven") },
                    .{ .name = "string", .module = string.module("string") },
                },
            }),
        });
        exe.root_module.addLibraryPath(b.path(lib.dir));

        exe.root_module.omit_frame_pointer = false;
        exe.root_module.strip = false;

        // On Windows the window is a GUI program: it opens without a console window, in debug builds too.
        // -Dconsole=true gives it one (to see debug prints and stack traces while working on it).
        if (t.os.tag == .windows) exe.subsystem = if (console) .console else .windows;
        // The .exe's own icon (Explorer, shortcuts, the task bar). Zig compiles the .rc itself, so this works when
        // cross-compiling too. Linux and macOS programs have no icon of their own: the window sets it when it opens.
        if (t.os.tag == .windows) exe.root_module.addWin32ResourceFile(.{ .file = b.path("src/ui/app.rc") });
        // Linux and macOS look for the library next to the program; Windows always looks there first.
        switch (t.os.tag) {
            .linux => exe.root_module.addRPathSpecial("$ORIGIN"),
            .macos => exe.root_module.addRPathSpecial("@executable_path"),
            else => {},
        }

        // On macOS the window is an app bundle (the Dock and Finder show its icon, and it opens with a double
        // click): the program and the Raven library in Contents/MacOS, the icon in Contents/Resources. Elsewhere
        // the program sits in the system's folder.
        const exe_dir = if (t.os.tag == .macos) b.fmt("{s}/{s}.app/Contents/MacOS", .{ os_dir, app_name }) else os_dir;
        const install_step = b.addInstallArtifact(exe, .{
            .dest_dir = .{ .override = .{ .custom = exe_dir } },
        });

        // the shared library goes next to the program, under the name the program asks for when it starts
        const copy_lib = b.addInstallFileWithDir(
            b.path(b.pathJoin(&.{ lib.dir, lib.runtime_file })),
            .{ .custom = exe_dir },
            lib.runtime_name,
        );

        b.getInstallStep().dependOn(&install_step.step);
        b.getInstallStep().dependOn(&copy_lib.step);

        if (t.os.tag == .macos) {
            const contents = b.fmt("{s}/{s}.app/Contents", .{ os_dir, app_name });
            const plist = b.addWriteFiles().add("Info.plist", infoPlist(b, exe.name));
            const install_plist = b.addInstallFileWithDir(plist, .{ .custom = contents }, "Info.plist");
            const install_icon = b.addInstallFileWithDir(
                b.path("src/ui/GogglesRandoAppIcon.icns"),
                .{ .custom = b.fmt("{s}/Resources", .{contents}) },
                "AppIcon.icns",
            );
            b.getInstallStep().dependOn(&install_plist.step);
            b.getInstallStep().dependOn(&install_icon.step);
        }

        const run_cmd = b.addRunArtifact(exe);
        run_cmd.step.dependOn(b.getInstallStep());
        run_cmd.addPassthruArgs();
        const run_step = b.step("run", "Build and start the randomizer window");
        run_step.dependOn(&run_cmd.step);

        // the launcher with its splash screen (src/launcher_window.zig): Raven, linked like the window
        const launcher_module = launcherModule(b, window_target, optimize, strip, "src/launcher_window.zig", raven.module("raven"));
        launcher_module.addLibraryPath(b.path(lib.dir));
        switch (t.os.tag) {
            .linux => launcher_module.addRPathSpecial("$ORIGIN"),
            // on macOS the launcher sits next to the .app; the Raven library is inside it
            .macos => launcher_module.addRPathSpecial(b.fmt("@executable_path/{s}.app/Contents/MacOS", .{app_name})),
            else => {},
        }
        addLauncher(b, launcher_module, os_dir, if (t.os.tag == .windows and !console) .windows else null);
    } else {
        std.log.warn("no prebuilt Raven library for {s}-{s}: only the command-line tool and the console launcher are built", .{
            @tagName(t.cpu.arch), @tagName(t.os.tag),
        });
        // the console launcher (src/launcher.zig): the same steps as lines of text
        addLauncher(b, launcherModule(b, target, optimize, strip, "src/launcher.zig", null), os_dir, null);
    }

    // ---- the in-game checklist overlay (Longshot and Triforce; src/platform/overlayinstall.zig says how it loads).
    // Windows: always x86_64-windows-gnu (the games are x64 programs; an aarch64 Windows build carries the x64
    // overlay, as the games run emulated there). Linux: the target's x86_64 or aarch64, with glibc. Not macOS:
    // neither game runs there.
    const overlay_system_supported = t.os.tag == .windows or (t.os.tag == .linux and (t.cpu.arch == .x86_64 or t.cpu.arch == .aarch64));
    if (overlay_system_supported) addGameOverlay(b, target, optimize, strip, os_dir);

    // ---- tests of the engine
    const tests = b.addTest(.{ .root_module = engine });
    const run_tests = b.addRunArtifact(tests);
    const test_step = b.step("test", "Run the engine's, the launcher's and the overlay's unit tests");
    test_step.dependOn(&run_tests.step);
    const launcher_tests = b.addTest(.{ .root_module = launcher_test_module });
    test_step.dependOn(&b.addRunArtifact(launcher_tests).step);
    // the overlay's model (pure Zig: no Vulkan, no ImGui), on the host
    const overlay_model_tests = b.addTest(.{ .root_module = overlayModelModule(b, target, optimize, engine) });
    test_step.dependOn(&b.addRunArtifact(overlay_model_tests).step);
}

/// The overlay's Zig part (src/overlay/overlay_library.zig: its model and the C functions the view calls).
fn overlayModelModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.OptimizeMode, engine: *std.Build.Module) *std.Build.Module {
    const string = b.dependency("string", .{ .target = target, .optimize = optimize });
    return b.createModule(.{
        .root_source_file = b.path("src/overlay/overlay_library.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "engine", .module = engine },
            .{ .name = "string", .module = string.module("string") },
        },
    });
}

/// The overlay's files in zig-out/<system>/overlay, which "Install to game" copies (src/platform/overlayinstall.zig):
///   Windows (always x86_64: both games are x64 programs)
///     winmm.dll                    the loader (src/overlay/platform/windows/winmm_proxy.zig, Zig, no C library)
///     goggles_overlay.dll          the Vulkan layer and the overlay
///     goggles_overlay_layer.json   the layer's manifest for the Vulkan loader
///   Linux (x86_64 or aarch64, as the target; glibc, as the games use)
///     libgoggles_overlay.so        the Vulkan layer and the overlay (its manifest is written by the installer, which
///                                  knows where the library goes)
/// The layer and the overlay: Zig model (src/overlay/overlay_library.zig) + C++ view, layer and the system's input
/// (src/overlay/platform/<system>), Dear ImGui 1.93.0 docking (vendor/imgui) and the Vulkan headers 1.4.357
/// (vendor/Vulkan-Headers).
fn addGameOverlay(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.OptimizeMode, strip: bool, os_dir: []const u8) void {
    const is_windows = target.result.os.tag == .windows;
    const overlay_target = if (is_windows)
        b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .os_tag = .windows, .abi = .gnu })
    else
        b.resolveTargetQuery(.{ .cpu_arch = target.result.cpu.arch, .os_tag = .linux, .abi = .gnu });
    const overlay_dir = b.fmt("{s}/overlay", .{os_dir});
    const overlay_step = b.step("overlay", "Build only the in-game checklist overlay (Longshot and Triforce; Windows x64, Linux)");

    const overlay_engine = engineModule(b, overlay_target, optimize);
    const overlay_model = overlayModelModule(b, overlay_target, optimize, overlay_engine);
    overlay_model.strip = strip;
    overlay_model.link_libcpp = true;
    const overlay = b.addLibrary(.{ .name = "goggles_overlay", .linkage = .dynamic, .root_module = overlay_model });
    overlay_model.addIncludePath(b.path("vendor/imgui"));
    overlay_model.addIncludePath(b.path("vendor/Vulkan-Headers/include"));
    overlay_model.addIncludePath(b.path("src/overlay"));
    // no Vulkan function is called directly: every call goes down the layer chain through the next layer's
    // GetProcAddr (a direct call would go back through the loader into this layer)
    overlay_model.addCMacro("VK_NO_PROTOTYPES", "1");
    overlay_model.addCMacro("IMGUI_IMPL_VULKAN_NO_PROTOTYPES", "1");
    overlay_model.addCMacro("IMGUI_DISABLE_DEMO_WINDOWS", "1");
    // src/overlay/overlay_imconfig.h: a failed ImGui check is logged, never closes the game
    overlay_model.addCMacro("IMGUI_USER_CONFIG", "\"overlay_imconfig.h\"");
    // the game owns the controller: ImGui reads only the mouse and keyboard
    overlay_model.addCMacro("IMGUI_IMPL_WIN32_DISABLE_GAMEPAD", "1");
    // Hidden symbols: Longshot has its own (other) Dear ImGui inside. On Linux a library's exported symbols can be
    // bound to the program's copies of the same name, so only the layer's vk* entry points (and the Zig model's
    // goggles_overlay_* functions) are visible outside the library.
    const cpp_flags: []const []const u8 = &.{ "-std=c++17", "-fno-exceptions", "-fvisibility=hidden", "-fvisibility-inlines-hidden" };
    overlay_model.addCSourceFiles(.{
        .root = b.path("vendor/imgui"),
        .files = &.{
            "imgui.cpp",
            "imgui_draw.cpp",
            "imgui_tables.cpp",
            "imgui_widgets.cpp",
            "backends/imgui_impl_vulkan.cpp",
        },
        .flags = cpp_flags,
    });
    overlay_model.addCSourceFiles(.{
        .root = b.path("src/overlay"),
        .files = &.{ "vulkan_layer.cpp", "overlay_view.cpp" },
        .flags = cpp_flags,
    });

    var installs: std.ArrayList(*std.Build.Step) = .empty;
    if (is_windows) {
        overlay_model.addCSourceFiles(.{ .root = b.path("vendor/imgui"), .files = &.{"backends/imgui_impl_win32.cpp"}, .flags = cpp_flags });
        overlay_model.addCSourceFiles(.{ .root = b.path("src/overlay"), .files = &.{"platform/windows/win32_input.cpp"}, .flags = cpp_flags });
        for ([_][]const u8{ "user32", "gdi32", "imm32", "dwmapi" }) |system_library| overlay_model.linkSystemLibrary(system_library, .{});
        const loader = b.addLibrary(.{
            .name = "winmm",
            .linkage = .dynamic,
            .root_module = b.createModule(.{
                .root_source_file = b.path("src/overlay/platform/windows/winmm_proxy.zig"),
                .target = overlay_target,
                .optimize = optimize,
                .strip = strip,
            }),
        });
        installs.append(b.allocator, &b.addInstallFileWithDir(loader.getEmittedBin(), .{ .custom = overlay_dir }, "winmm.dll").step) catch @panic("OOM");
        installs.append(b.allocator, &b.addInstallFileWithDir(overlay.getEmittedBin(), .{ .custom = overlay_dir }, "goggles_overlay.dll").step) catch @panic("OOM");
        installs.append(b.allocator, &b.addInstallFileWithDir(b.path("src/overlay/goggles_overlay_layer.json"), .{ .custom = overlay_dir }, "goggles_overlay_layer.json").step) catch @panic("OOM");
    } else {
        // X11 is opened at run time (dlopen of libxcb.so.1): no X11 headers or libraries at build time
        // xcb_input.cpp is the X11 half (and picks the half per window), wayland_input.cpp the native Wayland one;
        // libwayland-client and libxkbcommon are opened at run time too (dlopen)
        overlay_model.addCSourceFiles(.{ .root = b.path("src/overlay"), .files = &.{ "platform/linux/xcb_input.cpp", "platform/linux/wayland_input.cpp" }, .flags = cpp_flags });
        overlay_model.linkSystemLibrary("dl", .{});
        overlay_model.linkSystemLibrary("pthread", .{});
        // Only the layer's entry points leave the library: -fvisibility=hidden covers our C++, but the C++ runtime Zig
        // links in (operator new/delete...) and the debug build's sanitizer handlers would be exported too, and could
        // be bound to the game's own copies of the same names.
        const exported_symbols = b.addWriteFiles().add("goggles_overlay.map",
            \\{
            \\  global:
            \\    vkNegotiateLoaderLayerInterfaceVersion;
            \\    vkGetInstanceProcAddr;
            \\    vkGetDeviceProcAddr;
            \\    goggles_overlay_*;
            \\  local: *;
            \\};
            \\
        );
        overlay.setVersionScript(exported_symbols);
        installs.append(b.allocator, &b.addInstallFileWithDir(overlay.getEmittedBin(), .{ .custom = overlay_dir }, "libgoggles_overlay.so").step) catch @panic("OOM");
    }
    for (installs.items) |install| {
        b.getInstallStep().dependOn(install);
        overlay_step.dependOn(install);
    }
}

/// The launcher's module: `root` is src/launcher_window.zig (the splash screen, with `raven`) or src/launcher.zig
/// (the console, without). No engine: it only needs the updater and the platform modules, so it stays small.
fn launcherModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.OptimizeMode, strip: bool, root: []const u8, raven: ?*std.Build.Module) *std.Build.Module {
    const string = b.dependency("string", .{ .target = target, .optimize = optimize });
    const module = b.createModule(.{
        .root_source_file = b.path(root),
        .target = target,
        .optimize = optimize,
        .strip = strip,
        .imports = &.{.{ .name = "string", .module = string.module("string") }},
    });
    if (raven) |raven_module| module.addImport("raven", raven_module);
    // Windows: ShellExecuteExW ("runas", the administrator prompt) is in shell32
    if (target.result.os.tag == .windows) module.linkSystemLibrary("shell32", .{});
    return module;
}

/// goggles_launcher next to goggles_cli (on macOS next to the .app), and the `launcher` / `run-launcher` steps.
/// `subsystem`: .windows for the splash launcher on Windows (no console window).
fn addLauncher(b: *std.Build, module: *std.Build.Module, os_dir: []const u8, subsystem: ?std.zig.Subsystem) void {
    const launcher = b.addExecutable(.{ .name = "goggles_launcher", .root_module = module });
    if (subsystem) |s| launcher.subsystem = s;
    if (module.resolved_target.?.result.os.tag == .windows) module.addWin32ResourceFile(.{ .file = b.path("src/ui/app.rc") });
    const install_launcher = b.addInstallArtifact(launcher, .{ .dest_dir = .{ .override = .{ .custom = os_dir } } });
    b.getInstallStep().dependOn(&install_launcher.step);
    const launcher_step = b.step("launcher", "Build only the launcher (updates the randomizer, then starts it)");
    launcher_step.dependOn(&install_launcher.step);
    const run_launcher = b.addRunArtifact(launcher);
    run_launcher.step.dependOn(b.getInstallStep());
    run_launcher.addPassthruArgs();
    const run_launcher_step = b.step("run-launcher", "Build everything and start the launcher (arguments after --)");
    run_launcher_step.dependOn(&run_launcher.step);
}

/// The engine module (src/engine.zig) for a target: zstd (C) compiled for it, and the string library.
fn engineModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.OptimizeMode) *std.Build.Module {
    const zstd = buildZstd(b, target, optimize);
    const string = b.dependency("string", .{ .target = target, .optimize = optimize });
    const engine = b.createModule(.{
        .root_source_file = b.path("src/engine.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    engine.addImport("string", string.module("string"));
    engine.addIncludePath(b.path("vendor/zstd/lib"));
    engine.linkLibrary(zstd);
    return engine;
}

/// The name of the macOS app bundle (and of the app in the Dock and Finder).
const app_name = version_info.name;
const version_info = @import("src/version.zig");

/// Info.plist of the macOS app bundle: which program in Contents/MacOS to start, its icon (Contents/Resources/
/// AppIcon.icns) and its version (the randomizer's, from src/version.zig).
fn infoPlist(b: *std.Build, executable: []const u8) []const u8 {
    return b.fmt(
        \\<?xml version="1.0" encoding="UTF-8"?>
        \\<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        \\<plist version="1.0">
        \\<dict>
        \\    <key>CFBundleDevelopmentRegion</key>
        \\    <string>en</string>
        \\    <key>CFBundleExecutable</key>
        \\    <string>{s}</string>
        \\    <key>CFBundleIconFile</key>
        \\    <string>AppIcon</string>
        \\    <key>CFBundleIdentifier</key>
        \\    <string>com.abyssdragonmodding.gogglesoftruthrando</string>
        \\    <key>CFBundleInfoDictionaryVersion</key>
        \\    <string>6.0</string>
        \\    <key>CFBundleName</key>
        \\    <string>{s}</string>
        \\    <key>CFBundleDisplayName</key>
        \\    <string>{s}</string>
        \\    <key>CFBundlePackageType</key>
        \\    <string>APPL</string>
        \\    <key>CFBundleShortVersionString</key>
        \\    <string>{s}</string>
        \\    <key>CFBundleVersion</key>
        \\    <string>{s}</string>
        \\    <key>NSHighResolutionCapable</key>
        \\    <true/>
        \\</dict>
        \\</plist>
        \\
    , .{ executable, app_name, app_name, version_info.version, version_info.version });
}

const RavenLibrary = struct {
    /// the folder linked against (`lib-dir` of the Raven package)
    dir: []const u8,
    /// the file in `dir` the program loads when it starts
    runtime_file: []const u8,
    /// the name it must have next to the program: the name the library gives itself, which the linker records in
    /// the program (Linux: its soname libraven.so.0; macOS: its install name @rpath/libraven.0.dylib)
    runtime_name: []const u8,
};

/// The prebuilt Raven library in vendor/Raven/lib for a target, or null when there is none.
fn ravenLibraryFor(t: std.Target) ?RavenLibrary {
    return switch (t.os.tag) {
        // links raven.lib (the import library), runs with raven.dll
        .windows => if (t.cpu.arch == .x86_64)
            RavenLibrary{ .dir = "vendor/Raven/lib/windows-x64", .runtime_file = "raven.dll", .runtime_name = "raven.dll" }
        else
            null,
        .linux => if (t.cpu.arch == .x86_64)
            RavenLibrary{ .dir = "vendor/Raven/lib/linux-x64", .runtime_file = "libraven.so", .runtime_name = "libraven.so.0" }
        else
            null,
        // a universal library (x86_64 and arm64 in one file), despite the folder's name
        .macos => if (t.cpu.arch == .x86_64 or t.cpu.arch == .aarch64)
            RavenLibrary{ .dir = "vendor/Raven/lib/macos-x64", .runtime_file = "libraven.dylib", .runtime_name = "libraven.0.dylib" }
        else
            null,
        else => null,
    };
}

/// zstd 1.5.7 (vendor/zstd, BSD licence) as a static library: compression and decompression with dictionaries.
/// The x86-64 assembly decoder is left out (ZSTD_DISABLE_ASM), so the same C builds for every target.
/// Built with ZSTD_MULTITHREAD (its own threads: Win32 on Windows, pthreads from libc elsewhere).
fn buildZstd(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.OptimizeMode) *std.Build.Step.Compile {
    const lib = b.addLibrary(.{
        .name = "zstd",
        .linkage = .static,
        .root_module = b.createModule(.{
            .target = target,
            // zstd is always built optimized: a debug zstd makes scanning the game many times slower
            .optimize = if (optimize == .debug) .fast else optimize,
            .link_libc = true,
        }),
    });
    lib.root_module.addIncludePath(b.path("vendor/zstd/lib"));
    lib.root_module.addCMacro("ZSTD_DISABLE_ASM", "1");
    lib.root_module.addCMacro("ZSTD_MULTITHREAD_SUPPORT_DEFAULT", "0");
    // the multithreaded compressor (zstdmt), for the few very large files (zstd.zig compressLarge)
    lib.root_module.addCMacro("ZSTD_MULTITHREAD", "1");
    lib.root_module.addCMacro("XXH_NAMESPACE", "ZSTD_");
    lib.root_module.addCSourceFiles(.{
        .root = b.path("vendor/zstd/lib"),
        .files = &.{
            "common/debug.c",
            "common/entropy_common.c",
            "common/error_private.c",
            "common/fse_decompress.c",
            "common/pool.c",
            "common/threading.c",
            "common/xxhash.c",
            "common/zstd_common.c",
            "compress/fse_compress.c",
            "compress/hist.c",
            "compress/huf_compress.c",
            "compress/zstd_compress.c",
            "compress/zstd_compress_literals.c",
            "compress/zstd_compress_sequences.c",
            "compress/zstd_compress_superblock.c",
            "compress/zstd_double_fast.c",
            "compress/zstd_fast.c",
            "compress/zstd_lazy.c",
            "compress/zstd_ldm.c",
            "compress/zstd_opt.c",
            "compress/zstd_preSplit.c",
            "compress/zstdmt_compress.c",
            "decompress/huf_decompress.c",
            "decompress/zstd_ddict.c",
            "decompress/zstd_decompress.c",
            "decompress/zstd_decompress_block.c",
        },
        .flags = &.{"-std=c99"},
    });
    return lib;
}
