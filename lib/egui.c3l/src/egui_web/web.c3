<*
 egui_web: the browser integration of egui (the web part of Rust's eframe, plus the painter of
 egui-wgpu). Compiled for wasm only; runs inside web/egui.js, which:

  * loads the .wasm, provides the `egui` imports below and calls the `egui_*` exports,
  * forwards DOM input (pointer, wheel, keyboard, clipboard, focus, resize) to the active State,
  * paints the command buffer of `Painter.paint_and_update_textures` with WebGPU (WebGL2 if
    WebGPU is unavailable),
  * calls `egui_frame` (exported by eframe's WebRunner) from requestAnimationFrame.

 Strings from JavaScript are written into a scratch buffer (`egui_scratch`) and passed by length.
 Most apps use this through eframe::WebRunner.
*>
module egui_web @feat(WASM);
import egui, emath, ecolor, epaint, std::io, std::io::os, std::collections::list;

// ---------------------------------------------------------------- imports from egui.js

<* Milliseconds since the page loaded (performance.now()). *>
extern fn double js_now() @wasm("egui", "js_now");
<* Run the paint commands (see paint.c3) of one frame. *>
extern fn void js_paint(uint* words, usz count) @wasm("egui", "js_paint");
<* Attach to the canvas with this id. Returns 1 (WebGPU), 2 (WebGL2) or 0 (failure). *>
extern fn int js_start(char* canvas_id, usz len, int force_webgl) @wasm("egui", "js_start");
<* Remove the event listeners and stop the frame loop. *>
extern fn void js_stop() @wasm("egui", "js_stop");
<* The largest texture side of the GPU. *>
extern fn uint js_max_texture_side() @wasm("egui", "js_max_texture_side");
<* Write the GPU adapter name (UTF-8) into `buf`; returns its full length. *>
extern fn usz js_adapter_name(char* buf, usz cap) @wasm("egui", "js_adapter_name");
<* Set the CSS cursor of the canvas. *>
extern fn void js_set_cursor(char* name, usz len) @wasm("egui", "js_set_cursor");
<* Put text on the system clipboard (navigator.clipboard). *>
extern fn void js_copy_text(char* text, usz len) @wasm("egui", "js_copy_text");
<* Open a URL (in a new tab if `new_tab`). *>
extern fn void js_open_url(char* url, usz len, int new_tab) @wasm("egui", "js_open_url");
<* Set document.title. *>
extern fn void js_set_title(char* title, usz len) @wasm("egui", "js_set_title");
<* Write to the browser console. `fd` 1 = log, 2 = error; lines are buffered until '\n'. *>
extern fn void js_write(int fd, char* text, usz len) @wasm("egui", "js_write");
<*
 Show (`want_text` = 1) or hide the on-screen keyboard: egui.js keeps its hidden text agent
 `<input>` focused while egui wants text, placed at (x, y) (CSS pixels) for IME popups.
*>
extern fn void js_text_agent(int want_text, float x, float y) @wasm("egui", "js_text_agent");
<*
 Interrupt the IME composition of the text agent: its text so far is dropped, and the composition in flight (if the
 browser still finishes it) gives no text (Rust: `TextAgent::interrupt_ime_composition`).
*>
extern fn void js_text_agent_interrupt() @wasm("egui", "js_text_agent_interrupt");
<* 1 if the browser prefers a dark color scheme, 0 if light. *>
extern fn int js_prefers_dark() @wasm("egui", "js_prefers_dark");
<* Copy localStorage item `key` into `buf` (at most `cap` bytes); returns its byte length, or -1 if missing. *>
extern fn int js_storage_get(char* key, usz key_len, char* buf, usz cap) @wasm("egui", "js_storage_get");
<* Set localStorage item `key` to `value`; returns 0 if the browser refused (quota, privacy mode). *>
extern fn int js_storage_set(char* key, usz key_len, char* value, usz value_len) @wasm("egui", "js_storage_set");

<* localStorage is missing, full or refused the access. *>
excuse STORAGE_UNAVAILABLE;

<*
 The localStorage item `key` (allocated with `allocator`).
 @return? NOT_FOUND : "no such item (or localStorage is not available)"
*>
fn char[]? storage_get(Allocator allocator, String key)
{
	int len = js_storage_get(key.ptr, key.len, null, 0);
	if (len < 0) return NOT_FOUND~;
	char[] buf = alloc::alloc_array(allocator, char, (sz)len + 1)[:len];
	js_storage_get(key.ptr, key.len, buf.ptr, buf.len);
	return buf;
}

<*
 Set the localStorage item `key` to `value`.
 @return? STORAGE_UNAVAILABLE
*>
fn void? storage_set(String key, String value)
{
	if (!js_storage_set(key.ptr, key.len, value.ptr, value.len)) return STORAGE_UNAVAILABLE~;
}

<* Seconds since the page loaded. *>
fn double now() => js_now() / 1000.0;

<* Send stdout/stderr (io::printn etc.) to the browser console. *>
fn void init_console() @init(2000) @private
{
	os::native_fwrite_fn = fn sz?(void* file, char[] buffer) {
		js_write((int)(uptr)file, buffer.ptr, buffer.len);
		return buffer.len;
	};
	os::native_fflush_fn = fn void?(void* file) {};
	io::stdout_file.file = (void*)(uptr)1;
	io::stderr_file.file = (void*)(uptr)2;
}

// io::printfn & co. call libc's fwrite/fflush directly; without libc they would trap.
<* libc fwrite to the console: stream 1 = stdout, 2 = stderr. *>
fn usz c_fwrite(void* ptr, usz size, usz nmemb, void* stream) @export("fwrite")
{
	js_write((int)(uptr)stream, ptr, size * nmemb);
	return nmemb;
}
<* libc fflush: nothing to flush (egui.js buffers lines). *>
fn int c_fflush(void* stream) @export("fflush") => 0;
<* libc fputc to the console. *>
fn int c_fputc(int c, void* stream) @export("fputc")
{
	char ch = (char)c;
	js_write((int)(uptr)stream, &ch, 1);
	return c;
}

// ---------------------------------------------------------------- libm

// Freestanding wasm has no libm, but LLVM lowers math::min/max (minnum/maxnum) and log10 to
// libm calls. These are the C semantics: a NaN argument is ignored.
<* Math functions provided by web/egui.js. *>
extern fn double js_log10(double x) @wasm("egui", "js_log10");

<* libm fminf. *>
fn float c_fminf(float a, float b) @export("fminf") => a != a ? b : (b != b ? a : (a < b ? a : b));
<* libm fmaxf. *>
fn float c_fmaxf(float a, float b) @export("fmaxf") => a != a ? b : (b != b ? a : (a > b ? a : b));
<* libm fmin. *>
fn double c_fmin(double a, double b) @export("fmin") => a != a ? b : (b != b ? a : (a < b ? a : b));
<* libm fmax. *>
fn double c_fmax(double a, double b) @export("fmax") => a != a ? b : (b != b ? a : (a > b ? a : b));
<* libm log10 (Math.log10). *>
fn double c_log10(double x) @export("log10") => js_log10(x);

// ---------------------------------------------------------------- strings from JavaScript

<*
 A buffer of at least `len` bytes that JavaScript writes strings into before an `egui_on_*` call: the active State's
 scratch buffer (allocated with its allocator, freed with it). Without an active State the strings are ignored by the
 `egui_on_*` call anyway, so they go to the temp allocator.
*>
fn char* egui_scratch(sz len) @wasm("egui_scratch")
{
	if (!active_state) return mem::temp_array(char, len > 0 ? len : 1).ptr;
	return active_state.scratch_buffer(len);
}

<* The active State's scratch[offset:len] as a String (empty if out of range or without an active State). *>
fn String scratch_str(sz offset, sz len) @local => active_state ? active_state.scratch_str(offset, len) : "";

// ---------------------------------------------------------------- input exports

<* The State that receives the DOM events (set by the runner; one per page). *>
State* active_state;

<* Route the DOM events to `state` (null: ignore them). *>
fn void set_active_state(State* state) => active_state = state;

<* Export: the canvas was resized (CSS pixels) or devicePixelRatio changed. *>
fn void egui_on_resize(float css_width, float css_height, float dpr) @wasm("egui_on_resize")
{
	if (active_state) active_state.on_resize(css_width, css_height, dpr);
}

<* Export: the `MOD_*` modifier bits of the current DOM event. *>
fn void egui_on_modifiers(uint bits) @wasm("egui_on_modifiers")
{
	if (active_state) active_state.set_modifiers(bits);
}

<* Export: `pointermove` at (x, y) CSS pixels relative to the canvas. *>
fn void egui_on_pointer_move(float x, float y) @wasm("egui_on_pointer_move")
{
	if (active_state) active_state.on_pointer_move(x, y);
}

<* Export: `pointerdown` (pressed = 1) or `pointerup` with DOM button number. *>
fn void egui_on_pointer_button(float x, float y, int button, int pressed) @wasm("egui_on_pointer_button")
{
	if (active_state) active_state.on_pointer_button(x, y, button, pressed != 0);
}

<* Export: the pointer left the canvas, or a touch ended. *>
fn void egui_on_pointer_leave() @wasm("egui_on_pointer_leave")
{
	if (active_state) active_state.on_pointer_leave();
}

<* Export: `wheel` event with DOM deltaMode and deltas. *>
fn void egui_on_wheel(int delta_mode, float dx, float dy) @wasm("egui_on_wheel")
{
	if (active_state) active_state.on_wheel(delta_mode, dx, dy);
}

<* `key` is scratch[0:key_len], `code` follows it. Returns bit 0 = preventDefault, bit 1 = stopPropagation. *>
fn int egui_on_key(sz key_len, sz code_len, int pressed, int repeat) @wasm("egui_on_key")
{
	if (!active_state) return 2;
	return active_state.on_key_flags(scratch_str(0, key_len), scratch_str(key_len, code_len), pressed != 0, repeat != 0);
}

<* Export: the canvas (or its text agent) gained (1) or lost (0) keyboard focus. *>
fn void egui_on_focus(int focused) @wasm("egui_on_focus")
{
	if (active_state) active_state.on_focus(focused != 0);
}

<* Export: the browser fired `copy`. *>
fn void egui_on_copy() @wasm("egui_on_copy")
{
	if (active_state) active_state.on_copy();
}

<* Export: the browser fired `cut`. *>
fn void egui_on_cut() @wasm("egui_on_cut")
{
	if (active_state) active_state.on_cut();
}

<* Text typed through the text agent (IME, virtual keyboard) is scratch[0:len]. *>
fn void egui_on_text(sz len) @wasm("egui_on_text")
{
	if (active_state) active_state.on_text(scratch_str(0, len));
}

<* The pasted text is scratch[0:len]. *>
fn void egui_on_paste(sz len) @wasm("egui_on_paste")
{
	if (active_state) active_state.on_paste(scratch_str(0, len));
}

// ---------------------------------------------------------------- output

<*
 Apply egui's platform output: cursor icon, copied text -> clipboard, open_url -> browser, and
 the on-screen keyboard (`wants_keyboard`: Context.wants_keyboard_input()).
*>
fn void State.handle_platform_output(&self, PlatformOutput* output, bool wants_keyboard = false)
{
	// Rust `AppRunner::handle_platform_output`: egui moved the focus away from the text that was being composed.
	if (output.has_ime && output.ime.should_interrupt_composition) js_text_agent_interrupt();
	if (wants_keyboard != self.wants_text || output.has_ime_rect)
	{
		self.wants_text = wants_keyboard;
		Pos2 at = output.has_ime_rect ? output.ime_rect.min : self.pointer_pos;
		js_text_agent(wants_keyboard ? 1 : 0, at.x, at.y);
	}
	if (!self.cursor_set || output.cursor_icon != self.cursor_icon)
	{
		self.cursor_icon = output.cursor_icon;
		self.cursor_set = true;
		String name = cursor_css_name(output.cursor_icon);
		js_set_cursor(name.ptr, name.len);
	}
	if (output.copied_text.len) js_copy_text(output.copied_text.ptr, output.copied_text.len);
	if (output.open_url.len) js_open_url(output.open_url.ptr, output.open_url.len, 1);
}

<* Set the page title (ViewportCommand TITLE). *>
fn void set_title(String title) => js_set_title(title.ptr, title.len);

// ---------------------------------------------------------------- painter

<* Which browser graphics API paints. *>
enum GraphicsApi : char
{
	NONE,
	WEBGPU,
	WEBGL2,
}

<* The web painter: egui-wgpu's job, done by egui.js from one command buffer per frame. *>
struct Painter
{
	PaintCommands commands;
	GraphicsApi api;
}

<* No canvas with the given id, or neither WebGPU nor WebGL2 is available. *>
excuse CANVAS_NOT_FOUND;

<*
 Attach to the `<canvas id=canvas_id>` and create the WebGPU (or WebGL2) context. The command buffers are allocated
 with `allocator`.
 @return? CANVAS_NOT_FOUND : "no such canvas, or neither WebGPU nor WebGL2 works"
*>
fn void? Painter.init(&self, String canvas_id, bool force_webgl = false, Allocator allocator = mem)
{
	*self = {};
	int api = js_start(canvas_id.ptr, canvas_id.len, force_webgl ? 1 : 0);
	if (api == 0) return CANVAS_NOT_FOUND~;
	self.api = api == 1 ? WEBGPU : WEBGL2;
	self.commands.init(allocator);
}

<* Stop painting and free the buffers. *>
fn void Painter.destroy(&self)
{
	js_stop();
	self.commands.free();
	self.api = NONE;
}

<* The largest texture width/height the GPU supports (give this to egui). *>
fn uint Painter.max_texture_side(&self) => js_max_texture_side();

<* Name of the GPU adapter ("WebGL2" when WebGL paints), allocated with `allocator`. *>
fn String Painter.adapter_name(&self, Allocator allocator)
{
	char[256] buf;
	usz len = js_adapter_name(&buf, buf.len);
	if (len > buf.len) len = buf.len;
	return ((String)buf[:len]).copy(allocator);
}

<*
 Upload the texture changes, paint `primitives` (cleared to `clear`, running `CallbackFn` paint
 callbacks synchronously) and free textures, like egui-wgpu's Renderer used by eframe.
 @param size_px : "canvas size in physical pixels"
*>
fn void Painter.paint_and_update_textures(&self, uint[<2>] size_px, float pixels_per_point, Color32 clear,
                                          ClippedPrimitive[] primitives, TexturesDelta* textures_delta)
{
	self.commands.encode(size_px, pixels_per_point, clear, primitives, textures_delta);
	painting = &self.commands;
	defer painting = null;
	js_paint(self.commands.words.entries, (usz)self.commands.words.len());
}

<* The commands egui.js is painting (set during js_paint), for egui_paint_callback. *>
PaintCommands* painting @local;

<* Called by egui.js for a CALLBACK command: run `egui_web::CallbackFn` paint callback `index`. *>
fn void egui_paint_callback(uint index) @wasm("egui_paint_callback")
{
	if (painting) painting.run_callback(index);
}
