// Path text rules of goggles::core::fs: joining, folder and file name parts, resolving "." and "..", comparing.
// Translated from Zig src/core/fs.zig (join, dirname, basename, samePath, isInside) and the parts of Zig 0.17's
// std.fs.path those called (join, dirname, basename, resolve), so paths come out byte for byte as the Zig program
// wrote them.
//
// Every rule exists in a Windows and a POSIX style; the plain functions (fs::join, fs::dirname, ...) use the style of
// the system the program runs on (platform/host), and the `_for` versions take the style, so the tests can check both
// on any system. Nothing here touches the disk.
module goggles::core::fs;
import goggles::platform::host;
import std::core::dstring;

<* Which system's path rules to follow. *>
enum PathStyle : char
{
	// Drive letters, \\server\share roots, '\' and '/' both separate.
	WINDOWS,
	// One "/" root, only '/' separates.
	POSIX,
}

<* The path rules of the system the program runs on. *>
const PathStyle NATIVE_PATH_STYLE = host::PATHS_HAVE_DRIVE_PREFIX ? PathStyle.WINDOWS : PathStyle.POSIX;

<* Whether `c` separates folder names in `style`. *>
fn bool is_separator_for(PathStyle style, char c) @inline
{
	return c == '/' || (style == WINDOWS && c == '\\');
}

<* The separator `style` writes between names. *>
fn char separator_for(PathStyle style) @inline
{
	return style == WINDOWS ? '\\' : '/';
}

// ---------------------------------------------------------------------------------------------------------------------
// Joining
// ---------------------------------------------------------------------------------------------------------------------

<*
 Joins path parts with the platform's separator, allocated with `allocator`. Zig: `fs.join` (std.fs.path.join):
 empty parts are skipped, and a separator is never doubled where one part ends and the next begins with one.
*>
fn String join(Allocator allocator, String... parts)
{
	return join_for(NATIVE_PATH_STYLE, allocator, parts);
}

<* `join` with the rules of `style`. *>
fn String join_for(PathStyle style, Allocator allocator, String[] parts) => @pool()
{
	DString joined = dstring::temp();
	String previous_part = "";
	foreach (part : parts)
	{
		if (part.len == 0) continue;
		if (previous_part.len == 0)
		{
			joined.append_string(part);
			previous_part = part;
			continue;
		}
		bool previous_ends_with_separator = is_separator_for(style, previous_part[^1]);
		bool part_starts_with_separator = is_separator_for(style, part[0]);
		if (!previous_ends_with_separator && !part_starts_with_separator) joined.append_char(separator_for(style));
		joined.append_string(previous_ends_with_separator && part_starts_with_separator ? part[1..] : part);
		previous_part = part;
	}
	return joined.copy_str(allocator);
}

// ---------------------------------------------------------------------------------------------------------------------
// Windows roots (Zig std.fs.path.getWin32PathType, parsePathWindows, parseUNC)
// ---------------------------------------------------------------------------------------------------------------------

<* The kinds of Windows path, by how they start. Zig: `Win32PathType`. *>
enum WindowsPathKind : char
{
	// \\server\share\foo
	UNC_ABSOLUTE,
	// C:\foo
	DRIVE_ABSOLUTE,
	// C:foo
	DRIVE_RELATIVE,
	// \foo
	ROOTED,
	// foo
	RELATIVE,
	// \\.\foo, \\?\foo
	LOCAL_DEVICE,
	// \\. or \\? alone
	ROOT_LOCAL_DEVICE,
}

<* A Windows path's kind and the text of its root ("C:\", "\\server\share\", ...). Zig: `WindowsPath2(u8)`. *>
struct WindowsPathRoot
{
	WindowsPathKind kind;
	String root;
}

<* The byte length of the UTF-8 sequence that starts with `first_byte`, or 0 when it can't start one. *>
fn sz utf8_sequence_length(char first_byte) @local
{
	if (first_byte < 0x80) return 1;
	if (first_byte >= 0xC0 && first_byte <= 0xDF) return 2;
	if (first_byte >= 0xE0 && first_byte <= 0xEF) return 3;
	if (first_byte >= 0xF0 && first_byte <= 0xF7) return 4;
	return 0;
}

