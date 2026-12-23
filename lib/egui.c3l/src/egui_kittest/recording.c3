<*
 Record an egui session (Rust: `egui_kittest/src/recording.rs`).

 The recorder is an egui `Plugin`, so it can record any `Context`, not just a `Harness`. It requests a screenshot from
 the integration for each selected pass (the harness fulfills it with its `TestRenderer`).

 Difference from Rust: Rust streams the frames into `ffmpeg` and writes an H.264 MP4. This port encodes the video
 itself, without external tools, as an animated PNG (`RecordingFormat.APNG`, the default; apng.c3): lossless, playing
 forever, shown by every browser. `RecordingOptions.path` gets the extension `.png` (so Rust's `session.mp4` is written
 to `session.png`). The frame timing is Rust's: one frame time (`1 / frame_rate`) per captured frame, unchanged frames
 omitted, the last frame held for about a second more.

 `RecordingFormat.PNG_FRAMES` writes the frames as numbered PNGs instead: `RecordingOptions.path` with its extension
 removed is a directory that receives `frame_00001.png`, `frame_00002.png`, ... and `frames.ffconcat`, an ffmpeg
 concat list with the duration of each frame. To get Rust's MP4, run
 `ffmpeg -f concat -i frames.ffconcat -c:v libx264 -pix_fmt yuv420p out.mp4` in that directory.

 See `Harness.start_recording` / `Harness.finish_recording`.
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM);
import egui, epaint, emath, ecolor, egui_kittest::config, egui_kittest::recording_plugin, std::io, std::os::env, std::time, std::collections::list, std::math @norecurse;

<*
 Name of the environment variable that records every `Harness` in the process (Rust: `RECORD_ENV_VAR`).

 Every harness records itself and saves its frames when it is freed, whether the test passed or not:

 - `KITTEST_RECORD=1` writes to `{output_path}/recordings/recording_{recording_id}.png` (Rust names the file after the
   test thread; the C3 test runner has no test name to give)
 - `KITTEST_RECORD=open` writes to a temporary file and shows it in the default viewer
*>
const String RECORD_ENV_VAR = "KITTEST_RECORD";

<*
 What went wrong when saving a recording (Rust: the variants of `RecordingError`). The data of the variant is in a
 `RecordingError`, filled in by `Harness.finish_recording` / `RecordingPlugin.finish`.

 RECORDING_NOT_RECORDING: no recording was running.
 RECORDING_NO_FRAMES: the recording did not capture a single frame.
 RECORDING_IO: failed to create or write the output file or directory.
*>
excuse RECORDING_NOT_RECORDING, RECORDING_NO_FRAMES, RECORDING_IO;

<*
 Errors that can occur when saving a recording (Rust: `RecordingError`).

 `kind` is the fault (zero when there is no error): `RECORDING_NOT_RECORDING` (`NotRecording`), `RECORDING_NO_FRAMES`
 (`NoFrames`) or `RECORDING_IO` (`Io { path, err }`, with `path` and `err` set). Rust's `Ffmpeg { message }` has no
 counterpart: this port encodes the recording itself and never runs `ffmpeg`.

 `path` is allocated with `allocator` (zero, as in `RecordingError error;`: `mem`): release with `free()`.
 Printable with `%s` (Rust: `Display for RecordingError`).
*>
struct RecordingError (Printable)
{
	fault kind;
	<* `RECORDING_IO`: the file or directory we failed to write. *>
	String path;
	<* `RECORDING_IO`: the underlying error (an io fault). *>
	fault err;
	<* The allocator of `path` (zero: `mem`); kept by `free`. *>
	Allocator allocator;
}

<* Release `path` and reset to "no error" (keeping the allocator). *>
fn void RecordingError.free(&self)
{
	Allocator allocator = self.allocator;
	if (self.path.ptr) self.path.free(allocator ?: mem);
	*self = { .allocator = allocator };
}

<* Is this an error (Rust: `Result::is_err`)? *>
fn bool RecordingError.is_err(&self) @inline => (bool)self.kind;

