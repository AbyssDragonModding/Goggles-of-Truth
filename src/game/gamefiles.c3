// The game's files, read from an extracted romfs folder or straight from a .nup package (Zig src/game/gamefiles.zig,
// release 0.8.9).
//
// Everything the generator reads from the game goes through GameFiles, so both sources work the same way.
// Paths are romfs-relative with "/" separators ("Pack/ZsDic.pack.zs"); "" is the romfs root. Nothing is ever
// written to the source: the .nup is opened read-only and the mod is written to its own folder.
//
// A .nup holds a game's base and/or update packages, each with its own exefs and full romfs. Like Clawshot, the
// newest base/update package of the one game in the file is used, and every file read is checked against the
// SHA-256 stored in the package.
//
// Faults (Zig GameFilesError): this module's excuses below, and mem::OUT_OF_MEMORY (Zig's OutOfMemory) when the nup
// reader or the file system report it. The names are the ones core/error_messages.c3 explains.
//
// Where Zig returned null, C3 returns a fault: `find_romfs` gives NOT_A_GAME when the folder holds no romfs, and
// `exefs_read` gives FILE_NOT_FOUND when the .nup has no such exefs file.
module goggles::game::gamefiles;
import goggles::core::progress;
import goggles::core::fs;
import goggles::core::hash;
import goggles::core::bytes;
import goggles::formats::nup;
import goggles::platform::host;
import std::collections::list, std::collections::map, std::io, std::sort;

// --------------------------------------------------------------------------------------------------------- faults

<* The path is empty, missing, or not a romfs folder / .nup (the Progress failure message says which). *>
excuse NOT_A_GAME;
<* The .nup is damaged or doesn't hold one game's romfs. *>
excuse INVALID_PACKAGE;
<* A file inside the .nup failed its SHA-256 check. *>
excuse DAMAGED;
<* A file isn't there. *>
excuse FILE_NOT_FOUND;
excuse READ_FAILED;

<* The start of every .nup (whatever its extension). Zig: `nup_magic`. *>
const String NUP_MAGIC = "NUP";
<* An update's title ID is the base's + 0x800; both share the application ID. *>
const ulong APPLICATION_ID_MASK = ~(ulong)0xFFF;

// ------------------------------------------------------------------------------------------------------ path text

<* A romfs-relative path made canonical: "/" separators, no empty or "." parts. Allocated with `allocator`. Zig: relPath. *>
fn String rel_path(Allocator allocator, String path) => @pool()
{
	DString canonical;
	canonical.tinit(path.len + 1);
	sz part_start = 0;
	for (sz index = 0; index <= path.len; index++)
	{
		if (index < path.len && path[index] != '/' && path[index] != '\\') continue;
		String part = path[part_start:index - part_start];
		part_start = index + 1;
		if (part.len == 0 || part == ".") continue;
		if (canonical.len() > 0) canonical.append('/');
		canonical.append(part);
	}
	return canonical.copy_str(allocator);
}

<* The bytes rel_path makes room for in a list that has reached `needed` (Zig 0.17 ArrayList.growCapacity for u8 on
   x86_64 / aarch64, whose cache line is 128 bytes). *>
fn usz zig_list_grown_capacity(usz needed) @local => needed + needed / 2 + 128;

<*
 Whether Zig's relPath of `path` fits the 1024-byte stack buffer `exists` / `is_dir` give it (a FixedBufferAllocator).
 Zig grows its list by half plus 128 bytes each time; the growth that passes 1024 bytes fails, and the answer is then
 false. Paths of the game are far shorter: this only keeps very long typed paths answering as Zig did.
*>
fn bool zig_rel_path_fits_stack_buffer(String path) @local
{
	const usz STACK_BUFFER_SIZE = 1024;
	usz capacity = 0;
	usz length = 0;
	sz part_start = 0;
	for (sz index = 0; index <= path.len; index++)
	{
		if (index < path.len && path[index] != '/' && path[index] != '\\') continue;
		String part = path[part_start:index - part_start];
		part_start = index + 1;
		if (part.len == 0 || part == ".") continue;
		usz[2] appended_sizes = { length > 0 ? 1 : 0, part.len };
		foreach (appended_size : appended_sizes)
		{
			if (appended_size == 0) continue;
			usz needed = length + appended_size;
			if (needed > capacity)
			{
				capacity = zig_list_grown_capacity(needed);
				if (capacity > STACK_BUFFER_SIZE) return false;
			}
			length = needed;
		}
	}
	return true;
}

