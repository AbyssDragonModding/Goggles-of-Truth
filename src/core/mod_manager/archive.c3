// goggles::core::mod_manager::archive: unpacking a mod's archive into the Mod Manager's backups.
// Translated from the Zig src/core/mod_manager/archive.zig (release 0.8.9).
//
// Only .zip for now: .rar is recognised (`ArchiveFormat`) so the player is told to re-pack it as .zip, and reading it
// is deferred to a later release (decided 2026-12-01: a native RAR reader is a large job under a restrictive licence;
// using an installed 7-Zip/UnRAR is the likely way).
//
// How mods are laid out for the games the randomizer writes to (platform/modsfolders): a mod is a folder with a
// "romfs" folder inside, whose files replace or add the game's romfs files by path, for Longshot (stable and Nightly
// profiles), Triforce and the yuzu-family emulators alike. Mod archives are usually zipped as "<Mod name>/romfs/...",
// sometimes as "romfs/..." or with the romfs contents at the top ("Model/...", "Pack/..."). `find_mod_romfs_root`
// finds the romfs inside, whichever way it was packed; anything beside it (a readme, screenshots, an exefs a PC build
// doesn't load) is left in the archive copy only. HSML code mods (libraries the HSML loader runs inside the PC ports)
// are packed port-relative instead: `find_hsml_layout`.
//
// The .zip reader is a port of Zig 0.17.1's std.zip (the parts Zig's archive.zig used: Iterator, Entry.getFilename
// with allow_backslashes, Entry.extractTo), with the same checks in the same order, so the same archives are accepted
// and refused and the same bytes come out. Stored and deflate entries (what mod archives use). The deflate data is
// inflated as it is read, straight into the output file, as Zig's streaming Decompress did. The files are unpacked on
// several threads, about 75% of the CPU cores (core/threads), each with its own handle on the archive.
module goggles::core::mod_manager::archive;
import goggles::core::fs;
import goggles::core::threads;
import std::io, std::thread, std::atomic::types, std::collections::list, std::core::ascii;
import std::core::mem::alloc;

// Zig: ArchiveError (with fsmod.FsError: fs::NOT_FOUND, ACCESS_DENIED, ALREADY_EXISTS, IO_FAILED, OUT_OF_MEMORY).
// The names are the ones error_messages.c3 explains.
excuse
{
	// not a .zip (or a .rar where those can't be read)
	UNSUPPORTED_ARCHIVE,
	// the archive is damaged, or uses a compression method that isn't supported
	ARCHIVE_DAMAGED,
	// no romfs folder, and nothing at the top that the game has either
	NO_ROMFS_IN_ARCHIVE,
	// several romfs folders (a mod with variants to choose from)
	SEVERAL_MOD_VARIANTS,
	// a file name that would land outside the mod's folder ("..", an absolute path, a drive)
	UNSAFE_ARCHIVE_PATH,
}

<* `romfs_path_of_archive_name`: the file isn't a game file (a readme, a picture). Zig: its null. *>
excuse NOT_A_GAME_FILE;
<* `find_hsml_layout`: the archive holds no HSML files (it is a game-file mod). Zig: its null. *>
excuse NOT_AN_HSML_PACKAGE;

// ---------------------------------------------------------------------------------------------------- archive kinds

<* Zig: ArchiveFormat. *>
enum ArchiveFormat : char
{
	ZIP,
	RAR,
}

<* The format a path's extension names (any case), or UNSUPPORTED_ARCHIVE. Zig: ArchiveFormat.ofPath (its null). *>
fn ArchiveFormat? archive_format_of_path(String path)
{
	String extension = file_name_extension(path);
	if (ascii_equal_ignoring_case(extension, ".zip")) return ZIP;
	if (ascii_equal_ignoring_case(extension, ".rar")) return RAR;
	return UNSUPPORTED_ARCHIVE~;
}

<*
 Zig's std.fs.path.extension: from the last "." of the path's last part (the native basename), "" when there is none
 or the part starts with it (".zip" is a hidden file, not an extension).
*>
fn String file_name_extension(String path) @local
{
	String file_name = fs::basename(path);
	for (usz index = file_name.len; index > 0; index--)
	{
		if (file_name[index - 1] != '.') continue;
		if (index - 1 == 0) return "";
		return file_name[index - 1..];
	}
	return "";
}

// ------------------------------------------------------------------------------------------------ listing a .zip

<* Zig's std.zip.Iterator.Entry: one central-directory record, as std.zip read it. *>
struct ZipEntry
{
	ushort version_needed_to_extract;
	// bit 0: encrypted
	ushort flags;
	ushort compression_method;
	ushort last_modification_time;
	ushort last_modification_date;
	ulong header_zip_offset;
	uint crc32;
	uint filename_len;
	ulong compressed_size;
	ulong uncompressed_size;
	// the local file header's offset
	ulong file_offset;
}

<* One file of an archive: its name inside it ("/" between folders, checked to be safe) and where it is. *>
struct ArchiveFile
{
	String name;
	ZipEntry entry;
}

<* The files of a .zip (folders left out). Names and the array allocated with `allocator`; free with `free_archive_files`. Zig: listZipFiles. *>
fn ArchiveFile[]? list_zip_files(Allocator allocator, String archive_path)
{
	ZipInput input;
	input.open(archive_path, 4096)!;
	defer input.close();
	ZipCentralDirectory? directory = read_central_directory(&input);
	if (catch directory) return ARCHIVE_DAMAGED~;

	List{ArchiveFile} files;
	files.init(allocator);
	defer catch
	{
		foreach (file : files) alloc::free(allocator, file.name.ptr);
		files.free();
	}
	char[] name_buffer = alloc::alloc_array(allocator, char, (sz)MAX_PATH_BYTES);
	defer alloc::free(allocator, name_buffer.ptr);
	while (true)
	{
		ZipEntry? entry = directory.next(&input);
		if (catch failure = entry)
		{
			if (failure == END_OF_DIRECTORY) break;
			return ARCHIVE_DAMAGED~;
		}
		String? raw_name = entry_file_name(entry, &input, name_buffer);
		if (catch failure = raw_name)
		{
			if (failure == BAD_FILE_NAME) return UNSAFE_ARCHIVE_PATH~;
			return ARCHIVE_DAMAGED~;
		}
		if (raw_name.len == 0 || raw_name[^1] == '/') continue; // a folder
		if (!is_safe_archive_path(raw_name)) return UNSAFE_ARCHIVE_PATH~;
		files.push({ .name = raw_name.copy(allocator), .entry = entry });
	}
	ArchiveFile[] result = files.to_array(allocator);
	files.free();
	return result;
}

fn void free_archive_files(Allocator allocator, ArchiveFile[] files)
{
	foreach (file : files) alloc::free(allocator, file.name.ptr);
	alloc::free(allocator, files.ptr);
}

<*
 A name inside an archive that stays inside the folder it is unpacked to: relative, no "." or ".." parts, no drive
 ("C:"), no empty parts. Zig: isSafeArchivePath.
*>
fn bool is_safe_archive_path(String name)
{
	if (name.len == 0 || name[0] == '/' || name[0] == '\\') return false;
	usz part_start = 0;
	for (usz index = 0; index <= name.len; index++)
	{
		if (index < name.len && name[index] != '/' && name[index] != '\\') continue;
		String part = name[part_start:index - part_start];
		if (part.len == 0 || mem::equals(part, ".") || mem::equals(part, "..")) return false;
		foreach (character : part)
		{
			if (character == ':') return false;
		}
		part_start = index + 1;
	}
	return true;
}

// ------------------------------------------------------------------------------------------ finding the romfs

<* Where a mod's romfs is inside its archive: the names' prefix ("" for the top, or "My Mod/romfs/" with its "/"). *>
struct RomfsRoot
{
	String prefix;
}