<* Zig: `getWin32PathType(u8, path)`. *>
fn WindowsPathKind windows_path_kind(String path)
{
	if (path.len < 1) return RELATIVE;
	if (is_separator_for(WINDOWS, path[0]))
	{
		if (path.len < 2 || !is_separator_for(WINDOWS, path[1])) return ROOTED;
		if (path.len > 2 && (path[2] == '.' || path[2] == '?'))
		{
			if (path.len == 3) return ROOT_LOCAL_DEVICE;
			if (is_separator_for(WINDOWS, path[3])) return LOCAL_DEVICE;
		}
		return UNC_ABSOLUTE;
	}
	// why: a drive "letter" may be any code point that is one UTF-16 unit (up to 3 UTF-8 bytes), as Windows' own
	// RtlDetermineDosPathNameType_U decides
	sz colon_index = utf8_sequence_length(path[0]);
	if (colon_index == 0 || colon_index > 3) return RELATIVE;
	if (path.len < colon_index + 1 || path[colon_index] != ':') return RELATIVE;
	if (path.len > colon_index + 1 && is_separator_for(WINDOWS, path[colon_index + 1])) return DRIVE_ABSOLUTE;
	return DRIVE_RELATIVE;
}

<* The parts of a \\server\share path. Zig: `WindowsUNC(u8)`. *>
struct WindowsUncParts @local
{
	String server;
	bool separator_after_server;
	String share;
	bool separator_after_share;
	// where `share` starts in the path (Zig took it from pointer arithmetic)
	sz share_start;
}

<* Zig: `parseUNC(u8, path)`; `path` starts with two separators. *>
fn WindowsUncParts parse_unc(String path) @local
{
	// the first separator after the leading two always ends the server name, even an empty one
	sz server_end = 2;
	while (server_end < path.len && !is_separator_for(WINDOWS, path[server_end])) server_end++;
	if (server_end == path.len)
	{
		return { .server = path[2:path.len - 2], .share = path[path.len:0], .share_start = path.len };
	}
	// any number of separators may stand between the server and the share
	sz share_start = server_end + 1;
	while (share_start < path.len && is_separator_for(WINDOWS, path[share_start])) share_start++;
	if (share_start == path.len)
	{
		return {
			.server = path[2:server_end - 2],
			.separator_after_server = true,
			.share = path[server_end + 1:0],
			.share_start = server_end + 1,
		};
	}
	sz share_end = share_start;
	while (share_end < path.len && !is_separator_for(WINDOWS, path[share_end])) share_end++;
	return {
		.server = path[2:server_end - 2],
		.separator_after_server = true,
		.share = path[share_start:share_end - share_start],
		.separator_after_share = share_end != path.len,
		.share_start = share_start,
	};
}

<* Zig: `parsePathWindows(u8, path)`. *>
fn WindowsPathRoot parse_windows_path(String path)
{
	WindowsPathKind kind = windows_path_kind(path);
	switch (kind)
	{
		case DRIVE_ABSOLUTE:
		case DRIVE_RELATIVE:
			sz drive_letter_length = utf8_sequence_length(path[0]);
			return { kind, path[:drive_letter_length + (kind == DRIVE_ABSOLUTE ? 2 : 1)] };
		case RELATIVE:
			return { kind, path[:0] };
		case LOCAL_DEVICE:
			return { kind, path[:4] };
		case ROOT_LOCAL_DEVICE:
			return { kind, path };
		case ROOTED:
			return { kind, path[:1] };
		case UNC_ABSOLUTE:
			WindowsUncParts unc = parse_unc(path);
			sz root_length = unc.share_start + unc.share.len;
			if (unc.separator_after_share) root_length++;
			return { kind, path[:root_length] };
	}
}

<*
 Whether two drive roots name the same drive letter. Zig compared with Windows' full Unicode case folding; this
 folds ASCII letters only, so non-ASCII drive letters (which no normal Windows install has) must match exactly.
*>
fn bool same_drive_letter(String first_root, String second_root) @local
{
	String first_letter = first_root[:utf8_sequence_length(first_root[0])];
	String second_letter = second_root[:utf8_sequence_length(second_root[0])];
	if (first_letter.len != second_letter.len) return false;
	foreach (index, c : first_letter)
	{
		if (ascii_to_lower(c) != ascii_to_lower(second_letter[index])) return false;
	}
	return true;
}

fn char ascii_to_lower(char c) @local @inline => (c >= 'A' && c <= 'Z') ? c + ('a' - 'A') : c;

fn char ascii_to_upper(char c) @local @inline => (c >= 'a' && c <= 'z') ? c - ('a' - 'A') : c;

