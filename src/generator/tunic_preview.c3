// The tunic previews of the window's Cosmetics page: resting the cursor on a tunic's color swatch, or choosing its
// color in the color picker, shows the texture that color changes, blended in by the chosen Blend Mode as a seed
// would get it. Translated from src/generator/tunic_preview.zig (Zig reference 0.8.9).
//
// What is shown. Each tunic color changes one texture of the adult tunic (TUNIC_PREVIEWS, one tile each): its
// Leather (the vest and cap), its Cloth (the Kokiri cloth tile, or the Goron cloth with its gold Threading on it:
// both Goron colors show that one), its Threading or its Linens (tile_index_of_option). A tile is the whole texture
// (its UV layout), made smaller. The recolor is the generator's own (tunic_colors::recolor_picture): the same parts,
// fabric shares and blend, with every color the texture holds.
//
// Cost and caching (AGENTS.md). Reading and decoding the textures takes a moment (about 15 million texels of ASTC
// in all), so `PreviewPictures.load` does it once, on several threads (about 75% of the cores, one texture each),
// and keeps each texture halved down to about TILE_SIZE: blending a tile afterwards takes well under a millisecond.
// The window keeps the loaded pictures until the game it points at changes.
//
// The decoding and halving are integer math and the blend is tunic_colors' f32 math, so the tiles are the Zig
// code's byte for byte, whatever the thread count (each texture is one job, its result kept in the job's own slot).
module goggles::generator::tunic_preview;
import goggles::generator::tunic_colors;
import goggles::settings::cosmetics;
import goggles::game::gamefiles;
import goggles::formats::zstd;
import goggles::formats::bc1;
import goggles::core::threads;
import goggles::core::progress;
import std::thread, std::atomic::types;

<*
 A tile's picture is halved until halving again would make it smaller than this (so its larger side is from
 TILE_SIZE to just under twice it).
*>
const usz TILE_SIZE = 256;

<* One tile of a preview: a tunic texture and the parts it holds. *>
struct PreviewTile
{
	<* one of tunic_colors::TUNIC_TEXTURES' files *>
	String file;
	String label;
}

<* One tunic's preview: what the swatches of its Cosmetics row show. *>
struct TunicPreview
{
	<* the cosmetics::COLOR_ROW_SPECS id of the tunic's row *>
	String row_id;
	String title;
	PreviewTile[] tiles;
}

const usz MAX_TILES = 4;

const TunicPreview[3] TUNIC_PREVIEWS = {
	{ .row_id = "kokiri_tunic", .title = "Kokiri Tunic", .tiles = {
		{ .file = "Tex/Mt_Vest_Player_Adult_Alb.bntx.zs", .label = "Leather" },
		{ .file = "Tex/Angin_Tile_A_Alb.bntx.zs", .label = "Cloth" },
		{ .file = "Tex/Mt_Angin_Acs_Player_Adult_Alb.bntx.zs", .label = "Threading" },
		{ .file = "Tex/Mt_Inner_Player_Adult_Alb.bntx.zs", .label = "Linens" },
	} },
	{ .row_id = "goron_tunic", .title = "Goron Tunic", .tiles = {
		{ .file = "Tex/Mt_Vest_Armor_Adult_Goron_Alb.bntx.zs", .label = "Leather" },
		// why one tile for two parts: the red cloth and its gold trim are one texture
		{ .file = "Tex/Mt_Angin_Armor_Adult_Goron_Alb.bntx.zs", .label = "Cloth and Threading" },
		{ .file = "Tex/Mt_Inner_Armor_Adult_Goron_Alb.bntx.zs", .label = "Linens" },
	} },
	{ .row_id = "zora_tunic", .title = "Zora Tunic", .tiles = {
		{ .file = "Tex/Mt_Vest_Armor_Adult_Zora_Alb.bntx.zs", .label = "Leather" },
		{ .file = "Tex/Mt_Angin_Armor_Adult_Zora_Alb.bntx.zs", .label = "Cloth" },
		{ .file = "Tex/Mt_Angin_Acs_Armor_Adult_Zora_Alb.bntx.zs", .label = "Threading" },
		{ .file = "Tex/Mt_Inner_Armor_Adult_Zora_Alb.bntx.zs", .label = "Linens" },
	} },
};
// Zig checked at compile time that no preview has more than MAX_TILES tiles, that every row id names a color row and
// that every tile's file is in tunic_colors::TUNIC_TEXTURES; here test/generator/tunic_preview_test.c3 checks it.

