// Title Screen Subtitle (on by default): "Goggles of Truth Randomizer" in purple under the title screen's logo.
// Translated from src/generator/titlelogo.zig (Zig reference 0.8.9). New here (not in OotrR or Clawshot); the idea
// comes from the LinkleConversion mod, whose title screen has a line of its own under the logo.
//
// The title layout (UI/Layout2Archive/Title...blarc, Title_00.buil) has no text box: the logo is pictures only. The
// English logo (shield, sword and gold words) is the picture Logo_USEU_00, 1664 x 1280, shown 1.5 times its size
// (pane P_Logo_00: 2496 x 1920 in the 3840 x 2160 layout). Two texture archives in UI/Layout2Archive hold it, with the
// same pixels: Common...bntx.zs, loaded at start-up, whose copy the title screen shows, and Title...bntx.zs, whose copy
// didn't show when changed alone (test reports, 0.8.4: a line there, then every empty block made purple, changed
// nothing on screen while Longshot's log showed the file loaded). Both copies get the line, so the two stay alike.
// The picture is ASTC 4x4 (sRGB). The line goes under the words at a place measured on the title screen
// (ENGLISH_LOGO_PLACEMENT), one block per pixel of the line's picture (formats/astc solid_block: each block one
// colour, purple with the pixel's coverage as its alpha, so the letters' edges are soft): one-colour blocks, as the
// game's own empty areas are, because 2-colour blocks drawn first never showed. The archives keep their size, so no
// resource size changes. A logo picture of another size is left as it is, with a warning. Other languages' logos
// (Japanese, Korean, Chinese) are left as they are.
//
// Cost: Common...bntx.zs is about 65 MB (244 MB unpacked), so every seed carries a copy of it. The line is the same
// in every seed, so each finished archive is kept in the file cache (filecache, "finished files") under a key of what
// decides it (finished_archive_key): later seeds copy it into the mod without unpacking, drawing or compressing
// anything (0.6 to 1.1 s a seed before 0.8.5). When it isn't there or doesn't check out, the archive is drawn and
// compressed as without the cache, and kept for the next seed.
//
// The letters: title_subtitle.pgm (next to this file, built into the program), the line set in Hylia Serif Beta (a
// fan-made font after the Zelda titles' lettering, by Omni Jacala, http://artsyomni.com/hyliaserif), already at the
// logo's block grid: 293 x 18 pixels, one byte of coverage (0..255) each, as a binary greyscale PGM ("P5"). Only this
// picture of the one line is kept, not the font. It was made once, by drawing the line in the font 400 pixels high,
// cropping it to its ink and scaling it to 18 pixels high (an area average).
//
// All integer math: the drawn blocks, and so the archives, are the Zig code's byte for byte.
module goggles::generator::titlelogo;
import goggles::generator::patchset;
import goggles::generator::filecache;
import goggles::game::world;
import goggles::game::gamefiles;
import goggles::core::progress;
import goggles::core::bytes;
import goggles::formats::astc;
import goggles::formats::bntx;
import goggles::formats::zstd;
import std::hash::sha256;

const String SUBTITLE = "Goggles of Truth Randomizer";
const String TEXTURE_FOLDER = "UI/Layout2Archive";
<* the archives holding the logo, Common's first (the one shown) *>
const String[2] TEXTURE_ARCHIVE_PREFIXES = { "Common.", "Title." };
const String TEXTURE_ARCHIVE_SUFFIX = ".bntx.zs";
const String LOGO_TEXTURE = "Logo_USEU_00";

<* a bright purple, fully opaque *>
const astc::Rgba SUBTITLE_COLOR = { .r = 176, .g = 92, .b = 255, .a = 255 };

