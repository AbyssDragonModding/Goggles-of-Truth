// The Checklist tab's item icons, taken from the game by Scan Game and kept as PNG files in the randomizer's cache
// folder (cache/item_icons next to the program): each icon in colour (<name>.png, for what the player has) and in
// grayscale (<name>_gray.png, for what they don't have yet). Translated from src/game/itemicons.zig (Zig reference
// 0.8.9).
//
// Where they come from:
// - UI/Tex/Icon/<pouch actor>.bntx.zs: one texture per item (Item_Hookshot, Armor_Child_Mask_Bunny...);
// - the Common layout archive (UI/Layout2Archive/Common.*.bntx.zs): the songs (OcarinaMelodyIcon_00..12, in the
//   order Zelda's Lullaby, Epona's Song, Saria's Song, Sun's Song, Song of Time, Song of Storms, the Scarecrow's,
//   Minuet, Bolero, Serenade, Requiem, Nocturne, Prelude) and the Spiritual Stones and Medallions
//   (DataFileImportantIcon_00..08: Kokiri Emerald, Goron Ruby, Zora Sapphire, then the Light, Forest, Fire, Water,
//   Spirit and Shadow Medallions), and the Piece of Heart's heart (CollectHeartPiece_00..03: a quarter, a half,
//   three quarters, empty; CollectHeartBase_00: whole). Matched by looking at the pictures.
// Every one is ASTC 4x4 (formats/astc decodes it), block linear in the Switch 2 layout (formats/bntx).
// An icon is scaled down to at most MAX_ICON_SIDE pixels: the tab shows them at 16..128 pixels, and the game's are
// up to 341 pixels square, which would take ~150 MB as textures.
//
// The files are read and unpacked on the calling thread (the game's file access is shared); the decoding, scaling and
// PNG packing run on every CPU core (core/threads, AGENTS.md). Every icon is one job whose PNGs are kept
// in the job's own slot, so the files are the same whatever the thread count. A marker file says the folder is
// complete, so later scans don't extract again; FORMAT_VERSION changes when what is written changes.
//
// Two icons the game doesn't have are made too, for the tracker buttons of 0.9's settings (core/seedchecklist; not
// in Zig): the Bronze Scale's (Item_Scale_Bronze: the Silver Scale's tinted bronze, as generator/bronze_scale tints
// the game's own copy) and the Ladder's (Item_Ladder: drawn here, the game having no picture of a ladder).
module goggles::game::itemicons;
import goggles::game::world;
import goggles::formats::astc;
import goggles::formats::bntx;
import goggles::formats::png;
import goggles::formats::zstd;
import goggles::core::bytes;
import goggles::core::fs;
import goggles::core::threads;
import goggles::core::progress;
import std::thread, std::atomic::types, std::collections::list, std::math;

<* The cache folder's subfolder for the icons. Zig: cache_folder_parts. *>
const String[2] CACHE_FOLDER_PARTS = { "cache", "item_icons" };
<* The grayscale copy of icon <name> is <name><GRAY_SUFFIX>.png. *>
const String GRAY_SUFFIX = "_gray";
<* Written last; holds FORMAT_VERSION. *>
const String DONE_MARKER_NAME = "extracted.txt";
<* "3": 0.9.0's made icons (MADE_ICON_NAMES); an older folder is extracted again at the next scan. *>
const String FORMAT_VERSION = "3";
<* The largest side an icon is kept at. *>
const uint MAX_ICON_SIDE = 128;

const String ICON_FOLDER @local = "UI/Tex/Icon";
const String ICON_FILE_SUFFIX @local = ".bntx.zs";
const String LAYOUT_ARCHIVE_FOLDER @local = "UI/Layout2Archive";
const String COMMON_ARCHIVE_PREFIX @local = "Common.";
<* The icons made rather than taken from the game (each with its `_gray` copy too). *>
const String[2] MADE_ICON_NAMES = { BRONZE_SCALE_ICON, LADDER_ICON };
const String BRONZE_SCALE_ICON = "Item_Scale_Bronze";
const String LADDER_ICON = "Item_Ladder";
<* The game's icon the Bronze Scale's is tinted from. *>
const String SILVER_SCALE_ICON @local = "Item_Scale_Silver";
<*
 The bronze of generator/bronze_scale (BRONZE_COLOR, BRONZE_BRIGHTNESS; the test
 `the_bronze_tint_is_the_generators` keeps them equal): a tinted pixel is this color times its brightness. Copied, not
 imported: the launchers build src/game without src/generator.