// ---------------------------------------------------------------------------------------------------------------------
// Folder and file name parts (Zig std.fs.path.ComponentIterator.last/previous/root)
// ---------------------------------------------------------------------------------------------------------------------

<* Length of the path's root, without and with the separators that follow it ("C:\\\x": 3 and 4). *>
struct RootExtent @local
{
	sz root_length;
	sz root_end;
}

fn RootExtent root_extent(PathStyle style, String path) @local
{
	sz root_length;
	if (style == WINDOWS)
	{
		root_length = parse_windows_path(path).root.len;
	}
	else
	{
		root_length = path.len > 0 && path[0] == '/' ? 1 : 0;
	}
	sz root_end = root_length;
	while (root_end < path.len && is_separator_for(style, path[root_end])) root_end++;
	return { root_length, root_end };
}

<* The last name in `path` as the range [start, end), or start == end when there is none. *>
fn sz[2] last_component(PathStyle style, String path, sz root_end, sz search_end) @local
{
	sz end = search_end;
	while (true)
	{
		if (end == root_end) return { end, end };
		if (!is_separator_for(style, path[end - 1])) break;
		end--;
	}
	sz start = end;
	while (start != root_end && !is_separator_for(style, path[start - 1])) start--;
	return { start, end };
}

<* The folder part of a path ("" when there is none). Zig: `fs.dirname`. *>
fn String dirname(String path) => dirname_for(NATIVE_PATH_STYLE, path);

<*
 `dirname` with the rules of `style`: "/a/b/c" gives "/a/b", "/a" gives "/", "C:\foo" gives "C:\", and a path
 with only one name or only a root gives "".
*>
fn String dirname_for(PathStyle style, String path)
{
	RootExtent extent = root_extent(style, path);
	sz[2] last = last_component(style, path, extent.root_end, path.len);
	if (last[0] == last[1]) return "";
	sz[2] previous = last_component(style, path, extent.root_end, last[0]);
	if (previous[0] == previous[1])
	{
		// no name before the last one: the root, if the path has one
		return extent.root_end == 0 ? "" : path[:extent.root_length];
	}
	return path[:previous[1]];
}

<* The last name in a path ("" for a root alone). Zig: `fs.basename`. *>
fn String basename(String path) => basename_for(NATIVE_PATH_STYLE, path);

<* `basename` with the rules of `style`. *>
fn String basename_for(PathStyle style, String path)
{
	RootExtent extent = root_extent(style, path);
	sz[2] last = last_component(style, path, extent.root_end, path.len);
	return path[last[0]:last[1] - last[0]];
}

// ---------------------------------------------------------------------------------------------------------------------
// Resolving (Zig std.fs.path.resolveAlloc: resolveAppendWindows / resolveAppendPosix)
// ---------------------------------------------------------------------------------------------------------------------

<*
 Goes through `paths` as a series of folder changes and returns where they end, allocated with `allocator`:
 "." and ".." are removed, separators made single (and '\' on Windows, where the drive letter is made upper case).
 Nothing is looked up on disk, so links are not followed. Zig: `std.fs.path.resolveAlloc`.

 @require paths.len > 0
*>
fn String resolve_for(PathStyle style, Allocator allocator, String[] paths) => @pool()
{
	DString resolved = style == WINDOWS ? resolve_windows_into_temp(paths) : resolve_posix_into_temp(paths);
	return resolved.copy_str(allocator);
}

<* Inserts ".." and a separator `count` times at `index` (the parent steps a relative result still has). *>
fn void insert_parent_steps(DString* text, sz index, sz count, char separator) @local
{
	DString steps = dstring::temp();
	for (sz step = 0; step < count; step++)
	{
		steps.append_string("..");
		steps.append_char(separator);
	}
	text.insert_chars_at(index, steps.str_view());
}

fn DString resolve_posix_into_temp(String[] paths) @local
{
	DString resolved = dstring::temp();
	sz parent_steps_left_over = 0;
	bool is_absolute = false;
	foreach (path : paths)
	{
		if (path.len > 0 && path[0] == '/')
		{
			is_absolute = true;
			parent_steps_left_over = 0;
			resolved.clear();
		}
		sz index = 0;
		while (index < path.len)
		{
			while (index < path.len && path[index] == '/') index++;
			if (index == path.len) break;
			sz name_start = index;
			while (index < path.len && path[index] != '/') index++;
			String name = path[name_start:index - name_start];
			if (name == ".") continue;
			if (name == "..")
			{
				if (resolved.len() == 0)
				{
					if (!is_absolute) parent_steps_left_over++;
					continue;
				}
				// drop the last name and its separator
				while (true)
				{
					bool ended_with_slash = resolved[resolved.len() - 1] == '/';
					resolved.chop(resolved.len() - 1);
					if (ended_with_slash || resolved.len() == 0) break;
				}
				continue;
			}
			if (resolved.len() > 0 || is_absolute) resolved.append_char('/');
			resolved.append_string(name);
		}
	}
	if (resolved.len() == 0)
	{
		if (is_absolute)
		{
			resolved.append_char('/');
		}
		else if (parent_steps_left_over == 0)
		{
			resolved.append_char('.');
		}
		else
		{
			insert_parent_steps(&resolved, 0, parent_steps_left_over - 1, '/');
			resolved.append_string("..");
		}
	}
	else if (parent_steps_left_over != 0)
	{
		insert_parent_steps(&resolved, 0, parent_steps_left_over, '/');
	}
	return resolved;
}

<*
 Zig's resolveAppendWindows. Windows paths may each change the drive, the folder on the current drive (a rooted
 "\foo"), or the folder relative to a drive's own current folder ("C:foo"), so the paths are first read from the last
 one back to find which root the result has and which paths still count; then the counting paths' names are applied
 in order.