<* `file` isn't one of tunic_colors::TUNIC_TEXTURES' files (Zig: a compile error). *>
excuse NOT_A_TUNIC_TEXTURE;
<* the color option isn't a tunic's (Zig: previewIndexOfOption's null) *>
excuse NO_PREVIEW;
<* no tile of the preview shows the color option (Zig: tileIndexOfOption's null) *>
excuse NO_TILE;

<* The tunic_colors::TUNIC_TEXTURES entry of `file`. Zig: tunicTextureOfFile (comptime there). *>
fn TunicTexture*? tunic_texture_of_file(String file)
{
	foreach (&tunic : tunic_colors::TUNIC_TEXTURES)
	{
		if (tunic.file == file) return tunic;
	}
	return NOT_A_TUNIC_TEXTURE~;
}

<*
 The index into TUNIC_PREVIEWS of the preview whose row holds color option `key`; NO_PREVIEW for a color that isn't
 a tunic's. Zig: previewIndexOfOption.
*>
fn usz? preview_index_of_option(ColorOptionKey key)
{
	String row_id = cosmetics::color_option_spec(key).row_id;
	// "" is Zig's null row id: a row of its own, never a tunic's
	if (row_id.len == 0) return NO_PREVIEW~;
	foreach (usz preview_index, preview : TUNIC_PREVIEWS)
	{
		if (preview.row_id == row_id) return preview_index;
	}
	return NO_PREVIEW~;
}

<* The tile of preview `preview_index` whose texture color option `key` changes; NO_TILE when none does. Zig: tileIndexOfOption. *>
fn usz? tile_index_of_option(usz preview_index, ColorOptionKey key)
{
	for (usz tile_index = 0; tile_index < TUNIC_PREVIEWS[preview_index].tiles.len; tile_index++)
	{
		foreach (part : tunic_texture_of_tile(preview_index, tile_index).parts)
		{
			if (part.option == key) return tile_index;
		}
	}
	return NO_TILE~;
}

<* The tunic_colors::TUNIC_TEXTURES entry of a tile. Zig: tunicTextureOfTile. *>
fn TunicTexture* tunic_texture_of_tile(usz preview_index, usz tile_index)
{
	// why `!!`: every tile's file is a tunic texture (the tests check it), as Zig's compile-time check made sure
	return tunic_texture_of_file(TUNIC_PREVIEWS[preview_index].tiles[tile_index].file)!!;
}

<* A tile ready to show: tightly packed RGBA8 (straight alpha), row by row. *>
struct RgbaTile
{
	char[] pixels;
	usz width;
	usz height;
}

<* the window's game path isn't a game (or none is chosen yet) *>
excuse NO_GAME;
<* the game's texture dictionary (Pack/ZsDic.pack.zs) couldn't be read *>
excuse UNREADABLE;
<* the tile's texture couldn't be read (Zig: blendedTile's null) *>
excuse NO_PICTURE;

<*
 Every preview's textures, decoded and made small (see the file's comment). A tile whose texture couldn't be read has
 no picture (`has_picture` false). Zig: PreviewPictures, whose `?Picture` is `has_picture` + `pictures` here.
 Kept in place: never copy one after `init` or `load` (its pictures live in its own arena).
*>
struct PreviewPictures
{
	DynamicArenaAllocator arena;
	bool[MAX_TILES][TUNIC_PREVIEWS.len] has_picture;
	Picture[MAX_TILES][TUNIC_PREVIEWS.len] pictures;
}

<* No pictures yet, the arena over `gpa`. Free with `free`. *>
fn void PreviewPictures.init(&self, Allocator gpa)
{
	*self = {};
	self.arena.init(gpa, 1024 * 1024);
}

<*
 Reads, decodes and shrinks every preview texture of the game at `game_path` (an extracted romfs folder or a
 .nup), on several threads (threads::target_thread_count()). Slow (about a second): call it off the window's thread.
 On success free it with `free`; on a fault (NO_GAME, UNREADABLE, mem::OUT_OF_MEMORY) nothing is left to free.
 Zig: PreviewPictures.load (no `fs` argument here).
*>
fn void? PreviewPictures.load(&self, Allocator gpa, String game_path)
{
	return self.load_on_threads(gpa, game_path, threads::target_thread_count());
}

<*
 `load` with at most `thread_count` threads (this one counted; 0 counts as 1) instead of
 threads::target_thread_count(). Kept apart so the tests can check that one thread and several give the same
 pictures. (Not in Zig, which always used targetThreadCount.)
*>
fn void? PreviewPictures.load_on_threads(&self, Allocator gpa, String game_path, usz thread_count)
{
	Progress silent = progress::silent();
	GameFiles*? opened = gamefiles::open(gpa, game_path, &silent);
	if (catch failure = opened)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return NO_GAME~;
	}
	GameFiles* files = opened;
	defer files.free();
	char[]? read_pack = files.read(gpa, "Pack/ZsDic.pack.zs");
	if (catch failure = read_pack)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return UNREADABLE~;
	}
	char[] dictionary_pack = read_pack;
	defer alloc::free(gpa, dictionary_pack.ptr);
	zstd::Context decompressor;
	if (catch failure = decompressor.init(gpa, dictionary_pack))
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return UNREADABLE~;
	}
	defer decompressor.free();

	self.init(gpa);
	defer catch self.free();

	// reading and unpacking one file at a time (the .nup reader and the decompressor are not shared between
	// threads); decoding, the slow part, on several threads
	DecodeJob[TUNIC_PREVIEWS.len * MAX_TILES] jobs;
	usz job_count = 0;
	defer
	{
		foreach (&job : jobs[:job_count]) job.arena.free();
	}
	foreach (usz preview_index, preview : TUNIC_PREVIEWS)
	{
		foreach (usz tile_index, tile : preview.tiles)
		{
			DecodeJob* job = &jobs[job_count];
			*job = { .preview_index = preview_index, .tile_index = tile_index };
			job.arena.init(mem, 4 * 1024 * 1024);
			char[]? raw = files.read(&job.arena, tile.file);
			if (catch failure = raw)
			{
				job.arena.free();
				if (failure == mem::OUT_OF_MEMORY) return failure~;
				// a missing texture leaves its tile empty
				continue;
			}
			zstd::Decompressed? unpacked = decompressor.decompress(&job.arena, raw);
			if (catch failure = unpacked)
			{
				job.arena.free();
				if (failure == mem::OUT_OF_MEMORY) return failure~;
				continue;
			}
			job.bntx_data = unpacked.data;
			job_count++;
		}
	}

	DecodeQueue queue = { .jobs = jobs[:job_count] };
	usz wanted_thread_count = min(thread_count, job_count);
	// this thread works too, so one fewer is started (Zig: `-| 1`)
	usz extra_thread_count = wanted_thread_count > 0 ? wanted_thread_count - 1 : 0;
	Thread[jobs.len] worker_threads;
	usz started_count = 0;
	while (started_count < extra_thread_count)
	{
		// a thread the system won't start is left out: the threads already running (and this one) do its share
		if (catch worker_threads[started_count].create(&decode_on_worker_thread, &queue)) break;
		started_count++;
	}
	queue.work();
	foreach (worker_thread : worker_threads[:started_count]) (void)worker_thread.join();

	foreach (&job : jobs[:job_count])
	{
		if (!job.has_small) continue;
		self.pictures[job.preview_index][job.tile_index] = copy_picture(&self.arena, job.small);
		self.has_picture[job.preview_index][job.tile_index] = true;
	}
}

