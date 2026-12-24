# egui.c3l

A C3 port of [egui](https://github.com/emilk/egui), the immediate-mode GUI library, and of `eframe`, for desktop
and web. The API follows the Rust original as closely as C3 allows.

The layout follows the [eframe docs](https://docs.rs/eframe/latest/eframe/): `main` calls `eframe::run_native` with
an AppCreator (Rust's `Box::new(|cc| Ok(Box::new(MyEguiApp::new(cc))))`, here a lambda that calls `new_app`, the
plain-function form of `MyEguiApp::new`) and the app implements `eframe::App`. The whole app is one module in one
file:

```c3
module my_app;
import egui, eframe, eframe::native_options, std::io;

struct MyEguiApp (eframe::App)
{
    Allocator allocator;   // eframe owns the app; `on_exit` frees it
    int counter;
}

<*
 Create the app (Rust: `MyEguiApp::new(cc)`).
 Customize egui here with cc.egui_ctx; restore app state using cc.storage.
*>
fn MyEguiApp* new_app(Allocator allocator, eframe::CreationContext* cc)
    => alloc::new(allocator, MyEguiApp, { .allocator = allocator });

fn void MyEguiApp.ui(&self, Ui* ui, eframe::Frame* frame) @dynamic
{
    panel::central().show_inside(ui, fn (Ui* ui, void* data) {
        MyEguiApp* app = data;
        ui.heading("Hello World!");
        if (ui.button("Click me").clicked()) app.counter++;
        ui.labelf("Clicked %d times", app.counter);
    }, self);
}

fn void MyEguiApp.on_exit(&self, Context* ctx) @dynamic => alloc::free(self.allocator, self);

fn int main()
{
    eframe::NativeOptions native_options = native_options::default_();
    if (catch err = eframe::run_native("My egui App", native_options,
        fn eframe::App?(eframe::CreationContext* cc, void* user) => new_app(mem, cc)))
    {
        io::eprintfn("Error: %s", err);
        return 1;
    }
    return 0;
}
```

On the web the same app runs from a `WebHandle` holding an `eframe::WebRunner`, as in the docs' web usage: see
`examples/counter_web`. `examples/widget_gallery_web` runs the whole widget gallery in the browser the same way:
`examples/widget_gallery_web/serve.ps1` (or `serve.sh`) builds it, serves it and opens it in your browser on the Menus page.

## Modules

| Rust crate | C3 module | Contents |
|---|---|---|
| `emath` | `emath` | vectors, `Rect`, `Rangef`, `Rot2`, `Vec2b`, alignment, `RectAlign`, transforms, easing, `History`, `OrderedFloat`, GUI rounding |
| `ecolor` | `ecolor` | `Color32`, `Rgba`, `Hsva`, `HexColor` hex parsing/printing |
| `epaint` | `epaint`, `epaint::ttf` | shapes, tessellator, textures, fonts and text layout |
| `accesskit`, `accesskit_consumer` | `accesskit`, `accesskit_consumer` | the AccessKit schema (`Node`, `Role`, `Action`, `TreeUpdate`, `ActionRequest`, ...) and the consumer tree that platform adapters and egui_kittest read, with text ranges (`Position`, `TextRange`) and subtrees/grafts (`FullNodeId`); rmp_serde-compatible MessagePack for `TreeUpdate` / `ActionRequest` |
| `accesskit_windows` | `accesskit_windows` | the UI Automation platform adapter (`Adapter`, `SubclassingAdapter`, `QueuedEvents`, every UIA provider and control pattern of the crate, text ranges); egui_win32 windows use it through `Window.init_accesskit`, and eframe turns it on for its windows |
| `accesskit_unix`, `accesskit_atspi_common` | `accesskit_unix`, `accesskit_atspi_common` (src/accesskit_unix, Linux only) | the AT-SPI platform adapter over D-Bus (`Adapter`, bus discovery, `Socket.Embed`, the AT-SPI cache, the Accessible, Action, Application, Component, Document, EditableText, Hyperlink, Image, Selection, Text and Value interfaces, role and state mapping, events), on libdbus-1 loaded at run time from a worker thread; egui_x11 windows use it through `Window.init_accesskit`, and eframe turns it on for its windows |
| `accesskit_macos` | `accesskit_macos` (src/accesskit_macos, macOS only; its platform-independent logic also builds elsewhere with `-D ACCESSKIT_MACOS_LOGIC` for its tests) | the NSAccessibility platform adapter (`Adapter`, `SubclassingAdapter`, `QueuedEvents`, the runtime-created `NSAccessibilityElement` subclass of every node with all its attributes, actions and text methods (attributed strings included), role and subrole mapping, notifications from the event generator) on the Objective-C runtime, and the `accesskit_winit` glue (`WinitAdapter`); egui_cocoa windows install it before they are shown, and eframe turns it on for its windows. **Type-checked only, never run** |
| `egui` | `egui` | the full public API (see `docs/api_coverage.md`), including the AccessKit tree (`Context.enable_accesskit`, `PlatformOutput.accesskit_update`): `Context`, `Ui`/`UiBuilder`, `Response`, every widget (atoms, `RichText`, sliders, `RangeSlider`, `DragValue`, `TextEdit`, color pickers), containers (`Popup`, `Tooltip`, `Modal`, menus, `Window`, `Resize`, `Scene`, `ScrollArea`, panels, `Sides`, `Grid`), style and themes, input, drag and drop, plugins, image loading; plus C3 additions: the `Flex` and `CssGrid` layouts, the menu widgets (`Toolbar`, `CommandPalette`, `GridMenu`, `SegmentedControl`, `RadialMenu`) and the styling framework |
| `egui_extras` | `egui_extras` | tables, strips, date picker, syntax highlighting, image loaders (PNG, JPEG, WebP, GIF, SVG, BMP, TGA, file://, http://), SVG glyphs |
| `egui_plot` | `egui_plot` | plots: every item type, legends, axis hints, formatters, linked axes, box zoom |
| `egui_dock` | `egui_dock` | docking (egui_dock 0.23.0, MIT): `DockState{Tab}` with surfaces, floating windows, the binary `Tree` of split / leaf nodes and every tab operation, the `DockArea` widget (tab bars, close / add / collapse buttons, context menus, separators, dragging tabs between leaves and into / out of floating windows), `Style`, `Translations`, the `TabViewer{Tab}` interface, saving / loading the layout as text (`to_text` / `dock_state::from_text`), and an overlay mode (`DockArea.pointer_pass_through`) where empty dock space is transparent and leaves the pointer to the game, with an optional pass-through central node (`DockState.enable_central_node`, `DockArea.central_pass_through`) that stays transparent with tabs docked around it, and Dear ImGui-style multi-viewport floating windows that leave the root window as native viewports (`DockArea.windows_leave_bounds`) |
| `egui_graph` | `egui_graph` | node graphs (egui_graph 0.19.1, MIT): the `Graph` widget on a pannable, zoomable `Scene` (dot grid, auto-pan, snapping, snap-align with guides, selection rectangle, immutable mode), `Node` (framed nodes with input / output sockets, per-node flow, culling, socket layouts in rows, columns and grids), `Edge` (bezier, flow and step shapes, waypoints, selection and deletion) and in-progress edges, `View` and the graph memory, `align_nodes`, and the layered (Sugiyama) auto-layout with socket-aware ordering and edge routing (`layout`, `layout_routed`, `route_edges`) |
| `egui_webview` | `egui_webview` | web pages in egui (egui_webview 0.3.0, MIT OR Apache-2.0): the `WebView` widget and its `WebViews` registry, `WebViewInstance`, page events and status, the egui-styled page style, trust levels, `window.ipc` messages, the built-in error page; native engines: WebView2 on Windows (no SDK needed), WKWebView on macOS (type-checked only), WebKitGTK on Linux (loaded at run time); CEF (Chromium 158, loaded at run time, rendered off screen into an egui texture, with its download and install UI) on every native platform, chosen with `EGUI_WEBVIEW_BACKEND=cef` or `webview_instance::new_cef`. The web `<iframe>` backend is not ported |
| `eframe` | `eframe` | `App`, `AppCreator`/`CreationContext`, `NativeOptions` (with egui's `ViewportBuilder`), `run_native`/`create_native`/`run_ui_native`, `Frame`, `Storage` (persistence), `WebRunner`/`WebOptions` and the `web` helpers, icon PNGs, custom window frame |
| — | `egui_vulkan` | Vulkan renderer (default); custom Vulkan paint callbacks (`CallbackFn`) |
| `egui-wgpu` | `egui_wgpu` | WebGPU renderer (wgpu-native) |
| `egui_glow` | `egui_glow` | OpenGL renderer for older systems; custom GL paint callbacks (`CallbackFn`), `EguiGlow` on GLFW or SDL3 |
| `egui-winit` | `egui_winit` + `egui_win32`, `egui_x11`, `egui_cocoa` | `egui_winit` holds the shared State, Clipboard, WindowSettings, viewport-command code and the `AccessKitAdapter` hook (`State.init_accesskit`); the native window and input backends (chosen per OS) implement its `WinitWindow` interface |
| — | `egui_glfw`, `egui_sdl3` | GLFW and SDL3 window and input backends (also `egui_winit::WinitWindow`s) |
| — | `egui_gfx` | window and input backend over the C3 standard library's `std::gfx` (RGFW-based; no vendor library; one window per process) |
| `raw-window-handle` | `raw_window_handle` | native window handles for the renderers |
| `egui_system_font_provider` | `egui_system_font_provider` | `SystemFontProvider`: system-font fallback for characters the app's fonts lack (Windows, Linux via fontconfig paths, macOS), picked by script and locale |
| `egui_inspection` | `egui_inspection` | `InspectionPlugin`: lets an agent drive a running app over TCP (screenshots as PNG, input events, the AccessKit tree, resize, settle), MessagePack wire format compatible with Rust's |
| `eframe` web painter | `egui_web` | WebGPU with WebGL2 fallback, through `web/egui.js`; paint callbacks (`CallbackFn`, drawing through the app's JS imports) |
| `egui_kittest` | `egui_kittest` | headless UI test harness (feature `EGUI_KITTEST`, native only): `Harness`/`HarnessBuilder`, kittest-style node queries (`get_by_label`, `query_by_role`, `By`, ...) on egui's AccessKit tree (`accesskit_consumer::Tree`), simulated clicks, keys, text, hover, drag and AccessKit action requests, and snapshot tests rendered by a CPU rasterizer (or headless wgpu with `EGUI_WGPU`) and compared with `tests/snapshots/*.png` (`UPDATE_SNAPSHOTS=1` writes the baselines), `kittest.toml`, the painted vertical-alignment and missing-glyph checks, video recording (animated PNG, own encoder) and eframe apps (feature `EGUI_KITTEST_EFRAME`) |

Each module lives in `src/<module>`.

## Platforms

| Platform | Status |
|---|---|
| Windows | tested |
| Linux (X11) | tested |
| macOS | type-checked and link-checked against a stub SDK, **never run** (see [macOS](#macos)) |
| Web | tested in a Chromium browser, with WebGPU and with WebGL2 (`?webgl`) |

## Requirements

- c3c 0.8.7 or newer (`$featdef` is used; 0.8.6 fails to parse it).
- Desktop: a Vulkan loader and driver (default renderer), or a GPU that can run WebGPU or OpenGL 2.1+.
- Web: a browser with WebGPU or WebGL2.

**Windows.** The Vulkan renderer links `vulkan-1.lib` from the Vulkan SDK: build with
`c3c build -L "%VULKAN_SDK%\Lib"` (PowerShell: `-L "$env:VULKAN_SDK\Lib"`) or set the `LIB` environment variable.
c3c does not expand environment variables in `project.json`. A Vulkan-enabled exe needs `vulkan-1.dll` to start.

**Linux.** Install the development symlinks (`libvulkan-dev` for Vulkan, `libgl-dev` for OpenGL). One binary cannot
enable both `EGUI_GLFW` and `EGUI_SDL3`, because both vendor static libraries define the same Wayland symbol.
Screen readers (Orca) reach egui through AT-SPI (`accesskit_unix`), which needs libdbus-1 at run time
(`libdbus-1-3`, installed on every desktop) and the AT-SPI registry (`at-spi2-core`). Building needs nothing more:
libdbus-1 is loaded with `dlopen`, so `libdbus-1-dev` is not required. Without them the app runs without
accessibility.

## Renderers and window backends

egui itself needs no vendor library. **The renderers and the GLFW / SDL3 window backends bind the official C3 vendor
libraries, which egui does not include.** To use them:

1. In your project's library folder (e.g. `lib/`) run `c3c vendor-fetch <libs>`, e.g.
   `c3c vendor-fetch vulkan`.
2. Add that folder to `dependency-search-paths`, **before** any folder holding a different library also named
   `vulkan` (c3c takes the first match).
3. List the libraries in `dependencies`.
4. Enable the matching features in `"features"`.

| Feature | Vendor library | Module |
|---|---|---|
| `EGUI_VULKAN` | `vulkan` | `egui_vulkan` |
| `EGUI_GLOW` (also needs `EGUI_GLFW`, `EGUI_SDL3` or `EGUI_GFX`) | `opengl` | `egui_glow` |
| `EGUI_GLFW` | `glfw` | `egui_glfw` |
| `EGUI_SDL3` | `sdl3` | `egui_sdl3` |
| `EGUI_GFX` | none (`std::gfx` ships with c3c; Linux links X11, Xext, Xrandr, GL and xkbcommon) | `egui_gfx` |
| `EGUI_WGPU` | `webgpu` | `egui_wgpu` |

The native backends (`egui_win32`, `egui_x11`, `egui_cocoa`), the egui core, `egui_extras` (including image loading),
`egui_plot` and `egui_web` need no vendor library.

A `project.json` for Vulkan with an OpenGL fallback on GLFW:

```json
{
  "langrev": "1",
  "dependency-search-paths": [ "lib" ],
  "dependencies": [ "egui", "vulkan", "glfw", "opengl" ],
  "features": [ "EGUI_VULKAN", "EGUI_GLOW", "EGUI_GLFW" ],
  "sources": [ "src/**" ],
  "targets": { "my_app": { "type": "executable" } }
}
```

Without a renderer feature the library still compiles; `run_native` then returns `eframe::NO_RENDERER`.

`NativeOptions.renderer` picks the renderer (Rust's `eframe::Renderer`) and `NativeOptions.window_backend` the
window library (the role of winit):

| | `NATIVE` (Win32 / X11 / Cocoa) | `GLFW` | `SDL3` |
|---|---|---|---|
| `VULKAN` (default) | native handle | `glfwCreateWindowSurface` | `SDL_Vulkan_CreateSurface` |
| `WGPU` | native handle | native handle (Windows, Linux X11; not macOS) | native handle |
| `GLOW` | uses `GLFW` (or `SDL3`) | GL context | GL context |

An unavailable combination returns `eframe::UNSUPPORTED_BACKEND`, a renderer that is not compiled in
`eframe::NO_RENDERER`. With `renderer_fallback` (the default), if the chosen renderer cannot start, `run_native`
tries the others in the order `VULKAN`, `WGPU`, `GLOW`. `eframe::run_vulkan` / `eframe::run_glow` force one renderer.
`frame.renderer()` and `frame.window_backend()` tell what is running.

The vendor `webgpu` binding does not match wgpu-native 0.19.1 (64-bit sizes declared `CULong`, which is 32 bits on
Windows; the `WGPUBool` size; struct and signature differences; missing `gdi32` / `opengl32` links). `egui_wgpu`
works around this in `src/egui_wgpu/native.c3`; it is worth reporting upstream.

## macOS

**macOS support is type-checked and link-checked against a stub SDK only. It has never been run.**

- VoiceOver reaches egui through NSAccessibility (`accesskit_macos`). The macOS adapter is type-checked only: its
  platform-independent logic (role mapping, events, text index conversion) is tested on every OS, the Objective-C
  part never ran.

- Needs macOS 11+ and the Xcode Command Line Tools.
- For Vulkan, install the LunarG Vulkan SDK (loader and MoltenVK) and build with
  `c3c build -L "$VULKAN_SDK/lib" -z -rpath -z "$VULKAN_SDK/lib"`, where `$VULKAN_SDK` is the SDK's `macOS` folder
  (use `/usr/local/lib` after a system-global install).
- egui adds the frameworks that GLFW, SDL3 and wgpu need through `@link`; add nothing to `project.json`.
- Apple Silicon: `NATIVE` with `VULKAN` or `WGPU`, `GLFW` with `GLOW` or `VULKAN`, and `SDL3` with `GLOW`, `VULKAN`
  or `WGPU` are expected to work. `GLFW` with `WGPU` is unsupported (GLFW gives no Metal layer).
- Intel: the vendor `glfw`, `sdl3` and `webgpu` libraries ship only aarch64 binaries, so only `NATIVE` with `VULKAN`
  works out of the box. For the others supply your own x86_64 or universal `libglfw.a` / `libSDL3.a` /
  `libwgpu_native.a` in `<lib>.c3l/macos-x64/` or with `-L`.
- The vendor `libSDL3.a` is built for macOS 26 (minos 26.0); older systems need your own SDL3 build.
- No app bundle is needed (set `NSHighResolutionCapable` if you make one).
- Everything must run on the main thread, which `eframe` does.

## Persistence

Like Rust's `persistence` feature: implement `App.save(Storage)` and read the values back in your `AppCreator`
from `cc.storage` (or later in `App.on_start(ctx, frame)` through `frame.storage()`). eframe also keeps egui's memory (window positions, collapsing states, panel sizes;
`App.persist_egui_memory`) and the window position and size (`NativeOptions.persist_window`). It saves on exit and
every `App.auto_save_interval` seconds (30).

```c3
fn void MyApp.save(&self, eframe::Storage storage) @dynamic => eframe::set_value(storage, "age", self.age);

fn void MyApp.on_start(&self, Context* ctx, eframe::Frame* frame) @dynamic
{
    if (try s = frame.storage()) self.age = eframe::get_value(s, "age", int) ?? 42;
}
```

The storage of `NativeOptions.viewport.app_id` (default: the app name) is in `eframe::storage_dir(app_id)`, with
Rust's rules: `%APPDATA%\<app_id>\data\app.ron` on Windows, `$XDG_DATA_HOME/<app_id>/app.ron` (or
`~/.local/share/...`, the id lowercased without whitespace) on Linux and
`~/Library/Application Support/<app_id>/app.ron` (whitespace as `-`) on macOS, or `NativeOptions.persistence_path`. It is written
atomically. Since C3 has no serde, the file is not RON but `key=value` lines with `\`, newline and `=` escaped.
On the web the storage is the `localStorage` item `WebOptions.app_id`, saved also when the page is hidden.

## Custom window frame

Set `options.viewport = options.viewport.with_decorations(false)` (and optionally `.with_transparent(true)` plus an
`App.clear_color` returning `{ 0, 0, 0, 0 }` for rounded corners), then wrap your UI in
`eframe::custom_window_frame`. This is Rust's `custom_window_frame` example.

```c3
eframe::custom_window_frame(ctx, "My app", fn (Ui* ui, void* data) {
    ui.label("Window contents");
}, self);
```

The builder `eframe::custom_frame::new(title)` adds what Rust's example does not have:
- `.collapsible(true)` puts a ▼ on the left that shrinks the window to its title bar and back (ViewportCommand INNER_SIZE).
- `.title_bar_buttons(fn, user)` adds buttons left of minimize / maximize / close, like `Window.title_bar_buttons`.

Every `counter_*` example uses it (see `examples/counter_vulkan/src/main.c3`); with the builder's additions:

```c3
eframe::custom_frame::new("My app")
    .collapsible(true)
    .title_bar_buttons(fn (Ui* ui, void* user) { egui::global_theme_preference_switch(ui); })
    .show(ui.ctx, fn (Ui* ui, void* app) { ((MyEguiApp*)app).contents(ui); }, self);
```

On the web the frame is drawn inside the canvas. Minimize and maximize are hidden, and the close button only
appears if you pass `web_close_button = true`.

## Images

PNG, JPEG, WebP, GIF, SVG, BMP and TGA images work like in `egui_extras`: install the loaders, then show an included file (the path is relative to the
source file) or a `file://` URI.

```c3
import egui, egui_extras;

egui_extras::install_image_loaders(ctx);   // safe to call every frame
ui.image_source(egui::@include_image("../assets/icon.png"));
ui.add(&&image::from_source(egui::@include_image("../assets/icon.png")));
```

## Differences from Rust

- **Closures become lambdas** plus a `void* user` argument, because C3 lambdas do not capture.
  `Ui` also has trailing-body macros: `ui.@horizontal(; Ui* row) { row.label("a"); };`.
- **Constructors are sub-module functions**: `Button::new` is `button::new`, and `ScrollArea::vertical` is
  `scroll_area::vertical`.
- **Builder fields have a trailing underscore** (`fill_`) where the name collides with the builder method.
- **Faults and optionals** replace `Result`.
- **Color and point types are aliases of C3 vectors**, so `+`, `*`, `.x` and `.r` work directly.
- Rust's `union` methods are called `union_` (`Rect.union_`, `Response.union_`), and `Default::default()` is
  `default_()` (`style::default_()`, `font_definitions::default_()`), because `union` and `default` are keywords.
- **Traits become interfaces**: `eframe::App`, `egui::Widget`, `eframe::Storage` (`FileStorage` / `LocalStorage`),
  `egui::TextBuffer` (implemented by `DString`), `egui::BytesLoader` / `ImageLoader` / `TextureLoader` and
  `egui_plot::PlotItem` (every plot item; `PlotUi.add`). Implement one with `struct MyType (egui::Widget) { ... }` and `@dynamic` methods.
- **`InnerResponse.inner`** is the closure's `user` pointer (lambdas return their result through it), and
  `Context` state is read through `ctx.input()`, `ctx.memory()`, `ctx.output()`, `ctx.fonts()` and
  `ctx.tex_manager()` (or changed with `ctx.input_mut(fn, user)` and friends).
- Add widgets with `ui.add(&&slider::new(&value, 0, 100).text("volume"))`.
- `menu_button` inside a menu opens a nested sub-menu, as in Rust.
- If you import `std::math`, write `import std::math @norecurse;` to avoid ambiguous `Vec2` and `Rect`.
- `Window.title_bar_buttons(fn (Ui*, void*), user)` and `eframe::custom_frame::new(title).title_bar_buttons(...)` are
  additions: they put extra buttons in a title bar. Rust has no such hook. Example:
  `egui::global_theme_preference_switch`, the ☀ / 🌙 theme toggle. `custom_frame`'s `.collapsible(true)` is also an
  addition.

## Flex and CSS Grid layouts

`Flex` (`src/egui/containers/flex.c3`) and `CssGrid` (`src/egui/containers/css_grid.c3`) are C3 additions: layout
containers modelled on CSS Flexbox and CSS Grid, with a builder API like `ScrollArea` or `Grid`. Rust egui has no such
containers; the design follows the egui_flex crate (by lucasmerlin) and the CSS specs. They are widgets, not stylesheet
properties.

```c3
// A toolbar: buttons on the left, one pushed to the right by a growing spacer.
flex::row().gap(8).align_items(CENTER).show(ui, fn (FlexUi* f, void* user) {
	f.add(flex_item::new(), &&button::new("New"));
	f.add(flex_item::new(), &&button::new("Open"));
	f.add_ui(flex_item::grow(1), fn (Ui* ui, void* user) {});   // takes the free space
	f.add(flex_item::new(), &&button::new("Settings"));
});

// A responsive card grid: as many columns of at least 200 points as fit.
css_grid::new().columns({ track::auto_fill(track::minmax(track::px(200), track::fr(1))) }).gap(8).show(ui, fn (GridUi* g, void* user) {
	g.add(grid_item::new().span_columns(2), &&button::new("Wide"));
	for (int i = 0; i < 6; i++) g.add_ui(grid_item::new(), fn (Ui* ui, void* user) { ui.label("Card"); });
});
```

- **Flex** (`flex::row()`, `flex::column()`, `flex::row_wrap()`, `flex::new(direction)`): `direction` (row,
  row-reverse, column, column-reverse), `wrap` (nowrap, wrap, wrap-reverse), `justify` (start, end, center,
  space-between, space-around, space-evenly), `align_items` (stretch, start, end, center, baseline), `align_content`,
  `gap` / `gap2`, fixed `width` / `height` / `size` and `max_size`. Each child gets a `FlexItem`
  (`flex_item::new()`, `flex_item::grow(n)`, `flex_item::none()`): `grow`, `shrink`, `basis` (auto, points, percent),
  `align_self`, `order` and min / max sizes. The CSS algorithm is complete: base sizes, line breaking, grow and shrink
  with min / max freezing, cross sizes, `align-content`, `justify-content`, alignment, then the reverse directions.
- **CssGrid** (`css_grid::new()`; `egui::Grid` and its helper `GridLayout` already exist): `columns` / `rows` track
  templates of `track::px`, `track::fr`, `track::auto`, `track::percent`, `track::minmax`, `track::repeat`,
  `track::auto_fill` and `track::auto_fit`; named `areas` (CSS `grid-template-areas`); `auto_columns` / `auto_rows`
  for implicit tracks; `auto_flow` (row or column) and `dense`; `gap`, `column_gap`, `row_gap`; `justify_items`,
  `align_items`, `justify_content`, `align_content`. Each child gets a `GridItem` (`grid_item::new()`,
  `grid_item::at(col, row)`, `grid_item::area(name)`): `column(start, span)`, `row(start, span)`, `span_columns`,
  `span_rows`, `justify_self`, `align_self`. Track indices are 0-based.
- **Children**: `add(item, widget)` adds a widget whose text doesn't wrap; where growing or stretching makes its item
  rect bigger, the widget fills it (like `add_sized`), so a growing button gets wider. `add_ui(item, fn, user)` gives a top-down child `Ui` whose max rect is the item rect.
  `add_flex(item, flex, fn, user)` nests a Flex. `show` returns an `InnerResponse` with the container's response.
- **Measuring**: egui is immediate mode, so a container doesn't know its children's sizes before adding them. Like
  egui_flex, each container keeps the item settings and measured sizes of the previous pass in egui memory, keyed by
  its id (`id_salt`, else the parent's next auto id). It lays out from them, measures again while adding, and requests
  a discard pass when anything changed, so changes show without jitter. New children are measured invisibly first,
  with no room: widgets added with `add` keep that natural size as their minimum (CSS `min-width: auto`), and a widget
  that fills whatever it gets (a `TextEdit` with `desired_width(inf)`, a `Separator`) measures as its smallest size, so
  `flex_item::grow(1)` makes it fill the line and shrink with it. The discard pass needs `Options.max_passes > 1` (the
  default); with 1, new children appear one frame later, already in place. `add_ui` content has no
  automatic minimum (CSS `min-width: 0`), because its `Ui` may hold widgets that fill whatever width they get; give it
  `FlexItem.min_size` or a `minmax` track to keep it from shrinking.
- **Sizing**: both containers are as wide as the available width (CSS block level) and as high as their content,
  unless a fixed size is set. In a sizing pass or with an infinite width they size to their content, so they work in
  auto-sized windows and scroll areas.

The `compute_layout` methods are the pure algorithms (items, measured sizes and available space in, rects out); the
tests check them with exact rects. The widget gallery's "Flex & Grid" page has a live playground, a holy-grail
layout made with named areas, and a responsive card grid.

## Menu widgets

Five menu widgets are C3 additions (Rust egui has none of them). Each is styled by its own widget kinds (see the
styling table below) and shown with working state on the widget gallery's "Menus" page.

| widget | file | what it is |
| :--- | :--- | :--- |
| `Toolbar` | `containers/toolbar.c3` | a row of items that move into a trailing overflow (`»`) menu when it is too narrow, lowest `priority` first: `toolbar::new().show(ui, fn (ToolbarUi* t, void* user) { t.button("Save"); t.priority(2).button("Open"); t.separator(); t.add(&&widget); t.add_ui(fn, user); t.menu_button("More", fn, user); })` |
| `CommandPalette` | `containers/command_palette.c3` | a VS Code-style palette (Ctrl+Shift+P): a search box over a fuzzy-filtered, ranked and highlighted list of `PaletteCommand`s (category, shortcut, disabled, recent first); `command_palette::new(id).shortcut(s).show(ctx, commands)` returns which one ran |
| `GridMenu` | `containers/grid_menu.c3` | a "mega menu": a drop-down (`ui.grid_menu_button(title, fn, user)`) or context menu (`grid_menu::new("").context_menu(&response, fn, user)`) whose sections (heading, icon, description, span) are laid out in a `CssGrid`, with arrow keys across columns and `grid_menu::keep_open` |
| `SegmentedControl` | `widgets/segmented.c3` | an iOS-style segmented button row with a sliding indicator: `ui.segmented_control(&index, labels)`, or `segmented_control::new(&index, items)` with icons, disabled segments and `fill_width` |
| `RadialMenu` | `containers/radial_menu.c3` | a pie menu picked by direction, opened by holding a button or key (`open_on_secondary_press`, `hold_key`) or with `open_at`, items with a glyph or an image above the label (`icon`, `image`), sections (`sub_items`, `radial_menu_item::section`) that open an outer ring of one slice per sub-item centred on the section when hovered or picked, two levels deep (`RADIAL_MENU_MAX_DEPTH`; a click in the centre closes the outermost ring), arrow keys and AccessKit; `show(ctx, items)` returns the `picked()` item and its `picked_path()` at any depth (`radial_menu::item_at_path` finds the item), and `ring(items, path)` gives a ring's layout; `start_angle(radians)` rotates the root ring (default `radial_menu::START_ANGLE`, straight up; `start_angle(math::PI)` splits 2 items left / right, the outer rings following), and `RadialMenu.item_at(offset, n)` / `radial_menu::item_at(offset, n, inner_radius, start_angle)` map a direction (e.g. a controller stick) to a wedge |

## Styling framework

`src/egui/styling/` is a C3 addition: CSS-like stylesheets for egui widgets, on top of egui's `Visuals`. It is
opt-in. Until a stylesheet is installed, egui paints exactly as before (the kittest snapshots prove it).

- **Selectors**: by widget kind (see the table below, or `*`), by class (`.primary`), by id (`#Settings`) and by
  state (`:hover`, `:active` / `:pressed`, `:focus`, `:disabled`, `:selected` / `:checked`, `:open`, `:inactive`).
  Selectors combine with descendant (`.toolbar button`) and child (`window > .bar > button`) combinators. In kind
  names `-` and `_` are the same (`dock-tab` is `dock_tab`). A sub-kind (`menu_item`, `image_button`, `date_picker`,
  `range_slider`, and the menu widgets' kinds below) is also matched by its base kind (`button`, `slider`, ...), and
  by the base kind of that (`button` matches `radial_menu_item`, a `menu_item`); it beats them on specificity.
- **Kinds**: every widget and container has one.

  | kind | what it is | notes |
  | :--- | :--- | :--- |
  | `button`, `selectable`, `checkbox`, `radio`, `toggle`, `label`, `hyperlink`, `slider`, `drag_value`, `text_edit`, `combo_box`, `collapsing`, `progress_bar` | the widgets of the same name | |
  | `image_button` | a `Button` with an image | also `button` |
  | `menu_item` | a button inside a menu | also `button`; frameless until hovered, like egui |
  | `menu`, `popup`, `tooltip`, `modal` | the frames of menus, popups, tooltips and modal dialogs | |
  | `menu_bar` | a `MenuBar` (its background, its `height` / `min-height`) | the bar also matches `menu` as an ancestor, so `menu_bar button` works |
  | `modal_backdrop` | the dimmed area behind a modal | `background` (gradients too) |
  | `window`, `panel`, `central_panel`, `frame`, `ui` | containers | |
  | `window_title` | a window's title bar | `background`, `border` (a `border-bottom` replaces the line under the title), `color` (the title), `font-*` |
  | `window_button` | a window's `.close` / `.collapse` buttons (`:open` when expanded) | `color` (the icon), `background`, `border`, `border-radius` |
  | `resize_grip` | a window's resize corner | `color`, `stroke-width`, a box |
  | `separator`, `scroll_bar` | separators, scroll bars | |
  | `spinner` | `Spinner` | `color`, `stroke-width`, `width` / `height`, a box behind it |
  | `color_button` | the swatch of a colour edit button (`:open` while its picker is) | size, `border`, `border-radius` |
  | `range_slider` | `RangeSlider` | also `slider`; `accent-color`, the rail and handles |
  | `image` | `Image` | `background`, `border`, `border-radius` (rounds the image), `opacity` |
  | `table_header`, `table_row` | egui_extras table cells (`.striped` on striped rows; `:hover`, `:selected`) | `background`, `color` |
  | `date_picker` | egui_extras `DatePickerButton` | also `button` |
  | `plot`, `plot_grid`, `plot_axis` | egui_plot: the background and frame, the grid lines, the axis labels and ticks | `background` / `border`; `color`; `color`, `font-size` |
  | `dock_tab`, `dock_tab_bar`, `dock_tab_body`, `dock_separator`, `dock_overlay`, `dock_button` | egui_dock, see below | |
  | `toolbar`, `toolbar_overflow` | a `Toolbar`'s row and its `»` button | `toolbar`: a box behind the row (`background`, `border`, `box-shadow`), an ancestor for `toolbar button`; `toolbar_overflow` also `button` |
  | `command_palette`, `command_palette_item` | a `CommandPalette`'s frame and its rows (`:selected`) | also `popup` and `selectable`; `accent-color` highlights the matches |
  | `grid_menu_section`, `menu_heading` | a `GridMenu` section and its title and description | `grid_menu_section`: a box behind the section; `menu_heading` also `label` |
  | `segmented`, `segment`, `segment_indicator` | a `SegmentedControl`'s frame, segments and sliding indicator | also `frame`, `selectable`, `selectable` |
  | `radial_menu`, `radial_menu_item`, `radial_menu_center` | a `RadialMenu`'s ring (its rim is always a thin `RADIAL_MENU_RIM_WIDTH` circle in the border colour), wedges (`:hover:selected` when hovered, `:selected` for a section whose outer ring is open; the outer rings use the ring's look) and centre disc (`:active` while an item is hovered) | also `popup`, `menu_item` (and `button`), `popup` |

- **Cascade**: rules apply by specificity, then by source order. `color`, `font-*`, `letter-spacing`, `text-align`,
  `accent-color` and `cursor` are inherited through the Ui tree. Resolved styles are cached per widget context.
- **Properties**:
  - `background`: a colour, `linear-gradient(...)` or `radial-gradient(...)`;
  - `border` and its per-side widths and colours; `border-radius` per corner;
  - `box-shadow`: several shadows, including `inset`;
  - `padding`, `margin`, `width` / `height` with their min and max, `gap`;
  - `color`, `accent-color`, `font-size`, `font-family`, `font-weight` (bold is emulated), `letter-spacing`,
    `text-align`;
  - `opacity`, `outline` (the focus ring), `cursor`;
  - `background-image: texture(name)` with `background-slice` (nine-slice);
  - `transition` (a duration and an easing: `ease`, `ease-in`, `ease-out`, `ease-in-out`, `linear` or
    `cubic-bezier(...)`), which animates colours, sizes, radii and shadows.
- **Themes**: `ThemeLibrary` holds named sheets: the built-in `Light`, `Dark`, `Aurora` and `Sunset`, sheets from text
  and sheets from files. It switches between them at run time and reloads changed files (`poll_reload`). Parse errors
  are faults with a line and column (`StyleParseError`). `StyleSheet.to_text` and `save_file` write a sheet back out.
  `@visuals { ... }` sets the egui `Visuals` the sheet starts from.

```c3
ThemeLibrary themes;
themes.init(mem);
themes.add_builtin();
themes.add_text(`
	@theme "Mine";
	@base dark;
	$accent: #8b5cf6;
	button { border-radius: 8; padding: 4 12; transition: 150ms ease-out; }
	button:hover { background: linear-gradient(90deg, $accent, #22d3ee); box-shadow: 0 0 10 0 rgba(139, 92, 246, 0.5); }
	.danger button, button.danger { background: #dc2626; color: white; }
	text_edit:focus { outline: 2 $accent; }
`)!!;
themes.select_name(ctx, "Mine")!!;                    // or ctx.set_style_sheet(&sheet) for a sheet of your own
ui.add(&&button::new("Save").class("primary"));
ui.@with_class("danger"; Ui* d) { d.button("Delete"); };
```

Widgets call one hook: `ui.style_widget(kind, &response, &visuals, classes, states)`. It returns null without a sheet,
and `ui.paint_styled(look, rect)` paints what egui's own shapes can't draw (gradients, shadows, per-side borders,
images, outlines). Containers use `ui.style_container(kind, &frame)`. Your own widgets can call the same hooks.
`examples/styling_vulkan` shows all of it.

### egui_dock

With a stylesheet installed, `DockArea` lays the `dock_*` rules over its `egui_dock::Style` (`Style.apply_style_sheet`):
the `Style` is the base and each property a rule sets overrides one field. With no sheet, or no `dock_*` rules, the
dock looks and lays out exactly as its `Style` says. Gradients, shadows, per-side borders and transitions are painted
by the framework.

| selector | properties |
| :--- | :--- |
| `dock_tab` (inactive), `:hover`, `:selected` (the open tab), `:selected:focus` (the open tab of the focused leaf), `:focus` | `background` (gradients too), `color`, `border`, `border-radius` per corner, `box-shadow`, `padding` (all four sides; default `0 8`), `min-width`, `width`, `min-height` / `height`, `margin-left` + `margin-right` (the spacing between tabs), `font-size`, `font-family`, `font-weight`, `transition` |
| `dock_tab_bar` | `background`, `border-radius`, `border-bottom` (the line under the tabs), `padding`, `height` (without it, the bar follows the tab font), `gap` (between tabs) |
| `dock_tab_body` | `background`, `border`, `border-radius`, `padding` |
| `dock_separator` (`:hover`, `:active` while dragged) | `background`, `width` |
| `dock_overlay` (`:hover` for the highlighted leaf) | `background` (the drop area), `color` and `border` (the drop buttons), `outline-width`; `:hover` `background`, `border`, `border-radius`, `expansion` |
| `dock_button.close` / `.add` / `.close_all` / `.collapse` / `.minimize` / `.show_tab_bar` | `color`, `:hover` `color` and `background`, `border-color`; `.close_all:disabled` `color` |

```css
dock_tab_bar { background: linear-gradient(to bottom, #efe7dc, #e8ded1); border-bottom: 1 #d9c9b6; }
dock_tab { background: #ebe2d6; color: #7c6a58; border-radius: 8 8 0 0; padding: 5 14; transition: 120ms ease-out; }
dock_tab:hover { background: #f3e8da; color: #4a3b2f; }
dock_tab:selected { background: #fbf8f3; color: #9a3412; border-color: #d9c9b6; font-weight: bold; }
dock_tab:selected:focus { color: #c2410c; border-color: #c2410c; }
dock_tab_body { background: #fbf8f3; border: 1 #d9c9b6; }
dock_separator:hover { background: #f59e0b; }
dock_overlay { background: rgba(194, 65, 12, 0.3); color: #fbf8f3; border: 1 #c2410c; }
dock_button.close:hover { color: #9a3412; background: #f3e8da; }
```

`examples/dock_vulkan` uses this theme.

Multi-viewport floating windows (a C3 extension, like Dear ImGui's): with `DockArea.windows_leave_bounds(true)` and a
Context that shows immediate viewports natively (an immediate viewport renderer and `embed_viewports()` false, as
eframe sets up where the renderer and window backend allow several windows), a floating window dragged past the
dock's `window_bounds` becomes an undecorated OS window of its own (`Context.show_viewport_immediate`, one stable
`ViewportId` per window: `WindowState.viewport_id()`). It is moved and resized like the egui window
(`ViewportCommand.OuterPosition` / `InnerSize`), embedded again when dropped back fully inside the root viewport, and
docked by dragging it (or one of its tabs) over the dock, with pointer positions moved between viewports through their
`ViewportInfo.inner_rect`. A tab dropped outside the root viewport becomes a new native window. `DockState.to_text`
keeps whether a window is native and its desktop rect. Native windows are no drop targets themselves.
`WindowState.set_embedded()` puts a native window back into the root viewport.
For window systems that place the windows themselves (Wayland: one `xdg_toplevel` per native window), add
`DockArea.native_windows_placed_by_system(true)`: dragging a native window sends `ViewportCommand.StartDrag` and its
edge / corner grips `BeginResize(direction)`, the dock never sends `OuterPosition` / `InnerSize`, the window's size
follows its viewport's, and its position is only used when the integration reports it (`has_inner_rect`). A window
torn off the root viewport is created at an estimated position and sent `StartDrag` while the button is still down
(the integration must use the latest pointer-press serial, even one from the root surface, for `xdg_toplevel.move`).
Without positions, closing a native window from the desktop puts it back into the root viewport instead of closing
it, and a tab dragged out of a native window shows no drop targets (it can't be mapped onto the dock). See the doc
comment of `DockArea.native_windows_placed_by_system` for what the integration must do.
`examples/dock_vulkan` has it as a checkbox on its Info tab (or `--windows-leave-bounds`).

## Examples

Every folder in `examples/` is a standalone application: its own `project.json`, all of its app code in
`src/main.c3` and its own `assets/` (if it uses any). The examples share no files with each other. Each one only
references the egui library (`egui.c3l`, two folders up) and the vendor libraries, the same way your own project would.
To start your own app, copy an example folder and point `dependency-search-paths` at your `egui.c3l` and `vendor`
folders.

The examples expect the vendor libraries in `egui.c3l/vendor/`, which is not shipped. Create it first, from the
`egui.c3l` folder:

```sh
mkdir vendor
cd vendor
c3c vendor-fetch vulkan glfw opengl sdl3 webgpu
```

| Folder | What | Renderer | Window | Vendor libraries |
| --- | --- | --- | --- | --- |
| `examples/counter_vulkan` | counter app | Vulkan | native (Win32 / X11 / Cocoa) | vulkan |
| `examples/counter_glow_glfw` | counter app | OpenGL | GLFW | glfw, opengl |
| `examples/counter_glow_sdl3` | counter app | OpenGL | SDL3 | sdl3, opengl |
| `examples/counter_gfx_vulkan` | counter app | Vulkan | std::gfx (egui_gfx) | vulkan |
| `examples/counter_gfx_glow` | counter app | OpenGL | std::gfx (egui_gfx) | opengl |
| `examples/counter_wgpu` | counter app | WebGPU (wgpu-native) | native | webgpu |
| `examples/counter_web` | counter app | WebGPU, WebGL2 fallback | browser canvas | none |
| `examples/widgets_vulkan` | the common egui widgets (label, text edit, button, checkbox, radio, combo box, slider, drag value, progress bar, color picker, collapsing header, hyperlink) | Vulkan | native (Win32 / X11 / Cocoa) | vulkan |
| `examples/widget_gallery_vulkan` | a gallery of every ported widget and container, by category (basic, text, values, selection, colour, images, layout, containers, menus and popups, tooltips, plots, tables and egui_extras, theme, painting, misc, docking with egui_dock, a node graph with egui_graph, Flex & Grid layouts, and a "Menus" page with the toolbar, command palette, grid menu, segmented controls and two radial menus, a plain one and one with nested sections), with every `Window` variant at once; two complete themes (Midnight and Paper, `themes/*.css`) styling every widget kind, read at run time from `themes/` next to the exe, in the project folder or in the working directory (else an embedded copy), with a picker, "Reload from file", a file watch and parse errors shown with line and column (`EGUI_GALLERY_THEME=0/1/2` picks one at start, `EGUI_GALLERY_CATEGORY=0..18` the page); its `src/gallery/` (one module per file: the state, each page and the themes; `src/main.c3` hosts it in eframe) is also driven by the gallery stress test | Vulkan | native (Win32 / X11 / Cocoa) | vulkan |
| `examples/widget_gallery_web` | the same widget gallery in a web browser: its project compiles `../widget_gallery_vulkan/src/gallery/**` (the pages are shared, not copied) behind its own `src/main.c3` web host (the docs' `WebHandle`); the themes are the embedded copies, so there is no reload or file watch; `serve.ps1` / `serve.sh` build it, serve it on <http://127.0.0.1:8765/> and open the browser, and the URL's `#fragment` picks the page (`#menus`, `#flex-grid`, `#18`, followed while it runs) | WebGPU, WebGL2 fallback | browser canvas | none |
| `examples/styling_vulkan` | the styling framework: built-in themes switched from the title bar, classed buttons, a gradient card with shadows, hover and press transitions, focus rings | Vulkan | native (Win32 / X11 / Cocoa) | vulkan |
| `examples/dock_vulkan` | egui_dock: tabs you drag to split, group or float, with the layout saved on exit and restored on start | Vulkan | native (Win32 / X11 / Cocoa) | vulkan |
| `examples/graph_vulkan` | egui_graph: the crate's demo, nodes with widgets you drag and wire, select and delete, with a panel for layout, flow, edge shape, snapping and alignment | Vulkan | native (Win32 / X11 / Cocoa) | vulkan |
| `examples/webview_vulkan` | egui_webview: a web page (c3-lang.org) with a URL bar (back, forward, reload) and its latest event, in the egui-drawn window frame; `--cef` or `EGUI_WEBVIEW_BACKEND=cef` shows it with CEF | Vulkan | native (Win32 / X11 / Cocoa) | vulkan |
| `examples/multiple_viewports` | egui's `multiple_viewports` | all, chosen at run time | all, chosen at run time | vulkan, webgpu, glfw, sdl3, opengl |

Build and run any native example from its folder with plain `c3c build` / `c3c run`:

```powershell
cd examples/counter_vulkan       # or counter_glow_glfw, counter_glow_sdl3, counter_gfx_vulkan, counter_gfx_glow, counter_wgpu, widgets_vulkan, widget_gallery_vulkan, styling_vulkan, dock_vulkan, graph_vulkan, webview_vulkan
c3c run

cd ../multiple_viewports
c3c run
c3c run -- --immediate --deferred --frames 300   # open both child windows, close after 300 root frames
c3c run -- --renderer glow --backend glfw        # vulkan | wgpu | glow, native | glfw | sdl3 (glow: glfw or sdl3)

cd ../counter_web                # or widget_gallery_web
./build.ps1                      # c3c build + dist/ (build.sh on Linux / macOS)
python -m http.server 8765 --bind 127.0.0.1 --directory dist

cd ../widget_gallery_web
./serve.ps1                      # build, serve and open http://127.0.0.1:8765/#menus (serve.sh on Linux / macOS)
./serve.ps1 -Page flex-grid      # another page; -NoBuild serves the last build, -NoBrowser only serves, -Port 9000
```

For a web example open <http://127.0.0.1:8765/>, or <http://127.0.0.1:8765/?webgl> to force WebGL2. Its build
script copies the library's browser runtime (`egui.c3l/web/egui.js` and `index.html`) into `dist/` next to `app.wasm`.

### Counter examples, one per renderer and window API

Each `counter_*` project is the same minimal app on one renderer / window API: a "Counter" heading, `-` / `+` buttons
around the number and a Reset button, inside eframe's egui-drawn window frame (`eframe::custom_frame`: an undecorated,
transparent OS window with rounded corners, a centered title and minimize / maximize / close; drag the title bar to
move the window, its edges to resize it, double-click it to maximize). `src/main.c3` is laid out like the
[eframe docs](https://docs.rs/eframe/latest/eframe/):

- `MyEguiApp` implements `eframe::App`: `ui` shows the frame and the counter, `clear_color` is transparent so the
  rounded corners show, and `on_exit` frees the app (eframe owns it, as Rust's `Box<dyn App>`).
- `new_app(allocator, cc)` is `MyEguiApp::new(cc)`, a plain function in the example's one module: the AppCreator
  lambda calls it.
- `main` fills `NativeOptions` (size, no decorations, transparency, renderer, window backend) and calls
  `eframe::run_native`.

`counter_web` has the same app (the frame is drawn inside the canvas, without the close button) behind the docs'
`WebHandle` (`new`, `start`, `destroy`, `has_panicked`, `panic_message`, `panic_callstack`) around an
`eframe::WebRunner`. egui.js calls its exported `main`; JavaScript can also call the exported `destroy` and
`has_panicked`.

### multiple_viewports

A root window with three checkboxes opens an immediate and a deferred child viewport, each a real OS window (eframe's
multi-viewport runner). "Embed all viewports" shows them as egui Windows inside the root window instead. All renderers
and window backends are compiled in; pick one with `--renderer` and `--backend`.

### Vulkan and `VULKAN_SDK`

`counter_vulkan` finds the Vulkan loader through `VULKAN_SDK`: its `project.json` has
`"linker-search-paths": [ "${VULKAN_SDK}/Lib" ]`, which c3c expands. If the variable is not set, c3c stops with
"uses the undefined environment variable 'VULKAN_SDK'".

- **Windows and macOS:** plain `c3c build` works once the Vulkan SDK is installed, since its installer sets
  `VULKAN_SDK`.
- **Linux with distro packages (`libvulkan-dev`):** run `VULKAN_SDK=/usr c3c build`, or set it once in your shell
  profile with `export VULKAN_SDK=/usr`. The variable only has to be set: `libvulkan.so` comes from the linker's
  default path (`/usr/lib/<arch>`).

Only the Vulkan examples (`counter_vulkan`, `widgets_vulkan`, `widget_gallery_vulkan`, `styling_vulkan`, `dock_vulkan`, `graph_vulkan`, `webview_vulkan`, `multiple_viewports`) need this. The OpenGL and WebGPU examples build with plain `c3c build` on every OS. On Linux
the OpenGL ones need `libgl-dev`.

### Using egui_vulkan from a Vulkan layer

A layer (an in-game overlay, say) must not call the loader's `vk*` exports: it calls down its own chain through the
next link's `vkGetInstanceProcAddr` / `vkGetDeviceProcAddr`. `egui_vulkan::Renderer` makes every Vulkan call through
a `DeviceFns` table, so give it those two functions with `init_with_device`; it then only needs your command buffer,
inside your render pass. With strip-unused (c3c's default) a layer built this way imports nothing from the loader.

```c3
DeviceContext dc = {
	.get_instance_proc_addr = next_gipa,             // from VkLayerInstanceCreateInfo
	.get_device_proc_addr = next_gdpa,               // from VkLayerDeviceCreateInfo
	.instance = instance, .physical_device = gpu, .device = device,
	.queue_family = family, .queue = queue,          // for update_textures_now (optional)
	.set_device_loader_data = set_loader_data,       // VkLayerDeviceCreateInfo's pfnSetDeviceLoaderData
};
egui_vulkan::Renderer renderer;
renderer.init_with_device(&dc, overlay_render_pass, 0, swapchain_image_count)!;   // UNORM color attachment
defer renderer.destroy();

// In vkQueuePresentKHR, after waiting for the fence of `slot`:
renderer.begin_frame(slot);
renderer.update_textures_now(&full_output.textures_delta)!;   // own submission on `queue`, waited for
ScreenDescriptor screen = { { width, height }, pixels_per_point };
renderer.update_buffers(cmd, primitives, &screen)!;           // outside the pass (CallbackFn.prepare)
next.cmd_begin_render_pass(cmd, &begin_info, INLINE);         // your pass, your framebuffer
renderer.render(cmd, primitives, &screen);
next.cmd_end_render_pass(cmd);
renderer.free_textures(&full_output.textures_delta);
```

`update_textures(cmd, delta)` records the uploads into your command buffer instead (before the render pass).
`register_native_texture` / `free_texture` work as with the loader-linked renderer, and paint callbacks reach the table
through `context.renderer.fns`. `device_fns::load(gipa, instance, gdpa, device)` and `Renderer.init_with_fns` take
the table apart from the rest.

## Tests

Run from the `egui.c3l` folder, in PowerShell or a POSIX shell. Keep the quotes: c3c expands the patterns itself.
The number after each heading is the test count. On Windows add `-L <Vulkan SDK>\Lib` to the Vulkan command.

```sh
# Core, including the Rust unit tests of emath, ecolor and epaint, and allocator ownership (234)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' tests/emath_test.c3 tests/ecolor_test.c3 tests/epaint_test.c3 tests/epaint_core_test.c3 tests/epaint_text_test.c3 tests/ttf_test.c3

# AccessKit: the accesskit and accesskit_consumer ports (with text ranges and subtrees), their Rust unit tests and the rmp_serde msgpack encoding (560)
c3c compile-test 'src/accesskit/**' tests/accesskit_test.c3 tests/accesskit_consumer_test.c3 tests/accesskit_node_properties_test.c3 tests/accesskit_consumer_text_test.c3

# egui, egui_plot and egui_extras, headless, including widget gallery, images, the title-bar theme switch, the egui API suites and the Rust unit tests of egui and egui_extras, and the viewport logic (deferred/immediate viewports, embedding, child removal), allocator ownership, the trailing-block Ui macros, the toggle switch, fill-width sliders (515)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_extras/**' 'src/egui_plot/**' tests/egui_test.c3 tests/egui_gallery_test.c3 tests/egui_image_test.c3 tests/egui_window_theme_test.c3 tests/egui_plot_test.c3 tests/egui_extras_test.c3 tests/egui_core_api_test.c3 tests/egui_data_api_test.c3 tests/egui_widgets_api_test.c3 tests/egui_edit_api_test.c3 tests/egui_ui_api_test.c3 tests/egui_containers_api_test.c3 tests/egui_containers_misc_api_test.c3 tests/egui_containers_scroll_api_test.c3 tests/egui_containers_window_api_test.c3 tests/egui_rust_core_test.c3 tests/egui_rust_text_test.c3 tests/egui_rust_widgets_test.c3 tests/egui_extras_rust_test.c3 tests/egui_interaction_api_test.c3 tests/egui_selection_api_test.c3 tests/egui_misc_api_test.c3 tests/egui_focus_tooltip_api_test.c3 tests/egui_viewport_test.c3 tests/egui_ui_macros_test.c3

# Flex (CSS Flexbox) layout container: every justify / align mode, grow and shrink with min / max freezing, basis, wrapping and align-content, reverse directions, order, gaps, NaN-free output, 10000 items, and the Ui side: discard-pass measuring, buttons filling their slots, scroll areas, nesting in a CssGrid, auto-sized windows (58)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' tests/egui_flex_test.c3

# CssGrid (CSS Grid) layout container: px / fr / auto / minmax / percent / repeat / auto-fill / auto-fit tracks, spans, explicit and auto placement (sparse and dense, by row and column), implicit tracks, named areas, item and content alignment, NaN-free output, 5000 items, and the Ui side: measuring, scroll areas, a responsive card grid (34)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' tests/egui_grid_layout_test.c3

# the menu widgets: Toolbar (overflow by priority then order, separators trimmed in the row and the menu, the » menu and its clicks, custom items, AccessKit; 13), CommandPalette (fuzzy matching and ranking, highlighting, recent commands, shortcut, typing, arrows, Enter, Escape, clicks, disabled commands, scrolling to the selection; 15), GridMenu and SegmentedControl (fixed and automatic columns, item clicks and keep_open, menu bars and sub-menus, arrow keys across columns, context menus; segments by click and keys, the animation, fill width, disabled segments, AccessKit roles; 16) and RadialMenu (picking by angle and by click or release, the dead zone, hold-key mode, cancelling, disabled items, fitting on screen, nested sections (outer rings: slice count, angles centred on the section, the two-level limit, opening on hover, picking a nested leaf by release, click, AccessKit and keys, backing out, painting), the start angle (2 items left / right, item_at agreeing with the menu, arrow keys, the nested ring of a rotated section), arrow keys, AccessKit, the ring band within its radii, the thin rim, image items; 31) (75)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' tests/egui_toolbar_test.c3 tests/egui_command_palette_test.c3 tests/egui_grid_menu_segmented_test.c3 tests/egui_radial_menu_test.c3

# Flex and CssGrid inside egui_dock tabs: a toolbar whose text edit grows between two buttons, an auto-fill icon grid, an auto-fill legend in a floating window and a two-column settings form, re-laid out when a split moves or the window resizes, kept when a tab is hidden and shown again, and settling without discard passes (9)
c3c compile-test -D EGUI_KITTEST 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_extras/**' 'src/egui_kittest/**' 'src/egui_dock/**' tests/egui_flex_dock_test.c3

# the styling framework (src/egui/styling): the stylesheet parser and writer, errors with line and column, selectors and specificity, cascading and inheritance, states, transitions and easing, gradient math, built-in themes and hot reload, a rule changing the painted result for every widget kind (menus, windows, popups, modals, spinners, colour buttons, images, tables, date pickers, plots, the menu widgets...) with the old class selectors of the menu widgets still working, and a styled side panel keeping its width (30)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_extras/**' 'src/egui_plot/**' tests/egui_styling_test.c3

# egui_dock and the styling framework: the dock_* rules mapped onto egui_dock::Style, painted tabs, bars and bodies, padding / min-width / gap / font-size layout, gradients, and an unchanged dock without dock rules (6)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_dock/**' tests/egui_dock_styling_test.c3

# egui_dock: the data model (DockState, Tree, surfaces, windows), Rust's unit tests and doc examples, Style / TabViewer defaults, the text save / load round trip with malformed-text faults, the central node, and moving a whole leaf (`DockState.move_leaf`) (42)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_dock/**' tests/egui_dock_test.c3

# egui_dock: the dock-area internals: utils, AllowedSplits, drop-destination resolution, separators, State, drops on the central node, docking a floating window by dragging it (40)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_dock/**' tests/egui_dock_dnd_test.c3

# egui_dock: the DockArea UI with egui_kittest: split layouts, clicking and closing tabs, floating windows (close, minimize), undocking and docking back by dragging, save / load / show, the overlay mode's pointer pass-through and the pass-through central node, and the tab bar (titles, close button and middle-click, context menu Close / Eject, tab-bar scrolling, the add button), docking floating windows by dragging them (`DockArea.window_drag_docks`) and a window's tab body following the window's size, and floating windows that stay put with `DockArea.windows_movable(false)` (28)
c3c compile-test -D EGUI_KITTEST 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_extras/**' 'src/egui_kittest/**' 'src/egui_dock/**' tests/egui_dock_ui_test.c3 tests/egui_dock_leaf_test.c3

# egui_dock: floating windows that leave the root viewport as native immediate viewports (`DockArea.windows_leave_bounds`), with a fake immediate viewport renderer and a simulated desktop: going native past the bounds, moving and resizing (OuterPosition / InnerSize), embedding again, docking a native window or its tab onto the main dock, tearing a tab off outside the root, the text round trip, nothing changing without the option, and native passes run with a scratch allocator that is freed before the next root pass; and with `DockArea.native_windows_placed_by_system` on a Wayland-like desktop (no positions, the system moves and resizes): StartDrag / BeginResize, following the system's size, embedding again on close, tearing off at the root edge, no mis-docking without positions, docking with reported positions, the text round trip, and nothing changing without it (22)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_dock/**' tests/egui_dock_viewport_test.c3

# egui_graph: bezier paths, the paint helpers, NodeId, edge shapes, socket spacing and the lib.rs view, dot-grid, snap, align and auto-pan math, with Rust's unit tests (54)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_graph/**' tests/egui_graph_test.c3

# egui_graph: the layered auto-layout (cycle breaking, layering, crossing minimisation, placement, edge routing) with Rust's layout tests (53)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_graph/**' tests/egui_graph_layout_test.c3

# egui_graph: nodes, sockets, edges, the selection area, auto-pan and moved nodes on a headless Context, with Rust's widget tests (30)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_graph/**' tests/egui_graph_widget_test.c3

# egui_graph: the Graph UI with egui_kittest: dragging a node, selecting by click and rectangle, connecting two sockets, cancelling an edge, deleting a node and an edge, panning, zooming, the immutable graph (11)
c3c compile-test -D EGUI_KITTEST 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_extras/**' 'src/egui_kittest/**' 'src/egui_graph/**' tests/egui_graph_ui_test.c3

# egui_webview: Rust's tests (WebViews with a fake backend, page errors, style, trust, runtime, WebView2 page events), URLs, the instance and the macOS / Linux error mappings, plus (Windows) a real WebView2 page when WebView2 is installed, and the CEF backend's Rust tests (layers, input, keys, menus, install, temp cache) and logic tests, plus (Windows) a real CEF page with load events and a `window.ipc` round trip when `CEF_PATH` is set (90; use accesskit_unix / egui_x11 instead of accesskit_windows / egui_win32 on Linux)
#   CEF_PATH: a folder with the files of the CEF 158.0.7 minimal distribution's Release and Resources folders side by side
#             (https://cef-builds.spotifycdn.com, cef_binary_158.0.7+g8900448+chromium-158.0.8127.108_<platform>_minimal.tar.bz2);
#             without it the real CEF test is skipped. EGUI_WEBVIEW_TEST_INSTALL=1 also tests the download and install
#             (from CEF_DOWNLOAD_URL if set, such as a file:/// folder holding the archive).
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/accesskit_windows/**' 'src/egui/**' 'src/egui_extras/**' 'src/raw_window_handle/**' 'src/eframe/**' 'src/egui_winit/**' 'src/egui_win32/**' 'src/egui_webview/**' tests/egui_webview_test.c3 tests/egui_webview_cef_test.c3

# eframe: Storage, egui Memory persistence, the egui-drawn window frame, the API without a window, the multi-viewport runner on mock windows and the Rust unit tests of eframe, allocator ownership (49; use accesskit_unix / egui_x11 on Linux, accesskit_macos / egui_cocoa on macOS)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/accesskit_windows/**' 'src/egui/**' 'src/egui_extras/**' 'src/raw_window_handle/**' 'src/eframe/**' 'src/egui_winit/**' 'src/egui_win32/**' tests/eframe_storage_test.c3 tests/eframe_custom_frame_test.c3 tests/eframe_api_test.c3 tests/eframe_rust_test.c3 tests/eframe_viewport_test.c3
# the same on Linux:
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/accesskit_unix/**' 'src/egui/**' 'src/egui_extras/**' 'src/raw_window_handle/**' 'src/eframe/**' 'src/egui_winit/**' 'src/egui_x11/**' tests/eframe_storage_test.c3 tests/eframe_custom_frame_test.c3 tests/eframe_api_test.c3 tests/eframe_rust_test.c3 tests/eframe_viewport_test.c3

# egui_winit, headless: State, Clipboard (Rust's three clipboard tests), WindowSettings, viewport commands on a mock window, the PNG clipboard encoder, the AccessKit adapter hook, the release of dropped files (15)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_winit/**' tests/egui_winit_test.c3

# Win32 + Vulkan, including the OLE drop target, LOCKED grab, resize increments and two windows / two Vulkan viewports (30)
c3c compile-test -D EGUI_VULKAN --libdir vendor --lib vulkan 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/accesskit_windows/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_winit/**' 'src/egui_win32/**' 'src/egui_vulkan/**' tests/egui_win32_test.c3 tests/egui_win32_drag_test.c3 tests/egui_vulkan_test.c3

# egui_vulkan without the loader (the Vulkan-layer mode): a headless device whose renderer is loaded only through vkGetInstanceProcAddr / vkGetDeviceProcAddr draws egui widgets and a user texture into the test's own render pass and command buffer, pixel-identical to the loader-linked renderer (3; add -L <Vulkan SDK>\Lib on Windows)
c3c compile-test -D EGUI_VULKAN --libdir vendor --lib vulkan 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_vulkan/**' tests/egui_vulkan_layer_test.c3

# AccessKit on Windows: the UI Automation adapter (accesskit_windows) and its Rust tests, read through the UIA client on hidden windows, no input (13)
c3c compile-test 'src/accesskit/**' 'src/accesskit_windows/**' tests/accesskit_windows_test.c3

# AccessKit on egui_win32: a UIA client reads and invokes the widgets of a hidden egui window (1)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/accesskit_windows/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_winit/**' 'src/egui_win32/**' tests/egui_win32_accesskit_test.c3

# AccessKit on Linux: the AT-SPI adapter (accesskit_unix, accesskit_atspi_common): Rust's adapter tests, the wire values and the rest of the API (`Rect`, `Error`, the event shapes, `ActionHandlerWrapper`, the ids and the `map_*` walks) (18), the simplified API (`accesskit_atspi_common::simplified`: Rust's tests and the Accessible, Cache and Event checks, 7), Rust's `CacheInterface` tests (5), and a D-Bus round trip on a private session bus: a fake AT-SPI registry embeds the app and a client reads names, roles, states, text and the cache back, invokes an action, calls every AT-SPI interface object (Accessible, Action, Component, Value, Selection, Text, EditableText, Document, Hyperlink, Image, Cache) and sees the events (1). Needs dbus-run-session (package dbus) and libdbus-1-3
dbus-run-session -- c3c compile-test 'src/accesskit/**' 'src/accesskit_unix/**' tests/accesskit_atspi_common_test.c3 tests/accesskit_atspi_simplified_test.c3 tests/accesskit_unix_test.c3

# AccessKit on macOS, run on any OS: the platform-independent logic of the NSAccessibility adapter (accesskit_macos): role and subrole mapping, what the node elements expose, allowed selectors, action requests, the events of tree updates and the NSRange / text conversions (47). The Objective-C part is type-checked only (see Cocoa below)
c3c compile-test -D ACCESSKIT_MACOS_LOGIC 'src/accesskit/**' 'src/accesskit_macos/**' tests/accesskit_macos_test.c3

# AccessKit on egui_x11, on Linux with an X display: the fake AT-SPI registry reads the widgets of a hidden egui window and clicks its button through DoAction (7: with the D-Bus round trip and the cache tests above, whose file it shares)
dbus-run-session -- c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/accesskit_unix/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_winit/**' 'src/egui_x11/**' src/egui_extras/image/png.c3 tests/accesskit_unix_test.c3 tests/egui_x11_accesskit_test.c3

# X11 + Vulkan, on Linux, including XDND, XIM, XRandR, Xcursor, XShape, PNG/INCR/PRIMARY clipboard against the real X server, two windows on one connection and two Vulkan viewports (32)
c3c compile-test -D EGUI_VULKAN --libdir vendor --lib vulkan 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/accesskit_unix/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_winit/**' 'src/egui_x11/**' 'src/egui_vulkan/**' src/egui_extras/image/png.c3 tests/egui_x11_test.c3 tests/egui_vulkan_test.c3

# OpenGL (21, including two GLFW windows sharing GL objects; the render and window tests need GLFW and a display; Linux needs libgl-dev)
c3c compile-test -D EGUI_GLFW -D EGUI_GLOW --libdir vendor --lib glfw --lib opengl 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_winit/**' 'src/egui_glow/**' 'src/egui_glfw/**' tests/egui_glow_test.c3 tests/egui_glfw_test.c3

# SDL3 (13, including two windows and a shared GL context)
c3c compile-test -D EGUI_SDL3 --libdir vendor --lib sdl3 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_winit/**' 'src/egui_sdl3/**' tests/egui_sdl3_test.c3

# std::gfx (8: key map, event translation with fake events, a hidden window, a GL context, a Vulkan-ready window; the
# window tests are skipped without a display. Linux: on X11; needs the X11, Xext, Xrandr, GL and xkbcommon .so links)
c3c compile-test -D EGUI_GFX 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/accesskit_windows/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_winit/**' 'src/egui_win32/**' 'src/egui_gfx/**' tests/egui_gfx_test.c3
# Linux:
c3c compile-test -D EGUI_GFX 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_winit/**' 'src/egui_gfx/**' tests/egui_gfx_test.c3

# WebGPU (18, including two windows painted by one Painter, the DirectComposition topmost visual and allocator ownership)
c3c compile-test -D EGUI_WGPU --libdir vendor --lib webgpu 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/raw_window_handle/**' 'src/egui_wgpu/**' tests/egui_wgpu_test.c3

# Web input and painting logic, run natively (10)
c3c compile-test tests/egui_web_test.c3 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' src/egui_web/input.c3 src/egui_web/paint.c3

# System font fallback (4; -D EGUI_SYSTEM_FONT_TESTS adds Rust's five #[ignore]d tests, which need CJK and Thai system fonts: 9)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_system_font_provider/**' tests/egui_system_font_provider_test.c3

# egui_kittest: the headless test harness and the Rust kittest tests of egui_kittest, egui and egui_extras, with CPU-rendered snapshots in tests/snapshots (set UPDATE_SNAPSHOTS=1 to rewrite them, KITTEST_RECORD=1 to record each harness as an animated PNG), and the hit-test tests of egui_tests (186)
c3c compile-test -D EGUI_KITTEST 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_extras/**' 'src/egui_kittest/**' tests/egui_kittest_test.c3 tests/egui_kittest_accesskit_test.c3 tests/egui_kittest_egui_test.c3 tests/egui_kittest_snapshot_test.c3 tests/egui_kittest_features_test.c3

# the styling framework with egui_kittest: styled sizes and colours, classes and class scopes, hover and press transitions, gradients, theme switching, default rendering unchanged by an installed sheet (6)
c3c compile-test -D EGUI_KITTEST 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_extras/**' 'src/egui_kittest/**' tests/egui_kittest_styling_test.c3

# the widget gallery stress test: the demo of examples/widget_gallery_vulkan (src/gallery/) driven headless by egui_kittest,
# every category at 1280x800 and 320x240 at 1 and 2 pixels per point, a fixed-seed interaction fuzz per category through
# the AccessKit tree (clicks, right clicks, hovers, focus and typing, drags, AccessKit increment / decrement / set value,
# then random pointer, wheel, key and text events), every Window variant dragged, resized and closed, the Docking page's
# tabs dragged to split, group and float and its window docked back, every node of the Node graph page clicked and
# dragged and an edge drawn, both theme files parsed and every page run under each, a broken theme file keeping the
# previous theme, dark / light and the themes switched and reloaded mid-run, panel edges and sliders dragged; after each
# frame no NaN in the shapes, the tessellated meshes (indices in range, finite positions and UVs) or the AccessKit
# bounds, and no leaks; the Flex & Grid page under every playground setting and resized from 1280 to 320 points wide and back;
# the Menus page: toolbar buttons and overflow menu, the command palette by shortcut and button (typing, Enter, Escape),
# the grid menu and grid context menu, the segmented controls, the radial menu by button and right-press, and the nested radial menu beside it (picks one and two rings out) (32, about two minutes)
c3c compile-test -D EGUI_KITTEST 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_extras/**' 'src/egui_plot/**' 'src/egui_dock/**' 'src/egui_graph/**' 'src/egui_kittest/**' 'examples/widget_gallery_vulkan/src/gallery/**' tests/egui_widget_gallery_stress_test.c3

# egui_kittest with the wgpu test renderer (headless wgpu-native readback; each test returns early without a wgpu adapter) (3)
c3c compile-test -D EGUI_KITTEST -D EGUI_WGPU --libdir vendor --lib webgpu 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_extras/**' 'src/egui_kittest/**' 'src/raw_window_handle/**' 'src/egui_wgpu/**' tests/egui_kittest_wgpu_test.c3

# egui_kittest with eframe apps (build_eframe, new_eframe, spawn_eframe_app; use 'src/accesskit_unix/**' 'src/egui_x11/**' instead of 'src/accesskit_windows/**' 'src/egui_win32/**' on Linux) (4)
c3c compile-test -D EGUI_KITTEST -D EGUI_KITTEST_EFRAME 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/accesskit_windows/**' 'src/egui/**' 'src/egui_extras/**' 'src/egui_kittest/**' 'src/raw_window_handle/**' 'src/eframe/**' 'src/egui_winit/**' 'src/egui_win32/**' tests/egui_kittest_eframe_test.c3

# Inspection protocol and plugin, including a loopback TCP round trip and the AccessKit tree (11)
c3c compile-test 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/egui/**' 'src/egui_inspection/**' tests/egui_inspection_test.c3

# Cocoa and the macOS AccessKit adapter (with the port of accesskit_macos's Rust SubclassingAdapter integration tests), type-check only
c3c compile-only --testing -C --target macos-aarch64 -D EGUI_VULKAN --libdir vendor --lib vulkan 'src/emath/**' 'src/ecolor/**' 'src/epaint/**' 'src/accesskit/**' 'src/accesskit_macos/**' 'src/egui/**' 'src/raw_window_handle/**' 'src/egui_winit/**' 'src/egui_vulkan/**' 'src/egui_cocoa/**' src/egui_extras/image/png.c3 tests/egui_cocoa_test.c3 tests/accesskit_macos_test.c3
```

## Fonts and licenses

egui.c3l is licensed like egui: MIT OR Apache-2.0, at your option (see `LICENSE`). The AccessKit port carries
AccessKit's MIT / Apache-2.0 notice and the Chromium BSD notice of the code AccessKit derives from Chromium, also in
`LICENSE`.

`fonts/` holds egui's bundled fonts, embedded into the binary with `$embed`:

| Font | License |
|---|---|
| Ubuntu-Light | `fonts/UFL.txt` |
| Hack | `fonts/Hack-Regular.txt` |
| Noto Emoji | `fonts/OFL.txt` |
| emoji-icon-font | MIT, `fonts/emoji-icon-font-mit-license.txt` |
| egui-icons (subset of emoji-icon-font) | MIT, `fonts/egui-icons.txt` |

Use `font_definitions::system()` if you want system fonts instead.

## Not ported and known limits

- GLFW: IME, clipboard images, hovered files and resize increments (GLFW has no API for them); SDL3: hovered files, mouse passthrough and resize increments (no SDL API); macOS: CursorGrab CONFINED (as in winit)
- `EmbeddedView` (multiple viewports are real OS windows on every native renderer; the web runner embeds them as egui `Window`s)
- Image formats other than PNG, JPEG, WebP, GIF, BMP, TGA and SVG (no TIFF, AVIF, ...); SVG `text`, `image`, `clipPath`, `mask` and `filter`; arithmetic-coded and 12-bit JPEG
- `https://` image URIs (no TLS); plain `http://` works
- syntect grammars and `.tmTheme` files (the syntect API runs on the built-in tokenizer and theme palettes)
- `Label` ellipsis truncation
- Window transparency on X11
- macOS has never been run
