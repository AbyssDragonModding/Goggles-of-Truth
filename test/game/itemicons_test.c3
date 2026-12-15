// Tests for goggles::game::itemicons (src/game/itemicons.c3).
//
// The first two are itemicons.zig's own tests. Then decode_texture on a hand-made texture (channel mapping and the
// invalid cases), the cache folder and the marker, and finally the extraction from the real game compared with what a
// throwaway program built from the frozen itemicons.zig (release 0.8.9, Zig 0.17.1, ReleaseFast) wrote: the SHA-256
// of the folder's listing (each file's name and SHA-256, in byte order), for the extracted romfs and the .nup, on one
// thread and on several, at the tab's size and at 64 pixels. Every folder is a fresh one under the system's temporary
// folder; the game tests return early when the game is missing.
module goggles::tests::game::itemicons;
import goggles::game::itemicons;
import goggles::generator::bronze_scale, goggles::generator::tunic_colors;
import goggles::game::world;
import goggles::formats::astc;
import goggles::formats::bntx;
import goggles::core::bytes;
import goggles::core::fs;
import goggles::core::hash;
import goggles::core::progress;
import goggles::core::threads;
import std::io, std::time;

const String GAME_PACKAGE = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of TIme.nup";
const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";

<* The Zig program's folders: SHA-256 of folder_listing (313 files: 156 icons in colour and gray, and the marker). *>
const String ZIG_LISTING_DIGEST_AT_128 = "60ff255506341312d69978b19fd8bb6bb4a8f627986f3fee83585e0845d748be";
const String ZIG_LISTING_DIGEST_AT_64 = "9f32fdf81a3d3b00bb1214d6e341509b44438a04b77204ce47f1062cecc100e3";