fn bool is_any_of(char character, String set) @local
{
	foreach (candidate : set) if (character == candidate) return true;
	return false;
}

<* `text` without the characters of `set` at both ends (Zig std.mem.trim). *>
fn String trim_set(String text, String set) @local
{
	sz start = 0;
	sz end = text.len;
	while (start < end && is_any_of(text[start], set)) start++;
	while (end > start && is_any_of(text[end - 1], set)) end--;
	return text[start:end - start];
}

fn bool starts_with_ignoring_ascii_case(String text, String prefix) @local
{
	if (text.len < prefix.len) return false;
	foreach (index, prefix_character : prefix)
	{
		if (ascii_lower(text[index]) != ascii_lower(prefix_character)) return false;
	}
	return true;
}

fn char ascii_lower(char character) @local => (character >= 'A' && character <= 'Z') ? character + ('a' - 'A') : character;

<*
 A chosen or typed path made usable: no surrounding quotes or spaces, no file:// URL form, no \\?\ prefix,
 the platform's separators and no trailing separator. Allocated with `allocator`. Zig: cleanPath.
*>
fn String clean_path(Allocator allocator, String path) => @pool()
{
	String trimmed = trim_set(path, " \t\r\n\x00");
	trimmed = trim_set(trimmed, "\"'");
	trimmed = trim_set(trimmed, " \t\r\n");
	if (starts_with_ignoring_ascii_case(trimmed, "file://"))
	{
		// file:///D:/x or file:///home/x: drop the scheme and the host, decode %XX
		String rest = trimmed[7..];
		if (try slash = rest.index_of_char('/')) rest = rest[slash..];
		trimmed = percent_decode(tmem, rest);
		// /D:/x -> D:/x
		if (host::PATHS_HAVE_DRIVE_PREFIX && trimmed.len > 2 && trimmed[0] == '/' && trimmed[2] == ':') trimmed = trimmed[1..];
	}
	if (trimmed.starts_with("\\\\?\\") || trimmed.starts_with("//?/")) trimmed = trimmed[4..];
	if (trimmed.len == 0) return "".copy(allocator);
	return normalize_path(allocator, trimmed);
}

fn int hex_digit_value(char character) @local
{
	switch
	{
		case character >= '0' && character <= '9': return character - '0';
		case character >= 'a' && character <= 'f': return character - 'a' + 10;
		case character >= 'A' && character <= 'F': return character - 'A' + 10;
		default: return -1;
	}
}

<*
 The byte two characters after a '%' stand for, as Zig's std.fmt.parseInt(u8, text, 16) reads them: two hex digits,
 or a sign and one digit ("+7" is 7, "-0" is 0, "-7" overflows). -1 when Zig fails.
*>
fn int zig_parse_hex_byte(String two_characters) @local
{
	char first = two_characters[0];
	int second_digit = hex_digit_value(two_characters[1]);
	if (second_digit < 0) return -1;
	if (first == '+') return second_digit;
	if (first == '-') return second_digit == 0 ? 0 : -1;
	int first_digit = hex_digit_value(first);
	if (first_digit < 0) return -1;
	return first_digit * 16 + second_digit;
}

<* `text` with %XX sequences decoded (others kept as they are). Allocated with `allocator`. Zig: percentDecode. *>
fn String percent_decode(Allocator allocator, String text) @local => @pool()
{
	DString decoded;
	decoded.tinit(text.len + 1);
	for (sz index = 0; index < text.len; index++)
	{
		if (text[index] == '%' && index + 2 < text.len)
		{
			int byte_value = zig_parse_hex_byte(text[index + 1:2]);
			if (byte_value >= 0)
			{
				decoded.append((char)byte_value);
				index += 2;
				continue;
			}
		}
		decoded.append(text[index]);
	}
	return decoded.copy_str(allocator);
}

<*
 Like os.path.normpath: the platform's separator, "." and "x/.." parts removed, no trailing separator. Allocated with
 `allocator`. Zig: normalizePath.
