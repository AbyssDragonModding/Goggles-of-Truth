# app_icon.c3l

The icon Windows Explorer, shortcuts and the task bar show for the window program and the launchers
(`goggles_of_truth_rando.exe`, `goggles_launcher.exe`). Taken from the Zig build, which compiled `src/ui/app.rc`
itself (`addWin32ResourceFile`). c3c can't compile a `.rc`, so the compiled resource is kept here and its manifest
passes it to the linker on Windows only (Linux and macOS programs have no icon of their own: the window sets it
when it opens, from `src/ui/GogglesRandoAppIcon.png`).

- `GogglesRandoAppIcon.ico`: `src/ui/GogglesRandoAppIcon.png` at 16-256 px. Keep the two in step.
- `GogglesRandoAppIcon.icns`: the same icon for macOS, from the Zig build (`src/ui/GogglesRandoAppIcon.icns`).
  `scripts/build_release_macos.sh` puts it in the app bundle as `Contents/Resources/AppIcon.icns` (Finder and the
  Dock show it). Keep it in step with the `.png` too.
- `app_icon.rc`: the resource script.
- `linked-libs/windows-x64/app_icon.res`: the compiled resource. After changing the icon, make it again (LLVM's
  `llvm-rc`, or `rc.exe` from the Windows SDK), from this folder:

      llvm-rc /FO linked-libs/windows-x64/app_icon.res app_icon.rc

A program gets the icon by listing `app_icon` in its target's `dependencies` (project.json).