*>
fn DString resolve_windows_into_temp(String[] paths) @local
{
	bool[] path_counts = mem::temp_array(bool, paths.len);
	sz first_path_index = paths.len;
	WindowsPathRoot effective_root;
	bool effective_root_found = false;
	WindowsPathRoot pending_root = { RELATIVE, "" };
	bool has_rooted_path = false;
	sz last_drive_relative_path_index = 0;

	while FIND_ROOT: (first_path_index > 0)
	{
		first_path_index--;
		WindowsPathRoot parsed = parse_windows_path(paths[first_path_index]);
		switch (parsed.kind)
		{
			case UNC_ABSOLUTE:
			case ROOT_LOCAL_DEVICE:
			case LOCAL_DEVICE:
				switch (pending_root.kind)
				{
					case ROOTED: break;
					case DRIVE_RELATIVE: continue FIND_ROOT;
					default: path_counts[first_path_index] = true;
				}
				effective_root = parsed;
				effective_root_found = true;
				break FIND_ROOT;
			case DRIVE_RELATIVE:
			case DRIVE_ABSOLUTE:
				switch (pending_root.kind)
				{
					case DRIVE_RELATIVE:
						if (!same_drive_letter(parsed.root, pending_root.root)) continue FIND_ROOT;
						if (has_rooted_path)
						{
							effective_root = { DRIVE_ABSOLUTE, parsed.root };
							effective_root_found = true;
							break FIND_ROOT;
						}
					case RELATIVE:
						pending_root = parsed;
					case ROOTED:
						// a rooted path is on this drive, so the result is drive-absolute even when this path is
						// drive-relative
						effective_root = { DRIVE_ABSOLUTE, parsed.root };
						effective_root_found = true;
						break FIND_ROOT;
					default:
						unreachable("an absolute root ends the search before this");
				}
				path_counts[first_path_index] = true;
				last_drive_relative_path_index = first_path_index;
				if (parsed.kind == DRIVE_ABSOLUTE)
				{
					effective_root = parsed;
					effective_root_found = true;
					break FIND_ROOT;
				}
			case RELATIVE:
				switch (pending_root.kind)
				{
					case ROOTED: continue FIND_ROOT;
					case RELATIVE: pending_root = parsed;
					default: break;
				}
				path_counts[first_path_index] = true;
			case ROOTED:
				switch (pending_root.kind)
				{
					case DRIVE_RELATIVE: break;
					case RELATIVE: pending_root = parsed;
					case ROOTED: continue FIND_ROOT;
					default: unreachable("an absolute root ends the search before this");
				}
				if (!has_rooted_path)
				{
					has_rooted_path = true;
					path_counts[first_path_index] = true;
				}
		}
	}
	if (!effective_root_found)
	{
		// why: nothing gave the drive-relative path's drive a known folder, so paths before it can't be placed
		// (resolving { "\rooted", "relative", "C:drive-relative" } can't know what "\rooted" is rooted on)
		if (pending_root.kind == DRIVE_RELATIVE)
		{
			for (sz index = 0; index < last_drive_relative_path_index; index++) path_counts[index] = false;
		}
		effective_root = pending_root;
	}

	DString resolved = dstring::temp();
	bool separator_between_root_and_name = false;
	switch (effective_root.kind)
	{
		case ROOT_LOCAL_DEVICE:
		case LOCAL_DEVICE:
			resolved.append_string("\\\\");
			resolved.append_char(effective_root.root[2]); // '.' or '?'
			separator_between_root_and_name = true;
		case DRIVE_ABSOLUTE:
		case DRIVE_RELATIVE:
			resolved.append_char(ascii_to_upper(effective_root.root[0]));
			resolved.append_char(':');
			if (effective_root.kind == DRIVE_ABSOLUTE) resolved.append_char('\\');
		case UNC_ABSOLUTE:
			WindowsUncParts unc = parse_unc(effective_root.root);
			resolved.append_string("\\\\");
			if (unc.server.len > 0 || unc.separator_after_server)
			{
				resolved.append_string(unc.server);
				if (unc.separator_after_server)
				{
					resolved.append_char('\\');
				}
				else
				{
					separator_between_root_and_name = true;
				}
			}
			if (unc.share.len > 0)
			{
				resolved.append_string(unc.share);
				if (unc.separator_after_share)
				{
					resolved.append_char('\\');
				}
				else
				{
					separator_between_root_and_name = true;
				}
			}
		case ROOTED:
			resolved.append_char('\\');
		case RELATIVE:
			break;
	}

	sz root_length = resolved.len();
	sz parent_steps_left_over = 0;
	for (sz path_index = first_path_index; path_index < paths.len; path_index++)
	{
		if (!path_counts[path_index]) continue;
		String path = paths[path_index];
		sz index = parse_windows_path(path).root.len;
		while (index < path.len)
		{
			while (index < path.len && is_separator_for(WINDOWS, path[index])) index++;
			if (index == path.len) break;
			sz name_start = index;
			while (index < path.len && !is_separator_for(WINDOWS, path[index])) index++;
			String name = path[name_start:index - name_start];
			if (name == ".") continue;
			if (name == "..")
			{
				if (resolved.len() == 0 || (resolved.len() == root_length && effective_root.kind == DRIVE_RELATIVE))
				{
					parent_steps_left_over++;
					continue;
				}
				while (resolved.len() != root_length)
				{
					bool ended_with_separator = is_separator_for(WINDOWS, resolved[resolved.len() - 1]);
					resolved.chop(resolved.len() - 1);
					if (ended_with_separator) break;
				}
				continue;
			}
			if (resolved.len() != root_length || separator_between_root_and_name) resolved.append_char('\\');
			resolved.append_string(name);
		}
	}

	if (root_length != 0 && resolved.len() == root_length && parent_steps_left_over == 0) return resolved;
	if (resolved.len() == root_length)
	{
		if (parent_steps_left_over == 0)
		{
			// root_length is 0 here
			resolved.append_char('.');
			return resolved;
		}
		insert_parent_steps(&resolved, resolved.len(), parent_steps_left_over - 1, '\\');
		resolved.append_string("..");
	}
	else
	{
		insert_parent_steps(&resolved, root_length, parent_steps_left_over, '\\');
	}
	return resolved;
}