*>
const float[3] BRONZE_TINT_COLOR = { 0.80f, 0.50f, 0.20f };
const float BRONZE_TINT_BRIGHTNESS = 1.25f;

<* The Common archive's textures that are icons the tab uses. *>
const String[4] COMMON_ICON_PREFIXES @local = { "OcarinaMelodyIcon_", "DataFileImportantIcon_", "CollectHeartPiece_", "CollectHeartBase_" };

// Faults of extract_item_icons (Zig ExtractError): GAME_FILES (the icon folder couldn't be listed), bytes::INVALID_DATA
// (no icon found), CACHE_NOT_WRITABLE (the cache folder or a file in it couldn't be written) and mem::OUT_OF_MEMORY
// (only when the game files report it; C3 allocations panic instead).
<* The game's icon folder couldn't be listed. Zig: error.GameFiles. *>
excuse GAME_FILES;
<* The cache folder or a file in it couldn't be written. Zig: error.CacheNotWritable. *>
excuse CACHE_NOT_WRITABLE;

<* An RGBA picture, rows top to bottom. *>
struct Image
{
	uint width;
	uint height;
	char[] rgba;
}

<* Frees the pixels (allocated with `allocator`). Zig: Image.deinit. *>
fn void Image.free(self, Allocator allocator)
{
	alloc::free(allocator, self.rgba.ptr);
}

<* The icon cache folder of the randomizer in `app_dir`. In `allocator`. Zig: cacheFolder. *>
fn String cache_folder(Allocator allocator, String app_dir)
{
	return fs::join(allocator, app_dir, CACHE_FOLDER_PARTS[0], CACHE_FOLDER_PARTS[1]);
}

<* True when `folder` holds a complete extraction of this format. Zig: iconsReady (no allocator or fs: scratch memory). *>
fn bool icons_ready(String folder) => @pool()
{
	String marker = fs::join(tmem, folder, DONE_MARKER_NAME);
	char[]? text = fs::read_all(tmem, marker);
	if (catch text) return false;
	return ((String)text).trim(" \r\n") == FORMAT_VERSION;
}

// ----------------------------------------------------------------------------------------------- the pictures

<*
 Texture `texture` of BNTX file `data` (ASTC 4x4, level 0) as RGBA, with the texture's channel mapping applied.
 bytes::INVALID_DATA when the texture isn't ASTC 4x4, is empty, or a block lies past the end of `data`. The pixels
 are allocated with `allocator`. Zig: decodeTexture.
*>
fn Image? decode_texture(Allocator allocator, char[] data, bntx::Texture texture)
{
	if (texture.format >> 8 != bntx::FORMAT_ASTC_4X4_TYPE) return bytes::INVALID_DATA~;
	if (texture.width == 0 || texture.height == 0) return bytes::INVALID_DATA~;
	char[] rgba = alloc::alloc_array(allocator, char, (sz)texture.width * texture.height * 4);
	defer catch alloc::free(allocator, rgba.ptr);
	astc::Rgba[astc::TEXELS_PER_BLOCK] texels;
	for (uint block_y = 0; block_y < texture.blocks_high(); block_y++)
	{
		for (uint block_x = 0; block_x < texture.blocks_wide(); block_x++)
		{
			usz offset = texture.block_offset(block_x, block_y);
			if (offset + astc::BLOCK_SIZE > data.len) return bytes::INVALID_DATA~;
			astc::decode_block((char[astc::BLOCK_SIZE]*)&data[offset], &texels);
			for (usz texel_y = 0; texel_y < astc::BLOCK_TEXELS; texel_y++)
			{
				for (usz texel_x = 0; texel_x < astc::BLOCK_TEXELS; texel_x++)
				{
					usz x = (usz)block_x * astc::BLOCK_TEXELS + texel_x;
					usz y = (usz)block_y * astc::BLOCK_TEXELS + texel_y;
					if (x >= texture.width || y >= texture.height) continue;
					astc::Rgba texel = texels[texel_y * astc::BLOCK_TEXELS + texel_x];
					char[4] stored = { texel.r, texel.g, texel.b, texel.a };
					usz at = (y * texture.width + x) * 4;
					for (usz channel = 0; channel < 4; channel++)
					{
						rgba[at + channel] = channel_value(texture.channel_sources[channel], stored, channel);
					}
				}
			}
		}
	}
	return { .width = texture.width, .height = texture.height, .rgba = rgba };
}