<*
 Where the line goes in the logo's picture (416 x 320 blocks of 4 x 4 texels), measured on the title screen (test
 report, 0.8.4; one block is about 1.55 screen pixels in a 1280-wide game window): "OCARINA OF TIME" ends at block
 row 244, the shield's bottom at row 276, the sword's blade runs down to its tip at column 24, row 292, and the
 menu's first line ("Continue") starts at row 316. The line, 18 block rows tall (293 wide), goes in rows 282..299,
 centred on column 220 (the logo's middle is about 208), so it starts right of the blade and ends clear of the menu.
 Drawn first in the empty strip at the very bottom (rows 304..319, one block per font pixel), it was too small to
 read and touched "Continue".
*>
struct Placement
{
	<* the line's top block row *>
	uint top_block;
	<* the block column the line is centred on *>
	uint center_block;
}

const Placement ENGLISH_LOGO_PLACEMENT = { .top_block = 282, .center_block = 220 };
<* the picture the placement was measured on *>
const uint ENGLISH_LOGO_WIDTH = 1664;
const uint ENGLISH_LOGO_HEIGHT = 1280;

// ---------------------------------------------------------------------------------------- the line's picture

<* title_subtitle.pgm, built into the program (Zig: @embedFile). *>
const char[] SUBTITLE_PICTURE_FILE = $embed("title_subtitle.pgm");
<* coverage below this is left out: those blocks keep what the logo had there (the faint smoke under it) *>
const char MIN_COVERAGE = 24;

<* A greyscale picture: coverage[y * width + x], 0 (none) .. 255 (full ink). *>
struct Coverage
{
	uint width;
	uint height;
	char[] coverage;
}

// A file that isn't a binary PGM of maximum value 255 is bytes::INVALID_DATA (Zig: error.InvalidData), reused as the
// format modules do.

<* Zig's std.ascii.isWhitespace: space, tab, line feed, carriage return, vertical tab, form feed. *>
fn bool is_zig_whitespace(char c) @local => c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == 0x0B || c == 0x0C;

<*
 Zig's `std.fmt.parseInt(u32, text, 10)`: an optional '+' or '-' (a minus only before zeros, the value being
 unsigned), then decimal digits with '_' allowed between them; anything else, or a value past uint's range, fails.
*>
fn uint? zig_parse_uint(String text) @local
{
	if (text.len == 0) return bytes::INVALID_DATA~;
	bool negative = false;
	String digits = text;
	if (text[0] == '+' || text[0] == '-')
	{
		negative = text[0] == '-';
		digits = text[1..];
	}
	if (digits.len == 0) return bytes::INVALID_DATA~;
	if (digits[0] == '_' || digits[digits.len - 1] == '_') return bytes::INVALID_DATA~;
	ulong accumulated = 0;
	foreach (c : digits)
	{
		if (c == '_') continue;
		if (c < '0' || c > '9') return bytes::INVALID_DATA~;
		ulong digit = (ulong)(c - '0');
		if (accumulated != 0)
		{
			accumulated *= 10;
		}
		else if (negative)
		{
			// why: Zig negates the first digit into the unsigned type: only 0 fits, and the value then stays 0
			if (digit != 0) return bytes::INVALID_DATA~;
			continue;
		}
		accumulated += digit;
		if (accumulated > uint::max) return bytes::INVALID_DATA~;
	}
	return (uint)accumulated;
}

<*
 Reads a binary PGM ("P5", maximum value 255, no comments). The coverage points into `file`.
 Zig: readPgm (private there; public for the tests).
*>
fn Coverage? read_pgm(char[] file)
{
	String[4] fields;
	usz at = 0;
	foreach (&field : fields)
	{
		while (at < file.len && is_zig_whitespace(file[at])) at++;
		usz start = at;
		while (at < file.len && !is_zig_whitespace(file[at])) at++;
		*field = (String)file[start:at - start];
	}
	at += 1; // the one whitespace byte after the maximum value
	if (fields[0] != "P5" || fields[3] != "255") return bytes::INVALID_DATA~;
	uint width = zig_parse_uint(fields[1])!;
	uint height = zig_parse_uint(fields[2])!;
	if (at + (usz)width * height != file.len) return bytes::INVALID_DATA~;
	return { .width = width, .height = height, .coverage = file[at..] };
}

<* The line's picture. Zig: subtitlePicture. *>
fn Coverage subtitle_picture()
{
	// why `!!`: the file is built into the program and a test reads it, so it can't be malformed here
	return read_pgm(SUBTITLE_PICTURE_FILE)!!;
}

// ------------------------------------------------------------------------------------------- the drawing

<* The picture doesn't fit in the texture at the placement. Zig: DrawError.NoRoom. *>
excuse NO_ROOM;

<*
 Draws `picture` into texture `texture` of BNTX file `data` (changed in place) at `placement`, one block per pixel.
 Its inked blocks replace what was there (the faint smoke under the logo); the blocks around its letters are left as
 they are. NO_ROOM (and `data` unchanged) when it doesn't fit in the texture there. Zig: drawSubtitle.
*>
fn void? draw_subtitle(char[] data, Texture texture, Coverage picture, Placement placement)
{
	if (picture.width / 2 > placement.center_block) return NO_ROOM~;
	uint left = placement.center_block - picture.width / 2;
	// in 64 bits: Zig's u32 sums would stop the program on overflow instead; no placement here comes near it
	if ((ulong)left + picture.width > texture.blocks_wide() || (ulong)placement.top_block + picture.height > texture.blocks_high())
	{
		return NO_ROOM~;
	}
	for (uint y = 0; y < picture.height; y++)
	{
		for (uint x = 0; x < picture.width; x++)
		{
			char coverage = picture.coverage[(usz)y * picture.width + x];
			if (coverage < MIN_COVERAGE) continue;
			astc::Rgba color = SUBTITLE_COLOR;
			color.a = coverage;
			*block_at(data, texture, left + x, placement.top_block + y) = astc::solid_block(color);
		}
	}
}