// ---------------------------------------------------------------------------------------------------------------------
// Comparing (Zig fs.samePath, fs.isInside)
// ---------------------------------------------------------------------------------------------------------------------

<*
 Whether two paths are written the same. Case-insensitive on Windows and macOS (their default file systems), where
 '\' and '/' also count as the same; exact elsewhere (platform/host). No ".." or "." is resolved.
*>
fn bool same_path(String first_path, String second_path)
{
	$if host::FILE_NAMES_IGNORE_CASE:
		if (first_path.len != second_path.len) return false;
		foreach (index, c : first_path)
		{
			char first_folded = c == '\\' ? '/' : ascii_to_lower(c);
			char d = second_path[index];
			char second_folded = d == '\\' ? '/' : ascii_to_lower(d);
			if (first_folded != second_folded) return false;
		}
		return true;
	$else
		return first_path == second_path;
	$endif
}

<* True when `inner` is `outer` itself or inside it (both absolute and resolved). *>
fn bool is_inside(String outer, String inner)
{
	if (inner.len < outer.len) return false;
	if (!same_path(outer, inner[:outer.len])) return false;
	if (inner.len == outer.len) return true;
	char next = inner[outer.len];
	return next == '/' || next == '\\' || (outer.len > 0 && (outer[^1] == '/' || outer[^1] == '\\'));
}
