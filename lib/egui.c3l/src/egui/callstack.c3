<*
 Capture and clean up call stacks (egui/src/callstack.rs). `capture` uses C3's `std::os::backtrace` in place of
 Rust's `backtrace` crate; symbols are C3 names (`module::function` or `module::Type.method`).
*>
module egui::callstack;
import std::collections::list, std::os::backtrace;

<*
 Strip the hex hash suffix of a symbol name, e.g. `my_crate::my_function::h3bedd97b1e03baa5` becomes
 `my_crate::my_function` (a slice of `s`). Rust: `callstack::clean_symbol_name`.
*>
fn String clean_symbol_name(String s)
{
	sz? h = s.rindex_of("::h");
	if (catch h) return s;
	String hex = s[h + 3..];
	if (hex.len != 16) return s;
	foreach (c : hex) if (!c.is_xdigit()) return s;
	return s[:h];
}

<*
 Shorten a path to a source file from a call stack: everything before the crate directory that holds the last
 `src` directory is stripped, e.g. `/rustc/.../library/core/src/ops/function.rs` becomes
 `core/src/ops/function.rs`. Paths without a `src` directory are returned as is. The result is a single
 allocation from `allocator` that the caller frees with `path.free(allocator)`.
 Rust: `callstack::shorten_source_file_path`.
*>
fn String shorten_source_file_path(String path, Allocator allocator = tmem)
{
	List{String} components;
	components.init(tmem);
	foreach (part : path.tsplit("/")) if (part.len) components.push(part);
	sz? src_idx = NOT_FOUND~;
	foreach (i, c : components) if (c == "src") src_idx = i;
	if (catch src_idx) return path.copy(allocator);
	// Before `src` comes the name of the crate - let's include that:
	sz first_index = src_idx > 0 ? src_idx - 1 : 0;
	DString out;
	out.init(tmem);
	foreach (i, c : components.array_view()[first_index..])
	{
		if (i) out.append_char('/');
		out.append(c);
	}
	return out.str_view().copy(allocator);
}

struct Frame @private
{
	<* `main` is usually at the deepest depth. *>
	usz depth;
	String name;
	String file_and_line;
	<* The crate (C3 top module) of the frame, from the symbol or else from the source path; "" if unknown. *>
	String crate;
}

<*
 The crate of a frame: the first part of a qualified symbol, else the directory after the last `src/` of the
 source file (`.../src/egui/ui.c3` is `egui`), `std` for C3's standard library, "" if unknown.
*>
fn String frame_crate(String name, String file) @private
{
	while (name.len && name[0] == '<') name = name[1..];
	if (try i = name.index_of("::")) return name[:i];
	if (file.contains("/lib/std/")) return "std";
	if (try s = file.rindex_of("/src/"))
	{
		String rest = file[s + 5..];
		if (try e = rest.index_of_char('/')) return rest[:e];
	}
	return "";
}

<*
 Rust's `"crate::path"` naming: C3 symbols may use `.` between module parts; make them `::`. A single
 allocation from `allocator` that the caller frees with `name.free(allocator)`.
*>
fn String rust_style_name(Allocator allocator, String name) @private
{
	if (name.contains("::")) return name.copy(allocator);
	DString s;
	s.init(tmem);
	foreach (c : name) c == '.' ? s.append("::") : s.append_char(c);
	return s.str_view().copy(allocator);
}

fn void pad(DString* out, usz n) @private
{
	for (usz i = 0; i < n; i++) out.append_char(' ');
}

<* Is this the name of some sort of useful entry point? *>
fn bool is_start_name(String name) @private
	=> name == "main" || name == "_main" || name == "_$main" || name.starts_with("eframe::run_native")
	|| is_context_run(name);

<* Is this `egui::Context::run` (qualified or not, as symbols are unqualified on some platforms)? *>
fn bool is_context_run(String name) @private
	=> name.starts_with("egui::Context::run") || name.starts_with("egui::Context.run") || name.starts_with("Context.run")
	|| name.starts_with("Context::run");