*>
fn String normalize_path(Allocator allocator, String path) => @pool()
{
	char separator = host::NATIVE_PATH_SEPARATOR;
	List{String} parts;
	parts.init(tmem);
	sz prefix_length = 0;
	if (host::PATHS_HAVE_DRIVE_PREFIX)
	{
		// drive
		if (path.len >= 2 && path[1] == ':') prefix_length = 2;
		// UNC
		if (path.len >= 2 && (path[0] == '\\' || path[0] == '/') && (path[1] == '\\' || path[1] == '/')) prefix_length = 2;
	}
	bool absolute = path.len > prefix_length && (path[prefix_length] == '/' || path[prefix_length] == '\\');
	String after_prefix = path[prefix_length..];
	sz part_start = 0;
	for (sz index = 0; index <= after_prefix.len; index++)
	{
		if (index < after_prefix.len && after_prefix[index] != '/' && after_prefix[index] != '\\') continue;
		String part = after_prefix[part_start:index - part_start];
		part_start = index + 1;
		if (part.len == 0 || part == ".") continue;
		if (part == ".." && parts.len() > 0 && parts[parts.len() - 1] != "..")
		{
			(void)parts.pop();
			continue;
		}
		parts.push(part);
	}
	DString normalized;
	normalized.tinit(path.len + 2);
	foreach (character : path[:prefix_length]) normalized.append(character == '/' || character == '\\' ? separator : character);
	if (absolute) normalized.append(separator);
	foreach (index, part : parts)
	{
		if (index > 0) normalized.append(separator);
		normalized.append(part);
	}
	if (normalized.len() == 0) normalized.append('.');
	return normalized.copy_str(allocator);
}

// ----------------------------------------------------------------------------------------------- finding the game

<* True for a file that starts with the NUP magic (whatever its extension). Zig: isNup. *>
fn bool is_nup(String path)
{
	if (!fs::is_file(path)) return false;
	char[3] head;
	char[]? got = fs::read_start(path, &head);
	if (catch got) return false;
	return (String)got == NUP_MAGIC;
}

fn bool is_romfs(String folder) @local => @pool()
{
	String dictionary = fs::join(tmem, folder, "Pack", "ZsDic.pack.zs");
	String banc = fs::join(tmem, folder, "Banc");
	return fs::is_file(dictionary) && fs::is_dir(banc);
}