<* Zig: PreviewPictures.deinit. *>
fn void PreviewPictures.free(&self)
{
	self.arena.free();
}

<*
 Tile `tile_index` of preview `preview_index` with `chosen_cosmetics`' colors blended in by its tunic blend mode, as
 the seed would get it (a part keeping the game's color is left as it is). NO_PICTURE when that texture couldn't be
 read. The pixels are allocated with `allocator` (free with `alloc::free(allocator, tile.pixels.ptr)`).
 Zig: PreviewPictures.blendedTile.
*>
fn RgbaTile? PreviewPictures.blended_tile(&self, Allocator allocator, usz preview_index, usz tile_index, Cosmetics* chosen_cosmetics)
{
	if (!self.has_picture[preview_index][tile_index]) return NO_PICTURE~;
	Picture original = self.pictures[preview_index][tile_index];
	TunicTexture* tunic = tunic_texture_of_tile(preview_index, tile_index);
	Picture recolored = copy_picture(allocator, original);
	defer free_picture(allocator, recolored);
	ChosenPartColors chosen_colors;
	foreach (part_index, part : tunic.parts)
	{
		if (try chosen = chosen_cosmetics.chosen_color(part.option)) chosen_colors[part_index] = { .is_chosen = true, .color = chosen };
	}
	tunic_colors::recolor_picture(recolored, tunic, chosen_colors, chosen_cosmetics.tunic_blend_mode);
	return rgba_of_picture(allocator, recolored);
}

<* One texture's decoding, on a worker thread. Zig: DecodeJob (`small: ?Picture` is `has_small` + `small`). *>
struct DecodeJob @local
{
	usz preview_index;
	usz tile_index;
	<* the job's own memory (an arena over the thread-safe heap, so threads never share an arena's state) *>
	DynamicArenaAllocator arena;
	<* the unpacked BNTX file *>
	char[] bntx_data;
	<* the decoded picture halved down to about TILE_SIZE; has_small false when the texture isn't laid out as expected *>
	bool has_small;
	Picture small;
}

