// The vanilla base the Mod Manager diffs against: the player's own game (the .nup or extracted romfs chosen on the
// General Settings tab), read through game/gamefiles like the generator reads it. Nothing is copied out of it: the
// decompressed files are only held in memory, while one mod is diffed or one file merged.
// Zig: src/core/mod_manager/vanilla_cache.zig (release 0.8.9).
//
// Caching (AGENTS.md): each game file's identity (gamefiles::ContentIdentity: the SHA-256 a .nup keeps in its index,
// or a BLAKE3 of an extracted file) is remembered, and diffs are cached under a key made from it (diff_index), so a
// diff is only made again when the game itself changes. The key is Zig's, bit for bit, so a diff_index.bin written by
// either program is reused by the other. Merged files are cached too (manager: mods/merged), so the game's file is
// only read again for a merge whose inputs changed.
//
// .zs files are compressed with the game's dictionaries (Pack/ZsDic.pack.zs): both the game's file and the mod's are
// decompressed before they are compared, and a merged file is compressed again with the dictionary the game's own
// file uses (the game reads only the .zs form).
//
// Thread safety: reading the game is serialized (a .nup is one open file); decompressing happens outside the lock,
// so several threads diff side by side.
//
// Faults (Zig VanillaError): GAME_NOT_OPENED and READ_FAILED below, bytes::INVALID_DATA (Zig's InvalidData, as zstd
// reports it), zstd::UNKNOWN_DICTIONARY and mem::OUT_OF_MEMORY. Where Zig returned null (the game has no such file),
// `read_decoded` returns gamefiles::FILE_NOT_FOUND.
module goggles::core::mod_manager::vanilla_cache;
import goggles::core::progress;
import goggles::core::hash;
import goggles::core::bytes;
import goggles::core::mod_manager::diff_index;
import goggles::formats::zstd;
import goggles::game::gamefiles;
import std::collections::map, std::thread, std::core::bitorder;

// --------------------------------------------------------------------------------------------------------- faults

<* The game couldn't be opened (the Progress failure message says why). *>
excuse GAME_NOT_OPENED;
<* The game's file couldn't be read (damaged, or the disk failed). *>
excuse READ_FAILED;

// ---------------------------------------------------------------------------------------------- compressed files

const String ZS_EXTENSION = ".zs";

<* The game's dictionary pack, read when the base is opened. *>
const String DICTIONARY_PACK_PATH = "Pack/ZsDic.pack.zs";

<* Whether `relative_path` is a zstd-compressed (.zs) file. Zig: isCompressedPath. *>
fn bool is_compressed_path(String relative_path) => relative_path.ends_with(ZS_EXTENSION);

<* A file decompressed (when it is a .zs), and the dictionary its frame named. Zig: DecodedFile. *>
struct DecodedFile
{
	<* Belongs to the allocator passed to `read_decoded` / `decode`. *>
	char[] data;
	<* Owned by the base's zstd Context; zstd::NO_DICTIONARY (null) for none, as Zig's null. *>
	String dictionary;
}

// ---------------------------------------------------------------------------------------------------- VanillaBase

alias VanillaKeysByPath = HashMap{String, diff_index::VanillaKey};

<*
 The game the Mod Manager diffs against. Made by `vanilla_cache::open`, which returns a pointer that must stay where
 it is; `free()` when done. Zig: VanillaBase.
*>
struct VanillaBase
{
	<* thread-safe; holds the base itself and the memoized keys *>
	Allocator allocator;
	GameFiles* game;
	zstd::Context zstd_context;
	<* serializes reading the game *>
	Mutex read_lock;
	<* identity keys already worked out, by path (HashMap copies String keys itself and frees them) *>
	VanillaKeysByPath vanilla_keys;
}

<* The name Zig's @errorName gave a GameFiles read failure, for the "couldn't be read" message. *>
fn String zig_game_read_error_name(fault failure) @local
{
	switch (failure)
	{
		case gamefiles::FILE_NOT_FOUND: return "FileNotFound";
		case gamefiles::DAMAGED: return "Damaged";
		case gamefiles::INVALID_PACKAGE: return "InvalidPackage";
		case gamefiles::NOT_A_GAME: return "NotAGame";
		default: return "ReadFailed";
	}
}

<*
 Opens the game at `game_path` (`allocator` must be thread-safe) and loads its zstd dictionaries. `progress` gets the
 failure message. Call `free` when done. Zig: VanillaBase.open.
