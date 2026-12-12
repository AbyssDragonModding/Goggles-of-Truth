# goggles::launcher_window (row 110, src/launcher_window.zig): the splash launcher

File: `src/launcher_window.c3`, with `src/ui/launcher_splash.xml` (the splash screen's content, Raven XML) and
`src/ui/GogglesRandoAppIcon.png` (the window icon), both embedded and copied unchanged from the Zig reference. The
program `goggles_launcher` for every release with the window: a small splash screen that shows launcher_flow's steps
(check, download with a progress bar, install), then opens the randomizer and closes. Without Raven (no Vulkan
driver) the same flow runs without a splash screen.

## ELM (AGENTS.md section 4)
| Part | Where |
|---|---|
| Model | `launcher_splash_model::SplashModel` |
| Message | `launcher_splash_model::SplashMessage`, posted by the flow's worker thread through `SplashMailbox` |
| Update | `launcher_splash_model::update_splash` (pure), applied by `SplashProgram.apply_waiting_messages` |
| View | `view_splash(model, widgets)`: the model into the XML's widgets (found by Name) |

A Raven timer on the UI thread (every 0.03 s) drains the mailbox, updates, views, and once the flow has finished starts
the close timer (`SplashProgram.close_timer_is_due`), which quits with the model's exit code.

## Building
`c3c build launcher` (Debug, `build/debug/goggles_launcher[.exe]`) and `c3c build launcher-release` (O3,
`build/release/`), as Zig's build used launcher_window.zig for `zig build launcher` wherever Raven has a library.
Their `sources-override` lists what the launcher needs (core, formats, game, logic, platform, settings, version.c3,
the launcher files, launcher_splash_model.c3, launcher_window.c3, ui/themes.c3 and ui/wallpaper.c3) and keep Raven.
The feature `GOGGLES_SPLASH_LAUNCHER` turns on `main` (a `@feat` section at the end of the file), so the randomizer's
program and `c3c test` never have a second `main`. `main` is `@winmain`: on Windows a GUI program without a console
window (Zig: subsystem windows). Raven's library (`raven.dll`, `libraven.so`, `libraven.dylib`) must sit next to the
program, as for the window.

The console launcher (src/launcher.c3, for the command-line only releases where Raven has no library) moved to
`c3c build launcher-console` / `launcher-console-release` (same settings as before, only renamed).

## Name mapping (Zig -> C3)
| Zig | C3 |
|---|---|
| `splash_xml`, `app_icon_png` (`@embedFile`) | `SPLASH_XML`, `APP_ICON_PNG` (`$embed`, private) |
| `splash_width`, `splash_height` | `SPLASH_WIDTH`, `SPLASH_HEIGHT` |
| `SplashWidgets{status, detail, version_label, progress}`, `.find(root) ?SplashWidgets` | same fields; `find_splash_widgets(Widget root) -> SplashWidgets?` (NOT_FOUND) |
| `viewSplash(model, widgets)` | `view_splash(SplashModel*, SplashWidgets)` |
| `line.cStr() catch ""` | `label_text(String line, usz capacity)`: "" when the FixedString was full |
| `FixedString(64).fmt("version {s}", ...)` | `version_label_text(alloc::Allocator, String installed_version)` |
| `SplashMailbox{allocator, io, mutex, messages}` | `SplashMailbox{Mutex lock; List{SplashMessage} messages}`; `init(allocator)` (a `void?`: a system mutex can fail to be made), `free()` |
| `.post`, `.takeAll(out)`, `.reporter()` | `.post`, `.take_all(List{SplashMessage}*)`, `.reporter()` |
| `FlowJob{gpa, io, options, launcher_path, app_folder}` | `FlowJob{allocator, options, launcher_path, app_folder, system, make_window_command}`; `real_flow_job(...)` fills in the real system calls |
| `runFlowOnWorker(job, mailbox)` | `run_flow_on_worker(FlowJob*, SplashMailbox*)` |
| main's fold without a splash screen | `model_after(SplashMessage[]) -> SplashModel` |
| `SplashProgram{model, widgets, mailbox, pending, allocator, close_timer_started}`, `.onTick`, `.onClose` | `SplashProgram` (`init`, `free`, `apply_waiting_messages`, `close_timer_is_due`); the Raven callbacks `on_splash_tick`, `on_splash_close` (private) |
| `main(init) u8` | `main` (feature only) -> `run_splash_launcher(String[] all_arguments) -> char` |
| `savedThemeIndex(gpa, io, app_folder)` | `saved_theme_index(String app_folder) -> usz` |
| `themeIndexFromSettingsText(arena, text)` | `theme_index_from_settings_text(String text) -> usz` |
| `user_settings_file_name` | `USER_SETTINGS_FILE_NAME` |
| `SplashWindow{window, widgets, wallpaper_texture: ?Texture}`, `openSplashWindow` | `SplashWindow` (`wallpaper_texture` is `INVALID_ID` for none), `open_splash_window(options, themes::Theme) -> SplashWindow?` |
| `std.process.executablePathAlloc` | `launcher::own_executable_path` (src/launcher.c3) |

## Differences from Zig
- The worker takes its system calls from `FlowJob` (`run_update_using`, `start_window_using`) so the tests can run a
  whole flow with fakes; `real_flow_job` gives Zig's real ones.
- Zig dropped a message it had no memory for (`append catch {}`); C3's allocators stop the program instead.
- The mailbox's mutex is made in `init`; if the system can't make one, the launcher exits with 1 (Zig's std.Io.Mutex
  needed no setup).
- The icon's pixels go to Raven straight from `image_decode` and back with `pixels_free` (Zig copied them first).
- `main` is `@winmain`; C3's WinMain makes `main`'s arguments from WinMain's command line, which has no program
  name, so CommandLineToArgvW took the first option for it and dropped it. On Windows `main` reads the whole command
  line again (GetCommandLineW, CommandLineToArgvW, WTF-8 as Zig's arguments).
- The worker thread opens its own `@pool_init` (C3 makes scratch memory only on the main thread).
- user_settings.toml is read whole and ignored from 4 MiB on, as Zig's `readFileAlloc(.limited(4 MiB))`.

## Parity
`test/launcher_window_test.c3` against `test/launcher_window_zig_values.c3`, written by the Zig reference's own
launcher_window.zig (its mailbox, runFlowOnWorker and theme lookup copied word for word without Raven, on the
reference's launcher_flow.zig with fake updater/elevation modules; harness `launcher_window-parity-harness.zig` and
`launcher_window-parity-setup.py` in the session notes): 21 user_settings.toml texts, 10 version labels (the 64-byte
edge), 18 label texts (the 320-byte edge, a character across the cut), 9 mailbox scripts (downloads replacing the one
still waiting), and 15 whole flows (window started or missing, check-only, install-only, offline, bad release, failed
install, the debug guard, three simulations): every message and exit code identical. The tests never open Raven.
By hand: the Debug `goggles_launcher.exe` (with raven.dll next to it) exits 2 for `--fast` and shows the splash
screen through a whole `--simulate --no-launch`, closing itself with exit code 0.
