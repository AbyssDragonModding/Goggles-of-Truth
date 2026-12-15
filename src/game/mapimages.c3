// The in-game overlay's map pictures (the Map window, in development): the game's own area and dungeon maps, taken
// from the game by Scan Game and kept as PNG files in the randomizer's cache folder (cache/map_images next to the
// program), as game/itemicons keeps the item icons. The game's pictures are never shipped: each player's copy is made
// from their own game.
//
// Where they come from (UI/CustomTex/Map in the romfs):
// - Field/<Area>_<Child|Adult>_<NN>.bntx.zs: an area's map as the pause screen shows it (2000 x 1440, ASTC 5x5);
//   _00 is the area as it first is, _01 after a story event (MapCaptureInfo's GameDataName). The Mini_ copies (the
//   corner minimap's) are left out.
// - Dungeon/<Dungeon>_<Floor>[_StateNN]_Main.bntx.zs: one floor of a dungeon (2000 x 1440, ASTC 6x6), its rooms drawn
//   on a see-through ground; the State/Lv variants are the floor after a change (the water level, a broken floor):
//   the first of each floor is kept. The _Back, _Alpha and _Grad textures (the pause screen's backdrop and masks)
//   are left out: the overlay draws its own dark ground.
// Every picture is captured by the game from straight above, centred on the map's camera (game/mapcheckpositions has
// each map's camera and the world-to-picture transform).
//
// The decoding, scaling and PNG packing run on every CPU core (core/threads, AGENTS.md), one job per picture, each
// written into its own slot, so the files are the same whatever the thread count. A marker file says the folder is
// complete, so later scans don't extract again; FORMAT_VERSION changes when what is written changes (an older folder
// is extracted again at the next scan).
module goggles::game::mapimages;
import goggles::game::world;
import goggles::game::itemicons;
import goggles::formats::astc;
import goggles::formats::bntx;
import goggles::formats::png;
import goggles::formats::zstd;
import goggles::core::bytes;
import goggles::core::fs;
import goggles::core::threads;
import goggles::core::progress;
import std::thread, std::atomic::types, std::collections::list;

<* The cache folder's subfolder for the maps. *>
const String[2] CACHE_FOLDER_PARTS = { "cache", "map_images" };
<* Written last; holds FORMAT_VERSION. *>
const String DONE_MARKER_NAME = "extracted.txt";
<* "1": the first maps (0.9.x, in development). *>
const String FORMAT_VERSION = "1";
<*
 The longest side a map is kept at. The game's are 2000 x 1440; the overlay shows a map at a few hundred pixels, and
 a 1024-wide copy is 3 MB as a texture (only the shown map is loaded).
*>
const uint MAX_MAP_SIDE = 1024;

const String FIELD_MAP_FOLDER @local = "UI/CustomTex/Map/Field";
const String DUNGEON_MAP_FOLDER @local = "UI/CustomTex/Map/Dungeon";
const String MAP_FILE_SUFFIX @local = ".bntx.zs";
<* The corner minimap's copies of the field maps. *>
const String MINIMAP_PREFIX @local = "Mini_";
<* A dungeon floor's rooms (the other layers are the pause screen's backdrop and masks). *>
const String DUNGEON_FLOOR_SUFFIX @local = "_Main";

<*
 The cache file name of a dungeon floor's map: "<Dungeon>_<Floor>" (InsideTheDekuTree_1F). A field map keeps its
 texture's name (HyruleField_Child_00).
*>
fn String dungeon_floor_image_name(Allocator allocator, String dungeon, String floor) => string::format(allocator, "%s_%s", dungeon, floor);

<* The map cache folder of the randomizer in `app_dir`. In `allocator`. *>
fn String cache_folder(Allocator allocator, String app_dir)
{
	return fs::join(allocator, app_dir, CACHE_FOLDER_PARTS[0], CACHE_FOLDER_PARTS[1]);
}

<* True when `folder` holds a complete extraction of this format. *>
fn bool maps_ready(String folder) => @pool()
{
	char[]? text = fs::read_all(tmem, fs::join(tmem, folder, DONE_MARKER_NAME));
	if (catch text) return false;
	return ((String)text).trim(" \r\n") == FORMAT_VERSION;
}

// ----------------------------------------------------------------------------------------------- the pictures

<*
 Texture `texture` of BNTX file `data` (ASTC of any 2D footprint, level 0) as RGBA, with the texture's channel mapping
 applied. bytes::INVALID_DATA when the texture isn't ASTC, is empty, or a block lies past the end of `data`. The pixels
 are allocated with `allocator`. (itemicons::decode_texture reads only ASTC 4x4, as the icons are.)