*>
fn VanillaBase*? open(Allocator allocator, String game_path, Progress* progress)
{
	GameFiles*? opened = gamefiles::open(allocator, game_path, progress);
	if (catch failure = opened)
	{
		if (failure == mem::OUT_OF_MEMORY) return mem::OUT_OF_MEMORY~;
		return GAME_NOT_OPENED~;
	}
	GameFiles* game = opened;
	defer catch game.free();

	char[]? dictionaries_file = game.read(allocator, DICTIONARY_PACK_PATH);
	if (catch failure = dictionaries_file)
	{
		if (failure == mem::OUT_OF_MEMORY) return mem::OUT_OF_MEMORY~;
		return progress.fail(GAME_NOT_OPENED, "The game's Pack/ZsDic.pack.zs couldn't be read (%s).",
			zig_game_read_error_name(failure))~;
	}
	defer alloc::free(allocator, dictionaries_file.ptr);

	VanillaBase* base = alloc::new(allocator, VanillaBase, { .allocator = allocator, .game = game });
	defer catch alloc::free(allocator, base);
	if (catch failure = base.zstd_context.init(allocator, dictionaries_file))
	{
		if (failure == mem::OUT_OF_MEMORY) return mem::OUT_OF_MEMORY~;
		return progress.fail(GAME_NOT_OPENED, "The game's zstd dictionaries couldn't be read.")~;
	}
	defer catch base.zstd_context.free();
	// Zig's std.Io.Mutex needs no setup; a system mutex can only fail to be made when the system is out of resources.
	base.read_lock.init()!;
	base.vanilla_keys.init(allocator);
	return base;
}

<* Frees the memoized keys, the dictionaries, the game and the base itself. Zig: deinit. *>
fn void VanillaBase.free(&self)
{
	Allocator allocator = self.allocator;
	self.vanilla_keys.free();
	self.zstd_context.free();
	self.game.free();
	self.read_lock.destroy();
	alloc::free(allocator, self);
}

<* Whether the game has a folder `relative_path` (to tell a mod's romfs folder when an archive has none named). Zig: hasFolder. *>
fn bool VanillaBase.has_folder(&self, String relative_path)
{
	self.read_lock.lock();
	defer self.read_lock.unlock();
	return self.game.is_dir(relative_path);
}

<*
 The key a diff against the game's `relative_path` is cached under: BLAKE3 of
 [digest kind byte][u64 size, little-endian][32-byte digest], exactly as Zig made it.
 `diff_index::NO_VANILLA_FILE` when the game has no such file (not memoized, as in Zig). Memoized. Zig: vanillaKey.
*>
fn diff_index::VanillaKey? VanillaBase.vanilla_key(&self, String relative_path)
{
	self.read_lock.lock();
	defer self.read_lock.unlock();
	if (try known_key = self.vanilla_keys.get(relative_path)) return known_key;

	gamefiles::ContentIdentity? looked_up = self.game.content_identity(self.allocator, relative_path);
	if (catch failure = looked_up)
	{
		switch (failure)
		{
			case gamefiles::FILE_NOT_FOUND: return diff_index::NO_VANILLA_FILE;
			case mem::OUT_OF_MEMORY: return mem::OUT_OF_MEMORY~;
			default: return READ_FAILED~;
		}
	}
	gamefiles::ContentIdentity identity = looked_up;

	char[1 + 8 + 32] identity_bytes;
	identity_bytes[0] = (char)identity.digest_kind;
	bitorder::write(identity.size, identity_bytes[1..8], ULongLE);
	identity_bytes[9..] = identity.digest[..];
	diff_index::VanillaKey key = hash::blake3_digest(&identity_bytes);

	self.vanilla_keys.set(relative_path, key);
	return key;
}

<*
 The game's file, decompressed when it is a .zs. Allocated with `allocator` (free `data` with
 `alloc::free(allocator, data.ptr)`). gamefiles::FILE_NOT_FOUND when the game has no such file (Zig: null).
 Zig: readDecoded.
*>
fn DecodedFile? VanillaBase.read_decoded(&self, Allocator allocator, String relative_path)
{
	char[] stored;
	{
		self.read_lock.lock();
		defer self.read_lock.unlock();
		char[]? read = self.game.read(allocator, relative_path);
		if (catch failure = read)
		{
			switch (failure)
			{
				case gamefiles::FILE_NOT_FOUND: return gamefiles::FILE_NOT_FOUND~;
				case mem::OUT_OF_MEMORY: return mem::OUT_OF_MEMORY~;
				default: return READ_FAILED~;
			}
		}
		stored = read;
	}
	return self.decode(allocator, relative_path, stored);
}

<*
 `stored` (a file as it is on disk; this takes it over, and frees it when it is replaced or on a fault) decompressed
 when `relative_path` is a .zs; otherwise `stored` itself. Zig: decode.
*>
fn DecodedFile? VanillaBase.decode(&self, Allocator allocator, String relative_path, char[] stored)
{
	if (!is_compressed_path(relative_path)) return { .data = stored, .dictionary = zstd::NO_DICTIONARY };
	defer alloc::free(allocator, stored.ptr);
	zstd::Decompressed? decompressed = self.zstd_context.decompress(allocator, stored);
	if (catch failure = decompressed)
	{
		switch (failure)
		{
			case mem::OUT_OF_MEMORY: return mem::OUT_OF_MEMORY~;
			case zstd::UNKNOWN_DICTIONARY: return zstd::UNKNOWN_DICTIONARY~;
			default: return bytes::INVALID_DATA~;
		}
	}
	return { .data = decompressed.data, .dictionary = decompressed.dictionary };
}