<* The message of the error (Rust: `Display for RecordingError`). *>
fn sz? RecordingError.to_format(&self, Formatter* f) @dynamic
{
	switch (self.kind)
	{
		case RECORDING_NOT_RECORDING: return f.print("No recording is running");
		case RECORDING_NO_FRAMES: return f.print("The recording contains no frames");
		case RECORDING_IO: return f.printf("Failed to write %s: %s", self.path, self.err);
		default:
			if (!self.kind) return f.print("Ok");
			return f.printf("%s", self.kind);
	}
}

<* Fill `error` (when not null) with a fault and, for `RECORDING_IO`, the path and the io fault. *>
fn void set_recording_error(RecordingError* error, fault kind, String path = "", fault err = {}) @private
{
	if (!error) return;
	error.free();
	error.kind = kind;
	error.err = err;
	if (path.len) error.path = path.copy(error.allocator ?: mem);
}

<* How a recording is written (C3 only: Rust always writes an MP4 through `ffmpeg`). *>
enum RecordingFormat
{
	<* An animated PNG at `RecordingOptions.path` with the extension `.png` (the default). *>
	APNG,
	<* Numbered PNG frames and an ffmpeg concat list in the directory `RecordingOptions.path` without its extension. *>
	PNG_FRAMES,
}

<* How to record. Pass this to `Harness.start_recording` or `recording_plugin::new` (Rust: `RecordingOptions`). *>
struct RecordingOptions
{
	<*
	 Where to write the recording (Rust: the MP4 path). With `RecordingFormat.APNG` the extension becomes `.png`; with
	 `PNG_FRAMES` the extension is removed and the rest is the directory of the frames (see the module documentation).
	 Borrowed: the plugin copies it.
	*>
	String path;
	<* Frames per second. *>
	float frame_rate;
	<*
	 Save the recording when the integration shuts down (`Context.on_exit`, which `Harness.free` calls).
	 Without this you must call `Harness.finish_recording` yourself.
	*>
	bool auto_save;
	<* Show the saved recording (with `PNG_FRAMES`: its first frame) in the default viewer. *>
	bool open;
	<* How to write the recording (C3 only; default: an animated PNG). *>
	RecordingFormat format;
}

<* Record to `path` at the given frame rate (Rust: `RecordingOptions::new`), as an animated PNG. *>
fn RecordingOptions recording_options(String path, float frame_rate) => { path, frame_rate, false, false, APNG };

<* The highest frame rate we ask an encoder for (Rust: `MAX_FRAME_RATE`). *>
const float MAX_FRAME_RATE = 100.0f;

<*
 Records a `Context` using the integration's screenshot support (Rust: `RecordingPlugin`).

 Register it with `Context.add_plugin`, or let `Harness.start_recording` do it for you.

 The plugin is self-contained: it adds a SCREENSHOT viewport command to each selected pass and receives the rendered
 image directly from the integration.
*>
struct RecordingPlugin (Plugin)
{
	RecordingOptions options; // `options.path` is owned (allocated with `allocator`)
	<* The directory of the frames, with `PNG_FRAMES` (owned, `allocator`). *>
	String dir;
	<* The animated PNG file, with `APNG` (owned, `allocator`). *>
	String file;
	<* The frames of the animated PNG so far (Rust: `Mp4Stream`). *>
	ApngEncoder apng;
	<* The paths and the frame images (see `recording_plugin::new`). *>
	Allocator allocator;
	<* While `false` the plugin captures no frames. *>
	bool active;
	<* The first error, kept until `finish`. *>
	fault error;
	<* With `error == RECORDING_IO`: the path that could not be written (owned, `allocator`) and the io fault. *>
	String error_path;
	fault error_err;
	<* How many frames were written. *>
	usz frame_count;
	<* The size of the first frame, and the even canvas every frame is fit into (Rust: `Mp4Stream`). *>
	uint[<2>] source_size;
	uint[<2>] canvas_size;
	bool warned_about_resize;
	<* The last frame written (to drop duplicates), allocated with `allocator`. *>
	RgbaImage last_frame;
}