<* The 16 bytes of block (`block_x`, `block_y`) of `texture` in `data`. Zig: blockAt (public for the tests). *>
fn char[astc::BLOCK_SIZE]* block_at(char[] data, Texture texture, uint block_x, uint block_y)
{
	usz at = texture.block_offset(block_x, block_y);
	// bounds-checked, as Zig's slice was
	return (char[astc::BLOCK_SIZE]*)data[at:astc::BLOCK_SIZE].ptr;
}

<*
 Every seed: the subtitle under the English title logo, in each archive holding it. An archive whose picture isn't
 as expected is left as it is, with a warning. `cache`: where finished archives are reused from and kept (null:
 always drawn and compressed). Faults are patchset's. Zig: patchTitleSubtitle (whose `world` is `patches.world`).
*>
fn void? patch_title_subtitle(World* game_world, PatchSet* patches, FileCache* cache, Progress* progress)
{
	Allocator allocator = patches.allocator;
	String[]? names = game_world.files.list_dir(allocator, TEXTURE_FOLDER);
	if (catch names)
	{
		progress.log("warning: title screen: %s not found; no subtitle", TEXTURE_FOLDER);
		return;
	}
	usz drawn = 0;
	foreach (prefix : TEXTURE_ARCHIVE_PREFIXES)
	{
		// the last matching name, as in Zig (the listing is sorted)
		String archive;
		foreach (name : names)
		{
			if (name.starts_with(prefix) && name.ends_with(TEXTURE_ARCHIVE_SUFFIX))
			{
				archive = string::format(allocator, "%s/%s", TEXTURE_FOLDER, name);
			}
		}
		if (archive.ptr == null)
		{
			progress.log("warning: title screen: no %s..%s texture archive", prefix, TEXTURE_ARCHIVE_SUFFIX);
			continue;
		}
		if (subtitle_archive(patches, cache, archive, progress)!) drawn++;
	}
	if (drawn > 0) progress.log("Title screen: \"%s\" under the logo (%d texture archives)", SUBTITLE, drawn);
}

<*
 Raised whenever the drawing changes in a way the key's other parts don't show (how draw_subtitle or
 astc::solid_block lay out the blocks, which texture is drawn into, the picture checks): old finished archives are
 then never reused.
 ("2": the 244 MB Common archive is compressed on zstd's worker threads, zstd::LARGE_FILE_SIZE.)
*>
const String FINISHED_ARCHIVE_VERSION = "2";

<* Everything that decides a finished archive's bytes (finished_archive_key). Zig: FinishedArchiveInputs. *>
struct FinishedArchiveInputs
{
	<* the archive's romfs path *>
	String archive;
	<* the game's original compressed archive *>
	ContentIdentity original;
	<* the game's zstd dictionaries (zstd::Context.dictionaries_digest) *>
	ulong dictionaries_digest;
	<* the line's picture (title_subtitle.pgm) *>
	char[] picture_file;
	Placement placement;
	astc::Rgba color;
	char min_coverage;
	CInt zstd_level;
	uint zstd_library_version;
}

<*
 The file cache key of a finished archive: a SHA-256 of what decides its bytes, each part written with its length
 or at a fixed size so no two sets of inputs read the same. (The large parts come in as digests, so this hashes a
 few KB.) Zig: finishedArchiveKey.
*>
fn CacheKey finished_archive_key(FinishedArchiveInputs inputs)
{
	Sha256 hasher;
	hasher.init();
	hasher.update("goggles-title-subtitle ");
	hasher.update(FINISHED_ARCHIVE_VERSION);
	hasher.update("|");
	update_with_number(&hasher, inputs.archive.len);
	hasher.update(inputs.archive);
	char[1] digest_kind = { (char)inputs.original.digest_kind };
	hasher.update(&digest_kind);
	update_with_number(&hasher, inputs.original.size);
	hasher.update(&inputs.original.digest);
	update_with_number(&hasher, inputs.dictionaries_digest);
	update_with_number(&hasher, inputs.picture_file.len);
	hasher.update(inputs.picture_file);
	update_with_number(&hasher, inputs.placement.top_block);
	update_with_number(&hasher, inputs.placement.center_block);
	char[5] color_and_coverage = { inputs.color.r, inputs.color.g, inputs.color.b, inputs.color.a, inputs.min_coverage };
	hasher.update(&color_and_coverage);
	// Zig: @bitCast(@as(i64, level)), the level sign-extended to 64 bits
	update_with_number(&hasher, (ulong)(long)inputs.zstd_level);
	update_with_number(&hasher, inputs.zstd_library_version);
	return hasher.final();
}

<* `value` as 8 little-endian bytes. *>
fn void update_with_number(Sha256* hasher, ulong value) @local
{
	char[8] number_bytes;
	bytes::put_u64(&number_bytes, 0, value);
	hasher.update(&number_bytes);
}

<*
 Writes the key of texture archive `archive` as this game and program would make it into `key` and returns true;
 false when the original can't be told (then it is drawn as without the cache, and the drawing reports any problem).
 The only fault is running out of memory. Zig: finishedArchiveKeyOf (whose null is false here; private there,
 public here for the tests).
*>
fn bool? finished_archive_key_of(World* game_world, Allocator allocator, String archive, CacheKey* key)
{
	ContentIdentity? original = game_world.files.content_identity(allocator, archive);
	if (catch failure = original)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return false;
	}
	*key = finished_archive_key({
		.archive = archive,
		.original = original,
		.dictionaries_digest = game_world.zs.dictionaries_digest(),
		.picture_file = SUBTITLE_PICTURE_FILE,
		.placement = ENGLISH_LOGO_PLACEMENT,
		.color = SUBTITLE_COLOR,
		.min_coverage = MIN_COVERAGE,
		.zstd_level = zstd::LEVEL,
		.zstd_library_version = zstd::library_version(),
	});
	return true;
}

