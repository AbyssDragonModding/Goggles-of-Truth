<*
 Image snapshot tests (Rust: `egui_kittest/src/snapshot.rs`, plus `Harness::render` / `push_cursor_shape` of
 `lib.rs`). The defaults of `SnapshotOptions` come from `kittest.toml` (see config.c3).

 Differences from Rust:
 - `SnapshotError` is a fault (`SNAPSHOT_DIFF`, ...) returned by the `try_*` functions, with the data of the Rust enum
   variant written to an optional `SnapshotError*` out-parameter.
 - `Harness.snapshot` / `Harness.snapshot_options` panic immediately on failure instead of collecting the error and
   panicking when the harness is dropped (C3 has no drop). `SnapshotResults` does not panic in `free()` either:
   call `unwrap()`.
*>
module egui_kittest @feat(EGUI_KITTEST & !WASM);
import std::io, std::os::env, std::collections::list, std::math @norecurse;
import egui, epaint, emath, ecolor, egui_extras::png;

<*
 The faults of a snapshot test (Rust: the variants of `SnapshotError`). The details are in a `SnapshotError`.

 SNAPSHOT_DIFF: image did not match snapshot.
 SNAPSHOT_OPEN: error opening the existing snapshot (it probably doesn't exist, check `SnapshotError.err`).
 SNAPSHOT_SIZE_MISMATCH: the size of the image did not match the snapshot.
 SNAPSHOT_WRITE: error writing the snapshot output.
 SNAPSHOT_RENDER_ERROR: error rendering the image.
 SNAPSHOT_PAINTED_VERTICAL_ALIGNMENT: painted rows that are almost vertically centered (see
 `Harness.assert_painted_vertical_alignment`).
*>
excuse SNAPSHOT_DIFF, SNAPSHOT_OPEN, SNAPSHOT_SIZE_MISMATCH, SNAPSHOT_WRITE, SNAPSHOT_RENDER_ERROR, SNAPSHOT_PAINTED_VERTICAL_ALIGNMENT;

<* The fallback per-pixel threshold, without a `kittest.toml` (Rust: `config.rs`, `threshold: 0.6`). *>
const float DEFAULT_THRESHOLD = 0.6f;
<* The fallback number of pixels that may fail (Rust: `config.rs`, `max_failed_pixels: 0`). *>
const usz DEFAULT_MAX_FAILED_PIXELS = 0;
<* The fallback snapshot directory (Rust: `config.rs`, `output_path: "tests/snapshots"`). *>
const String DEFAULT_OUTPUT_PATH = "tests/snapshots";

<*
 Helper struct to define a per-OS comparison tolerance for `SnapshotOptions.threshold` (Rust: `OsThreshold<f32>`).

 This is useful if you want to set different tolerances for different operating systems.
 `os_threshold_f32::default_()` is the default `threshold` (0.6).
*>
struct OsThresholdF32
{
	float windows;
	float macos;
	float linux;
	float fallback;
}

<* Set the threshold for Windows (Rust: `OsThreshold::windows`). *>
fn OsThresholdF32 OsThresholdF32.with_windows(self, float threshold) @inline { self.windows = threshold; return self; }
<* Set the threshold for macOS (Rust: `OsThreshold::macos`). *>
fn OsThresholdF32 OsThresholdF32.with_macos(self, float threshold) @inline { self.macos = threshold; return self; }
<* Set the threshold for Linux (Rust: `OsThreshold::linux`). *>
fn OsThresholdF32 OsThresholdF32.with_linux(self, float threshold) @inline { self.linux = threshold; return self; }
<* Get the threshold for the current operating system (Rust: `OsThreshold::threshold`). *>
fn float OsThresholdF32.threshold(self)
{
	$switch:
		$case env::WIN32: return self.windows;
		$case env::DARWIN: return self.macos;
		$case env::LINUX: return self.linux;
		$default: return self.fallback;
	$endswitch
}

<*
 Helper struct to define a per-OS `SnapshotOptions.max_failed_pixels` (Rust: `OsThreshold<usize>`).

 `os_threshold_usz::default_()` is the default `max_failed_pixels` (0).
*>
struct OsThresholdUsz
{
	usz windows;
	usz macos;
	usz linux;
	usz fallback;
}

<* Set the threshold for Windows (Rust: `OsThreshold::windows`). *>
fn OsThresholdUsz OsThresholdUsz.with_windows(self, usz threshold) @inline { self.windows = threshold; return self; }
<* Set the threshold for macOS (Rust: `OsThreshold::macos`). *>
fn OsThresholdUsz OsThresholdUsz.with_macos(self, usz threshold) @inline { self.macos = threshold; return self; }
<* Set the threshold for Linux (Rust: `OsThreshold::linux`). *>
fn OsThresholdUsz OsThresholdUsz.with_linux(self, usz threshold) @inline { self.linux = threshold; return self; }
<* Get the threshold for the current operating system (Rust: `OsThreshold::threshold`). *>
fn usz OsThresholdUsz.threshold(self)
{
	$switch:
		$case env::WIN32: return self.windows;
		$case env::DARWIN: return self.macos;
		$case env::LINUX: return self.linux;
		$default: return self.fallback;
	$endswitch
}

<* Constructors of `OsThresholdF32` (Rust: `OsThreshold::<f32>::new` / `default`). *>
module egui_kittest::os_threshold_f32 @feat(EGUI_KITTEST & !WASM);
import egui_kittest, egui_kittest::config;

<* Use the same value for all (Rust: `OsThreshold::new`). *>
fn OsThresholdF32 new(float same) => { same, same, same, same };
<* The default `threshold` of `kittest.toml`, per OS (0.6 without one; Rust: `OsThreshold::<f32>::default`). *>
fn OsThresholdF32 default_() => egui_kittest::config::global().os_threshold();

<* Constructors of `OsThresholdUsz` (Rust: `OsThreshold::<usize>::new` / `default`). *>
module egui_kittest::os_threshold_usz @feat(EGUI_KITTEST & !WASM);
import egui_kittest, egui_kittest::config;

<* Use the same value for all (Rust: `OsThreshold::new`). *>
fn OsThresholdUsz new(usz same) => { same, same, same, same };
<* The default `max_failed_pixels` of `kittest.toml`, per OS (0 without one; Rust: `OsThreshold::<usize>::default`). *>
fn OsThresholdUsz default_() => egui_kittest::config::global().os_max_failed_pixels();

// ---------------------------------------------------------------------------

module egui_kittest @feat(EGUI_KITTEST & !WASM);
import std::io, std::os::env, std::collections::list, std::math @norecurse;
import egui, epaint, emath, ecolor, egui_extras::png;

<*
 Options of an image snapshot test (Rust: `SnapshotOptions`). Create with `snapshot_options::new()` and change with
 the `with_*` builder methods (Rust's builder methods are named like the fields, which C3 does not allow).
*>
struct SnapshotOptions
{
	<*
	 How much a single pixel may differ before it is counted as failing:
	 the maximum weighted squared YIQ color distance between two corresponding pixels.

	 This is a color tolerance, not an error budget for the image as a whole:
	 it is applied to each pixel pair on its own, and raising it makes every pixel
	 more forgiving. Use `max_failed_pixels` to allow a number of pixels
	 to exceed it.

	 The fallback is `0.6` (which is enough for most egui tests to pass across different wgpu backends).
	*>
	float threshold_;
	<*
	 The number of pixels that may fail the `threshold` before the snapshot is
	 considered a failure.

	 This is an absolute pixel count, not a fraction of the image, so the same value is
	 stricter for a large snapshot than for a small one.

	 Preferably, you should use `threshold` to control the sensitivity of the image
	 comparison.
	 As a last resort, you can use this to allow a certain number of pixels to differ.

	 Raise this only very carefully: a high value (more than ~10) is enough to hide a real
	 change, such as a moved separator, a shifted one-pixel border, or a small icon rendering
	 incorrectly. Prefer the smallest value that makes the test pass, and re-check it whenever
	 you update the snapshot.

	 The fallback is `0` (meaning no pixels can differ).
	*>
	usz max_failed_pixels_;
	<*
	 The path where the snapshots will be saved.

	 This is relative to the current working directory (usually the project root when
	 running tests). Borrowed, not copied.

	 The fallback is `tests/snapshots`.
	*>
	String output_path_;
}

<*
 Change how much a single pixel may differ before it is counted as failing:
 the maximum weighted squared YIQ color distance between two corresponding pixels
 (Rust: `SnapshotOptions::threshold(f32)`).

 The default is `0.6` (which is enough for most egui tests to pass across different
 wgpu backends).
*>
fn SnapshotOptions SnapshotOptions.with_threshold(self, float threshold) @inline
{
	self.threshold_ = threshold;
	return self;
}

<* Change the threshold per OS (Rust: `SnapshotOptions::threshold(OsThreshold<f32>)`). *>
fn SnapshotOptions SnapshotOptions.with_os_threshold(self, OsThresholdF32 threshold) @inline
	=> self.with_threshold(threshold.threshold());

<*
 Change the path where the snapshots will be saved (Rust: `SnapshotOptions::output_path`).
 The default is `tests/snapshots`. The string is borrowed.
*>
fn SnapshotOptions SnapshotOptions.with_output_path(self, String output_path) @inline
{
	self.output_path_ = output_path;
	return self;
}

<*
 Change the number of pixels that may fail the `threshold` before the snapshot is
 considered a failure (Rust: `SnapshotOptions::max_failed_pixels(usize)`).

 This is an absolute pixel count, not a fraction of the image, so the same value is
 stricter for a large snapshot than for a small one.

 Preferably, you should use `threshold` to control the sensitivity of the image comparison.
 As a last resort, you can use this to allow a certain number of pixels to differ.
*>
fn SnapshotOptions SnapshotOptions.with_max_failed_pixels(self, usz max_failed_pixels) @inline
{
	self.max_failed_pixels_ = max_failed_pixels;
	return self;
}

<* Change the number of failing pixels allowed per OS (Rust: `SnapshotOptions::max_failed_pixels(OsThreshold<usize>)`). *>
fn SnapshotOptions SnapshotOptions.with_os_max_failed_pixels(self, OsThresholdUsz max_failed_pixels) @inline
	=> self.with_max_failed_pixels(max_failed_pixels.threshold());

<*
 Change how much a single pixel may differ before it is counted as failing (Rust: `SnapshotOptions::threshold`; the
 field is `threshold_`). The default is `0.6`. See `with_threshold`; `with_os_threshold` takes an `OsThresholdF32`.
*>
fn SnapshotOptions SnapshotOptions.threshold(self, float threshold) @inline => self.with_threshold(threshold);

<*
 Change the path where the snapshots will be saved (Rust: `SnapshotOptions::output_path`; the field is
 `output_path_`). The default is `tests/snapshots`. The string is borrowed.
*>
fn SnapshotOptions SnapshotOptions.output_path(self, String output_path) @inline => self.with_output_path(output_path);

<*
 Change the number of pixels that may fail the `threshold` before the snapshot is considered a failure (Rust:
 `SnapshotOptions::max_failed_pixels`; the field is `max_failed_pixels_`). See `with_max_failed_pixels`;
 `with_os_max_failed_pixels` takes an `OsThresholdUsz`.
*>
fn SnapshotOptions SnapshotOptions.max_failed_pixels(self, usz max_failed_pixels) @inline => self.with_max_failed_pixels(max_failed_pixels);

<* Renamed to `with_max_failed_pixels` (Rust: the deprecated `SnapshotOptions::failed_pixel_count_threshold`). *>
fn SnapshotOptions SnapshotOptions.with_failed_pixel_count_threshold(self, usz max_failed_pixels) @inline @deprecated("Renamed to with_max_failed_pixels")
	=> self.with_max_failed_pixels(max_failed_pixels);

<* Renamed to `with_os_max_failed_pixels` (Rust: the deprecated `SnapshotOptions::failed_pixel_count_threshold`). *>
fn SnapshotOptions SnapshotOptions.with_os_failed_pixel_count_threshold(self, OsThresholdUsz max_failed_pixels) @inline @deprecated("Renamed to with_os_max_failed_pixels")
	=> self.with_max_failed_pixels(max_failed_pixels.threshold());

<* Constructors of `SnapshotOptions`. *>
module egui_kittest::snapshot_options @feat(EGUI_KITTEST & !WASM);
import egui_kittest, egui_kittest::config;

<*
 Create new `SnapshotOptions` with the default values (Rust: `SnapshotOptions::new` / `default`): the `threshold`,
 `max_failed_pixels` (for the current OS) and `output_path` of `kittest.toml`, or 0.6, 0 and "tests/snapshots".
*>
fn SnapshotOptions new()
{
	Config* c = config::global();
	return { c.threshold(), c.max_failed_pixels(), c.output_path() };
}

// ---------------------------------------------------------------------------

module egui_kittest @feat(EGUI_KITTEST & !WASM);
import std::io, std::os::env, std::os::process, std::time, std::collections::list, std::math @norecurse;
import egui, epaint, emath, ecolor, egui_extras::png;

<*
 The per-pixel thresholds that a failing snapshot is measured against,
 to help you pick a `SnapshotOptions.threshold` (Rust: `THRESHOLD_SWEEP`).

 Same unit as `SnapshotOptions.threshold`.
*>
const float[11] THRESHOLD_SWEEP = { 0.0f, 0.1f, 0.2f, 0.4f, 0.6f, 1.0f, 1.5f, 2.0f, 3.0f, 5.0f, 10.0f };

<* How many pixels failed at a threshold of `THRESHOLD_SWEEP` (Rust: an `(f32, i32)` pair). *>
struct ThresholdCount
{
	float threshold;
	int count;
}

<*
 The details of a failed snapshot (Rust: the data of the `SnapshotError` enum variants).

 `kind` is the fault (zero when there is no error); which other fields are set depends on it:
 - `SNAPSHOT_DIFF`: `name`, `diff`, `diff_path`, `failing_pixels_by_threshold`;
 - `SNAPSHOT_OPEN`: `path`, `err` (the io or PNG decoding fault);
 - `SNAPSHOT_SIZE_MISMATCH`: `name`, `expected`, `actual`;
 - `SNAPSHOT_WRITE`: `path`, `err`;
 - `SNAPSHOT_RENDER_ERROR`: `err`;
 - `SNAPSHOT_PAINTED_VERTICAL_ALIGNMENT`: `name`, `issues`.

 The strings are allocated with `allocator` (zero, as in `SnapshotError error;`: `mem`): release with `free()`.
 Printable with `%s`.
*>
struct SnapshotError (Printable)
{
	fault kind;
	<* Name of the test. *>
	String name;
	<* Count of pixels that were different (above the per-pixel threshold). *>
	int diff;
	<* Path where the diff image was saved. *>
	String diff_path;
	<*
	 How many pixels would have failed at other per-pixel thresholds.

	 Measured at `THRESHOLD_SWEEP`, lowest threshold first.
	 Use this to pick a `SnapshotOptions.threshold` and a
	 `SnapshotOptions.max_failed_pixels` from measurements,
	 instead of by trial and error.
	*>
	ThresholdCount[THRESHOLD_SWEEP.len] failing_pixels_by_threshold;
	<* Path where the snapshot was expected to be, or where a file was expected to be written. *>
	String path;
	<* The error that occurred. *>
	fault err;
	<* Expected size (width, height). *>
	uint[<2>] expected;
	<* Actual size (width, height). *>
	uint[<2>] actual;
	<* Alignment diagnostics in paint order within each clip rect (each allocated with `allocator`). *>
	String[] issues;
	<* The allocator of the strings and `issues` (zero: `mem`); kept by `free`. *>
	Allocator allocator;
}

<* The allocator of the strings. *>
fn Allocator SnapshotError.owner(&self) @private => self.allocator ?: mem;

<* Release the strings and reset to "no error" (keeping the allocator). *>
fn void SnapshotError.free(&self)
{
	Allocator allocator = self.allocator;
	Allocator a = self.owner();
	if (self.name.ptr) self.name.free(a);
	if (self.diff_path.ptr) self.diff_path.free(a);
	if (self.path.ptr) self.path.free(a);
	foreach (issue : self.issues) issue.free(a);
	if (self.issues.ptr) alloc::free(a, self.issues.ptr);
	*self = { .allocator = allocator };
}

<* Is this an error (Rust: `Result::is_err`)? *>
fn bool SnapshotError.is_err(&self) @inline => (bool)self.kind;

<*
 A command that updates the snapshots, for the error messages (Rust: `HOW_TO_UPDATE_SCREENSHOTS`).
*>
const String HOW_TO_UPDATE_SCREENSHOTS = "Run with the environment variable `UPDATE_SNAPSHOTS=1` to update the snapshots.";

<* `path` made absolute for messages (Rust: `std::path::absolute(path).unwrap_or(path)`), allocated with tmem. *>
fn String absolute_path(String path) @private
{
	if (!path.len) return path;
	if (try p = path.to_absolute_path(tmem)) return (String)p;
	return path;
}

<* Is `err` a PNG decoding fault? *>
fn bool is_decode_fault(fault err) @private
	=> err == png::INVALID_PNG || err == png::UNSUPPORTED_PNG || err == png::CORRUPT_DATA;

<* The message of the error (Rust: `Display for SnapshotError`). *>
fn sz? SnapshotError.to_format(&self, Formatter* f) @dynamic => @pool()
{
	switch (self.kind)
	{
		case SNAPSHOT_DIFF:
			sz n = f.printf("'%s' Image did not match snapshot. Diff: %d, %s.", self.name, self.diff, absolute_path(self.diff_path))!;
			n += f.print("\n  Failing pixels by threshold: ")!;
			foreach (i, t : self.failing_pixels_by_threshold)
			{
				n += f.printf("%s%.1f: %d", i ? ", " : "", t.threshold, t.count)!;
			}
			return n + f.printf("\n  %s", HOW_TO_UPDATE_SCREENSHOTS)!;
		case SNAPSHOT_OPEN:
			String path = absolute_path(self.path);
			if (self.err == io::FILE_NOT_FOUND) return f.printf("Missing snapshot: %s. %s", path, HOW_TO_UPDATE_SCREENSHOTS);
			if (is_decode_fault(self.err))
			{
				return f.printf("Error decoding snapshot: %s\nAt: %s. Make sure git-lfs is setup correctly.", self.err, path);
			}
			return f.printf("Error reading snapshot: %s\nAt: %s. %s", self.err, path, HOW_TO_UPDATE_SCREENSHOTS);
		case SNAPSHOT_SIZE_MISMATCH:
			return f.printf("'%s' Image size did not match snapshot. Expected: (%d, %d), Actual: (%d, %d). %s",
				self.name, self.expected[0], self.expected[1], self.actual[0], self.actual[1], HOW_TO_UPDATE_SCREENSHOTS);
		case SNAPSHOT_WRITE:
			return f.printf("Error writing snapshot: %s\nAt: %s", self.err, absolute_path(self.path));
		case SNAPSHOT_RENDER_ERROR:
			return f.printf("Error rendering image: %s", self.err);
		case SNAPSHOT_PAINTED_VERTICAL_ALIGNMENT:
			sz n = f.printf("'%s' has painted rows that are ALMOST vertically centered, but not quite:", self.name)!;
			foreach (issue : self.issues) n += f.printf("\n%s", issue)!;
			return n;
		default:
			if (!self.kind) return f.print("Ok");
			return f.printf("%s", self.kind);
	}
}

// ---------------------------------------------------------------------------

<* What `UPDATE_SNAPSHOTS` asks for (Rust: `Mode`). *>
enum SnapshotMode : char @private
{
	TEST,
	UPDATE_FAILING,
	UPDATE_ALL,
}

<*
 Read `UPDATE_SNAPSHOTS` (Rust: `Mode::from_env`): unset, "false", "0", "no" or "off" test;
 "true", "1", "yes" or "on" update failing snapshots; "force" updates all. Other values panic.
*>
fn SnapshotMode snapshot_mode_from_env() @private => @pool()
{
	String? value = env::tget_var("UPDATE_SNAPSHOTS");
	if (catch value) return TEST;
	switch (value)
	{
		case "false": case "0": case "no": case "off": return TEST;
		case "true": case "1": case "yes": case "on": return UPDATE_FAILING;
		case "force": return UPDATE_ALL;
		default: abort("Unsupported value for UPDATE_SNAPSHOTS: \"%s\"", value);
	}
}

fn bool SnapshotMode.is_update(self) => self != TEST;

<* Fill `error` (when not null) with a fault and copies of the given strings. *>
fn void set_error(SnapshotError* error, fault kind, String name = "", String path = "") @private
{
	if (!error) return;
	error.free();
	error.kind = kind;
	if (name.len) error.name = name.copy(error.owner());
	if (path.len) error.path = path.copy(error.owner());
}

<* How many pixels differ by more than each of `THRESHOLD_SWEEP` (Rust: `failing_pixels_by_threshold`)? *>
fn void failing_pixels_by_threshold(RgbaImage* previous, RgbaImage* new, ThresholdCount[] out) @private
{
	foreach (i, threshold : THRESHOLD_SWEEP)
	{
		out[i] = { threshold, dify::get_results(previous, new, threshold, true) };
	}
}

<* Join the output path and a file name with `/`, allocated with tmem. *>
fn String join_path(String dir, String file) @private
	=> dir.len ? string::tformat("%s/%s", dir, file) : file;

<* Keep the old snapshot as `.old.png` (Rust: `std::fs::rename(&snapshot_path, &old_backup_path).ok()`). *>
fn void backup_file(String from, String to) @private => @pool()
{
	char[]? bytes = file::load(tmem, from);
	if (catch bytes) return;
	if (catch file::save(to, bytes)) return;
	(void)file::delete(from);
}

<* Write the new image as the snapshot (Rust: the `update_snapshot` closure). *>
fn void? update_snapshot(RgbaImage* new, String snapshot_path, String old_backup_path, String new_path, SnapshotError* error) @private
{
	// Keep the old version so the user can compare it:
	backup_file(snapshot_path, old_backup_path);
	// Write the new file to the checked in path:
	if (catch err = new.save(snapshot_path))
	{
		set_error(error, SNAPSHOT_WRITE, path: snapshot_path);
		if (error) error.err = err;
		return SNAPSHOT_WRITE~;
	}
	// No need for an explicit `.new` file:
	(void)file::delete(new_path);
	io::printfn("Updated snapshot: %s", snapshot_path);
}

<* Write the new image next to the snapshot (Rust: the `write_new_png` closure). *>
fn void? write_new_png(RgbaImage* new, String new_path, SnapshotError* error) @private
{
	if (catch err = new.save(new_path))
	{
		set_error(error, SNAPSHOT_WRITE, path: new_path);
		if (error) error.err = err;
		return SNAPSHOT_WRITE~;
	}
}

<*
 Image snapshot test with custom options (Rust: `try_image_snapshot_options`).

 If you want to change the default options for your whole project, it's recommended to create a
 new `my_image_snapshot` function in your project that calls this function with the desired options.

 The snapshot files will be saved under `SnapshotOptions.output_path`.
 The snapshot will be saved under `{output_path}/{name}.png`.
 The new image from the most recent test run will be saved under `{output_path}/{name}.new.png`.
 If the new image didn't match the snapshot, a diff image will be saved under `{output_path}/{name}.diff.png`.

 If the env-var `UPDATE_SNAPSHOTS` is set, then the old image will backed up under `{output_path}/{name}.old.png`.
 and then new image will be written to `{output_path}/{name}.png`

 @param [in] new : "The rendered image"
 @param name : "The snapshot name; may contain `/` for subfolders"
 @param [in] options : "The comparison options"
 @param error : "If not null, receives the details of a failure (free with `SnapshotError.free`)"
 @return? SNAPSHOT_DIFF, SNAPSHOT_OPEN, SNAPSHOT_SIZE_MISMATCH, SNAPSHOT_WRITE
*>
fn void? try_image_snapshot_options(RgbaImage* new, String name, SnapshotOptions* options, SnapshotError* error = null) => @pool()
{
	SnapshotMode mode = snapshot_mode_from_env();
	String output_path = options.output_path_;

	// Create the parent folder (`name` may contain subfolders):
	String parent_path = output_path;
	sz? slash = name.rindex_of_char('/');
	if (try slash) parent_path = join_path(output_path, name[:slash]);
	if (parent_path.len) (void)path::mkdir(parent_path, recursive: true);

	// The one that is checked in to git
	String snapshot_path = join_path(output_path, string::tformat("%s.png", name));

	// These should be in .gitignore:
	String diff_path = join_path(output_path, string::tformat("%s.diff.png", name));
	String old_backup_path = join_path(output_path, string::tformat("%s.old.png", name));
	String new_path = join_path(output_path, string::tformat("%s.new.png", name));

	// Delete old temporary files if they exist:
	(void)file::delete(diff_path);
	(void)file::delete(old_backup_path);
	(void)file::delete(new_path);

	RgbaImage? opened = open_image(snapshot_path);
	if (catch err = opened)
	{
		// No previous snapshot - probably a new test.
		if (mode.is_update()) return update_snapshot(new, snapshot_path, old_backup_path, new_path, error);
		write_new_png(new, new_path, error)!;
		set_error(error, SNAPSHOT_OPEN, path: snapshot_path);
		if (error) error.err = err;
		return SNAPSHOT_OPEN~;
	}
	RgbaImage previous = opened;
	defer previous.free();

	if (previous.width != new.width || previous.height != new.height)
	{
		if (mode.is_update()) return update_snapshot(new, snapshot_path, old_backup_path, new_path, error);
		write_new_png(new, new_path, error)!;
		set_error(error, SNAPSHOT_SIZE_MISMATCH, name: name);
		if (error)
		{
			error.expected = { previous.width, previous.height };
			error.actual = { new.width, new.height };
		}
		return SNAPSHOT_SIZE_MISMATCH~;
	}

	// Compare existing image to the new one:
	float threshold = mode == UPDATE_ALL ? 0.0f : options.threshold_; // UPDATE_ALL: produce diff for any error, however small
	RgbaImage diff_image;
	int num_wrong_pixels = dify::get_results(&previous, new, threshold, true, &diff_image);
	if (num_wrong_pixels == 0) return; // Difference below threshold
	defer diff_image.free();

	bool below_threshold = (long)num_wrong_pixels <= (long)options.max_failed_pixels_;

	if (!below_threshold)
	{
		if (catch err = diff_image.save(diff_path))
		{
			set_error(error, SNAPSHOT_WRITE, path: diff_path);
		if (error) error.err = err;
			return SNAPSHOT_WRITE~;
		}
	}

	switch (mode)
	{
		case TEST:
			if (below_threshold) return;
			write_new_png(new, new_path, error)!;
			set_error(error, SNAPSHOT_DIFF, name: name);
			if (error)
			{
				error.diff = num_wrong_pixels;
				error.diff_path = diff_path.copy(error.owner());
				failing_pixels_by_threshold(&previous, new, &error.failing_pixels_by_threshold);
			}
			return SNAPSHOT_DIFF~;
		case UPDATE_FAILING:
			if (below_threshold) return;
			return update_snapshot(new, snapshot_path, old_backup_path, new_path, error);
		case UPDATE_ALL:
			return update_snapshot(new, snapshot_path, old_backup_path, new_path, error);
	}
}

<*
 Image snapshot test (Rust: `try_image_snapshot`).

 This uses the default `SnapshotOptions`. Use `try_image_snapshot_options` if you want to
 e.g. change the threshold or output path.

 @param [in] current : "The rendered image"
 @param error : "If not null, receives the details of a failure"
 @return? SNAPSHOT_DIFF, SNAPSHOT_OPEN, SNAPSHOT_SIZE_MISMATCH, SNAPSHOT_WRITE
*>
fn void? try_image_snapshot(RgbaImage* current, String name, SnapshotError* error = null)
{
	SnapshotOptions options = snapshot_options::new();
	return try_image_snapshot_options(current, name, &options, error);
}

<* Panic with the message of a failed snapshot. *>
fn void panic_snapshot_error(SnapshotError* error) @private
{
	@pool()
	{
		String message = string::tformat("%s", error);
		error.free();
		abort("%s", message);
	};
}

<*
 Image snapshot test with custom options (Rust: `image_snapshot_options`).

 Panics if the image does not match the snapshot or if there was an error reading or writing the snapshot.

 @param [in] current : "The rendered image"
 @param [in] options : "The comparison options"
*>
fn void image_snapshot_options(RgbaImage* current, String name, SnapshotOptions* options)
{
	SnapshotError error;
	if (catch try_image_snapshot_options(current, name, options, &error)) panic_snapshot_error(&error);
}

<*
 Image snapshot test (Rust: `image_snapshot`).

 The snapshot will be saved under `tests/snapshots/{name}.png`.
 The new image from the last test run will be saved under `tests/snapshots/{name}.new.png`.
 If the new image didn't match the snapshot, a diff image will be saved under `tests/snapshots/{name}.diff.png`.

 Panics if the image does not match the snapshot or if there was an error reading or writing the snapshot.

 @param [in] current : "The rendered image"
*>
fn void image_snapshot(RgbaImage* current, String name)
{
	SnapshotError error;
	if (catch try_image_snapshot(current, name, &error)) panic_snapshot_error(&error);
}

// ---------------------------------------------------------------------------
// Harness

<* Paint a synthetic mouse cursor at the hover position (Rust: `push_cursor_shape`). The points use tmem. *>
fn void push_cursor_shape(Context* ctx, List{ClippedShape}* shapes) @private
{
	Pos2? hover = ctx.input().pointer.hover_pos();
	if (catch hover) return;
	Pos2 mouse_pos = hover;
	Pos2[] triangle = alloc::alloc_array(tmem, Pos2, 3);
	triangle[0] = mouse_pos;
	triangle[1] = mouse_pos + (Vec2){ 16.0f, 8.0f };
	triangle[2] = mouse_pos + (Vec2){ 8.0f, 16.0f };
	shapes.push(clipped_shape::new(ctx.content_rect(),
		shape::convex_polygon(triangle, color32::WHITE, stroke::new(1.0f, color32::BLACK))));
}

<* Render the last output with the cursor if wanted, without the cache. *>
fn RgbaImage? Harness.render_uncached(&self) => @pool()
{
	FullOutput output = self.output_;
	if (self.render_cursor)
	{
		List{ClippedShape} shapes;
		shapes.init(tmem, self.output_.shapes.len() + 1);
		foreach (s : self.output_.shapes) shapes.push(s);
		push_cursor_shape(&self.ctx, &shapes);
		output.shapes = shapes;
	}
	return self.renderer.render(&self.ctx, &output);
}

<*
 Render the last output to an image (Rust: `Harness::render`). Free the image with `RgbaImage.free`.

 When calling this multiple times on the same frame, or when `render_every_step` is
 true, this will return (a copy of) the already-rendered frame.

 @return? RENDER_ZERO_SIZE : "or another fault of the renderer"
*>
fn RgbaImage? Harness.render(&self)
{
	ulong pass_nr = self.ctx.cumulative_pass_nr();
	if (self.has_last_render && self.last_render_pass == pass_nr) return self.last_render.copy(self.allocator);
	RgbaImage image = self.render_uncached()!;
	if (self.has_last_render) self.last_render.free();
	self.last_render = image.copy(self.allocator);
	self.last_render_pass = pass_nr;
	self.has_last_render = true;
	return image;
}

<*
 The default options used for snapshot tests (Rust: `Harness::options`),
 set by `HarnessBuilder.with_options`.
*>
fn SnapshotOptions* Harness.options(&self) @inline => &self.default_snapshot_options;

<*
 Render an image using the setup `TestRenderer` and compare it to the snapshot
 with custom options (Rust: `Harness::try_snapshot_options`).

 These options will override the ones set by `HarnessBuilder.with_options`.

 The snapshot files will be saved under `SnapshotOptions.output_path`.
 The snapshot will be saved under `{output_path}/{name}.png`.
 The new image from the most recent test run will be saved under `{output_path}/{name}.new.png`.
 If the new image didn't match the snapshot, a diff image will be saved under `{output_path}/{name}.diff.png`.

 @param [in] options : "The comparison options"
 @param error : "If not null, receives the details of a failure (free with `SnapshotError.free`)"
 @return? SNAPSHOT_DIFF, SNAPSHOT_OPEN, SNAPSHOT_SIZE_MISMATCH, SNAPSHOT_WRITE, SNAPSHOT_RENDER_ERROR
*>
fn void? Harness.try_snapshot_options(&self, String name, SnapshotOptions* options, SnapshotError* error = null)
{
	RgbaImage image = self.render_snapshot(name, options.output_path_, error)!;
	defer image.free();
	return try_image_snapshot_options(&image, name, options, error);
}

<*
 Validate the frame and save a crop of each alignment issue, then render it (Rust: `Harness::render_snapshot`).
 The crops are written to `{output_path}/{name}.alignment-{number}.new.png`.

 @return? SNAPSHOT_PAINTED_VERTICAL_ALIGNMENT, SNAPSHOT_RENDER_ERROR
*>
fn RgbaImage? Harness.render_snapshot(&self, String name, String output_path, SnapshotError* error) @private
{
	if (self.check_painted_vertical_alignment_)
	{
		@pool()
		{
			AlignmentIssue[] issues = alignment_issues(&self.output_);
			if (issues.len)
			{
				float pixels_per_point = self.output_.pixels_per_point;
				RgbaImage? rendered = self.render();
				// The diagnostics go to `error` (or are dropped below).
				Allocator allocator = error ? error.owner() : tmem;
				List{String} diagnostics;
				diagnostics.init(allocator, issues.len + 1);
				foreach (index, &issue : issues)
				{
					DString diagnostic;
					diagnostic.init(tmem);
					diagnostic.appendf("%s", issue);
					if (try image = rendered)
					{
						String dir = output_path.len ? output_path : self.default_snapshot_options.output_path_;
						String path = join_path(dir, string::tformat("%s.alignment-%d.new.png", name, index + 1));
						path = absolute_path(path);
						if (catch err = write_alignment_crop(&image, issue.bounds, pixels_per_point, path))
						{
							diagnostic.appendf("\n  Could not save crop: %s at %s", err, path);
						}
						else
						{
							diagnostic.appendf("\n  Crop: %s", path);
						}
					}
					diagnostics.push(diagnostic.copy_str(allocator));
				}
				if (catch err = rendered)
				{
					diagnostics.push(string::format(allocator, "Could not render alignment crops: %s", err));
				}
				else
				{
					rendered.free();
				}
				if (error)
				{
					set_error(error, SNAPSHOT_PAINTED_VERTICAL_ALIGNMENT, name: name);
					error.issues = diagnostics.array_view();
				}
				// Without `error`, the diagnostics are in tmem: freed when the pool ends.
				return SNAPSHOT_PAINTED_VERTICAL_ALIGNMENT~;
			}
		};
	}
	RgbaImage? rendered = self.render();
	if (catch err = rendered)
	{
		set_error(error, SNAPSHOT_RENDER_ERROR);
		if (error) error.err = err;
		return SNAPSHOT_RENDER_ERROR~;
	}
	return rendered;
}

<* The row's region of the image, as a new image (allocated with `allocator`; Rust: `image::imageops::crop_imm`). *>
fn RgbaImage RgbaImage.crop(&self, uint x, uint y, uint width, uint height, Allocator allocator = mem)
{
	RgbaImage out = { width, height, alloc::alloc_array(allocator, char, (sz)width * height * 4), allocator };
	for (uint row = 0; row < height; row++)
	{
		sz src = ((sz)(y + row) * self.width + x) * 4;
		out.pixels[(sz)row * width * 4 : (sz)width * 4] = self.pixels[src : (sz)width * 4];
	}
	return out;
}

<* The row falls outside the rendered image. *>
excuse CROP_OUTSIDE_IMAGE;

<*
 Write the flagged row, with context around it, from the image of the failing frame (Rust: `write_alignment_crop`).
 @return? CROP_OUTSIDE_IMAGE, io::FILE_NOT_FOUND, io::NO_PERMISSION, io::GENERAL_ERROR
*>
fn void? write_alignment_crop(RgbaImage* image, Rect bounds, float pixels_per_point, String path) @private
{
	bounds = bounds.expand(16.0f);
	uint x = math::min(floor_to_u32(bounds.min.x * pixels_per_point), image.width);
	uint y = math::min(floor_to_u32(bounds.min.y * pixels_per_point), image.height);
	uint right = math::min(ceil_to_u32(bounds.max.x * pixels_per_point), image.width);
	uint bottom = math::min(ceil_to_u32(bounds.max.y * pixels_per_point), image.height);
	if (right <= x || bottom <= y) return CROP_OUTSIDE_IMAGE~;
	@pool()
	{
		String? parent = path.path_tdirname();
		if (try parent) if (parent.len) (void)path::mkdir(parent, recursive: true);
	};
	RgbaImage crop = image.crop(x, y, right - x, bottom - y);
	defer crop.free();
	crop.save(path)!;
}

<* Rust's `f32::floor() as u32` (saturating). *>
fn uint floor_to_u32(float f) @private
{
	if (!(f > 0.0f)) return 0;
	if (f >= 4294967295.0f) return uint::max;
	return (uint)math::floor(f);
}

<* Rust's `f32::ceil() as u32` (saturating). *>
fn uint ceil_to_u32(float f) @private
{
	if (!(f > 0.0f)) return 0;
	if (f >= 4294967295.0f) return uint::max;
	return (uint)math::ceil(f);
}

<*
 Render an image using the setup `TestRenderer` and compare it to the snapshot (Rust: `Harness::try_snapshot`).

 This is like `try_snapshot_options` but will use the options set by `HarnessBuilder.with_options`.

 The snapshot will be saved under `tests/snapshots/{name}.png`.
 The new image from the last test run will be saved under `tests/snapshots/{name}.new.png`.
 If the new image didn't match the snapshot, a diff image will be saved under `tests/snapshots/{name}.diff.png`.

 @param error : "If not null, receives the details of a failure (free with `SnapshotError.free`)"
 @return? SNAPSHOT_DIFF, SNAPSHOT_OPEN, SNAPSHOT_SIZE_MISMATCH, SNAPSHOT_WRITE, SNAPSHOT_RENDER_ERROR
*>
fn void? Harness.try_snapshot(&self, String name, SnapshotError* error = null)
{
	if (self.check_accessibility_) self.check_accessibility();
	SnapshotOptions options = self.default_snapshot_options;
	RgbaImage image = self.render_snapshot(name, "", error)!;
	defer image.free();
	return try_image_snapshot_options(&image, name, &options, error);
}

<*
 Render an image using the setup `TestRenderer` and compare it to the snapshot
 with custom options (Rust: `Harness::snapshot_options`).

 Difference from Rust: panics right away if the snapshot fails (Rust adds the result to the harness'
 `SnapshotResults`, which panics when the harness is dropped).

 @param [in] options : "The comparison options"
*>
fn void Harness.snapshot_options(&self, String name, SnapshotOptions* options)
{
	SnapshotError error;
	if (catch self.try_snapshot_options(name, options, &error)) panic_snapshot_error(&error);
	self.snapshot_results.handled = false;
}

<*
 Render an image using the setup `TestRenderer` and compare it to the snapshot (Rust: `Harness::snapshot`).

 This is like `snapshot_options` but will use the options set by `HarnessBuilder.with_options`.

 The snapshot will be saved under `tests/snapshots/{name}.png`.
 The new image from the last test run will be saved under `tests/snapshots/{name}.new.png`.
 If the new image didn't match the snapshot, a diff image will be saved under `tests/snapshots/{name}.diff.png`.

 Difference from Rust: panics right away if the snapshot fails.
*>
fn void Harness.snapshot(&self, String name)
{
	SnapshotOptions options = self.default_snapshot_options;
	self.snapshot_options(name, &options);
}

<*
 Render a snapshot, save it to a temp file and open it in the default image viewer
 (Rust: `Harness::debug_open_snapshot`). Only for debugging, don't commit this (it is `@deprecated` for that reason,
 like in Rust). Panics if rendering or writing fails; prints a message if the viewer could not be started.
*>
fn void Harness.debug_open_snapshot(&self) @deprecated("Only for debugging, don't commit this.")
{
	@pool()
	{
		String path = self.debug_write_snapshot(tmem);
		io::printfn("Wrote debug snapshot to: %s", path);
		if (catch err = open_in_default_viewer(path))
		{
			io::eprintfn("Failed to open image %s in default image viewer: %s", path, err);
		}
	};
}

<*
 The first half of `debug_open_snapshot`: render the frame and write it to a new file `kittest-snapshot*.png` in the
 temp directory, which is kept after the test. Returns the path (allocated with `allocator`). Panics on failure.
*>
fn String Harness.debug_write_snapshot(&self, Allocator allocator)
{
	RgbaImage? rendered = self.render();
	if (catch err = rendered) abort("Error rendering image: %s", err);
	defer rendered.free();
	@pool()
	{
		String path = unique_temp_path("kittest-snapshot", ".png");
		if (catch err = rendered.save(path)) abort("Error writing snapshot: %s\nAt: %s", err, path);
		return path.copy(allocator);
	};
}

int g_temp_counter @private;

<* A path in the temp directory that does not exist yet: `{prefix}{time}-{n}{suffix}` (allocated with tmem). *>
fn String unique_temp_path(String prefix, String suffix) @private
{
	std::io::path::Path? dir = path::temp_directory(tmem);
	String base = "";
	if (try dir) base = (String)dir;
	while (true)
	{
		g_temp_counter++;
		String name = string::tformat("%s%d-%d%s", prefix, (long)time::now(), g_temp_counter, suffix);
		String p = base.len ? string::tformat("%s/%s", base, name) : name;
		if (!file::exists(p)) return p;
	}
}

<* Open a file with the default application (Rust: `open::that`): `cmd /c start`, `open` or `xdg-open`. *>
fn void? open_in_default_viewer(String path) @private
{
	$switch:
		$case env::WIN32:
			String[] cmd = { "cmd", "/c", "start", "", path };
		$case env::DARWIN:
			String[] cmd = { "open", path };
		$default:
			String[] cmd = { "xdg-open", path };
	$endswitch
	(void)process::run(cmd, SpawnOptions.INHERIT_ENV | SpawnOptions.NO_WINDOW)!;
}

<*
 This removes the snapshot results from the harness (Rust: `Harness::take_snapshot_results`). Useful if you e.g.
 want to merge it with the results from another harness (using `SnapshotResults.extend`).
*>
fn SnapshotResults Harness.take_snapshot_results(&self)
{
	SnapshotResults results = self.snapshot_results;
	self.snapshot_results = snapshot_results::new(self.allocator);
	return results;
}

// ---------------------------------------------------------------------------

<*
 Utility to collect snapshot errors and display them at the end of the test (Rust: `SnapshotResults`).

 ```
 SnapshotResults results = snapshot_results::new();
 SnapshotError error;
 // Call add for each snapshot in your test
 (void)harness.try_snapshot("my_test", &error);
 results.add(&error);
 // Panic, listing all errors, if there were any:
 results.unwrap();
 ```

 Difference from Rust: there is no drop, so nothing panics unless you call `unwrap()`;
 `free()` releases the errors.
*>
struct SnapshotResults (Printable)
{
	List{SnapshotError} errors;
	<* No result was added since the errors were last taken (Rust: `handled`). *>
	bool handled;
	<* The allocator of `errors` (zero, for a zero-initialized value: `mem`). *>
	Allocator allocator;
}

<* Make sure `errors` uses the results' allocator (a zero `List` would push into tmem). *>
fn void SnapshotResults.init_errors(&self) @private
{
	if (!self.allocator) self.allocator = mem;
	if (!self.errors.is_initialized()) self.errors.init(self.allocator);
}

<*
 Add a snapshot result (Rust: `SnapshotResults::add(Result)`): if `error` is an error, it is moved into the list
 (and `*error` is reset).
*>
fn void SnapshotResults.add(&self, SnapshotError* error)
{
	self.handled = false;
	if (!error.is_err()) return;
	self.init_errors();
	self.errors.push(*error);
	*error = { .allocator = error.allocator };
}

<* Add all errors from another `SnapshotResults`, leaving it empty (Rust: `SnapshotResults::extend`). *>
fn void SnapshotResults.extend(&self, SnapshotResults* other)
{
	self.handled = false;
	self.init_errors();
	List{SnapshotError} errors = other.into_inner();
	foreach (e : errors) self.errors.push(e);
	errors.free();
}

<* Add all errors from a `Harness` (Rust: `SnapshotResults::extend_harness`). *>
fn void SnapshotResults.extend_harness(&self, Harness* harness)
{
	SnapshotResults taken = harness.take_snapshot_results();
	self.extend(&taken);
	taken.free();
}

<* Check if there are any errors (Rust: `SnapshotResults::has_errors`). *>
fn bool SnapshotResults.has_errors(&self) @inline => self.errors.len() > 0;

<*
 Check for errors (Rust: `SnapshotResults::into_result`): returns the fault of the first error, if any.
 The errors stay in `self`.

 @return? SNAPSHOT_DIFF, SNAPSHOT_OPEN, SNAPSHOT_SIZE_MISMATCH, SNAPSHOT_WRITE, SNAPSHOT_RENDER_ERROR
*>
fn void? SnapshotResults.into_result(&self)
{
	if (self.has_errors()) return self.errors[0].kind~;
}

<* Take the list of errors, leaving `self` empty (Rust: `SnapshotResults::into_inner`). Free each and the list. *>
fn List{SnapshotError} SnapshotResults.into_inner(&self)
{
	self.handled = true;
	List{SnapshotError} errors = self.errors;
	self.errors = {}; // initialized again by the next `add`
	return errors;
}

<* Panics if there are any errors, displaying each (Rust: `SnapshotResults::unwrap`). Frees the results. *>
fn void SnapshotResults.unwrap(&self)
{
	if (!self.has_errors())
	{
		self.free();
		return;
	}
	@pool()
	{
		String message = string::tformat("%s", self);
		self.free();
		abort("%s", message);
	};
}

<* Release the errors (does not panic, unlike Rust's drop). *>
fn void SnapshotResults.free(&self)
{
	foreach (&e : self.errors) e.free();
	self.errors.free();
	self.errors = {};
	self.handled = true;
}

<* "All snapshots passed", or the list of errors (Rust: `Display for SnapshotResults`). *>
fn sz? SnapshotResults.to_format(&self, Formatter* f) @dynamic
{
	if (!self.has_errors()) return f.print("All snapshots passed");
	sz n = f.print("Snapshot errors:\n")!;
	foreach (&e : self.errors) n += f.printf("  %s\n", e)!;
	return n;
}

<* Constructors of `SnapshotResults`. *>
module egui_kittest::snapshot_results @feat(EGUI_KITTEST & !WASM);
import egui_kittest;

<* No results yet (Rust: `SnapshotResults::new` / `default`; if no snapshots were added, it is handled). *>
fn SnapshotResults new(Allocator allocator = mem)
{
	return { .handled = true, .allocator = allocator }; // `errors` is initialized by the first `add`
}

// ---------------------------------------------------------------------------

<*
 Image comparison: a port of the `dify` crate (0.8, `dify::diff::get_results`) that Rust's egui_kittest uses,
 a pixelmatch-style perceptual diff with YIQ color distance and anti-aliasing detection.
*>
module egui_kittest::dify @feat(EGUI_KITTEST & !WASM);
import egui_kittest, std::math @norecurse;

<* The largest `squared_distance` two colors can have (the CLI scales its threshold with it; `get_results` does not). *>
const float MAX_YIQ_POSSIBLE_DELTA = 35215.0f;
<* Marks a differing pixel in the diff image. *>
const char[4] RED_PIXEL = { 255, 0, 0, 255 };
<* Marks an anti-aliased pixel in the diff image. *>
const char[4] YELLOW_PIXEL = { 255, 255, 0, 255 };

<* A color in the YIQ color space (dify: `Yiq`). *>
struct Yiq
{
	float y; // luminance
	float i; // hue of color
	float q; // saturation of color
}

fn float rgb2y(float r, float g, float b) @inline => 0.29889531f * r + 0.58662247f * g + 0.11448223f * b;
fn float rgb2i(float r, float g, float b) @inline => 0.59597799f * r - 0.2741716f * g - 0.32180189f * b;
fn float rgb2q(float r, float g, float b) @inline => 0.21147019f * r - 0.52261711f * g + 0.31114694f * b;

<* The checkerboard-like background that semi-transparent pixels are blended over (dify: `background_color`). *>
fn float[<3>] background_color(usz k) @private
{
	float r = 48.0f + 159.0f * (float)(k % 2);
	float g = 48.0f + 159.0f * (float)((uint)math::floor((float)k / 1.618033988749895f) % 2);
	float b = 48.0f + 159.0f * (float)((uint)math::floor((float)k / 2.618033988749895f) % 2);
	return { r, g, b };
}

<* Convert an RGBA pixel at `pos` (row-major index) to YIQ (dify: `Yiq::from_rgba_with_pos`). *>
fn Yiq yiq_from_rgba_with_pos(char[] rgba, usz pos)
{
	float r = rgba[0];
	float g = rgba[1];
	float b = rgba[2];
	float a = rgba[3];
	if (a < 255.0f)
	{
		float alpha = a / 255.0f;
		float[<3>] bg = background_color(pos);
		r = bg[0] + (r - bg[0]) * alpha;
		g = bg[1] + (g - bg[1]) * alpha;
		b = bg[2] + (b - bg[2]) * alpha;
	}
	return { rgb2y(r, g, b), rgb2i(r, g, b), rgb2q(r, g, b) };
}

<* The luminance difference of two pixels, ignoring alpha (dify: `Yiq::delta_y`). *>
fn float delta_y(char[] left, char[] right)
	=> rgb2y(left[0], left[1], left[2]) - rgb2y(right[0], right[1], right[2]);

<* The weighted squared distance, negative if `self` is brighter (dify: `Yiq::squared_distance`). *>
fn float Yiq.squared_distance(&self, Yiq other)
{
	float dy = self.y - other.y;
	float di = self.i - other.i;
	float dq = self.q - other.q;
	float delta = 0.5053f * dy * dy + 0.299f * di * di + 0.1957f * dq * dq;
	return self.y > other.y ? -delta : delta;
}

fn char[] pixel(RgbaImage* image, uint x, uint y) @private @inline
	=> image.pixels[((sz)y * image.width + x) * 4 : 4];

<* Are two RGBA pixels equal (all four channels)? *>
fn bool same_pixel(char[] a, char[] b) @private @inline
	=> a[0] == b[0] && a[1] == b[1] && a[2] == b[2] && a[3] == b[3];

<* The corners of the 3x3 neighbourhood, clamped to the image (dify: `get_diagonal_neighbours`). *>
fn uint[<4>] diagonal_neighbours(uint x1, uint y1, uint width, uint height) @private
{
	uint x0 = x1 > 0 ? x1 - 1 : 0;
	uint y0 = y1 > 0 ? y1 - 1 : 0;
	uint x2 = math::min(x1 + 1, width > 0 ? width - 1 : 0);
	uint y2 = math::min(y1 + 1, height > 0 ? height - 1 : 0);
	return { x0, y0, x2, y2 };
}

fn bool on_the_edge(uint[<4>] n, uint x1, uint y1) @private
	=> x1 == n[0] || x1 == n[2] || y1 == n[1] || y1 == n[3];

<* Does the pixel have more than two neighbours of exactly the same color (dify: `has_many_siblings`)? *>
fn bool has_many_siblings(RgbaImage* image, uint x1, uint y1, uint width, uint height) @private
{
	uint[<4>] n = diagonal_neighbours(x1, y1, width, height);
	uint zeros = on_the_edge(n, x1, y1) ? 0 : 1;
	char[] center = pixel(image, x1, y1);
	for (uint x = n[0]; x <= n[2]; x++)
	{
		for (uint y = n[1]; y <= n[3]; y++)
		{
			if (x == x1 && y == y1) continue;
			if (same_pixel(center, pixel(image, x, y))) zeros++;
			if (zeros > 2) return true;
		}
	}
	return false;
}

<* Is the pixel likely anti-aliasing (dify: `antialiased`, after pixelmatch)? *>
fn bool antialiased(RgbaImage* left, uint x1, uint y1, uint width, uint height, RgbaImage* right)
{
	uint[<4>] n = diagonal_neighbours(x1, y1, width, height);
	uint zeros = on_the_edge(n, x1, y1) ? 1 : 0;
	float min = 0.0f;
	float max = 0.0f;
	uint min_x;
	uint min_y;
	uint max_x;
	uint max_y;
	char[] center = pixel(left, x1, y1);
	for (uint x = n[0]; x <= n[2]; x++)
	{
		for (uint y = n[1]; y <= n[3]; y++)
		{
			if (x == x1 && y == y1) continue;
			float delta = delta_y(center, pixel(left, x, y));
			if (delta == 0.0f)
			{
				zeros++;
				if (zeros > 2) return false;
			}
			else if (delta < min)
			{
				min = delta;
				min_x = x;
				min_y = y;
			}
			else if (delta > max)
			{
				max = delta;
				max_x = x;
				max_y = y;
			}
		}
	}
	if (min == 0.0f || max == 0.0f) return false;
	return (has_many_siblings(left, min_x, min_y, width, height) && has_many_siblings(right, min_x, min_y, width, height))
		|| (has_many_siblings(left, max_x, max_y, width, height) && has_many_siblings(right, max_x, max_y, width, height));
}

<*
 Compare two images (dify: `diff::get_results(left, right, threshold, detect_anti_aliased_pixels, None, &None, &None)`).

 A pixel fails if its YIQ `squared_distance` exceeds `threshold` (unscaled, like `get_results`) and it is not
 detected as anti-aliasing. Pixels outside `right` fail too.

 Returns the number of failing pixels (Rust: `None` is 0). If that is not 0 and `diff_image` is not null, it receives
 the diff image (allocated with `allocator`): transparent, with failing pixels red and anti-aliased ones yellow.

 @param [in] left : "The expected image"
 @param [in] right : "The new image"
 @require left.pixels.len == (sz)left.width * left.height * 4 && right.pixels.len == (sz)right.width * right.height * 4
*>
fn int get_results(RgbaImage* left, RgbaImage* right, float threshold, bool detect_anti_aliased_pixels, RgbaImage* diff_image = null, Allocator allocator = mem)
{
	uint width = left.width;
	uint height = left.height;
	// The anti-aliasing check reads `right` with the size of `left` (dify would panic on smaller images).
	bool can_detect_aa = detect_anti_aliased_pixels && right.width >= width && right.height >= height;
	RgbaImage output = { width, height, {}, allocator };
	int diffs = 0;
	for (uint y = 0; y < height; y++)
	{
		for (uint x = 0; x < width; x++)
		{
			char[4] mark;
			if (x < right.width && y < right.height)
			{
				char[] left_pixel = pixel(left, x, y);
				char[] right_pixel = pixel(right, x, y);
				if (same_pixel(left_pixel, right_pixel)) continue; // identical
				usz pos = (usz)y * width + x;
				float delta = yiq_from_rgba_with_pos(left_pixel, pos).squared_distance(yiq_from_rgba_with_pos(right_pixel, pos));
				if (math::abs(delta) <= threshold) continue; // below threshold
				if (can_detect_aa && (antialiased(left, x, y, width, height, right) || antialiased(right, x, y, width, height, left)))
				{
					mark = YELLOW_PIXEL;
				}
				else
				{
					mark = RED_PIXEL;
					diffs++;
				}
			}
			else
			{
				mark = RED_PIXEL; // out of bounds
				diffs++;
			}
			if (!diff_image) continue;
			if (!output.pixels.len) output.pixels = alloc::new_array(allocator, char, (sz)width * height * 4);
			output.pixels[((sz)y * width + x) * 4 : 4] = mark[..];
		}
	}
	if (diffs > 0 && diff_image)
	{
		if (!output.pixels.len) output.pixels = alloc::new_array(allocator, char, (sz)width * height * 4);
		*diff_image = output;
	}
	else if (output.pixels.len)
	{
		output.free();
	}
	return diffs;
}