<* Plugin name, used when profiling. *>
fn String RecordingPlugin.debug_name(&self) @dynamic => "egui_kittest::RecordingPlugin";

<* Is the plugin capturing frames? Rust: `RecordingPlugin::is_active`. *>
fn bool RecordingPlugin.is_active(&self) @inline => self.active;

<* The path of frame `n` (1-based), allocated with tmem. *>
fn String RecordingPlugin.frame_path(&self, usz n) @private => string::tformat("%s/frame_%05d.png", self.dir, n);

<* Remember a failed write of `path` for `finish` and return `RECORDING_IO`. *>
fn fault RecordingPlugin.io_error(&self, String path, fault err) @private
{
	if (self.error_path.ptr) self.error_path.free(self.allocator);
	self.error_path = path.copy(self.allocator);
	self.error_err = err;
	return RECORDING_IO;
}

<*
 Finish writing the captured frames and return the path of the animated PNG (with `PNG_FRAMES`: the directory of the
 frames), allocated with `allocator`. Rust: `RecordingPlugin::finish` (which returns the MP4 path).
 @param error : "If not null, receives the details of a failure (free with `RecordingError.free`)"
 @return? RECORDING_NO_FRAMES, RECORDING_IO
*>
fn String? RecordingPlugin.finish(&self, Allocator allocator, RecordingError* error = null)
{
	self.active = false;
	if (self.error)
	{
		fault err = self.error;
		set_recording_error(error, err, self.error_path, self.error_err);
		self.error = {};
		self.error_err = {};
		if (self.error_path.ptr) self.error_path.free(self.allocator);
		self.error_path = {};
		self.cancel();
		return err~;
	}
	if (!self.frame_count)
	{
		set_recording_error(error, RECORDING_NO_FRAMES);
		return RECORDING_NO_FRAMES~;
	}
	// Every frame is shown for one frame time, the last one for about a second more (Rust: `hold`).
	usz hold = (usz)math::round(math::clamp(self.options.frame_rate, 1.0f, MAX_FRAME_RATE));
	if (self.options.format == APNG)
	{
		self.apng.hold_last((uint)hold);
		fault err = @catch(self.apng.save(self.file));
		self.apng.free();
		self.last_frame.free();
		self.frame_count = 0;
		if (err)
		{
			set_recording_error(error, RECORDING_IO, self.file, err);
			return RECORDING_IO~;
		}
		return self.file.copy(allocator);
	}
	@pool()
	{
		float rate = math::clamp(self.options.frame_rate, 1.0f, MAX_FRAME_RATE);
		DString list;
		list.init(tmem);
		list.append("ffconcat version 1.0\n");
		for (usz i = 1; i <= self.frame_count; i++)
		{
			float duration = (i == self.frame_count ? (float)(hold + 1) : 1.0f) / rate;
			list.appendf("file 'frame_%05d.png'\nduration %.4f\n", i, duration);
		}
		// The concat demuxer needs the last file twice for its duration to count.
		list.appendf("file 'frame_%05d.png'\n", self.frame_count);
		String list_path = string::tformat("%s/frames.ffconcat", self.dir);
		if (catch err = file::save(list_path, list.str_view()))
		{
			set_recording_error(error, RECORDING_IO, list_path, err);
			return RECORDING_IO~;
		}
	};
	self.last_frame.free();
	self.frame_count = 0;
	return self.dir.copy(allocator);
}

<* Throw away the frames captured so far (delete those written; Rust: `cancel_mp4`). *>
fn void RecordingPlugin.cancel(&self) @private
{
	if (self.options.format == PNG_FRAMES)
	{
		@pool()
		{
			for (usz i = 1; i <= self.frame_count; i++) (void)file::delete(self.frame_path(i));
		};
	}
	self.apng.free();
	self.frame_count = 0;
	self.last_frame.free();
}