*>
fn itemicons::Image? decode_astc_texture(Allocator allocator, char[] data, bntx::Texture texture)
{
	uint[2] footprint;
	if (!bntx::astc_footprint(texture.format, &footprint)) return bytes::INVALID_DATA~;
	if (texture.width == 0 || texture.height == 0) return bytes::INVALID_DATA~;
	uint footprint_width = footprint[0];
	uint footprint_height = footprint[1];
	uint blocks_wide = (texture.width + footprint_width - 1) / footprint_width;
	uint blocks_high = (texture.height + footprint_height - 1) / footprint_height;
	char[] rgba = alloc::alloc_array(allocator, char, (sz)texture.width * texture.height * 4);
	defer catch alloc::free(allocator, rgba.ptr);
	astc::Rgba[astc::MAX_FOOTPRINT_TEXELS] texels;
	for (uint block_y = 0; block_y < blocks_high; block_y++)
	{
		for (uint block_x = 0; block_x < blocks_wide; block_x++)
		{
			usz offset = texture.data_offset + bntx::block_linear_offset(block_x, block_y, blocks_wide, texture.block_height_gobs);
			if (offset + astc::BLOCK_SIZE > data.len) return bytes::INVALID_DATA~;
			astc::decode_block_of_footprint((char[astc::BLOCK_SIZE]*)&data[offset], footprint_width, footprint_height, texels[..]);
			for (uint texel_y = 0; texel_y < footprint_height; texel_y++)
			{
				uint y = block_y * footprint_height + texel_y;
				if (y >= texture.height) break;
				for (uint texel_x = 0; texel_x < footprint_width; texel_x++)
				{
					uint x = block_x * footprint_width + texel_x;
					if (x >= texture.width) break;
					astc::Rgba texel = texels[texel_y * footprint_width + texel_x];
					char[4] stored = { texel.r, texel.g, texel.b, texel.a };
					usz at = ((usz)y * texture.width + x) * 4;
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

// ----------------------------------------------------------------------------------------- choosing the maps

<*
 The cache name of map texture file `file_name` of folder `folder` (FIELD_MAP_FOLDER or DUNGEON_MAP_FOLDER), or an
 empty String when the overlay doesn't use it (a minimap, a dungeon's backdrop or mask). `taken_floors` holds the
 dungeon floors already chosen, so only the first state of a floor is kept (file names come sorted). In `allocator`.
*>
fn String chosen_image_name(Allocator allocator, String folder, String file_name, List{String}* taken_floors)
{
	if (!file_name.ends_with(MAP_FILE_SUFFIX)) return "";
	String stem = file_name[:file_name.len - MAP_FILE_SUFFIX.len];
	if (folder == FIELD_MAP_FOLDER)
	{
		if (stem.starts_with(MINIMAP_PREFIX)) return "";
		return stem.copy(allocator);
	}
	if (!stem.ends_with(DUNGEON_FLOOR_SUFFIX)) return "";
	// <Dungeon>_<Floor>[_StateNN|_LvN...]_Main: the dungeon and the floor are the first two parts
	String[] parts = stem.split(allocator, "_");
	if (parts.len < 3) return "";
	String name = dungeon_floor_image_name(allocator, parts[0], parts[1]);
	foreach (taken : *taken_floors)
	{
		if (taken == name) return "";
	}
	taken_floors.push(name);
	return name;
}

// ---------------------------------------------------------------------------------------------- the extraction

<* One map to make: its texture in its (unpacked) file, and the PNG made from it. *>
struct MapJob @local
{
	String name;
	char[] archive;
	bntx::Texture texture;
	<* set (allocated with the queue's allocator) when the texture could be decoded *>
	bool has_png;
	char[] png;
}

<* The jobs, shared by the worker threads; each takes the next job by `next_job`. *>
struct MapJobQueue @local
{
	MapJob[] jobs;
	Atomic{usz} next_job;
	<* thread-safe (the heap): each worker allocates its own pictures *>
	Allocator allocator;
	uint max_side;
}

<* Takes the next job no thread has taken, until none is left. *>
fn void MapJobQueue.work(&self)
{
	while (true)
	{
		// relaxed: each job is written by one thread, read after the threads are joined
		usz index = self.next_job.add(1, RELAXED);
		if (index >= self.jobs.len) return;
		make_png(self.allocator, &self.jobs[index], self.max_side);
	}
}

<* A started thread's body. *>
fn int work_on_worker_thread(void* argument) @local
{
	MapJobQueue* queue = argument;
	// why: C3 makes scratch memory (tmem) only on the main thread; png's encoder may use it
	@pool_init(mem, 64 * 1024)
	{
		queue.work();
	};
	return 0;
}

<* Job `job`'s PNG file; left unset when its texture can't be decoded (that map is skipped). *>
fn void make_png(Allocator allocator, MapJob* job, uint max_side) @local
{
	itemicons::Image? full = decode_astc_texture(allocator, job.archive, job.texture);
	if (catch full) return;
	defer full.free(allocator);
	itemicons::Image small = itemicons::scale_down(allocator, full, max_side);
	defer small.free(allocator);
	job.png = png::encode_rgba(allocator, small.rgba, small.width, small.height);
	job.has_png = true;
}

<*
 Extracts the area and dungeon maps of scanned game `game_world` into `folder` (one PNG each, then the marker), each
 scaled down to at most `max_side` pixels (MAX_MAP_SIDE for the overlay). Returns how many maps were written.
 `gpa` must be thread-safe (the workers allocate with it). itemicons::GAME_FILES when the map folders can't be listed,
 bytes::INVALID_DATA when no map was found, itemicons::CACHE_NOT_WRITABLE when the folder can't be written.
*>
fn usz? extract_map_images(Allocator gpa, World* game_world, String folder, uint max_side, Progress* progress)
{
	return extract_map_images_on_threads(gpa, game_world, folder, max_side, progress, threads::target_thread_count());
}

<* `extract_map_images` with at most `thread_count` threads (this one counted), so tests can compare thread counts. *>
fn usz? extract_map_images_on_threads(Allocator gpa, World* game_world, String folder, uint max_side, Progress* progress, usz thread_count)
{
	DynamicArenaAllocator arena;
	arena.init(gpa, 1024 * 1024);
	defer arena.free();
	List{MapJob} jobs;
	jobs.init(&arena);
	defer
	{
		foreach (&job : jobs)
		{
			if (job.has_png) alloc::free(gpa, job.png.ptr);
		}
	}

	List{String} taken_floors;
	taken_floors.init(&arena);
	String[2] map_folders = { FIELD_MAP_FOLDER, DUNGEON_MAP_FOLDER };
	foreach (map_folder : map_folders)
	{
		String[]? listed = game_world.files.list_dir(&arena, map_folder);
		if (catch failure = listed)
		{
			if (failure == mem::OUT_OF_MEMORY) return failure~;
			return itemicons::GAME_FILES~;
		}
		foreach (file_name : listed)
		{
			String image_name = chosen_image_name(&arena, map_folder, file_name, &taken_floors);
			if (image_name.len == 0) continue;
			zstd::Decompressed? unpacked = game_world.read_zs(&arena, fs::join(&arena, map_folder, file_name));
			if (catch failure = unpacked)
			{
				if (failure == mem::OUT_OF_MEMORY) return failure~;
				continue;
			}
			if ((bntx::texture_count(unpacked.data) ?? 0) == 0) continue;
			bntx::Texture? texture = bntx::texture_at(unpacked.data, 0);
			if (catch texture) continue;
			jobs.push({ .name = image_name, .archive = unpacked.data, .texture = texture });
		}
	}
	if (jobs.len() == 0) return bytes::INVALID_DATA~;

	// decode on every core (never more threads than maps); the calling thread works too
	MapJobQueue queue = { .jobs = jobs.array_view(), .allocator = gpa, .max_side = max_side };
	usz used_thread_count = max(min(thread_count, (usz)jobs.len()), (usz)1);
	Thread[] worker_threads = alloc::alloc_array(&arena, Thread, (sz)used_thread_count);
	usz started_count = 0;
	for (usz extra = 1; extra < used_thread_count; extra++)
	{
		// why carry on without it: a thread that can't start only makes the extraction slower
		if (catch worker_threads[started_count].create(&work_on_worker_thread, &queue)) break;
		started_count++;
	}
	queue.work();
	foreach (worker_thread : worker_threads[:started_count]) (void)worker_thread.join();

	if (catch fs::make_path(folder)) return itemicons::CACHE_NOT_WRITABLE~;
	usz written = 0;
	foreach (&job : jobs)
	{
		if (!job.has_png) continue;
		String path = string::format(&arena, "%s/%s.png", folder, job.name);
		if (catch fs::write_atomic(path, job.png)) return itemicons::CACHE_NOT_WRITABLE~;
		written++;
	}
	if (catch fs::write_atomic(fs::join(&arena, folder, DONE_MARKER_NAME), FORMAT_VERSION)) return itemicons::CACHE_NOT_WRITABLE~;
	progress.log("Map: %d maps taken from the game (%d threads)", written, used_thread_count);
	return written;
}