<*
 Whether the game has a top-level romfs folder named `folder_name` ("Model", "Pack"...), asked of `context`.
 Zig passed `context: anytype` and a comptime function; C3 takes a function pointer and an untyped context.
*>
alias GameFolderCheck = fn bool(void* context, String folder_name);

<*
 Finds the mod's romfs in an archive's file names (`names`, "/" between folders). `is_game_folder` is used when no
 folder is named romfs. `prefix` points into one of `names`. Faults: SEVERAL_MOD_VARIANTS, NO_ROMFS_IN_ARCHIVE.
 Zig: findModRomfsRoot.
*>
fn RomfsRoot? find_mod_romfs_root(String[] names, void* context, GameFolderCheck is_game_folder)
{
	// the shortest prefix ending in a "romfs" folder (any case); a second, different one means several variants
	bool has_found_prefix = false;
	String found_prefix;
	foreach (name : names)
	{
		sz prefix_length = romfs_prefix_length(name);
		if (prefix_length < 0) continue;
		String prefix = name[:prefix_length];
		if (has_found_prefix)
		{
			if (mem::equals(found_prefix, prefix)) continue;
			// a romfs inside the romfs (a folder of the game named romfs) is still the same mod
			if (prefix.starts_with(found_prefix)) continue;
			if (found_prefix.starts_with(prefix))
			{
				found_prefix = prefix;
				continue;
			}
			return SEVERAL_MOD_VARIANTS~;
		}
		found_prefix = prefix;
		has_found_prefix = true;
	}
	if (has_found_prefix) return { .prefix = found_prefix };

	// no romfs folder: the romfs contents themselves, at the top or under one folder the archive was made from
	sz common_folder_length = common_top_folder_length(names);
	foreach (name : names)
	{
		String inside = common_folder_length >= 0 ? name[common_folder_length..] : name;
		usz? slash = first_slash_from(inside, 0);
		if (catch slash) continue;
		if (is_game_folder(context, inside[:slash]))
		{
			return { .prefix = common_folder_length >= 0 ? names[0][:common_folder_length] : "" };
		}
	}
	return NO_ROMFS_IN_ARCHIVE~;
}

<*
 Where one archive file goes in the game's romfs when the player chose the files by hand (the install chooser): the
 path below its first folder named romfs ("Fierce Deity/romfs/Model/x.zs" -> "Model/x.zs"), else from its first
 folder the game has at the top of its romfs ("Option A/Model/x.zs" -> "Model/x.zs"), else NOT_A_GAME_FILE (a
 readme, a picture). `is_game_folder` as in `find_mod_romfs_root`. Points into `name`. Zig: romfsPathOfArchiveName.
*>
fn String? romfs_path_of_archive_name(String name, void* context, GameFolderCheck is_game_folder)
{
	sz prefix_length = romfs_prefix_length(name);
	if (prefix_length >= 0)
	{
		String below = name[prefix_length..];
		if (below.len > 0) return below;
		return NOT_A_GAME_FILE~;
	}
	usz offset = 0;
	while (offset < name.len)
	{
		usz? slash = first_slash_from(name, offset);
		if (catch slash) break;
		if (is_game_folder(context, name[offset:slash - offset])) return name[offset..];
		offset = slash + 1;
	}
	return NOT_A_GAME_FILE~;
}

<* The length of "A/romfs/" for "A/romfs/Model/x.zs" (the first folder named romfs, any case), or -1. Zig: romfsPrefixOf. *>
fn sz romfs_prefix_length(String name) @local
{
	usz offset = 0;
	while (offset < name.len)
	{
		usz? slash = first_slash_from(name, offset);
		if (catch slash) return -1;
		if (ascii_equal_ignoring_case(name[offset:slash - offset], "romfs")) return (sz)slash + 1;
		offset = slash + 1;
	}
	return -1;
}