<*
 The romfs for a chosen folder: the folder itself, its "romfs" subfolder (a dump's game folder), or the romfs it
 is inside (a folder dialog can hand back a subfolder such as romfs/Banc). Allocated with `allocator`.
 NOT_A_GAME when there is none (Zig: null). Zig: findRomfs.
*>
fn String? find_romfs(Allocator allocator, String chosen) => @pool()
{
	String cleaned = clean_path(tmem, chosen);
	if (cleaned.len == 0 || !fs::is_dir(cleaned)) return NOT_A_GAME~;
	String? folder = fs::absolute(tmem, cleaned);
	if (catch folder) return NOT_A_GAME~;

	String romfs_subfolder = fs::join(tmem, folder, "romfs");
	if (is_romfs(romfs_subfolder) && !is_romfs(folder)) return romfs_subfolder.copy(allocator);

	String candidate = folder;
	for (int step = 0; step < 4; step++)
	{
		if (is_romfs(candidate)) return candidate.copy(allocator);
		String parent = fs::dirname(candidate);
		// Zig: dirname returned null
		if (parent.len == 0) break;
		if (parent.len == candidate.len) break;
		candidate = parent;
	}
	return NOT_A_GAME~;
}

// ------------------------------------------------------------------------------------------------ content identity

<* Which digest a ContentIdentity holds; the byte values are Zig's (`@intFromEnum`), which cache keys include. *>
constdef DigestKind : char
{
	SHA256 = 1,
	BLAKE3 = 2,
}

<*
 A game file's size and a digest of its bytes (GameFiles.content_identity). The digest's kind is part of it, so a
 SHA-256 from a .nup and a BLAKE3 of a folder's file are never taken for one another.
*>
struct ContentIdentity
{
	DigestKind digest_kind;
	ulong size;
	char[32] digest;
}

// ------------------------------------------------------------------------------------------------------ GameFiles

<* One entry of a .nup folder: its name (pointing into the reader's TOC) and whether it is a folder. *>
struct NupEntry
{
	String name;
	bool is_dir;
}

alias NupEntryList = List{NupEntry};
alias NupFolderMap = HashMap{String, NupEntryList};
alias NupFileMap = HashMap{String, uint};

enum GameFilesKind : char
{
	FOLDER,
	NUP,
}

<*
 The romfs and exefs of an extracted folder or of the newest base/update package in a .nup.
 Made by `gamefiles::open`, which returns a pointer that must stay where it is; `free()` when done.
 Reading (read, exists, is_dir, list_dir, find, content_identity, exefs_read) is safe from several threads at once.
*>
struct GameFiles
{
	Allocator allocator;
	GameFilesKind kind;
	<* what the user chose (folder or .nup), for messages *>
	String path;
	<* folder: the romfs folder *>
	String romfs;
	<* .nup: the reader, the package used and the romfs tree (built at open, in `tree_arena`) *>
	nup::Reader reader;
	bool has_reader;
	nup::PackageInfo package;
	bool has_package;
	<* .nup: the package's title ID, 16 lowercase hex digits *>
	char[16] title_id;
	<* holds `path`, `romfs`, both maps, their keys and the folder entry lists *>
	DynamicArenaAllocator tree_arena;
	<* .nup: {folder rel: entries} *>
	NupFolderMap dirs;
	<* .nup: {file rel: file index} *>
	NupFileMap files;
}

<*
 GameFiles for a .nup, an extracted romfs folder, or a game folder holding "romfs". The returned value must stay
 where it is (call `free` when done); `progress` gets the failure message. Zig: GameFiles.open.
*>
fn GameFiles*? open(Allocator allocator, String chosen, Progress* progress) => @pool()
{
	String path = clean_path(tmem, chosen);
	if (path.len == 0) return progress.fail(NOT_A_GAME, "Choose your game: an extracted romfs folder or a .nup file.")~;

	GameFiles* self = alloc::new(allocator, GameFiles, {
		.allocator = allocator,
		.kind = FOLDER,
	});
	self.tree_arena.init(allocator, 1024 * 1024);
	Allocator arena = &self.tree_arena;
	self.dirs.init(arena);
	self.files.init(arena);
	defer catch self.free();
	self.path = path.copy(arena);

	if (fs::is_file(path))
	{
		if (!is_nup(path)) return progress.fail(NOT_A_GAME, "%s is not a .nup package. Choose a .nup file or the extracted romfs folder.", path)~;
		self.kind = NUP;
		self.open_nup(progress)!;
		return self;
	}
	if (fs::is_dir(path))
	{
		String? romfs = find_romfs(arena, path);
		if (catch romfs) return progress.fail(NOT_A_GAME, "That folder does not look like the game's extracted romfs\n(expected Pack/ZsDic.pack.zs and a Banc folder).")~;
		self.romfs = romfs;
		return self;
	}
	return progress.fail(NOT_A_GAME, "%s doesn't exist.", path)~;
}

<* Closes the .nup, frees the tree and the GameFiles itself. Zig: deinit. *>
fn void GameFiles.free(&self)
{
	if (self.has_reader) self.reader.close();
	// the maps, their keys and the entry lists all live in the arena
	self.tree_arena.free();
	alloc::free(self.allocator, self);
}

<* The Zig name of a nup reader fault, for the "is not a valid .nup" message (Zig: @errorName). *>
fn String zig_name_of_nup_fault(fault failure) @local
{
	switch (failure)
	{
		case nup::BAD_MAGIC: return "BadMagic";
		case nup::UNSUPPORTED_VERSION: return "UnsupportedVersion";
		case nup::TRUNCATED: return "Truncated";
		case nup::CORRUPT: return "Corrupt";
		case nup::TOC_CHECKSUM_MISMATCH: return "TocChecksumMismatch";
		case nup::FILE_CHECKSUM_MISMATCH: return "FileChecksumMismatch";
		case nup::UNKNOWN_CODEC: return "UnknownCodec";
		case nup::UNKNOWN_FLAGS: return "UnknownFlags";
		case nup::OUT_OF_BOUNDS: return "OutOfBounds";
		case nup::READ_FAILED: return "ReadFailed";
		case bytes::INVALID_DATA: return "InvalidData";
		case mem::OUT_OF_MEMORY: return "OutOfMemory";
		default: return "Unexpected";
	}
}

fn void? GameFiles.open_nup(&self, Progress* progress)
{
	if (catch failure = self.reader.open(self.allocator, self.path))
	{
		switch (failure)
		{
			case mem::OUT_OF_MEMORY: return mem::OUT_OF_MEMORY~;
			case nup::READ_FAILED: return progress.fail(READ_FAILED, "Couldn't open %s.", self.path)~;
			default: return progress.fail(INVALID_PACKAGE, "%s is not a valid .nup: %s", self.path, zig_name_of_nup_fault(failure))~;
		}
	}
	self.has_reader = true;
	nup::Reader* reader = &self.reader;

	// the one game in the file: every base/update package shares an application ID
	nup::PackageInfo newest;
	bool has_newest = false;
	ulong application_id;
	bool has_application_id = false;
	usz newest_count = 0;
	foreach (package : reader.packages)
	{
		if (package.kind != BASE && package.kind != UPDATE) continue;
		ulong id = package.title_id & APPLICATION_ID_MASK;
		if (has_application_id && application_id != id) return progress.fail(INVALID_PACKAGE, "The .nup must hold one game's base or update package.")~;
		application_id = id;
		has_application_id = true;
		if (!has_newest || package.version > newest.version)
		{
			newest = package;
			has_newest = true;
			newest_count = 1;
		}
		else if (package.version == newest.version)
		{
			newest_count++;
		}
	}
	if (!has_newest) return progress.fail(INVALID_PACKAGE, "The .nup must hold one game's base or update package.")~;
	if (newest_count != 1 || newest.romfs_dir == nup::NO_DIR) return progress.fail(INVALID_PACKAGE, "The .nup's newest package has no complete romfs.")~;
	self.package = newest;
	self.has_package = true;
	// the fault is impossible: a ulong has at most 16 hex digits and `title_id` holds exactly 16 bytes
	io::bprintf(&self.title_id, "%016x", newest.title_id)!!;
	self.build_tree(newest.romfs_dir, progress)!;
}

<* True for well-formed UTF-8, as Zig's std.unicode.utf8ValidateSlice judges it (no overlong forms, surrogates or
   code points past U+10FFFF). *>
fn bool is_valid_utf8(String text) @local
{
	sz index = 0;
	while (index < text.len)
	{
		char lead = text[index];
		if (lead < 0x80)
		{
			index++;
			continue;
		}
		sz length;
		uint code_point;
		switch
		{
			case lead & 0xE0 == 0xC0:
				length = 2;
				code_point = lead & 0x1F;
			case lead & 0xF0 == 0xE0:
				length = 3;
				code_point = lead & 0x0F;
			case lead & 0xF8 == 0xF0:
				length = 4;
				code_point = lead & 0x07;
			default:
				return false;
		}
		if (index + length > text.len) return false;
		for (sz offset = 1; offset < length; offset++)
		{
			char continuation = text[index + offset];
			if (continuation & 0xC0 != 0x80) return false;
			code_point = (code_point << 6) | (continuation & 0x3F);
		}
		switch (length)
		{
			case 2: if (code_point < 0x80) return false;
			case 3:
				if (code_point < 0x800) return false;
				if (code_point >= 0xD800 && code_point <= 0xDFFF) return false;
			case 4: if (code_point < 0x10000 || code_point > 0x10FFFF) return false;
		}
		index += length;
	}
	return true;
}

<* A name from the package that could act as a path (why: names come from the package and must never act as paths). *>
fn bool is_unsafe_entry_name(String name) @local
{
	if (name.len == 0 || name == "." || name == "..") return true;
	foreach (character : name) if (character == '/' || character == '\\' || character == 0) return true;
	return !is_valid_utf8(name);
}

<* A folder still to index: its index in the reader's folders and its romfs-relative path. *>
struct PendingFolder @local
{
	uint index;
	String prefix;
}

<* Indexes the romfs folder tree: {folder rel: entries} and {file rel: file index}. Zig: buildTree. *>
fn void? GameFiles.build_tree(&self, uint top, Progress* progress) => @pool()
{
	nup::Reader* reader = &self.reader;
	Allocator arena = &self.tree_arena;
	bool[] seen = mem::temp_array(bool, reader.dirs.len);

	List{PendingFolder} stack;
	stack.init(tmem);
	stack.push({ .index = top, .prefix = "" });
	while (try item = stack.pop())
	{
		if (seen[item.index]) return progress.fail(INVALID_PACKAGE, "The .nup's folder tree is damaged (a folder appears twice).")~;
		seen[item.index] = true;
		NupEntryList entries;
		entries.init(arena);
		nup::DirInfo folder = reader.dirs[item.index];
		for (usz child = 0; child < folder.child_count; child++)
		{
			nup::NodeRef? ref = reader.node_ref(reader.children[(usz)folder.first_child + child]);
			if (catch ref) return progress.fail(INVALID_PACKAGE, "The .nup's folder tree is damaged (index out of range).")~;
			if (is_unsafe_entry_name(ref.name))
			{
				return progress.fail(INVALID_PACKAGE, "The .nup has an unsafe file name: %s%s", item.prefix, ref.name)~;
			}
			entries.push({ .name = ref.name, .is_dir = ref.is_dir });
			String full = item.prefix.len == 0 ? ref.name.copy(arena) : string::format(arena, "%s/%s", item.prefix, ref.name);
			if (ref.is_dir)
			{
				stack.push({ .index = ref.index, .prefix = full });
			}
			else
			{
				self.files.set(full, ref.index);
			}
		}
		self.dirs.set(item.prefix, entries);
	}
}

<* The romfs folder joined with `rel` made canonical. Allocated with `allocator`. Zig: absolutePath. *>
fn String GameFiles.absolute_path(&self, Allocator allocator, String rel) => @pool()
{
	String clean = rel_path(tmem, rel);
	if (clean.len == 0) return self.romfs.copy(allocator);
	return fs::join(allocator, self.romfs, clean);
}

<*
 What romfs file `rel` holds, told cheaply: its size and a digest of its bytes. A .nup keeps every file's SHA-256
 in its index, so nothing is read; a file of an extracted romfs is read and hashed with BLAKE3 (about 30 ms
 for a 65 MB file on any x86_64, where SHA-256 can take 130 without SHA instructions). Used to
 tell whether a file the cache made from this one before was made from the same bytes. Zig: contentIdentity.
*>
fn ContentIdentity? GameFiles.content_identity(&self, Allocator allocator, String rel)
{
	switch (self.kind)
	{
		case FOLDER:
			char[] file_bytes = self.read(allocator, rel)!;
			defer alloc::free(allocator, file_bytes.ptr);
			return { .digest_kind = BLAKE3, .size = file_bytes.len, .digest = hash::blake3_digest(file_bytes) };
		case NUP:
			uint index = self.nup_file_index(rel)!;
			nup::FileInfo info = self.reader.files[index];
			return { .digest_kind = SHA256, .size = info.size, .digest = info.sha256 };
	}
}

<* The .nup file index of romfs file `rel`, or FILE_NOT_FOUND. *>
fn uint? GameFiles.nup_file_index(&self, String rel) => @pool()
{
	uint? index = self.files.get(rel_path(tmem, rel));
	if (catch index) return FILE_NOT_FOUND~;
	return index;
}

<*
 The bytes of romfs file `rel` (checked against its SHA-256 in a .nup). Allocated with `allocator` (free with
 `alloc::free(allocator, data.ptr)`). Zig: read.
*>
fn char[]? GameFiles.read(&self, Allocator allocator, String rel)
{
	switch (self.kind)
	{
		case FOLDER:
			@pool()
			{
				char[]? data = fs::read_all(allocator, self.absolute_path(tmem, rel));
				if (catch failure = data)
				{
					switch (failure)
					{
						case fs::OUT_OF_MEMORY: return mem::OUT_OF_MEMORY~;
						case fs::NOT_FOUND: return FILE_NOT_FOUND~;
						default: return READ_FAILED~;
					}
				}
				return data;
			};
		case NUP:
			return self.read_index(allocator, self.nup_file_index(rel)!);
	}
}

fn char[]? GameFiles.read_index(&self, Allocator allocator, uint index)
{
	char[]? data = self.reader.read_file_verified(allocator, index);
	if (catch failure = data)
	{
		switch (failure)
		{
			case mem::OUT_OF_MEMORY: return mem::OUT_OF_MEMORY~;
			case nup::FILE_CHECKSUM_MISMATCH:
			case nup::CORRUPT:
				return DAMAGED~;
			default: return READ_FAILED~;
		}
	}
	return data;
}

<* True if `rel` is a file. Zig: exists. *>
fn bool GameFiles.exists(&self, String rel) => @pool()
{
	switch (self.kind)
	{
		case FOLDER:
			return fs::is_file(self.absolute_path(tmem, rel));
		case NUP:
			// Zig made the canonical path in a 1 KiB stack buffer and answered false when it didn't fit
			if (!zig_rel_path_fits_stack_buffer(rel)) return false;
			return self.files.has_key(rel_path(tmem, rel));
	}
}

<* True if `rel` is a folder. Zig: isDir. *>
fn bool GameFiles.is_dir(&self, String rel) => @pool()
{
	switch (self.kind)
	{
		case FOLDER:
			return fs::is_dir(self.absolute_path(tmem, rel));
		case NUP:
			// Zig made the canonical path in a 1 KiB stack buffer and answered false when it didn't fit
			if (!zig_rel_path_fits_stack_buffer(rel)) return false;
			return self.dirs.has_key(rel_path(tmem, rel));
	}
}

<*
 The names in folder `rel`, sorted by their bytes. The list and every name are allocated with `allocator`: free with
 `fs::free_names(allocator, names)` (or use scratch memory). Zig: listDir.
*>
fn String[]? GameFiles.list_dir(&self, Allocator allocator, String rel) => @pool()
{
	String[] names;
	switch (self.kind)
	{
		case FOLDER:
			String[]? found = fs::list_dir(allocator, self.absolute_path(tmem, rel));
			if (catch failure = found)
			{
				if (failure == fs::OUT_OF_MEMORY) return mem::OUT_OF_MEMORY~;
				return FILE_NOT_FOUND~;
			}
			names = found;
		case NUP:
			NupEntryList? entries = self.dirs.get(rel_path(tmem, rel));
			if (catch entries) return FILE_NOT_FOUND~;
			names = alloc::alloc_array(allocator, String, entries.len());
			foreach (index, entry : entries) names[index] = entry.name.copy(allocator);
	}
	// why: a merge sort, stable like Zig's std.mem.sort. fs::sort_names is a quicksort that takes quadratic time on
	// names that are already in order, as a .nup's are: one 35,000-name folder took a second.
	mergesort(names, &compare_names_by_bytes);
	return names;
}

<* Byte order, shorter first when one name starts the other (Zig: std.mem.order(u8, a, b)). *>
fn int compare_names_by_bytes(String first_name, String second_name) @local
{
	sz shorter_length = min(first_name.len, second_name.len);
	for (sz index = 0; index < shorter_length; index++)
	{
		if (first_name[index] != second_name[index]) return first_name[index] < second_name[index] ? -1 : 1;
	}
	if (first_name.len == second_name.len) return 0;
	return first_name.len < second_name.len ? -1 : 1;
}

<*
 The first name in folder `folder` starting with `prefix` (sorted), as "folder/name", allocated with `allocator`.
 Zig: find.
*>
fn String? GameFiles.find(&self, Allocator allocator, String folder, String prefix) => @pool()
{
	String[] names = self.list_dir(tmem, folder)!;
	foreach (name : names)
	{
		if (name.starts_with(prefix)) return string::format(allocator, "%s/%s", folder, name);
	}
	return FILE_NOT_FOUND~;
}

// ---------------------------------------------------------------------------------------------------------- exefs

<* File index of exefs/<name> in the .nup, or FILE_NOT_FOUND (Zig: null). Zig: exefsFile. *>
fn uint? GameFiles.exefs_file(&self, String name)
{
	if (!self.has_package) return FILE_NOT_FOUND~;
	if (self.package.exefs_dir == nup::NO_DIR) return FILE_NOT_FOUND~;
	nup::Reader* reader = &self.reader;
	nup::DirInfo folder = reader.dirs[self.package.exefs_dir];
	for (usz child = 0; child < folder.child_count; child++)
	{
		nup::NodeRef? ref = reader.node_ref(reader.children[(usz)folder.first_child + child]);
		if (catch ref) continue;
		if (!ref.is_dir && ref.name == name) return ref.index;
	}
	return FILE_NOT_FOUND~;
}

<*
 The bytes of exefs/<name> in the .nup (free with `alloc::free(allocator, data.ptr)`), or FILE_NOT_FOUND when it isn't
 there (Zig: null; a folder never has one). Zig: exefsRead.
*>
fn char[]? GameFiles.exefs_read(&self, Allocator allocator, String name)
{
	uint index = self.exefs_file(name)!;
	return self.read_index(allocator, index);
}