<* Add a frame, dropping it if it is a duplicate (Rust: `push_frame`). Takes ownership of `image`. *>
fn void RecordingPlugin.push_frame(&self, RgbaImage image)
{
	// A screenshot can finish after the recording was stopped.
	if (!self.active || self.error)
	{
		image.free();
		return;
	}
	if (catch err = self.push_png_frame(image)) self.error = err;
}

<* Rust: `push_mp4_frame`. Takes ownership of `image`. *>
fn void? RecordingPlugin.push_png_frame(&self, RgbaImage image) @private
{
	if (!self.frame_count && !self.last_frame.pixels.len)
	{
		// The frame directory, or the directory of the animated PNG (Rust: `create_parent_dir`).
		String dir = self.options.format == PNG_FRAMES ? self.dir : parent_dir(self.file);
		fault mkdir_err = dir.len ? @catch(path::mkdir(dir, recursive: true)) : {};
		if (mkdir_err && !path::is_dir(path::tnew(dir)!!))
		{
			image.free();
			return self.io_error(dir, mkdir_err)~;
		}
		self.source_size = { image.width, image.height };
		self.canvas_size = { round_up_to_even(image.width), round_up_to_even(image.height) };
	}
	if ((image.width != self.source_size[0] || image.height != self.source_size[1]) && !self.warned_about_resize)
	{
		String action = image.width <= self.source_size[0] && image.height <= self.source_size[1] ? "padding it" : "scaling it to fit";
		io::eprintfn("warning: recording changed size from %dx%d to %dx%d; %s into the %dx%d recording canvas",
			self.source_size[0], self.source_size[1], image.width, image.height, action, self.canvas_size[0], self.canvas_size[1]);
		self.warned_about_resize = true;
	}
	RgbaImage fitted = fit_to_canvas(image, self.source_size, self.allocator);
	RgbaImage frame = pad_to(&fitted, self.canvas_size, self.allocator);
	fitted.free();
	if (self.last_frame.pixels.len && self.last_frame.pixels == frame.pixels)
	{
		frame.free();
		return;
	}
	if (self.options.format == APNG)
	{
		if (!self.frame_count) self.apng.init(self.allocator, self.canvas_size[0], self.canvas_size[1], self.options.frame_rate);
		self.apng.push(&frame, self.frame_count ? &self.last_frame : null);
	}
	else
	{
		@pool()
		{
			String frame_file = self.frame_path(self.frame_count + 1);
			if (catch err = frame.save(frame_file))
			{
				frame.free();
				return self.io_error(frame_file, err)~;
			}
		};
	}
	self.frame_count++;
	self.last_frame.free();
	self.last_frame = frame;
}

<* A screenshot arrived (the plugin is `user`). *>
fn void on_recording_screenshot(ColorImage* image, void* user) @private
{
	RecordingPlugin* plugin = user;
	plugin.push_frame(color_image_to_rgba(plugin.allocator, image));
}