<* Does `name` belong to the crate (C3 module) `crate`: `crate` followed by punctuation other than `_`, or the end? *>
fn bool in_crate(String name, String crate) @private
{
	while (name.len && name[0] == '<') name = name[1..];
	if (!name.starts_with(crate)) return false;
	if (name.len == crate.len) return true;
	char b = name[crate.len];
	return b.is_punct() && b != '_';
}

<*
 Capture a callstack, skipping the frames that are not interesting. In particular: skips everything before
 `egui::Context::run`, and all frames in the egui crates (and `std`). Main is on top (chronological order).
 The result is a single allocation from `allocator` that the caller frees with `text.free(allocator)`.
 Rust: `egui::callstack::capture`.
*>
fn String capture(Allocator allocator = tmem) @noinline
{
	void*[256] buffer;
	void*[] addrs = backtrace::capture_current(buffer[..]);
	@pool()
	{
		List{Frame} frames;
		frames.init(tmem);
		if (try list = backtrace::symbolize_backtrace(tmem, addrs))
		{
			foreach (depth, bt : list)
			{
				if (bt.is_unknown()) continue;
				String file_and_line = "";
				String file = bt.file.treplace("\\", "/");
				if (file.len) file_and_line = string::tformat("%s:%d", shorten_source_file_path(file), bt.line);
				String name = clean_symbol_name(rust_style_name(tmem, bt.function));
				frames.push({ (usz)depth, name, file_and_line, frame_crate(name, file) });
			}
		}
		if (!frames.len()) return "Failed to capture a backtrace (no debug symbols?)".copy(allocator);

		// Inclusive:
		usz min_depth = 0;
		usz max_depth = usz::max;
		foreach (f : frames)
		{
			if (f.name.starts_with("egui::callstack::capture") || (f.name == "capture" && f.crate == "egui")) min_depth = f.depth + 1;
			if (is_context_run(f.name) && max_depth == usz::max) max_depth = f.depth;
		}
		// Frames outside `main` (the C runtime and OS thread start) are not interesting either.
		foreach (f : frames)
		{
			if (is_start_name(f.name) && !is_context_run(f.name) && f.depth < max_depth) max_depth = f.depth;
		}

		bool has_kept_any_start_names = false;
		List{Frame} kept;
		kept.init(tmem);
		String[*] skip_crates = { "backtrace", "ecolor", "eframe", "egui_extras", "egui_plot", "egui", "emath", "epaint", "std", "winit" };
		// main on top, i.e. chronological order. Same as Python.
		for (sz i = frames.len(); i > 0; i--)
		{
			Frame f = frames[i - 1];
			// Keep the first "start" frame we can detect (e.g. `main`) to give the user a sense of chronology:
			if (is_start_name(f.name) && !has_kept_any_start_names)
			{
				has_kept_any_start_names = true;
				kept.push(f);
				continue;
			}
			if (f.depth < min_depth || max_depth < f.depth) continue;
			// Remove frames that are part of egui itself, since they are not useful to the user.
			bool skip = false;
			foreach (c : skip_crates) if (in_crate(f.name, c) || f.crate == c) skip = true;
			if (!skip) kept.push(f);
		}

		usz deepest_depth = 0;
		usz widest_file_line = 0;
		foreach (f : kept)
		{
			if (f.depth > deepest_depth) deepest_depth = f.depth;
			if (f.file_and_line.len > widest_file_line) widest_file_line = f.file_and_line.len;
		}
		usz widest_depth = string::tformat("%d", deepest_depth).len;

		// Built in the pool's tmem and copied out before the pool ends: a DString's view is not a block
		// `allocator` can free.
		DString out;
		out.init(tmem);
		if (kept.len())
		{
			usz last_depth = kept[0].depth;
			foreach (f : kept)
			{
				// Show that some frames were elided
				if (f.depth + 1 < last_depth || last_depth + 1 < f.depth)
				{
					pad(&out, widest_depth);
					out.append("  …\n");
				}
				String depth_str = string::tformat("%d", f.depth);
				pad(&out, widest_depth - depth_str.len);
				out.appendf("%s: %s", depth_str, f.file_and_line);
				pad(&out, widest_file_line - f.file_and_line.len);
				out.appendf("  %s\n", f.name);
				last_depth = f.depth;
			}
		}
		return out.str_view().copy(allocator);
	};
}