<* One output channel by the texture's channel source: 0 = zero, 1 = one, 2..5 = a stored channel, else its own. *>
fn char channel_value(char source, char[4] stored, usz channel) @local
{
	switch (source)
	{
		case 0: return 0;
		case 1: return 255;
		case 2..5: return stored[source - 2];
		default: return stored[channel];
	}
}

<*
 `image` scaled down so its longer side is at most `max_side` (an area average, weighted by alpha so transparent
 pixels don't darken the edges); a copy when it is small enough already. In `allocator`. Zig: scaleDown.
*>
fn Image scale_down(Allocator allocator, Image image, uint max_side)
{
	uint longer = max(image.width, image.height);
	if (longer <= max_side)
	{
		char[] copy = alloc::alloc_array(allocator, char, image.rgba.len);
		copy[..] = image.rgba[..];
		return { .width = image.width, .height = image.height, .rgba = copy };
	}
	// u32 math as in Zig (an icon side times max_side is far from 2^32)
	uint width = max(1u, image.width * max_side / longer);
	uint height = max(1u, image.height * max_side / longer);
	char[] rgba = alloc::alloc_array(allocator, char, (sz)width * height * 4);
	for (usz y = 0; y < height; y++)
	{
		for (usz x = 0; x < width; x++)
		{
			// the source pixels this one covers
			usz x0 = x * image.width / width;
			usz x1 = max(x0 + 1, (x + 1) * image.width / width);
			usz y0 = y * image.height / height;
			usz y1 = max(y0 + 1, (y + 1) * image.height / height);
			ulong[3] sums;
			ulong alpha_sum = 0;
			for (usz source_y = y0; source_y < y1; source_y++)
			{
				for (usz source_x = x0; source_x < x1; source_x++)
				{
					usz at = (source_y * image.width + source_x) * 4;
					ulong alpha = image.rgba[at + 3];
					for (usz channel = 0; channel < 3; channel++) sums[channel] += (ulong)image.rgba[at + channel] * alpha;
					alpha_sum += alpha;
				}
			}
			ulong count = (ulong)((x1 - x0) * (y1 - y0));
			usz out = (y * width + x) * 4;
			for (usz channel = 0; channel < 3; channel++) rgba[out + channel] = alpha_sum == 0 ? 0 : (char)(sums[channel] / alpha_sum);
			rgba[out + 3] = (char)(alpha_sum / count);
		}
	}
	return { .width = width, .height = height, .rgba = rgba };
}

<*
 A grayscale copy of `image` that keeps its transparency (luma by ITU-R 601: 0.299 R + 0.587 G + 0.114 B). In
 `allocator`. Zig: grayscale.
*>
fn Image grayscale(Allocator allocator, Image image)
{
	char[] rgba = alloc::alloc_array(allocator, char, image.rgba.len);
	rgba[..] = image.rgba[..];
	for (usz at = 0; at < rgba.len; at += 4)
	{
		uint luma = ((uint)rgba[at] * 299 + (uint)rgba[at + 1] * 587 + (uint)rgba[at + 2] * 114) / 1000;
		rgba[at] = (char)luma;
		rgba[at + 1] = (char)luma;
		rgba[at + 2] = (char)luma;
	}
	return { .width = image.width, .height = image.height, .rgba = rgba };
}

// ------------------------------------------------------------------------------------------- the made icons

<* Tints `image` bronze in place, its alpha kept: generator/bronze_scale's tint of the game's icon, pixel for pixel. *>
fn void tint_bronze(Image image)
{
	for (usz at = 0; at < image.rgba.len; at += 4)
	{
		float brightness = (0.3f * unit_of(image.rgba[at]) + 0.59f * unit_of(image.rgba[at + 1]) + 0.11f * unit_of(image.rgba[at + 2]))
			* BRONZE_TINT_BRIGHTNESS;
		for (usz channel = 0; channel < 3; channel++) image.rgba[at + channel] = byte_of(BRONZE_TINT_COLOR[channel] * brightness);
	}
}

<* A byte as 0..1, and back (rounded, clamped): generator/tunic_colors' unit_of and byte_of. *>
fn float unit_of(char value) @local => (float)value / 255.0f;
fn char byte_of(float unit) @local => (char)math::round(math::clamp(unit, 0.0f, 1.0f) * 255.0f);

<* A box of the ladder drawing, in 0..1 of the icon's side. *>
struct LadderBox @local
{
	float left;
	float top;
	float right;
	float bottom;
}

fn bool LadderBox.holds(self, float x, float y, float margin) @local
{
	return x >= self.left - margin && x <= self.right + margin && y >= self.top - margin && y <= self.bottom + margin;
}

<* The two rails, then the rungs (behind the rails); the outline is LADDER_OUTLINE wide around each. *>
const LadderBox[2] LADDER_RAILS @local = { { 0.22f, 0.05f, 0.34f, 0.95f }, { 0.66f, 0.05f, 0.78f, 0.95f } };
const LadderBox[4] LADDER_RUNGS @local = {
	{ 0.30f, 0.17f, 0.70f, 0.26f }, { 0.30f, 0.38f, 0.70f, 0.47f },
	{ 0.30f, 0.59f, 0.70f, 0.68f }, { 0.30f, 0.80f, 0.70f, 0.89f },
};
const float LADDER_OUTLINE @local = 0.03f;
<*
 Wood and its dark outline, as RGB. The wood is shaded as if lit from the upper left, as the game's icons are: each
 rail from light (its left edge) to dark (its right), each rung from light (its top) to dark (its bottom).
*>
const char[3] LADDER_WOOD @local = { 176, 114, 60 };
const char[3] LADDER_OUTLINE_COLOR @local = { 70, 41, 20 };
<* Samples per pixel along each side (smooth edges). *>
const uint LADDER_SAMPLES @local = 4;

<* The color of the ladder drawing at (`x`, `y`) in 0..1, or false where it is see-through. *>
fn bool ladder_color_at(float x, float y, char[3]* color) @local
{
	foreach (rail : LADDER_RAILS)
	{
		if (!rail.holds(x, y, LADDER_OUTLINE)) continue;
		if (!rail.holds(x, y, 0))
		{
			*color = LADDER_OUTLINE_COLOR;
			return true;
		}
		*color = shaded_wood(1.3f - 0.6f * (x - rail.left) / (rail.right - rail.left));
		return true;
	}
	foreach (rung : LADDER_RUNGS)
	{
		if (!rung.holds(x, y, LADDER_OUTLINE)) continue;
		*color = rung.holds(x, y, 0) ? shaded_wood(1.15f - 0.45f * (y - rung.top) / (rung.bottom - rung.top)) : LADDER_OUTLINE_COLOR;
		return true;
	}
	return false;
}

<* LADDER_WOOD times `light` (1: as it is), each channel kept in 0..255. *>
fn char[3] shaded_wood(float light) @local
{
	char[3] color;
	for (usz channel = 0; channel < 3; channel++) color[channel] = (char)math::clamp((float)LADDER_WOOD[channel] * light, 0.0f, 255.0f);
	return color;
}

<*
 The Ladder's icon, `side` pixels square: a short wooden ladder (two rails, four rungs) with a dark outline on a
 see-through ground, as the game's icons are. Edges are smoothed by LADDER_SAMPLES² samples a pixel. In `allocator`.
*>
fn Image drawn_ladder(Allocator allocator, uint side)
{
	char[] rgba = alloc::new_array(allocator, char, (sz)side * side * 4);
	uint samples = LADDER_SAMPLES * LADDER_SAMPLES;
	for (uint y = 0; y < side; y++)
	{
		for (uint x = 0; x < side; x++)
		{
			uint[3] sums;
			uint covered = 0;
			for (uint sample = 0; sample < samples; sample++)
			{
				float sample_x = ((float)x + ((float)(sample % LADDER_SAMPLES) + 0.5f) / LADDER_SAMPLES) / side;
				float sample_y = ((float)y + ((float)(sample / LADDER_SAMPLES) + 0.5f) / LADDER_SAMPLES) / side;
				char[3] color;
				if (!ladder_color_at(sample_x, sample_y, &color)) continue;
				for (usz channel = 0; channel < 3; channel++) sums[channel] += color[channel];
				covered++;
			}
			if (covered == 0) continue;
			usz at = ((usz)y * side + x) * 4;
			for (usz channel = 0; channel < 3; channel++) rgba[at + channel] = (char)(sums[channel] / covered);
			rgba[at + 3] = (char)(covered * 255 / samples);
		}
	}
	return { .width = side, .height = side, .rgba = rgba };
}

// ---------------------------------------------------------------------------------------------- the extraction

<* How an icon is made (Zig had only TAKEN). *>
enum IconMaking : char @local
{
	<* the game's texture as it is *>
	TAKEN,
	<* the game's texture, tinted bronze after scaling *>
	TINTED_BRONZE,
	<* no texture: `drawn_ladder` *>
	DRAWN_LADDER,
}

<* One icon to make: its texture in its (unpacked) archive, and the PNG files made from it. Zig: IconJob. *>
struct IconJob @local
{
	String name;
	char[] archive;
	bntx::Texture texture;
	IconMaking making;
	<* both PNGs are set (allocated with the queue's allocator) or neither: Zig's `?[]u8` pair *>
	bool has_pngs;
	char[] color_png;
	char[] gray_png;
}

<* The jobs, shared by the worker threads; each takes the next job by `next_job`. Zig: JobQueue. *>
struct JobQueue @local
{
	IconJob[] jobs;
	Atomic{usz} next_job;
	<* thread-safe (the heap): each worker allocates its own pictures *>
	Allocator allocator;
	uint max_side;
}

<* Takes the next job no thread has taken, until none is left. Zig: JobQueue.work. *>
fn void JobQueue.work(&self)
{
	while (true)
	{
		// relaxed (Zig's .monotonic): each job is written by one thread, read after the threads are joined
		usz index = self.next_job.add(1, RELAXED);
		if (index >= self.jobs.len) return;
		make_pngs(self.allocator, &self.jobs[index], self.max_side);
	}
}

<* A started thread's body. *>
fn int work_on_worker_thread(void* argument) @local
{
	JobQueue* queue = argument;
	// why: C3 makes scratch memory (tmem) only on the main thread; png's encoder may use it
	@pool_init(mem, 64 * 1024)
	{
		queue.work();
	};
	return 0;
}

<* Job `job`'s colour and grayscale PNG files; left unset when its texture can't be decoded (that icon is skipped). *>
fn void make_pngs(Allocator allocator, IconJob* job, uint max_side) @local
{
	Image? full = job.making == DRAWN_LADDER ? drawn_ladder(allocator, max_side) : decode_texture(allocator, job.archive, job.texture);
	if (catch full) return;
	defer full.free(allocator);
	Image small = scale_down(allocator, full, max_side);
	defer small.free(allocator);
	if (job.making == TINTED_BRONZE) tint_bronze(small);
	Image gray = grayscale(allocator, small);
	defer gray.free(allocator);
	job.color_png = png::encode_rgba(allocator, small.rgba, small.width, small.height);
	job.gray_png = png::encode_rgba(allocator, gray.rgba, gray.width, gray.height);
	job.has_pngs = true;
}

<*
 Extracts the item icons of scanned game `game_world` into `folder` (colour and grayscale PNGs, then the marker).
 Each is scaled down to at most `max_side` pixels (MAX_ICON_SIDE for the tab). Returns how many icons were written.
 `gpa` must be thread-safe (the workers allocate with it). Zig: extractItemIcons (no `fs` argument here).
*>
fn usz? extract_item_icons(Allocator gpa, World* game_world, String folder, uint max_side, Progress* progress)
{
	return extract_item_icons_on_threads(gpa, game_world, folder, max_side, progress, threads::target_thread_count());
}

<*
 `extract_item_icons` with at most `thread_count` threads (this one counted) instead of
 threads::target_thread_count(), so the tests can check that one thread and several write the same files. (Not in
 Zig, which always used targetThreadCount.)
*>
fn usz? extract_item_icons_on_threads(Allocator gpa, World* game_world, String folder, uint max_side, Progress* progress, usz thread_count)
{
	DynamicArenaAllocator arena;
	arena.init(gpa, 1024 * 1024);
	defer arena.free();
	List{IconJob} jobs;
	jobs.init(&arena);
	// why: Zig left the PNGs of later jobs unfreed when a write failed; here every job's are freed on every way out
	defer
	{
		foreach (&job : jobs)
		{
			if (!job.has_pngs) continue;
			alloc::free(gpa, job.color_png.ptr);
			alloc::free(gpa, job.gray_png.ptr);
		}
	}

	// the item icons: one texture per file
	String[]? listed = game_world.files.list_dir(&arena, ICON_FOLDER);
	if (catch failure = listed)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return GAME_FILES~;
	}
	foreach (name : listed)
	{
		if (!name.ends_with(ICON_FILE_SUFFIX)) continue;
		String rel = fs::join(&arena, ICON_FOLDER, name);
		zstd::Decompressed? unpacked = game_world.read_zs(&arena, rel);
		if (catch failure = unpacked)
		{
			if (failure == mem::OUT_OF_MEMORY) return failure~;
			continue;
		}
		char[] data = unpacked.data;
		if ((bntx::texture_count(data) ?? 0) == 0) continue;
		bntx::Texture? texture = bntx::texture_at(data, 0);
		if (catch texture) continue;
		String icon_name = name[:name.len - ICON_FILE_SUFFIX.len];
		jobs.push({ .name = icon_name, .archive = data, .texture = texture });
		if (icon_name == SILVER_SCALE_ICON) jobs.push({ .name = BRONZE_SCALE_ICON, .archive = data, .texture = texture, .making = TINTED_BRONZE });
	}
	// a game whose icons were found gets the Ladder's too (none is pushed for a game without: still INVALID_DATA)
	if (jobs.len() > 0) jobs.push({ .name = LADDER_ICON, .making = DRAWN_LADDER });

	// the songs, stones and medallions from the Common layout archive (244 MB unpacked, kept until the end)
	String[] layout_names = game_world.files.list_dir(&arena, LAYOUT_ARCHIVE_FOLDER) ?? (String[]){};
	foreach (name : layout_names)
	{
		if (!name.starts_with(COMMON_ARCHIVE_PREFIX) || !name.ends_with(ICON_FILE_SUFFIX)) continue;
		String rel = fs::join(&arena, LAYOUT_ARCHIVE_FOLDER, name);
		zstd::Decompressed? unpacked = game_world.read_zs(&arena, rel);
		if (catch failure = unpacked)
		{
			if (failure == mem::OUT_OF_MEMORY) return failure~;
			continue;
		}
		char[] data = unpacked.data;
		uint? count = bntx::texture_count(data);
		if (catch count) continue;
		for (uint index = 0; index < count; index++)
		{
			bntx::Texture? texture = bntx::texture_at(data, index);
			if (catch texture) continue;
			foreach (prefix : COMMON_ICON_PREFIXES)
			{
				if (((String)texture.name).starts_with(prefix)) jobs.push({ .name = (String)texture.name, .archive = data, .texture = texture });
			}
		}
		break;
	}
	if (jobs.len() == 0) return bytes::INVALID_DATA~;

	// decode on every core (never more threads than icons); the calling thread works too
	JobQueue queue = { .jobs = jobs.array_view(), .allocator = gpa, .max_side = max_side };
	usz used_thread_count = min(thread_count, (usz)jobs.len());
	Thread[] worker_threads = alloc::alloc_array(&arena, Thread, (sz)max(used_thread_count, (usz)1));
	usz started_count = 0;
	for (usz extra = 1; extra < used_thread_count; extra++)
	{
		// why carry on without it: a thread that can't start only makes the extraction slower
		if (catch worker_threads[started_count].create(&work_on_worker_thread, &queue)) break;
		started_count++;
	}
	queue.work();
	foreach (worker_thread : worker_threads[:started_count]) (void)worker_thread.join();

	if (catch fs::make_path(folder)) return CACHE_NOT_WRITABLE~;
	usz written = 0;
	foreach (&job : jobs)
	{
		if (!job.has_pngs) continue;
		// "/" as in Zig (not the native separator): Windows takes both
		String color_path = string::format(&arena, "%s/%s.png", folder, job.name);
		String gray_path = string::format(&arena, "%s/%s%s.png", folder, job.name, GRAY_SUFFIX);
		if (catch fs::write_atomic(color_path, job.color_png)) return CACHE_NOT_WRITABLE~;
		if (catch fs::write_atomic(gray_path, job.gray_png)) return CACHE_NOT_WRITABLE~;
		written++;
	}
	String marker = fs::join(&arena, folder, DONE_MARKER_NAME);
	if (catch fs::write_atomic(marker, FORMAT_VERSION)) return CACHE_NOT_WRITABLE~;
	progress.log("Checklist: %d item icons taken from the game (%d threads)", written, used_thread_count);
	return written;
}