<* The length of "Folder/" when every name is inside that one folder (it is names[0]'s start), else -1. Zig: commonTopFolder. *>
fn sz common_top_folder_length(String[] names) @local
{
	if (names.len == 0) return -1;
	usz? first_slash = first_slash_from(names[0], 0);
	if (catch first_slash) return -1;
	String folder = names[0][:first_slash + 1];
	foreach (name : names)
	{
		if (!name.starts_with(folder)) return -1;
	}
	return (sz)folder.len;
}

// ------------------------------------------------------------------------------------------------- unpacking

<* What `extract_zip_files_under` / `extract_zip_items` unpacked. Zig: ExtractionSummary. *>
struct ExtractionSummary
{
	<* romfs-relative paths of the files written (each and the array allocated with the caller's allocator) *>
	String[] relative_paths;
	ulong total_bytes;
}

<* Frees the paths (Zig's callers freed each path and the slice). *>
fn void ExtractionSummary.free(&self, Allocator allocator)
{
	foreach (path : self.relative_paths) alloc::free(allocator, path.ptr);
	alloc::free(allocator, self.relative_paths.ptr);
	self.relative_paths = {};
}

<* One archive file and where it goes below the destination folder. Zig: ExtractionItem. *>
struct ExtractionItem
{
	ArchiveFile* file;
	<* "/" between folders, checked to be safe (it comes from a safe archive name) *>
	String relative_path;
}

<*
 Unpacks every file of `files` under `romfs_root` into `destination_romfs` (keeping the path below the root), on
 about 75% of the CPU cores. `allocator` must be thread-safe. Zig: extractZipFilesUnder.
*>
fn ExtractionSummary? extract_zip_files_under(Allocator allocator, String archive_path, ArchiveFile[] files,
	RomfsRoot romfs_root, String destination_romfs)
{
	List{ExtractionItem} items;
	items.init(allocator);
	defer items.free();
	foreach (&file : files)
	{
		if (!file.name.starts_with(romfs_root.prefix)) continue;
		String relative_path = file.name[romfs_root.prefix.len..];
		if (relative_path.len == 0) continue;
		items.push({ .file = file, .relative_path = relative_path });
	}
	return extract_zip_items(allocator, archive_path, items.array_view(), destination_romfs);
}

<*
 Unpacks each item to `destination_root`/<its relative path>, on about 75% of the CPU cores. `allocator` must be
 thread-safe. A file that fails stops nothing already running: the first failure is returned once every thread is
 done (files written before it stay). Zig: extractZipItems.
*>
fn ExtractionSummary? extract_zip_items(Allocator allocator, String archive_path, ExtractionItem[] items,
	String destination_root)
{
	List{ExtractionJob} jobs;
	jobs.init(allocator);
	defer
	{
		foreach (job : jobs) alloc::free(allocator, job.destination.ptr);
		jobs.free();
	}
	List{String} relative_paths;
	relative_paths.init(allocator);
	defer catch
	{
		foreach (path : relative_paths) alloc::free(allocator, path.ptr);
		relative_paths.free();
	}
	ulong total_bytes = 0;
	foreach (item : items)
	{
		String destination = fs::join(allocator, destination_root, item.relative_path);
		// folders made here, one thread: two threads making the same folder could trip over each other
		if (catch failure = fs::make_path(fs::dirname(destination)))
		{
			alloc::free(allocator, destination.ptr);
			return failure~;
		}
		jobs.push({ .file = item.file, .destination = destination });
		relative_paths.push(item.relative_path.copy(allocator));
		total_bytes += item.file.entry.uncompressed_size;
	}

	ExtractionPool pool = { .archive_path = archive_path, .jobs = jobs.array_view() };
	run_on_worker_threads(allocator, &pool, &extraction_pool_work, (usz)jobs.len());
	if (pool.has_failure.load()) return pool.failure~;
	ExtractionSummary summary = { .relative_paths = relative_paths.to_array(allocator), .total_bytes = total_bytes };
	relative_paths.free();
	return summary;
}

struct ExtractionJob @local
{
	ArchiveFile* file;
	String destination;
}

<* The work shared by the extraction threads. Zig: ExtractionPool. *>
struct ExtractionPool @local
{
	String archive_path;
	ExtractionJob[] jobs;
	<* the next job no thread has taken yet *>
	Atomic{usz} next_job;
	<* set by the first thread that fails; `failure` is written by that thread only and read after the join *>
	Atomic{bool} has_failure;
	fault failure;
}

<* One thread's share: takes the next job until none is left, or until its own job fails. Zig: ExtractionPool.work. *>
fn void extraction_pool_work(void* context) @local
{
	ExtractionPool* pool = context;
	ZipInput archive;
	if (catch failure = archive.open(pool.archive_path, 64 * 1024))
	{
		pool.fail(failure);
		return;
	}
	defer archive.close();
	char[] write_buffer = alloc::alloc_array(mem, char, 64 * 1024);
	defer alloc::free(mem, write_buffer.ptr);
	Inflater* inflater = alloc::new(mem, Inflater);
	defer alloc::free(mem, inflater);
	while (true)
	{
		// relaxed (Zig's .monotonic): only the counter itself is shared through it
		usz job_index = pool.next_job.add(1, RELAXED);
		if (job_index >= pool.jobs.len) return;
		if (catch failure = extract_one(&archive, pool.jobs[job_index], write_buffer, inflater))
		{
			pool.fail(failure);
			return;
		}
	}
}

<* Zig: ExtractionPool.extractOne: write faults are fs::IO_FAILED, every other one ARCHIVE_DAMAGED. *>
fn void? extract_one(ZipInput* archive, ExtractionJob job, char[] write_buffer, Inflater* inflater) @local
{
	OutputFile output;
	output.create(job.destination, write_buffer)!;
	defer output.close();
	if (catch failure = extract_entry_to(job.file.entry, archive, &output, inflater))
	{
		if (failure == WRITE_FAILED) return fs::IO_FAILED~;
		return ARCHIVE_DAMAGED~;
	}
	if (catch output.finish()) return fs::IO_FAILED~;
}

<* Keeps the first failure (Zig: under failure_lock). *>
fn void ExtractionPool.fail(&self, fault failure)
{
	if (self.has_failure.set()) return;
	self.failure = failure;
}

<* What a worker thread runs (Zig: `comptime work: fn (@TypeOf(context)) void`). *>
alias WorkerFunction = fn void(void* context);

struct WorkerStart @local
{
	WorkerFunction work;
	void* context;
}

<*
 Runs `work(context)` on about 75% of the CPU cores (never more threads than `job_count`); this thread works too.
 Each call of `work` takes jobs until none is left. Without memory for the thread handles it all runs here. The
 threads started here have scratch memory (`tmem`) set up; the calling thread must have its own. Zig:
 runOnWorkerThreads.
*>
fn void run_on_worker_threads(Allocator allocator, void* context, WorkerFunction work, usz job_count)
{
	usz wanted_thread_count = min(threads::target_thread_count(), job_count);
	usz extra_thread_count = wanted_thread_count > 0 ? wanted_thread_count - 1 : 0;
	Thread[] worker_threads;
	if (extra_thread_count > 0)
	{
		Thread[]? allocated = alloc::alloc_array_try(allocator, Thread, (sz)extra_thread_count);
		if (try allocated) worker_threads = allocated;
	}
	defer if (worker_threads.len > 0) alloc::free(allocator, worker_threads.ptr);
	WorkerStart start = { .work = work, .context = context };
	usz started_count = 0;
	while (started_count < worker_threads.len)
	{
		if (catch worker_threads[started_count].create(&run_worker_thread, &start)) break;
		started_count++;
	}
	work(context);
	foreach (worker_thread : worker_threads[:started_count]) (void)worker_thread.join();
}

fn int run_worker_thread(void* argument) @local
{
	WorkerStart* start = argument;
	// why: C3 makes scratch memory (tmem) only on the main thread
	@pool_init(mem, 64 * 1024)
	{
		start.work(start.context);
	};
	return 0;
}

<* Zig: mapFsError, for opening or creating a file. *>
fn fault map_open_failure(fault failure, String path) @local
{
	switch (failure)
	{
		case io::FILE_NOT_FOUND:
		case io::FILE_NOT_DIR:
			return fs::NOT_FOUND;
		case io::NO_PERMISSION:
			// why: Windows refuses to open a folder as a file with "access denied", where Zig reported IsDir (an
			// IoFailed), as fs.c3 does
			if (fs::is_dir(path)) return fs::IO_FAILED;
			return fs::ACCESS_DENIED;
		case io::ALREADY_EXISTS:
			return fs::ALREADY_EXISTS;
		case mem::OUT_OF_MEMORY:
			return fs::OUT_OF_MEMORY;
		default:
			return fs::IO_FAILED;
	}
}

// ------------------------------------------------------------------------------------------- HSML code mods

<*
 Where an HSML package's port files are inside its archive (HSML: https://github.com/ClaudioSchmidt/hsml, the code
 mod loader for the PC ports). HSML and its mods are unpacked straight into the port's root folder (the one holding
 the game program, or its bin folder), so their archives hold port-relative paths:
   HSML itself     mfplat.dll, bin/mfplat.dll, hsml/hsml.dll, hsml/hsml-ui.dll   (Linux: hsml/libhsml.so, ...)
   a code mod      mods/<Name>/hsml/<mod>.dll (or .so), mods/<Name>/mod.txt, mods/<Name>/banner.png
 Some mods may be zipped as the mod's folder alone (<Name>/hsml/<mod>.dll beside <Name>/mod.txt): those files go
 under mods/ (`destination_prefix`).

 HSML's Switch build, for the emulators (checked against GameBanana's file lists of HSML 2.1.2, Immersive Camera
 0.11.2 and Ragdoll Button 1.2.0, December 2026), is an exefs module per folder instead, and those folders go into
 the emulator's mods folder (load/0400486024DEC000), each beside the other:
   HSML itself     HSML/exefs/subsdk3
   a code mod      immersive-camera/exefs/subsdk6 (with the mod's own tools beside exefs)
 Beside them in the archive: readme and licences, and files for the emulated SD card (OoT-Mods/...), which aren't
 the mods folder's: left in the archive copy.

 Zig: HsmlLayout (its `target` defaulted to .pc_port; C3 has no field defaults, so it is always given).
*>
struct HsmlLayout
{
	<* the names' prefix of the port's root folder inside the archive ("", or "HSML v2.1.2/" with its "/"); for the
	   Switch build, of the folder holding the module folders *>
	String prefix;
	<* "" (the files are port-relative already) or "mods/" (a lone mod folder) *>
	String destination_prefix;
	CodeModTarget target;
}

<* Where an HSML package goes. Zig: CodeModTarget. *>
enum CodeModTarget : char
{
	// the PC ports (Longshot, Triforce): into the port's root folder
	PC_PORT,
	// the Switch emulators: module folders into the emulator's mods folder
	SWITCH_EMULATOR,
}

<* True for "<Folder>/exefs/subsdk<N>": an exefs module the emulator loads (HSML's Switch build and its mods). Zig: isSwitchModulePath. *>
fn bool is_switch_module_path(String path)
{
	usz? first_slash = first_slash_from(path, 0);
	if (catch first_slash) return false;
	usz? second_slash = first_slash_from(path, first_slash + 1);
	if (catch second_slash) return false;
	String module_name = path[second_slash + 1..];
	foreach (character : module_name)
	{
		if (character == '/') return false;
	}
	if (first_slash == 0) return false;
	String exefs = path[first_slash + 1:second_slash - first_slash - 1];
	return ascii_equal_ignoring_case(exefs, "exefs") && is_subsdk_name(module_name);
}

<* "subsdk0" to "subsdk9" (any case; as in Zig, a second character after the digit is let through). Zig: isSubsdkName. *>
fn bool is_subsdk_name(String name) @local
{
	const usz SUBSDK_LENGTH = 6;
	return name.len > SUBSDK_LENGTH && ascii_equal_ignoring_case(name[:SUBSDK_LENGTH], "subsdk")
		&& ascii::is_digit(name[SUBSDK_LENGTH]) && name.len <= SUBSDK_LENGTH + 2;
}

<*
 The HSML layout of an archive's file names (`names`, "/" between folders), or NOT_AN_HSML_PACKAGE when it holds no
 HSML files (then it is a game-file mod: `find_mod_romfs_root`); SEVERAL_MOD_VARIANTS for two builds side by side.
 The prefix points into one of `names`. Zig: findHsmlLayout.
*>
fn HsmlLayout? find_hsml_layout(String[] names)
{
	bool has_found = false;
	HsmlLayout found;
	foreach (name : names)
	{
		HsmlLayout? candidate = hsml_layout_of(name, names);
		if (catch candidate) continue;
		if (has_found)
		{
			// the PC and the Switch build in one archive
			if (found.target != candidate.target) return SEVERAL_MOD_VARIANTS~;
			if (mem::equals(found.prefix, candidate.prefix)) continue;
			// nested (bin/mfplat.dll under the root's mfplat.dll): the outer one is the port's root
			if (candidate.prefix.starts_with(found.prefix)) continue;
			if (found.prefix.starts_with(candidate.prefix))
			{
				found = candidate;
				continue;
			}
			// two roots side by side: a Windows and a Linux build in one archive, say
			return SEVERAL_MOD_VARIANTS~;
		}
		found = candidate;
		has_found = true;
	}
	if (!has_found) return NOT_AN_HSML_PACKAGE~;
	return found;
}

<*
 The layout one file name shows, or NOT_AN_HSML_PACKAGE: mods/<Name>/hsml/<file>, hsml/<core library>, mfplat.dll, or
 a lone <Name>/hsml/<library> whose <Name>/mod.txt is in the archive too. Zig: hsmlLayoutOf (which looked at the
 first 64 parts of a name at most, the 64th running to the end: kept).
*>
fn HsmlLayout? hsml_layout_of(String name, String[] names) @local
{
	const usz MAX_PARTS = 64;
	usz[MAX_PARTS] part_starts;
	String[MAX_PARTS] parts;
	usz part_count = 0;
	usz offset = 0;
	while (part_count < MAX_PARTS)
	{
		usz end = name.len;
		if (offset < name.len)
		{
			usz? slash = first_slash_from(name, offset);
			if (try slash) end = slash;
		}
		part_starts[part_count] = offset;
		parts[part_count] = name[offset:end - offset];
		part_count++;
		if (end == name.len) break;
		offset = end + 1;
	}
	usz last = part_count - 1;
	// <Folder>/exefs/subsdk<N>: the Switch build
	if (part_count >= 3 && ascii_equal_ignoring_case(parts[last - 1], "exefs") && is_subsdk_name(parts[last]))
	{
		return { .prefix = name[:part_starts[last - 2]], .destination_prefix = "", .target = SWITCH_EMULATOR };
	}
	for (usz index = 0; index < part_count; index++)
	{
		String part = parts[index];
		String prefix = name[:part_starts[index]];
		// mods/<Name>/hsml/<file>
		if (ascii_equal_ignoring_case(part, "mods") && index + 3 <= last && ascii_equal_ignoring_case(parts[index + 2], "hsml"))
		{
			return { .prefix = prefix, .destination_prefix = "", .target = PC_PORT };
		}
		// hsml/hsml.dll, hsml/libhsml.so, hsml/libhsml_preload.so: HSML itself
		if (ascii_equal_ignoring_case(part, "hsml") && index + 1 == last)
		{
			foreach (core_name : (String[]){ "hsml.dll", "libhsml.so", "libhsml_preload.so" })
			{
				if (ascii_equal_ignoring_case(parts[last], core_name))
				{
					return { .prefix = prefix, .destination_prefix = "", .target = PC_PORT };
				}
			}
		}
		// mfplat.dll: HSML's starter on Windows
		if (index == last && ascii_equal_ignoring_case(part, "mfplat.dll"))
		{
			return { .prefix = prefix, .destination_prefix = "", .target = PC_PORT };
		}
		// <Name>/hsml/<library> with <Name>/mod.txt: a lone mod folder
		if (index >= 1 && index + 1 == last && ascii_equal_ignoring_case(part, "hsml") && is_code_library_name(parts[last]))
		{
			String mod_folder = name[:part_starts[index]]; // "<prefix><Name>/"
			foreach (other : names)
			{
				if (other.len == mod_folder.len + "mod.txt".len && other.starts_with(mod_folder)
					&& ascii_equal_ignoring_case(other[mod_folder.len..], "mod.txt"))
				{
					return { .prefix = name[:part_starts[index - 1]], .destination_prefix = "mods/", .target = PC_PORT };
				}
			}
		}
	}
	return NOT_AN_HSML_PACKAGE~;
}

<* A .dll or .so file name. Zig: isCodeLibraryName. *>
fn bool is_code_library_name(String file_name) @local
{
	String extension = file_name_extension(file_name);
	return ascii_equal_ignoring_case(extension, ".dll") || ascii_equal_ignoring_case(extension, ".so");
}

<*
 Whether an archive file below the layout's prefix (`relative_name`) goes into the port: the mods, hsml and bin
 folders and the libraries at the top (a lone mod folder: everything inside it). A readme or licence beside them
 stays in the archive copy only, so the port's root folder doesn't fill up with them.
 For the Switch build, `module_folders` are the top folders holding an exefs module (`switch_module_folders`): only
 their files go into the emulator's mods folder. Zig: isHsmlPortFile.
*>
fn bool is_hsml_port_file(HsmlLayout layout, String relative_name, String[] module_folders)
{
	usz? slash = first_slash_from(relative_name, 0);
	if (layout.target == SWITCH_EMULATOR)
	{
		if (catch slash) return false;
		foreach (folder : module_folders)
		{
			if (mem::equals(folder, relative_name[:slash])) return true;
		}
		return false;
	}
	if (catch slash)
	{
		// a file at the top: only HSML's own libraries
		return layout.destination_prefix.len == 0 && is_code_library_name(relative_name);
	}
	if (layout.destination_prefix.len > 0) return true;
	String top = relative_name[:slash];
	foreach (port_folder : (String[]){ "mods", "hsml", "bin" })
	{
		if (ascii_equal_ignoring_case(top, port_folder)) return true;
	}
	return false;
}

<*
 The top folders below `layout.prefix` that hold an exefs module (<Folder>/exefs/subsdk<N>), each once, in the
 order first seen. The array is allocated with `allocator` (free with alloc::free(allocator, folders.ptr)); the
 names point into `names`. Zig: switchModuleFolders.
*>
fn String[] switch_module_folders(Allocator allocator, HsmlLayout layout, String[] names)
{
	List{String} folders;
	folders.init(allocator);
	foreach (name : names)
	{
		if (!name.starts_with(layout.prefix)) continue;
		String relative_name = name[layout.prefix.len..];
		if (!is_switch_module_path(relative_name)) continue;
		usz? slash = first_slash_from(relative_name, 0);
		if (catch slash) continue;
		String folder = relative_name[:slash];
		bool is_known = false;
		foreach (known : folders)
		{
			if (mem::equals(known, folder))
			{
				is_known = true;
				break;
			}
		}
		if (!is_known) folders.push(folder);
	}
	String[] result = folders.to_array(allocator);
	folders.free();
	return result;
}

<* No "/" in the text from that place on. *>
excuse NO_SLASH @local;

<* The position of the first "/" at or after `start` (Zig: std.mem.indexOfScalarPos), or NO_SLASH. *>
fn usz? first_slash_from(String text, usz start) @local
{
	for (usz index = start; index < text.len; index++)
	{
		if (text[index] == '/') return index;
	}
	return NO_SLASH~;
}

<* Zig: std.ascii.eqlIgnoreCase. *>
fn bool ascii_equal_ignoring_case(String first, String second) @local
{
	if (first.len != second.len) return false;
	foreach (index, character : first)
	{
		if (ascii::to_lower(character) != ascii::to_lower(second[index])) return false;
	}
	return true;
}

// =====================================================================================================================
// The .zip reader: Zig 0.17.1 std.zip
// =====================================================================================================================

// Internal faults of the reader, turned into this module's faults by its callers as Zig's archive.zig did.
<* Iterator.next's null: every record was read. *>
excuse END_OF_DIRECTORY @local;
<* getFilename's ZipBadFilename (archive.zig: UNSAFE_ARCHIVE_PATH). *>
excuse BAD_FILE_NAME @local;
<* Every other std.zip error, a read failure or the end of the file (archive.zig: ARCHIVE_DAMAGED). *>
excuse ZIP_INVALID @local;
<* Writing an unpacked file failed (archive.zig: WriteFailed -> IoFailed). *>
excuse WRITE_FAILED @local;

<*
 Zig's std.Io.Dir.max_path_bytes, the size of the name buffer archive.zig gave getFilename: a longer name in the
 central directory is ZipInsufficientBuffer (ARCHIVE_DAMAGED). Windows: PATH_MAX_WIDE * 3 + 1; Linux: PATH_MAX
 (4096); macOS: PATH_MAX (1024).
*>
const usz MAX_PATH_BYTES = env::WIN32 ? 32767 * 3 + 1 : (env::DARWIN ? 1024 : 4096);

const usz CENTRAL_HEADER_SIZE @local = 46;
const usz LOCAL_HEADER_SIZE @local = 30;
const usz END_RECORD_SIZE @local = 22;
const usz END_LOCATOR64_SIZE @local = 20;
const usz END_RECORD64_SIZE @local = 56;
const ushort COMPRESSION_STORE @local = 0;
const ushort COMPRESSION_DEFLATE @local = 8;
const ushort EXTRA_ZIP64_INFO @local = 1;
const ushort U16_MAX @local = 0xFFFF;
const uint U32_MAX @local = 0xFFFF_FFFF;
// the "PK.." signatures, read as little-endian u32
const uint CENTRAL_HEADER_SIGNATURE @local = 0x0201_4B50;
const uint LOCAL_HEADER_SIGNATURE @local = 0x0403_4B50;
const uint END_RECORD_SIGNATURE @local = 0x0605_4B50;
const uint END_RECORD64_SIGNATURE @local = 0x0606_4B50;
const uint END_LOCATOR64_SIGNATURE @local = 0x0706_4B50;

<*
 A buffered reader at any position of the archive (Zig: std.Io.File.Reader in positional mode). The file's size comes
 from the file system, not ftell, which is 32-bit in C3's Windows libc binding.
*>
struct ZipInput @local
{
	File file;
	bool is_open;
	ulong file_size;
	char[] buffer;
	<* the file position of buffer[0], and how many bytes of the buffer are loaded *>
	ulong buffer_position;
	usz buffer_length;
	<* where the next read starts *>
	ulong position;
}

<* Opens the archive (faults as Zig's mapFsError). *>
fn void? ZipInput.open(&self, String path, usz buffer_size)
{
	*self = {};
	File? file = file::open(path, "rb");
	if (catch failure = file) return map_open_failure(failure, path)~;
	self.file = file;
	self.is_open = true;
	// why: Zig's getSize failing made Iterator.init fail (ARCHIVE_DAMAGED); a size of 0 here does the same
	// (no end record fits), and reads past it fail as Zig's did
	self.file_size = fs::file_size(path) ?? 0;
	self.buffer = alloc::alloc_array(mem, char, (sz)buffer_size);
}

fn void ZipInput.close(&self)
{
	if (self.is_open) (void)self.file.close();
	if (self.buffer.len > 0) alloc::free(mem, self.buffer.ptr);
	*self = {};
}

fn void ZipInput.seek_to(&self, ulong position)
{
	self.position = position;
}

<* Loads the buffer from `self.position`; false at the end of the file. *>
fn bool? ZipInput.fill(&self)
{
	if (self.position >= self.file_size) return false;
	if (catch self.file.seek((long)self.position)) return ZIP_INVALID~;
	ulong left_in_file = self.file_size - self.position;
	usz wanted = left_in_file < self.buffer.len ? (usz)left_in_file : self.buffer.len;
	usz filled = 0;
	while (filled < wanted)
	{
		sz? read_count = self.file.read(self.buffer[filled:wanted - filled]);
		if (catch read_count) return ZIP_INVALID~;
		if (read_count == 0) break;
		filled += (usz)read_count;
	}
	self.buffer_position = self.position;
	self.buffer_length = filled;
	return filled > 0;
}

<* The next byte, ZIP_INVALID at the end of the file. *>
fn char? ZipInput.read_byte(&self) @inline
{
	if (self.position < self.buffer_position || self.position >= self.buffer_position + self.buffer_length)
	{
		if (!self.fill()!) return ZIP_INVALID~;
	}
	char value = self.buffer[(usz)(self.position - self.buffer_position)];
	self.position++;
	return value;
}

<* Fills `destination` from the current position, ZIP_INVALID when the file ends first (Zig: readSliceAll's EndOfStream). *>
fn void? ZipInput.read_exact(&self, char[] destination)
{
	usz copied = 0;
	while (copied < destination.len)
	{
		if (self.position < self.buffer_position || self.position >= self.buffer_position + self.buffer_length)
		{
			if (!self.fill()!) return ZIP_INVALID~;
		}
		usz offset_in_buffer = (usz)(self.position - self.buffer_position);
		usz available = self.buffer_length - offset_in_buffer;
		usz count = min(available, destination.len - copied);
		destination[copied:count] = self.buffer[offset_in_buffer:count];
		copied += count;
		self.position += count;
	}
}

fn ushort read_u16(char[] bytes, usz offset) @local @inline
	=> (ushort)bytes[offset] | (ushort)bytes[offset + 1] << 8;
fn uint read_u32(char[] bytes, usz offset) @local @inline
	=> (uint)read_u16(bytes, offset) | (uint)read_u16(bytes, offset + 2) << 16;
fn ulong read_u64(char[] bytes, usz offset) @local @inline
	=> (ulong)read_u32(bytes, offset) | (ulong)read_u32(bytes, offset + 4) << 32;

<* Where the central directory is and how far `next` has read it. Zig: std.zip.Iterator. *>
struct ZipCentralDirectory @local
{
	ulong record_count;
	ulong zip_offset;
	ulong size;
	ulong record_index;
	ulong record_offset;
}

<* Zig: EndRecord.findFile then Iterator.init. Every failure is ZIP_INVALID. *>
fn ZipCentralDirectory? read_central_directory(ZipInput* input) @local
{
	// EndRecord.findFile: the end record whose comment length reaches exactly the end of the file, the shortest
	// comment first (Zig loads the tail 300 bytes at a time; reading it at once finds the same record)
	ulong end_position = input.file_size;
	usz record_length_max = (usz)min(end_position, (ulong)(END_RECORD_SIZE + 65535));
	if (record_length_max < END_RECORD_SIZE) return ZIP_INVALID~;
	char[] tail = alloc::alloc_array(mem, char, (sz)record_length_max);
	defer alloc::free(mem, tail.ptr);
	input.seek_to(end_position - record_length_max);
	input.read_exact(tail)!;
	char[] end_record;
	for (usz comment_length = 0; comment_length + END_RECORD_SIZE <= record_length_max; comment_length++)
	{
		char[] candidate = tail[tail.len - comment_length - END_RECORD_SIZE:END_RECORD_SIZE];
		if (read_u32(candidate, 0) == END_RECORD_SIGNATURE && read_u16(candidate, 20) == comment_length)
		{
			end_record = candidate;
			break;
		}
	}
	if (end_record.len == 0) return ZIP_INVALID~;

	ushort disk_number = read_u16(end_record, 4);
	ushort central_directory_disk_number = read_u16(end_record, 6);
	ushort record_count_disk = read_u16(end_record, 8);
	ushort record_count_total = read_u16(end_record, 10);
	uint central_directory_size = read_u32(end_record, 12);
	uint central_directory_offset = read_u32(end_record, 16);
	ushort comment_len = read_u16(end_record, 20);

	if (record_count_disk != U16_MAX && record_count_disk > record_count_total) return ZIP_INVALID~;
	if (disk_number != 0 || central_directory_disk_number != 0) return ZIP_INVALID~;
	bool counts_valid = record_count_disk != U16_MAX && record_count_total != U16_MAX;
	if (counts_valid && record_count_disk != record_count_total) return ZIP_INVALID~;

	ZipCentralDirectory directory = {
		.record_count = record_count_total,
		.zip_offset = central_directory_offset,
		.size = central_directory_size,
	};
	bool needs_zip64 = record_count_disk == U16_MAX || record_count_total == U16_MAX
		|| central_directory_size == U32_MAX || central_directory_offset == U32_MAX;
	if (!needs_zip64) return directory;

	ulong locator_end_offset = (ulong)comment_len + END_RECORD_SIZE + END_LOCATOR64_SIZE;
	if (locator_end_offset > end_position) return ZIP_INVALID~;
	char[END_LOCATOR64_SIZE] locator;
	input.seek_to(end_position - locator_end_offset);
	input.read_exact(&locator)!;
	if (read_u32(&locator, 0) != END_LOCATOR64_SIGNATURE) return ZIP_INVALID~;
	if (read_u32(&locator, 4) != 0) return ZIP_INVALID~;
	if (read_u32(&locator, 16) != 1) return ZIP_INVALID~;

	char[END_RECORD64_SIZE] record64;
	input.seek_to(read_u64(&locator, 8));
	input.read_exact(&record64)!;
	if (read_u32(&record64, 0) != END_RECORD64_SIGNATURE) return ZIP_INVALID~;
	ulong end_record_size = read_u64(&record64, 4);
	if (end_record_size != END_RECORD64_SIZE - 12) return ZIP_INVALID~;
	if (read_u16(&record64, 14) > 45) return ZIP_INVALID~;
	ulong record64_count_disk = read_u64(&record64, 24);
	ulong record64_count_total = read_u64(&record64, 32);
	ulong record64_directory_size = read_u64(&record64, 40);
	ulong record64_directory_offset = read_u64(&record64, 48);
	if (read_u32(&record64, 16) != 0 || read_u32(&record64, 20) != 0 || record64_count_disk != record64_count_total)
	{
		return ZIP_INVALID~;
	}

	if (record_count_total == U16_MAX)
	{
		directory.record_count = record64_count_total;
	}
	else if (record_count_total != record64_count_total)
	{
		return ZIP_INVALID~;
	}
	if (central_directory_offset == U32_MAX)
	{
		directory.zip_offset = record64_directory_offset;
	}
	else if (central_directory_offset != record64_directory_offset)
	{
		return ZIP_INVALID~;
	}
	if (central_directory_size == U32_MAX)
	{
		directory.size = record64_directory_size;
	}
	else if (central_directory_size != record64_directory_size)
	{
		return ZIP_INVALID~;
	}
	return directory;
}

<*
 The zip64 extra field's sizes (and for a central record its offset and disk), for the fields at their maximum.
 Zig: readZip64FileExtents.
*>
fn void? read_zip64_extents(char[] data, bool is_central_record, ushort header_disk_number, uint header_uncompressed_size,
	uint header_compressed_size, uint header_local_offset, ulong* uncompressed_size, ulong* compressed_size,
	ulong* local_offset) @local
{
	usz data_offset = 0;
	if (header_uncompressed_size == U32_MAX)
	{
		if (data_offset + 8 > data.len) return ZIP_INVALID~;
		*uncompressed_size = read_u64(data, data_offset);
		data_offset += 8;
	}
	if (header_compressed_size == U32_MAX)
	{
		if (data_offset + 8 > data.len) return ZIP_INVALID~;
		*compressed_size = read_u64(data, data_offset);
		data_offset += 8;
	}
	if (!is_central_record) return;
	if (header_local_offset == U32_MAX)
	{
		if (data_offset + 8 > data.len) return ZIP_INVALID~;
		*local_offset = read_u64(data, data_offset);
		data_offset += 8;
	}
	if (header_disk_number == U16_MAX)
	{
		if (data_offset + 4 > data.len) return ZIP_INVALID~;
		if (read_u32(data, data_offset) != 0) return ZIP_INVALID~;
	}
}

<* Walks the extra fields of a header, reading the zip64 one. Zig: the loops in Iterator.next and extractTo. *>
fn void? read_extra_fields(char[] extra, bool is_central_record, ushort header_disk_number, uint header_uncompressed_size,
	uint header_compressed_size, uint header_local_offset, ulong* uncompressed_size, ulong* compressed_size,
	ulong* local_offset) @local
{
	usz extra_offset = 0;
	while (extra_offset + 4 <= extra.len)
	{
		ushort header_id = read_u16(extra, extra_offset);
		ushort data_size = read_u16(extra, extra_offset + 2);
		usz end = extra_offset + 4 + data_size;
		if (end > extra.len) return ZIP_INVALID~;
		if (header_id == EXTRA_ZIP64_INFO)
		{
			read_zip64_extents(extra[extra_offset + 4:data_size], is_central_record, header_disk_number,
				header_uncompressed_size, header_compressed_size, header_local_offset, uncompressed_size,
				compressed_size, local_offset)!;
		}
		extra_offset = end;
	}
}

<* The next central-directory record, END_OF_DIRECTORY after the last. Zig: Iterator.next. *>
fn ZipEntry? ZipCentralDirectory.next(&self, ZipInput* input)
{
	if (self.record_index == self.record_count)
	{
		if (self.record_offset != self.size) return ZIP_INVALID~;
		return END_OF_DIRECTORY~;
	}
	ulong header_zip_offset = self.zip_offset + self.record_offset;
	char[CENTRAL_HEADER_SIZE] header;
	input.seek_to(header_zip_offset);
	input.read_exact(&header)!;
	if (read_u32(&header, 0) != CENTRAL_HEADER_SIGNATURE) return ZIP_INVALID~;

	ushort filename_len = read_u16(&header, 28);
	ushort extra_len = read_u16(&header, 30);
	ushort comment_len = read_u16(&header, 32);
	self.record_index++;
	// why ushort: Zig added @sizeOf(header) + filename_len + extra_len + comment_len as u16 (a comptime_int with u16
	// is u16); a sum past 65535 traps in a Debug build and wraps in the ReleaseFast one the players run, as here
	ushort record_length = (ushort)(CENTRAL_HEADER_SIZE + filename_len + extra_len + comment_len);
	self.record_offset += record_length;

	ushort flags = read_u16(&header, 8);
	if (flags & 1 != 0) return ZIP_INVALID~; // encrypted
	ushort disk_number = read_u16(&header, 34);
	if (disk_number != 0) return ZIP_INVALID~;

	uint header_compressed_size = read_u32(&header, 20);
	uint header_uncompressed_size = read_u32(&header, 24);
	uint header_local_offset = read_u32(&header, 42);
	ulong uncompressed_size = header_uncompressed_size;
	ulong compressed_size = header_compressed_size;
	ulong local_offset = header_local_offset;
	if (extra_len > 0)
	{
		char[] extra = alloc::alloc_array(mem, char, (sz)extra_len);
		defer alloc::free(mem, extra.ptr);
		input.seek_to(header_zip_offset + CENTRAL_HEADER_SIZE + filename_len);
		input.read_exact(extra)!;
		read_extra_fields(extra, true, disk_number, header_uncompressed_size, header_compressed_size,
			header_local_offset, &uncompressed_size, &compressed_size, &local_offset)!;
	}
	return {
		.version_needed_to_extract = read_u16(&header, 6),
		.flags = flags,
		.compression_method = read_u16(&header, 10),
		.last_modification_time = read_u16(&header, 12),
		.last_modification_date = read_u16(&header, 14),
		.header_zip_offset = header_zip_offset,
		.crc32 = read_u32(&header, 16),
		.filename_len = filename_len,
		.compressed_size = compressed_size,
		.uncompressed_size = uncompressed_size,
		.file_offset = local_offset,
	};
}

<*
 The entry's name read into `name_buffer`, backslashes made "/" (allow_backslashes); BAD_FILE_NAME for an empty name,
 one starting with "/" or with a ".." part. Zig: Entry.getFilename.
*>
fn String? entry_file_name(ZipEntry entry, ZipInput* input, char[] name_buffer) @local
{
	if (name_buffer.len < entry.filename_len) return ZIP_INVALID~;
	if (entry.compression_method != COMPRESSION_STORE && entry.compression_method != COMPRESSION_DEFLATE)
	{
		return ZIP_INVALID~;
	}
	char[] name = name_buffer[:entry.filename_len];
	input.seek_to(entry.header_zip_offset + CENTRAL_HEADER_SIZE);
	input.read_exact(name)!;
	foreach (&character : name)
	{
		if (*character == '\\') *character = '/';
	}
	if (is_bad_zip_file_name((String)name)) return BAD_FILE_NAME~;
	return (String)name;
}

<* Zig: std.zip isBadFilename. *>
fn bool is_bad_zip_file_name(String name) @local
{
	if (name.len == 0 || name[0] == '/') return true;
	usz part_start = 0;
	for (usz index = 0; index <= name.len; index++)
	{
		if (index < name.len && name[index] != '/') continue;
		if (mem::equals(name[part_start:index - part_start], "..")) return true;
		part_start = index + 1;
	}
	return false;
}

<*
 Checks the entry's local header against its central record, then writes its `uncompressed_size` bytes to `output`
 (stored: copied; deflate: inflated). Faults: WRITE_FAILED from `output`, ZIP_INVALID for everything else. Zig:
 Entry.extractTo (which, as here, didn't limit the read to compressed_size and didn't check the CRC).
*>
fn void? extract_entry_to(ZipEntry entry, ZipInput* input, OutputFile* output, Inflater* inflater) @local
{
	if (entry.compression_method != COMPRESSION_STORE && entry.compression_method != COMPRESSION_DEFLATE)
	{
		return ZIP_INVALID~;
	}
	char[LOCAL_HEADER_SIZE] local_header;
	input.seek_to(entry.file_offset);
	input.read_exact(&local_header)!;
	if (read_u32(&local_header, 0) != LOCAL_HEADER_SIGNATURE) return ZIP_INVALID~;
	if (read_u16(&local_header, 4) != entry.version_needed_to_extract) return ZIP_INVALID~;
	if (read_u16(&local_header, 10) != entry.last_modification_time) return ZIP_INVALID~;
	if (read_u16(&local_header, 12) != entry.last_modification_date) return ZIP_INVALID~;
	if (read_u16(&local_header, 6) != entry.flags) return ZIP_INVALID~;
	uint local_crc32 = read_u32(&local_header, 14);
	if (local_crc32 != 0 && local_crc32 != entry.crc32) return ZIP_INVALID~;
	uint header_compressed_size = read_u32(&local_header, 18);
	uint header_uncompressed_size = read_u32(&local_header, 22);
	ushort local_filename_len = read_u16(&local_header, 26);
	ushort local_extra_len = read_u16(&local_header, 28);
	ulong uncompressed_size = header_uncompressed_size;
	ulong compressed_size = header_compressed_size;
	if (local_extra_len > 0)
	{
		char[] extra = alloc::alloc_array(mem, char, (sz)local_extra_len);
		defer alloc::free(mem, extra.ptr);
		input.seek_to(entry.file_offset + LOCAL_HEADER_SIZE + local_filename_len);
		input.read_exact(extra)!;
		ulong unused_local_offset = 0;
		read_extra_fields(extra, false, 0, header_uncompressed_size, header_compressed_size, 0, &uncompressed_size,
			&compressed_size, &unused_local_offset)!;
	}
	if (compressed_size != 0 && compressed_size != entry.compressed_size) return ZIP_INVALID~;
	if (uncompressed_size != 0 && uncompressed_size != entry.uncompressed_size) return ZIP_INVALID~;
	if (local_filename_len != entry.filename_len) return ZIP_INVALID~;

	input.seek_to(entry.file_offset + LOCAL_HEADER_SIZE + local_filename_len + local_extra_len);
	if (entry.compression_method == COMPRESSION_STORE)
	{
		for (ulong left = entry.uncompressed_size; left > 0; left--) output.put(input.read_byte()!)!;
		return;
	}
	inflater.inflate(input, output, entry.uncompressed_size)!;
}

<* An unpacked file being written through a buffer. Zig: the File.Writer extractOne made. *>
struct OutputFile @local
{
	File file;
	bool is_open;
	char[] buffer;
	usz used;
}

fn void? OutputFile.create(&self, String path, char[] buffer)
{
	*self = {};
	File? file = file::open(path, "wb");
	if (catch failure = file) return map_open_failure(failure, path)~;
	self.file = file;
	self.is_open = true;
	self.buffer = buffer;
}

fn void? OutputFile.put(&self, char value) @inline
{
	if (self.used == self.buffer.len) self.flush_buffer()!;
	self.buffer[self.used++] = value;
}

fn void? OutputFile.flush_buffer(&self)
{
	if (self.used == 0) return;
	if (catch io::write_all(&self.file, self.buffer[:self.used])) return WRITE_FAILED~;
	self.used = 0;
}

<* Writes what is left and hands it to the system. Zig: writer.end(). *>
fn void? OutputFile.finish(&self)
{
	self.flush_buffer()!;
	if (catch self.file.flush()) return WRITE_FAILED~;
}

<* Closes the file (Zig's `defer output.close`, whose failure nobody saw). *>
fn void OutputFile.close(&self)
{
	if (self.is_open) (void)self.file.close();
	self.is_open = false;
}

// =====================================================================================================================
// Inflating (raw deflate), streamed from the archive into the output file
// =====================================================================================================================
//
// Accepts what Zig's std.compress.flate.Decompress accepts, as the inflater of formats/flate.c3 does: block types 0-2,
// over-subscribed Huffman codes refused and incomplete ones allowed (a code with no symbol is an error when read), an
// end-of-block code that must have a length, a distance before the first byte an error. It stops as soon as
// `uncompressed_size` bytes are written (Zig: streamExact64), so what follows them is never read; a stream that ends
// sooner is ZIP_INVALID (Zig: ZipDecompressTruncated).

const usz WINDOW_SIZE @local = 32768;
const usz MAX_CODE_BITS @local = 15;
<* A table slot no code reaches (an incomplete code). *>
const ushort NO_SYMBOL @local = 0xFFFF;

<*
 A Huffman code as a table indexed by the next 15 bits of the stream (least significant first): each slot holds
 the symbol in its low 9 bits and the code's length above them.
*>
struct HuffmanLookup @local
{
	ushort[1 << MAX_CODE_BITS] slots;
}

<* Builds the table from code lengths; ZIP_INVALID for an over-subscribed set (incomplete sets are allowed). *>
fn void? HuffmanLookup.build(&self, char[] lengths)
{
	ushort[MAX_CODE_BITS + 1] count;
	foreach (len : lengths) count[len]++;
	int left = 1;
	for (usz len = 1; len <= MAX_CODE_BITS; len++)
	{
		left <<= 1;
		left -= count[len];
		if (left < 0) return ZIP_INVALID~;
	}
	foreach (&slot : self.slots) *slot = NO_SYMBOL;
	uint[MAX_CODE_BITS + 1] next_code;
	uint code = 0;
	count[0] = 0;
	for (usz len = 1; len <= MAX_CODE_BITS; len++)
	{
		code = (code + count[len - 1]) << 1;
		next_code[len] = code;
	}
	foreach (symbol, len : lengths)
	{
		if (len == 0) continue;
		uint canonical = next_code[len]++;
		// the stream holds codes most significant bit first, read least significant first: reverse
		uint reversed = 0;
		for (usz bit = 0; bit < len; bit++) reversed |= ((canonical >> (uint)bit) & 1) << (uint)((usz)len - 1 - bit);
		ushort entry = (ushort)((usz)symbol | (usz)len << 9);
		for (uint index = reversed; index < (1 << MAX_CODE_BITS); index += 1 << len) self.slots[index] = entry;
	}
}

struct Inflater @local
{
	ZipInput* input;
	OutputFile* output;
	ulong bit_buffer;
	usz bit_count;
	char[WINDOW_SIZE] window;
	ulong written;
	ulong target;
	HuffmanLookup literals;
	HuffmanLookup distances;
	HuffmanLookup code_lengths;
}

<* Loads bytes until `count` bits are buffered or the input ends (the caller checks what it got). *>
fn void Inflater.load_bits(&self, usz count) @inline
{
	while (self.bit_count < count)
	{
		char? next_byte = self.input.read_byte();
		if (catch next_byte) return;
		self.bit_buffer |= (ulong)next_byte << self.bit_count;
		self.bit_count += 8;
	}
}

fn uint? Inflater.take_bits(&self, usz count) @inline
{
	self.load_bits(count);
	if (self.bit_count < count) return ZIP_INVALID~;
	uint value = (uint)(self.bit_buffer & ((1UL << count) - 1));
	self.bit_buffer >>= count;
	self.bit_count -= count;
	return value;
}

fn uint? Inflater.decode(&self, HuffmanLookup* table) @inline
{
	self.load_bits(MAX_CODE_BITS);
	ushort entry = table.slots[(usz)(self.bit_buffer & ((1UL << MAX_CODE_BITS) - 1))];
	if (entry == NO_SYMBOL) return ZIP_INVALID~;
	usz length = (usz)(entry >> 9);
	if (length > self.bit_count) return ZIP_INVALID~;
	self.bit_buffer >>= length;
	self.bit_count -= length;
	return entry & 0x1FF;
}

<* Writes one byte; true once `target` bytes are written. *>
fn bool? Inflater.emit(&self, char value) @inline
{
	self.window[(usz)(self.written & (WINDOW_SIZE - 1))] = value;
	self.output.put(value)!;
	self.written++;
	return self.written == self.target;
}

const ushort[29] LENGTH_BASE @local = {
	3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258 };
const char[29] LENGTH_EXTRA @local = {
	0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0 };
const ushort[30] DIST_BASE @local = {
	1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
	8193, 12289, 16385, 24577 };
const char[30] DIST_EXTRA @local = {
	0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13 };
const char[19] CODE_LENGTH_ORDER @local = { 16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15 };

<* Inflates the raw deflate stream at the input's position until `target` bytes are written. *>
fn void? Inflater.inflate(&self, ZipInput* input, OutputFile* output, ulong target)
{
	self.input = input;
	self.output = output;
	self.bit_buffer = 0;
	self.bit_count = 0;
	self.written = 0;
	self.target = target;
	if (target == 0) return;
	bool final_block = false;
	while (true)
	{
		if (final_block) return ZIP_INVALID~; // the stream ended before `target` bytes
		final_block = self.take_bits(1)! != 0;
		bool is_done;
		switch (self.take_bits(2)!)
		{
			case 0:
				is_done = self.stored_block()!;
			case 1:
				char[288] fixed_lengths;
				for (usz k = 0; k < 144; k++) fixed_lengths[k] = 8;
				for (usz k = 144; k < 256; k++) fixed_lengths[k] = 9;
				for (usz k = 256; k < 280; k++) fixed_lengths[k] = 7;
				for (usz k = 280; k < 288; k++) fixed_lengths[k] = 8;
				self.literals.build(&fixed_lengths)!;
				char[30] fixed_distance_lengths;
				foreach (&len : fixed_distance_lengths) *len = 5;
				self.distances.build(&fixed_distance_lengths)!;
				is_done = self.codes()!;
			case 2:
				is_done = self.dynamic_block()!;
			default:
				return ZIP_INVALID~;
		}
		if (is_done) return;
	}
}

fn bool? Inflater.stored_block(&self)
{
	// to the next byte: drop the bits left of the current one (whole bytes already loaded stay in the buffer)
	usz partial_bits = self.bit_count % 8;
	self.bit_buffer >>= partial_bits;
	self.bit_count -= partial_bits;
	uint length = self.take_bits(16)!;
	uint complement = self.take_bits(16)!;
	if (length != (~complement & 0xFFFF)) return ZIP_INVALID~;
	for (uint k = 0; k < length; k++)
	{
		char value;
		if (self.bit_count >= 8)
		{
			value = (char)self.take_bits(8)!;
		}
		else
		{
			value = self.input.read_byte()!;
		}
		if (self.emit(value)!) return true;
	}
	return false;
}

fn bool? Inflater.dynamic_block(&self)
{
	uint literal_count = self.take_bits(5)! + 257;
	uint distance_count = self.take_bits(5)! + 1;
	uint code_length_count = self.take_bits(4)! + 4;
	if (literal_count > 286 || distance_count > 30) return ZIP_INVALID~;

	char[19] code_length_lengths;
	for (uint k = 0; k < code_length_count; k++) code_length_lengths[CODE_LENGTH_ORDER[k]] = (char)self.take_bits(3)!;
	self.code_lengths.build(&code_length_lengths)!;

	char[286 + 30] lengths;
	uint at = 0;
	while (at < literal_count + distance_count)
	{
		uint symbol = self.decode(&self.code_lengths)!;
		if (symbol < 16)
		{
			lengths[at++] = (char)symbol;
			continue;
		}
		char repeated = 0;
		uint times;
		switch (symbol)
		{
			case 16:
				if (at == 0) return ZIP_INVALID~;
				repeated = lengths[at - 1];
				times = 3 + self.take_bits(2)!;
			case 17:
				times = 3 + self.take_bits(3)!;
			default:
				times = 11 + self.take_bits(7)!;
		}
		if (at + times > literal_count + distance_count) return ZIP_INVALID~;
		while (times-- > 0) lengths[at++] = repeated;
	}
	// the end-of-block code must have a length
	if (lengths[256] == 0) return ZIP_INVALID~;
	self.literals.build(lengths[:literal_count])!;
	self.distances.build(lengths[literal_count:distance_count])!;
	return self.codes();
}

fn bool? Inflater.codes(&self)
{
	while (true)
	{
		uint symbol = self.decode(&self.literals)!;
		if (symbol < 256)
		{
			if (self.emit((char)symbol)!) return true;
			continue;
		}
		if (symbol == 256) return false;
		symbol -= 257;
		if (symbol >= 29) return ZIP_INVALID~;
		uint length = LENGTH_BASE[symbol] + self.take_bits(LENGTH_EXTRA[symbol])!;
		uint distance_symbol = self.decode(&self.distances)!;
		if (distance_symbol >= 30) return ZIP_INVALID~;
		uint distance = DIST_BASE[distance_symbol] + self.take_bits(DIST_EXTRA[distance_symbol])!;
		if (distance > self.written) return ZIP_INVALID~;
		// byte by byte: a match may overlap the bytes it writes
		for (uint k = 0; k < length; k++)
		{
			char value = self.window[(usz)((self.written - distance) & (WINDOW_SIZE - 1))];
			if (self.emit(value)!) return true;
		}
	}
}