<* Byte-by-byte equality (C3's `==` on char[] compares the pointers). *>
fn bool same_bytes(char[] first, char[] second) @local => (String)first == (String)second;

<* A new empty folder under the system's temporary folder, allocated in scratch memory. *>
fn String make_scratch_folder(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String folder = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_itemicons_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(folder)!!;
	fs::make_path(folder)!!;
	return folder;
}

// ------------------------------------------------------------------------------------ itemicons.zig's tests

fn void scaling_down_averages_by_alpha_and_keeps_small_pictures_as_they_are() @test
{
	// 2 x 2: two opaque red pixels and two transparent black ones -> one pixel, red at half alpha
	char[16] pixels = { 255, 0, 0, 255, 0, 0, 0, 0, 255, 0, 0, 255, 0, 0, 0, 0 };
	Image image = { .width = 2, .height = 2, .rgba = &pixels };
	Image small = itemicons::scale_down(mem, image, 1);
	defer small.free(mem);
	assert(small.width == 1);
	assert(same_bytes(small.rgba, (char[]){ 255, 0, 0, 127 }));
	Image same = itemicons::scale_down(mem, image, 4);
	defer same.free(mem);
	assert(same_bytes(same.rgba, &pixels));
	assert(same.rgba.ptr != image.rgba.ptr);
}

fn void grayscale_keeps_alpha() @test
{
	char[4] pixels = { 255, 0, 0, 77 };
	Image gray = itemicons::grayscale(mem, { .width = 1, .height = 1, .rgba = &pixels });
	defer gray.free(mem);
	assert(same_bytes(gray.rgba, (char[]){ 76, 76, 76, 77 }));
}

// ------------------------------------------------------------------------------------ more cases

fn void scaling_down_a_wide_picture_keeps_its_shape_and_a_clear_area_stays_clear() @test
{
	// 8 x 2, left half clear, right half opaque (10, 20, 30) -> 4 x 1
	char[8 * 2 * 4] pixels;
	for (usz y = 0; y < 2; y++)
	{
		for (usz x = 4; x < 8; x++)
		{
			usz at = (y * 8 + x) * 4;
			pixels[at] = 10;
			pixels[at + 1] = 20;
			pixels[at + 2] = 30;
			pixels[at + 3] = 255;
		}
	}
	Image small = itemicons::scale_down(mem, { .width = 8, .height = 2, .rgba = &pixels }, 4);
	defer small.free(mem);
	assert(small.width == 4 && small.height == 1);
	assert(same_bytes(small.rgba, (char[]){ 0, 0, 0, 0, 0, 0, 0, 0, 10, 20, 30, 255, 10, 20, 30, 255 }));
}

<* A one-block ASTC 4x4 texture of `width` x `height` (at most 4), its block at offset 0 of the data. *>
fn bntx::Texture one_block_texture(uint width, uint height, char[4] channel_sources) @local
{
	return {
		.name = "Test",
		.format = bntx::FORMAT_ASTC_4X4_TYPE << 8,
		.width = width,
		.height = height,
		.block_height_gobs = 1,
		.mip_count = 1,
		.data_offset = 0,
		.data_size = astc::BLOCK_SIZE,
		.channel_sources = channel_sources,
	};
}

fn void decoding_a_texture_applies_its_channel_mapping_and_crops_to_its_size() @test
{
	char[astc::BLOCK_SIZE] block = astc::solid_block({ .r = 10, .g = 20, .b = 30, .a = 40 });
	Image plain = itemicons::decode_texture(mem, &block, one_block_texture(3, 2, bntx::DEFAULT_CHANNEL_SOURCES))!!;
	defer plain.free(mem);
	assert(plain.width == 3 && plain.height == 2 && plain.rgba.len == 3 * 2 * 4);
	for (usz at = 0; at < plain.rgba.len; at += 4) assert(same_bytes(plain.rgba[at:4], (char[]){ 10, 20, 30, 40 }));
	// the white song icons' mapping (R repeated), then zero, one, the stored blue and an unknown source (own channel)
	Image repeated = itemicons::decode_texture(mem, &block, one_block_texture(1, 1, { 2, 2, 2, 5 }))!!;
	defer repeated.free(mem);
	assert(same_bytes(repeated.rgba, (char[]){ 10, 10, 10, 40 }));
	Image mixed = itemicons::decode_texture(mem, &block, one_block_texture(1, 1, { 0, 1, 4, 9 }))!!;
	defer mixed.free(mem);
	assert(same_bytes(mixed.rgba, (char[]){ 0, 255, 30, 40 }));
}

fn void decoding_refuses_other_formats_empty_textures_and_blocks_past_the_end() @test
{
	char[astc::BLOCK_SIZE] block = astc::solid_block({ .r = 1, .g = 2, .b = 3, .a = 4 });
	bntx::Texture other_format = one_block_texture(4, 4, bntx::DEFAULT_CHANNEL_SOURCES);
	other_format.format = bntx::FORMAT_BC3_SRGB;
	assert(@catch(itemicons::decode_texture(mem, &block, other_format)) == bytes::INVALID_DATA);
	assert(@catch(itemicons::decode_texture(mem, &block, one_block_texture(0, 4, bntx::DEFAULT_CHANNEL_SOURCES))) == bytes::INVALID_DATA);
	assert(@catch(itemicons::decode_texture(mem, &block, one_block_texture(4, 0, bntx::DEFAULT_CHANNEL_SOURCES))) == bytes::INVALID_DATA);
	assert(@catch(itemicons::decode_texture(mem, block[:15], one_block_texture(4, 4, bntx::DEFAULT_CHANNEL_SOURCES))) == bytes::INVALID_DATA);
}

fn void the_cache_folder_and_the_marker() @test => @pool()
{
	assert(itemicons::cache_folder(tmem, "app") == fs::join(tmem, "app", "cache", "item_icons"));
	String folder = make_scratch_folder("marker");
	defer (void)fs::delete_tree(folder);
	assert(!itemicons::icons_ready(folder));
	String marker = fs::join(tmem, folder, itemicons::DONE_MARKER_NAME);
	fs::write_all(marker, " 3\r\n")!!;
	assert(itemicons::icons_ready(folder));
	fs::write_all(marker, "2")!!;
	assert(!itemicons::icons_ready(folder));
	assert(!itemicons::icons_ready(fs::join(tmem, folder, "missing")));
}

// ------------------------------------------------------------------------------------ the real game

<*
 "name sha256\n" for every file of `folder` in byte order, hashed with SHA-256, as lowercase hex (in scratch). Only
 what Zig wrote: the made icons (itemicons::MADE_ICON_NAMES, 0.9.0) are left out, and the marker is listed with
 Zig's FORMAT_VERSION ("2") once it is checked to hold this one.
*>
fn String folder_listing_digest(String folder) @local
{
	String[] names = fs::list_dir_sorted(tmem, folder)!!;
	DString listing;
	listing.init(tmem);
	foreach (name : names)
	{
		if (is_made_icon_file(name)) continue;
		char[] contents = fs::read_all(tmem, fs::join(tmem, folder, name))!!;
		if (name == itemicons::DONE_MARKER_NAME)
		{
			assert((String)contents == itemicons::FORMAT_VERSION);
			contents = "2";
		}
		char[64] file_digest = hash::hex_lower(hash::sha256_digest(contents));
		listing.appendf("%s %s\n", name, (String)&file_digest);
	}
	char[64] listing_digest = hash::hex_lower(hash::sha256_digest(listing.str_view()));
	return ((String)&listing_digest).copy(tmem);
}

<* The progress lines the extraction writes (one, at the end), kept in scratch memory. *>
struct CapturedLines @local
{
	DString text;
}

fn void capture_line(void* context, String line) @local
{
	CapturedLines* captured = context;
	captured.text.appendf("%s\n", line);
}

fn void check_extraction_of(String game_path) @local => @pool()
{
	if (!fs::exists(game_path))
	{
		io::printfn("skipped: %s is not on this computer", game_path);
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, game_path, &quiet)!!;
	defer game_world.free();

	usz several = max(threads::target_thread_count(), (usz)4);
	foreach (thread_count : (usz[]){ 1, several })
	{
		String folder = make_scratch_folder(string::tformat("t%d", thread_count));
		defer (void)fs::delete_tree(folder);
		CapturedLines captured;
		captured.text.init(tmem);
		Progress capturing = { .context = &captured, .write_fn = &capture_line };
		usz written = itemicons::extract_item_icons_on_threads(mem, game_world, folder, itemicons::MAX_ICON_SIDE, &capturing, thread_count)!!;
		// Zig's 156 and the two made ones
		assert(written == 158);
		assert(captured.text.str_view() == string::tformat("Checklist: 158 item icons taken from the game (%d threads)\n", thread_count));
		foreach (made : itemicons::MADE_ICON_NAMES)
		{
			assert(fs::is_file(string::tformat("%s/%s.png", folder, made)) && fs::is_file(string::tformat("%s/%s_gray.png", folder, made)));
		}
		assert(itemicons::icons_ready(folder));
		assert(folder_listing_digest(folder) == ZIG_LISTING_DIGEST_AT_128, "%d threads", thread_count);
	}

	String small_folder = make_scratch_folder("small");
	defer (void)fs::delete_tree(small_folder);
	assert(itemicons::extract_item_icons(mem, game_world, small_folder, 64, &quiet)!! == 158);
	assert(folder_listing_digest(small_folder) == ZIG_LISTING_DIGEST_AT_64);
}

fn void the_icons_of_the_extracted_romfs_are_zigs() @test
{
	check_extraction_of(GAME_ROMFS);
}

fn void the_icons_of_the_real_game_package_are_zigs() @test
{
	check_extraction_of(GAME_PACKAGE);
}

// ------------------------------------------------------------------------------- the made icons (0.9.0)

<* Is `name` one of the made icons' files (<name>.png or <name>_gray.png)? *>
fn bool is_made_icon_file(String name) @local
{
	foreach (made : itemicons::MADE_ICON_NAMES)
	{
		if (name == string::tformat("%s.png", made) || name == string::tformat("%s%s.png", made, itemicons::GRAY_SUFFIX)) return true;
	}
	return false;
}

fn void the_bronze_tint_is_the_generators() @test
{
	assert(itemicons::BRONZE_TINT_COLOR == bronze_scale::BRONZE_COLOR);
	assert(itemicons::BRONZE_TINT_BRIGHTNESS == bronze_scale::BRONZE_BRIGHTNESS);
	// a silver-gray pixel and a white one, half see-through: tinted as generator/bronze_scale tints a texel
	char[*] rgba = { 160, 160, 160, 128, 255, 255, 255, 255 };
	itemicons::Image image = { .width = 2, .height = 1, .rgba = &rgba };
	itemicons::tint_bronze(image);
	foreach (usz pixel, gray : (char[2]){ 160, 255 })
	{
		float unit = (float)gray / 255.0f;
		float[3] color = { unit, unit, unit };
		float brightness = tunic_colors::luminosity_of(color) * bronze_scale::BRONZE_BRIGHTNESS;
		for (usz channel = 0; channel < 3; channel++)
		{
			assert(rgba[pixel * 4 + channel] == tunic_colors::byte_of(bronze_scale::BRONZE_COLOR[channel] * brightness));
		}
	}
	assert(rgba[3] == 128 && rgba[7] == 255);
	// bronze: more red than green, more green than blue
	assert(rgba[0] > rgba[1] && rgba[1] > rgba[2]);
}

fn void the_ladders_icon_is_a_wooden_ladder_on_a_clear_ground() @test
{
	itemicons::Image ladder = itemicons::drawn_ladder(mem, itemicons::MAX_ICON_SIDE);
	defer ladder.free(mem);
	uint side = itemicons::MAX_ICON_SIDE;
	assert(ladder.width == side && ladder.height == side && ladder.rgba.len == (usz)side * side * 4);
	// the corners and the middle between two rungs are clear; a rail's middle and a rung's middle are solid wood
	assert(alpha_at(ladder, 0, 0) == 0 && alpha_at(ladder, side - 1, side - 1) == 0);
	assert(alpha_at(ladder, side / 2, (uint)(0.32f * side)) == 0);
	uint rail_x = (uint)(0.30f * side);
	uint rung_y = (uint)(0.42f * side);
	assert(alpha_at(ladder, rail_x, side / 2) == 255 && alpha_at(ladder, side / 2, rung_y) == 255);
	usz wood = ((usz)rung_y * side + side / 2) * 4;
	assert(ladder.rgba[wood] > ladder.rgba[wood + 1] && ladder.rgba[wood + 1] > ladder.rgba[wood + 2]);
	// the same at any size: the drawing is in fractions of the side
	itemicons::Image small = itemicons::drawn_ladder(mem, 16);
	defer small.free(mem);
	assert(small.width == 16 && alpha_at(small, 0, 0) == 0 && alpha_at(small, 4, 8) > 0);
}

fn char alpha_at(itemicons::Image image, uint x, uint y) @local => image.rgba[((usz)y * image.width + x) * 4 + 3];