<*
 The subtitle in texture archive `archive`: the finished archive from the file cache when it has it, else drawn (and
 kept in the cache once compressed). False (with a warning) when it can't be drawn. Zig: subtitleArchive.
*>
fn bool? subtitle_archive(PatchSet* patches, FileCache* cache, String archive, Progress* progress) @local
{
	if (cache == null) return draw_in_archive(patches, archive, progress);
	// a finished archive stands for the game's original with the line, not for an earlier step's version
	if (patches.current.has_key(archive)) return draw_in_archive(patches, archive, progress);
	CacheKey key;
	if (!finished_archive_key_of(patches.world, patches.allocator, archive, &key)!) return draw_in_archive(patches, archive, progress);
	// why `keep`: the finished archive is written to the mod after every step, so it must outlive this one
	FinishedFile? finished = cache.load_finished(patches.keep, key);
	if (catch failure = finished)
	{
		// NOT_CACHED is Zig's null: draw it below; anything else (out of memory) is passed on as Zig's `try` did
		if (failure != filecache::NOT_CACHED) return failure~;
	}
	else
	{
		patches.emit_finished(archive, finished)!;
		return true;
	}
	if (!draw_in_archive(patches, archive, progress)!) return false;
	patches.store_when_finished(archive, key);
	return true;
}

<* The subtitle drawn into the logo of texture archive `archive`; false (with a warning) when it can't be. Zig: drawInArchive. *>
fn bool? draw_in_archive(PatchSet* patches, String archive, Progress* progress) @local
{
	// its own scratch memory: Common's archive is 244 MB unpacked, freed once its patched copy is handed over
	DynamicArenaAllocator file_arena = patches.file_arena();
	defer file_arena.free();
	Allocator allocator = &file_arena;
	patchset::Latest original = patches.read_into(allocator, archive)!;
	char[] data = alloc::alloc_array(allocator, char, original.data.len);
	data[..] = original.data[..];
	Texture texture;
	// Zig: `findTexture(...) catch null`: a damaged archive counts as not holding the logo
	if (!(bntx::find_texture(data, LOGO_TEXTURE, &texture) ?? false))
	{
		progress.log("warning: title screen: %s not found in %s", LOGO_TEXTURE, archive);
		return false;
	}
	// the placement was measured on this picture: another size would put the line somewhere else
	bool as_measured = texture.width == ENGLISH_LOGO_WIDTH && texture.height == ENGLISH_LOGO_HEIGHT;
	if (texture.format >> 8 != bntx::FORMAT_ASTC_4X4_TYPE || texture.mip_count != 1 || !as_measured)
	{
		progress.log("warning: title screen: %s in %s is not the expected kind of picture", LOGO_TEXTURE, archive);
		return false;
	}
	if (catch draw_subtitle(data, texture, subtitle_picture(), ENGLISH_LOGO_PLACEMENT))
	{
		progress.log("warning: title screen: the line doesn't fit under the logo in %s", archive);
		return false;
	}
	patches.emit_zs(archive, original, data)!;
	return true;
}