<* The bytes of a `ColorImage` (premultiplied, like Rust's `Color32::to_array`), allocated with `allocator`. *>
fn RgbaImage color_image_to_rgba(Allocator allocator, ColorImage* image) @private
{
	RgbaImage out = { (uint)image.size[0], (uint)image.size[1], alloc::alloc_array(allocator, char, image.pixels.len * 4), allocator };
	foreach (i, c : image.pixels) out.pixels[i * 4 : 4] = ((char[4])c)[..];
	return out;
}

<* Ask for a screenshot of this pass (Rust: `Plugin::output_hook`). *>
fn void RecordingPlugin.output_hook(&self, Context* ctx, FullOutput* output) @dynamic
{
	if (!self.active) return;
	// This pass is thrown away and never shown, so don't record it.
	if (output.platform_output.requested_discard()) return;
	// Record the pointer too (a new list: the old one is shared with the context).
	List{ClippedShape} shapes;
	shapes.init(ctx.frame_allocator(), output.shapes.len() + 1);
	foreach (s : output.shapes) shapes.push(s);
	push_cursor_shape(ctx, &shapes);
	output.shapes = shapes;
	// `output_hook` runs after the end of the pass, so sending this through `Context` would put it in the next pass.
	// Add it to the output being returned instead (a new list: the old one is shared with the context).
	List{ViewportCommand} commands;
	commands.init(ctx.frame_allocator(), output.viewport_output.commands.len() + 1);
	foreach (c : output.viewport_output.commands) commands.push(c);
	commands.push(viewport_command::screenshot({ &on_recording_screenshot, self }));
	output.viewport_output.commands = commands;
}

<* Save the recording when the integration shuts down, if `auto_save` (Rust: `Plugin::on_exit`). *>
fn void RecordingPlugin.on_exit(&self, Context* ctx) @dynamic => self.save_automatically();

<* Rust: `save_automatically`. *>
fn void RecordingPlugin.save_automatically(&self) @private
{
	if (!self.active || !self.options.auto_save) return;
	bool open = self.options.open;
	@pool()
	{
		RecordingError error = { .allocator = tmem };
		String? saved = self.finish(tmem, &error);
		if (catch err = saved)
		{
			if (err != RECORDING_NO_FRAMES) io::eprintfn("warning: egui_kittest: failed to save the recording: %s", &error);
			return;
		}
		io::eprintfn("warning: egui_kittest: saved a recording to %s", saved);
		if (open)
		{
			String shown = self.options.format == APNG ? saved : string::tformat("%s/frame_00001.png", saved);
			if (catch err = open_in_default_viewer(shown))
			{
				io::eprintfn("warning: egui_kittest: failed to open %s in the default viewer: %s", shown, err);
			}
		}
	};
}

<* Release everything (unfinished frames are deleted; Rust: `Drop for RecordingPlugin`). *>
fn void RecordingPlugin.free(&self)
{
	self.cancel();
	if (self.options.path.ptr) self.options.path.free(self.allocator);
	if (self.dir.ptr) self.dir.free(self.allocator);
	if (self.file.ptr) self.file.free(self.allocator);
	if (self.error_path.ptr) self.error_path.free(self.allocator);
	*self = {};
}

<* Constructors of `RecordingPlugin`. *>
module egui_kittest::recording_plugin @feat(EGUI_KITTEST & !WASM);
import egui_kittest;

<*
 Create a plugin that starts recording right away (Rust: `RecordingPlugin::new`). The path is copied; the paths and
 frame images are allocated with `allocator` (released by `free`).
*>
fn RecordingPlugin new(RecordingOptions options, Allocator allocator = mem)
{
	RecordingPlugin p = { .options = options, .active = true, .allocator = allocator };
	p.options.path = options.path.copy(allocator);
	p.dir = egui_kittest::strip_extension(options.path).copy(allocator);
	p.file = string::format(allocator, "%s.png", p.dir);
	return p;
}

module egui_kittest @feat(EGUI_KITTEST & !WASM);
import egui, epaint, emath, ecolor, egui_kittest::config, egui_kittest::recording_plugin, std::io, std::os::env, std::time, std::collections::list, std::math @norecurse;

<* `path` without its extension (the part after the last `.` of the last path component). *>
fn String strip_extension(String path)
{
	usz start = 0;
	foreach (i, c : path) if (c == '/' || c == '\\') start = (usz)i + 1;
	for (usz i = path.len; i > start; i--)
	{
		if (path[i - 1] == '.') return i - 1 > start ? path[:i - 1] : path;
	}
	return path;
}

<* The directory part of `path` ("" if there is none). *>
fn String parent_dir(String path) @private
{
	for (usz i = path.len; i > 0; i--)
	{
		if (path[i - 1] == '/' || path[i - 1] == '\\') return path[:i - 1];
	}
	return "";
}

fn uint round_up_to_even(uint value) @private => value + value % 2;

<* Copy `image` into the top-left corner of a transparent image of the given size (Rust: `pad_to`). Allocated with `allocator`. *>
fn RgbaImage pad_to(RgbaImage* image, uint[<2>] size, Allocator allocator = mem)
{
	if (image.width == size[0] && image.height == size[1]) return image.copy(allocator);
	RgbaImage padded = { size[0], size[1], alloc::new_array(allocator, char, (sz)size[0] * size[1] * 4), allocator };
	uint w = math::min(image.width, size[0]);
	uint h = math::min(image.height, size[1]);
	for (uint y = 0; y < h; y++)
	{
		padded.pixels[(sz)y * size[0] * 4 : (sz)w * 4] = image.pixels[(sz)y * image.width * 4 : (sz)w * 4];
	}
	return padded;
}

<*
 Fit a frame into the fixed recording canvas (Rust: `fit_to_canvas`). Takes ownership of `image`; the result is
 allocated with `allocator` (or is `image` itself, if it already has the size).

 Smaller frames keep their original size and are padded. Frames that exceed the canvas are
 scaled down proportionally (an area-averaging filter; Rust uses `image`'s Triangle filter), then padded along the
 remaining axis.
*>
fn RgbaImage fit_to_canvas(RgbaImage image, uint[<2>] size, Allocator allocator = mem)
{
	if (image.width == size[0] && image.height == size[1]) return image;
	if (image.width <= size[0] && image.height <= size[1])
	{
		RgbaImage padded = pad_to(&image, size, allocator);
		image.free();
		return padded;
	}
	double scale = math::min((double)size[0] / image.width, (double)size[1] / image.height);
	uint sw = (uint)math::clamp(math::round(image.width * scale), 1.0, (double)size[0]);
	uint sh = (uint)math::clamp(math::round(image.height * scale), 1.0, (double)size[1]);
	RgbaImage scaled = resize_area(allocator, &image, sw, sh);
	image.free();
	RgbaImage padded = pad_to(&scaled, size, allocator);
	scaled.free();
	return padded;
}

<* Downscale by averaging the source pixels that each destination pixel covers. Allocated with `allocator`. *>
fn RgbaImage resize_area(Allocator allocator, RgbaImage* src, uint width, uint height) @private
{
	RgbaImage out = { width, height, alloc::new_array(allocator, char, (sz)width * height * 4), allocator };
	double sx = (double)src.width / width;
	double sy = (double)src.height / height;
	for (uint y = 0; y < height; y++)
	{
		uint y0 = (uint)math::floor((double)y * sy);
		uint y1 = math::max(y0 + 1, math::min(src.height, (uint)math::ceil((double)(y + 1) * sy)));
		for (uint x = 0; x < width; x++)
		{
			uint x0 = (uint)math::floor((double)x * sx);
			uint x1 = math::max(x0 + 1, math::min(src.width, (uint)math::ceil((double)(x + 1) * sx)));
			double[4] sum;
			for (uint yy = y0; yy < y1; yy++)
			{
				for (uint xx = x0; xx < x1; xx++)
				{
					for (usz c = 0; c < 4; c++) sum[c] += src.pixels[((sz)yy * src.width + xx) * 4 + c];
				}
			}
			double n = (double)(y1 - y0) * (double)(x1 - x0);
			for (usz c = 0; c < 4; c++) out.pixels[((sz)y * width + x) * 4 + c] = (char)math::round(sum[c] / n);
		}
	}
	return out;
}

// ---------------------------------------------------------------------------------------------------------------------
// Harness integration

<* Frame rate of recordings that the harness starts by itself; each frame shows a single step (Rust: `DEFAULT_FRAME_RATE_STEPS_PER_SECOND`). *>
const float DEFAULT_FRAME_RATE_STEPS_PER_SECOND = 10.0f;

<* Gives every automatically started recording a unique name (Rust: `NEXT_RECORDING_ID`). *>
usz g_next_recording_id @private = 1;

<* `record_env_var`: 0 = not read yet, 1 = don't record, 2 = record, 3 = record and open. *>
char g_record_env @private;

<*
 What `RECORD_ENV_VAR` asks for: don't record (NOT_FOUND), or record, where `open` means show the recording in the
 default viewer afterwards (Rust: `record_env_var`). Read once, then cached.
 @return? NOT_FOUND
*>
fn bool? record_env_var()
{
	if (!g_record_env)
	{
		g_record_env = 1;
		@pool()
		{
			String? value = env::tget_var(RECORD_ENV_VAR);
			if (try value)
			{
				switch (value.trim().to_lower_tcopy())
				{
					case "1": case "true": case "yes": case "on": g_record_env = 2;
					case "open": g_record_env = 3;
					case "": case "0": case "false": case "no": case "off": break;
					default: io::eprintfn("warning: Ignoring %s=\"%s\": expected a truthy value or `open`", RECORD_ENV_VAR, value);
				}
			}
		};
	}
	if (g_record_env == 1) return NOT_FOUND~;
	return g_record_env == 3;
}

<*
 Record the rest of this test session (Rust: `Harness::start_recording`).

 One frame is captured per egui pass, with unchanged frames omitted.
 Call `finish_recording` to write the result.

 This registers a `RecordingPlugin` on the `Context` of the harness, and
 restarts the recording if there already is one.

 Recording uses the harness renderer through its screenshot support.
*>
fn void Harness.start_recording(&self, RecordingOptions options) => install_recording(&self.ctx, options, self.allocator);

<*
 Stop the recording and write it to disk, returning the path that was written (the animated PNG, or with
 `PNG_FRAMES` the directory of the frames; allocated with `allocator`).
 Rust: `Harness::finish_recording`, whose `Err(RecordingError)` is the fault plus the details in `error`.
 @param error : "If not null, receives the details of a failure (free with `RecordingError.free`)"
 @return? RECORDING_NOT_RECORDING, RECORDING_NO_FRAMES, RECORDING_IO
*>
fn String? Harness.finish_recording(&self, RecordingError* error = null, Allocator allocator = mem)
{
	RecordingPlugin*? plugin = self.ctx.plugin_opt(RecordingPlugin);
	bool recording = false;
	if (try plugin) recording = plugin.is_active();
	if (!recording)
	{
		set_recording_error(error, RECORDING_NOT_RECORDING);
		return RECORDING_NOT_RECORDING~;
	}
	return plugin!!.finish(allocator, error);
}

<* Is the harness recording? Rust: `Harness::is_recording`. *>
fn bool Harness.is_recording(&self)
{
	RecordingPlugin*? plugin = self.ctx.plugin_opt(RecordingPlugin);
	if (catch plugin) return false;
	return plugin.is_active();
}

<* Start recording if the environment variable asks for it (Rust: `maybe_start_auto_recording`). *>
fn void Harness.maybe_start_auto_recording(&self) @private
{
	bool? open = record_env_var();
	if (catch open) return;
	usz id = g_next_recording_id++;
	@pool()
	{
		String path;
		if (open)
		{
			std::io::path::Path? tmp = path::temp_directory(tmem);
			path = string::tformat("%s/kittest-recording-%d-%d.png", (String)tmp ?? ".", (long)time::now(), id);
		}
		else
		{
			path = string::tformat("%s/recordings/recording_%d.png", config::global().output_path(), id);
		}
		RecordingOptions options = recording_options(path, DEFAULT_FRAME_RATE_STEPS_PER_SECOND);
		options.auto_save = true;
		options.open = open;
		install_recording(&self.ctx, options, self.allocator);
	};
}

<* Register a `RecordingPlugin` on `ctx`, or restart the one that is already registered (Rust: `install`). *>
fn void install_recording(Context* ctx, RecordingOptions options, Allocator allocator = mem)
{
	if (try plugin = ctx.plugin_opt(RecordingPlugin))
	{
		// Freeing the old plugin throws away the frames it captured.
		plugin.free();
		*plugin = recording_plugin::new(options, allocator);
		return;
	}
	ctx.add_plugin(recording_plugin::new(options, allocator));
}