<* Zig: DecodeQueue. *>
struct DecodeQueue @local
{
	DecodeJob[] jobs;
	<* the next job no thread has taken *>
	Atomic{usz} next_job;
}

<* Takes the next job no thread has taken, until none is left. Zig: DecodeQueue.work. *>
fn void DecodeQueue.work(&self)
{
	while (true)
	{
		// relaxed (Zig's .monotonic): each job is written by one thread, read after the threads are joined
		usz job_index = self.next_job.add(1, RELAXED);
		if (job_index >= self.jobs.len) return;
		DecodeJob* job = &self.jobs[job_index];
		Picture? small = decoded_small(&job.arena, job.bntx_data);
		if (catch small) continue;
		job.small = small;
		job.has_small = true;
	}
}

<* A started thread's body. *>
fn int decode_on_worker_thread(void* argument) @local
{
	DecodeQueue* queue = argument;
	// why: C3 makes scratch memory (tmem) only on the main thread; nothing here uses it today, but a callee may
	@pool_init(mem, 64 * 1024)
	{
		queue.work();
	};
	return 0;
}

<* BNTX file `bntx_data` decoded and halved until halving again would go under TILE_SIZE. Zig: decodedSmall. *>
fn Picture? decoded_small(Allocator allocator, char[] bntx_data) @local
{
	Picture picture = tunic_colors::decode_level_zero(allocator, bntx_data)!;
	while (max(picture.width, picture.height) / 2 >= TILE_SIZE) picture = picture.halved(allocator);
	return picture;
}

<* A copy of `picture` with its own texels (and transparency and alpha, when it has them). Zig: copyPicture. *>
fn Picture copy_picture(Allocator allocator, Picture picture) @local
{
	Picture copy = picture;
	copy.texels = alloc::alloc_array(allocator, Rgb8, picture.texels.len);
	copy.texels[..] = picture.texels[..];
	if (picture.has_transparency)
	{
		copy.transparent = alloc::alloc_array(allocator, bool, picture.transparent.len);
		copy.transparent[..] = picture.transparent[..];
	}
	if (picture.has_alpha)
	{
		copy.alpha = alloc::alloc_array(allocator, char, picture.alpha.len);
		copy.alpha[..] = picture.alpha[..];
	}
	return copy;
}

<* Frees what copy_picture allocated. Zig: freePicture. *>
fn void free_picture(Allocator allocator, Picture picture) @local
{
	alloc::free(allocator, picture.texels.ptr);
	if (picture.has_transparency) alloc::free(allocator, picture.transparent.ptr);
	if (picture.has_alpha) alloc::free(allocator, picture.alpha.ptr);
}

<*
 `picture` as RGBA8: a see-through texel has alpha 0, a texel with an alpha value keeps it, the rest are opaque.
 Zig: rgbaOfPicture.
*>
fn RgbaTile rgba_of_picture(Allocator allocator, Picture picture) @local
{
	char[] pixels = alloc::alloc_array(allocator, char, picture.texels.len * 4);
	foreach (usz texel_index, texel : picture.texels)
	{
		pixels[texel_index * 4:3] = texel[..];
		char alpha = 255;
		if (picture.is_transparent(texel_index))
		{
			alpha = 0;
		}
		else if (picture.has_alpha)
		{
			alpha = picture.alpha[texel_index];
		}
		pixels[texel_index * 4 + 3] = alpha;
	}
	return { .pixels = pixels, .width = picture.width, .height = picture.height };
}
