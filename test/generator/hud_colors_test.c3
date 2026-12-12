// Tests for goggles::generator::hud_colors (src/generator/hud_colors.c3).
//
// The first three are hud_colors.zig's own tests. The rest pin what a throwaway program built from the frozen
// hud_colors.zig (release 0.8.9, Zig 0.17.1; Debug and ReleaseFast printed the same) gave: the overlay over every
// base byte and tint byte, and 24 recolorings of the game's real Common texture archive (fixed and random colors,
// hearts only, magic only and both). Those read the extracted romfs and return early when it is missing, so the suite
// runs on any computer.
module goggles::tests::generator::hud_colors;
import goggles::generator::hud_colors;
import goggles::generator::patchset;
import goggles::settings::cosmetics;
import goggles::game::world;
import goggles::formats::astc;
import goggles::formats::bc3;
import goggles::formats::bntx;
import goggles::core::fs;
import goggles::core::progress;
import std::io;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs";
const String COMMON_ARCHIVE = "UI/Layout2Archive/Common.Product.100.Nin_Ounce_NVN2.bntx.zs";
const ulong FNV_OFFSET_BASIS = 0xcbf29ce484222325;

fn int distance(int first, int second) @local => first > second ? first - second : second - first;

<* Adds `data` to an FNV-1a 64 digest (the harness's fingerprint). *>
fn void fnv_add(ulong* digest, char[] data) @local
{
	ulong hash = *digest;
	foreach (byte : data)
	{
		hash ^= byte;
		hash *= 0x100000001b3;
	}
	*digest = hash;
}

<* A heap copy of `data` (free with `free`). *>
fn char[] copy_of(char[] data) @local
{
	char[] copy = mem::new_array(char, data.len);
	copy[..] = data[..];
	return copy;
}

fn ulong whole_digest(char[] data) @local
{
	ulong digest = FNV_OFFSET_BASIS;
	fnv_add(&digest, data);
	return digest;
}

<* The tinted pictures in hud_parts order: each picture's image, then its format word (the harness's "regions"). *>
fn ulong pictures_digest(char[] data) @local
{
	ulong digest = FNV_OFFSET_BASIS;
	foreach (part : hud_colors::HUD_PARTS)
	{
		foreach (name : part.textures)
		{
			Texture texture;
			assert(bntx::find_texture(data, name, &texture)!!);
			fnv_add(&digest, data[texture.data_offset:texture.data_size]);
			fnv_add(&digest, data[texture.info_offset + 0x1C:4]);
		}
	}
	return digest;
}

// ---------------------------------------------------------------------------------------- hud_colors.zig's tests

fn void every_hud_parts_option_is_a_hud_option() @test
{
	foreach (part : hud_colors::HUD_PARTS)
	{
		assert(cosmetics::color_option_spec(part.option).group == "HUD");
	}
}

fn void the_overlay_tint_is_an_image_editors_overlay() @test
{
	Rgb blue = { 40, 80, 230 };
	// a grey of half light becomes the tint (within rounding)
	char[3] half = hud_colors::overlay_tinted_texel({ 128, 128, 128 }, blue);
	char[3] wanted_half = { 40, 80, 230 };
	for (usz channel = 0; channel < 3; channel++) assert(distance(half[channel], wanted_half[channel]) <= 2);
	char[3] white = hud_colors::overlay_tinted_texel({ 255, 255, 255 }, blue);
	char[3] black = hud_colors::overlay_tinted_texel({ 0, 0, 0 }, blue);
	assert(white[0] == 255 && white[1] == 255 && white[2] == 255);
	assert(black[0] == 0 && black[1] == 0 && black[2] == 0);
	// the heart's own red-orange, channel by channel: its light red screened, its dark green and blue multiplied
	char[3] heart = hud_colors::overlay_tinted_texel({ 230, 87, 44 }, blue);
	assert(heart[0] == 213 && heart[1] == 55 && heart[2] == 79);
	// a darker swirl texel stays darker in every channel
	char[3] swirl = hud_colors::overlay_tinted_texel({ 150, 50, 30 }, blue);
	for (usz channel = 0; channel < 3; channel++) assert(swirl[channel] < heart[channel]);
}

fn void a_picture_rewritten_as_bc3_keeps_its_size_and_alpha_and_only_its_format_word_changes() @test
{
	// a one-texture archive head: a BRTI at 0x40 (format at +0x1C); the picture: 4x4 blocks of 16 bytes
	const usz INFO_OFFSET = 0x40;
	const usz DATA_OFFSET = 0x200;
	Texture texture = {
		.name = "test", .format = 0x2d06, .width = 8, .height = 8, .block_height_gobs = 1, .mip_count = 1,
		.data_offset = DATA_OFFSET, .data_size = 512, .channel_sources = bntx::DEFAULT_CHANNEL_SOURCES,
		.info_offset = INFO_OFFSET,
	};
	char[] data = mem::new_array(char, DATA_OFFSET + 512);
	defer free(data);
	data[INFO_OFFSET:4] = ((char[])"BRTI")[..];
	char[4] astc_4x4_srgb_word = { 0x06, 0x2d, 0x00, 0x00 };
	data[INFO_OFFSET + 0x1C:4] = astc_4x4_srgb_word[..];
	char[astc::BLOCK_SIZE] heart_red = astc::solid_block({ .r = 230, .g = 87, .b = 44, .a = 200 });
	for (uint block_y = 0; block_y < 2; block_y++)
	{
		for (uint block_x = 0; block_x < 2; block_x++)
		{
			data[texture.block_offset(block_x, block_y):astc::BLOCK_SIZE] = heart_red[..];
		}
	}
	char[] before = copy_of(data);
	defer free(before);
	Rgb blue = { 40, 80, 230 };
	hud_colors::tint_picture_in_place(data, texture, blue)!!;
	uint format_word = data[INFO_OFFSET + 0x1C] | (uint)data[INFO_OFFSET + 0x1D] << 8
		| (uint)data[INFO_OFFSET + 0x1E] << 16 | (uint)data[INFO_OFFSET + 0x1F] << 24;
	assert(format_word == bntx::FORMAT_BC3_SRGB);
	DecodedBlock decoded = bc3::decode_block((char[bc3::BLOCK_SIZE]*)&data[texture.block_offset(1, 1)]);
	foreach (alpha : decoded.alphas) assert(alpha == 200);
	// the overlaid heart color (the overlay test's), within BC3's 5-6-5 rounding
	char[3] overlaid = hud_colors::overlay_tinted_texel({ 230, 87, 44 }, blue);
	foreach (texel : decoded.texels)
	{
		for (usz channel = 0; channel < 3; channel++) assert(distance(texel[channel], overlaid[channel]) <= 8);
	}
	// nothing outside the BRTI's format word and the picture changed
	assert(before[:INFO_OFFSET + 0x1C] == data[:INFO_OFFSET + 0x1C]);
	assert(before[INFO_OFFSET + 0x20..DATA_OFFSET - 1] == data[INFO_OFFSET + 0x20..DATA_OFFSET - 1]);
}

// ---------------------------------------------------------------------------------------- against the Zig harness

fn void the_overlay_of_every_base_and_tint_byte_matches_zig() @test
{
	ulong digest = FNV_OFFSET_BASIS;
	for (uint base = 0; base < 256; base++)
	{
		for (uint tint = 0; tint < 256; tint++)
		{
			char[3] overlaid = hud_colors::overlay_tinted_texel({ (char)base, (char)base, (char)base },
				{ (char)tint, (char)tint, (char)tint });
			fnv_add(&digest, overlaid[..]);
		}
	}
	assert(digest == 0x95d362636deddfe1, "overlay digest %x", digest);
}

struct ZigRecoloring
{
	bool has_hearts;
	Rgb hearts;
	bool has_magic;
	Rgb magic;
	usz pictures_tinted;
	ulong whole_file_digest;
	ulong pictures_digest;
}

<* What the Zig harness printed (cases 0-3 fixed colors, 4-23 random ones). *>
const ZigRecoloring[*] ZIG_RECOLORINGS = {
	{ true, { 40, 80, 230 }, false, { 0, 0, 0 }, 12, 0x91769d5bbaca6817, 0x888fbd6b9bec5fd4 },
	{ false, { 0, 0, 0 }, true, { 255, 0, 0 }, 8, 0x11563e1d847aa8a1, 0x12d6d84e11ceb89e },
	{ true, { 0, 0, 0 }, true, { 255, 255, 255 }, 20, 0xf2a389b128ea8549, 0xac14069e2421aca6 },
	{ true, { 128, 128, 128 }, true, { 127, 127, 127 }, 20, 0xa662f329a3113044, 0x8a767cdd7b6d9ddf },
	{ true, { 13, 50, 89 }, true, { 228, 225, 203 }, 20, 0x0095a9eb4f1c3f22, 0x7f5e1db41dd91d5d },
	{ true, { 102, 60, 244 }, true, { 215, 60, 76 }, 20, 0xaa0eea5d022a9411, 0x5e775cd2ced9d43a },
	{ true, { 42, 177, 186 }, false, { 0, 0, 0 }, 12, 0x551efe94b4464c0c, 0xcf6c8b68c3fa69e7 },
	{ true, { 41, 62, 103 }, true, { 112, 235, 58 }, 20, 0x191d3c19f3d23701, 0x6a84a5c26c57a17a },
	{ true, { 33, 30, 106 }, false, { 0, 0, 0 }, 12, 0xd3cf2c78827264ab, 0x15a701c219a93978 },
	{ false, { 0, 0, 0 }, true, { 134, 190, 218 }, 8, 0x653e0c789609b966, 0x9147f80b03b51685 },
	{ true, { 208, 194, 51 }, false, { 0, 0, 0 }, 12, 0x12c4877b2e1c2cd4, 0xa531979e584377a3 },
	{ true, { 190, 2, 61 }, false, { 0, 0, 0 }, 12, 0xe9d12e5251116e61, 0xcdae76dd7b0cdd42 },
	{ false, { 0, 0, 0 }, true, { 122, 192, 94 }, 8, 0x9978a802e47bcb45, 0x95ad12418b81f16e },
	{ false, { 0, 0, 0 }, true, { 118, 162, 195 }, 8, 0x79457c91a1efc767, 0x1cbd94dadaa5efc8 },
	{ true, { 250, 181, 5 }, true, { 155, 231, 130 }, 20, 0xfeb2771677d7f9c1, 0x8917ae8ea83a2596 },
	{ true, { 99, 221, 40 }, true, { 183, 78, 186 }, 20, 0x6bd6367d0f6b7e86, 0xa1fe92442b2bb7b1 },
	{ true, { 179, 69, 74 }, false, { 0, 0, 0 }, 12, 0x744af3b30fe250d8, 0xbfdb65a7dda77393 },
	{ true, { 100, 1, 163 }, true, { 36, 153, 15 }, 20, 0xfb7b17be2c07b617, 0x1cf267236e2b6378 },
	{ true, { 21, 95, 11 }, false, { 0, 0, 0 }, 12, 0x9f695a4a13080ed5, 0x74eaa4f046cc6f56 },
	{ true, { 133, 235, 26 }, true, { 107, 144, 92 }, 20, 0x1791fbd209e6fe29, 0xda39da22c9a9543a },
	{ true, { 214, 211, 108 }, true, { 0, 93, 46 }, 20, 0x85035557ef218fdd, 0x1762139700ee43ae },
	{ true, { 38, 115, 218 }, true, { 12, 106, 140 }, 20, 0x1c9c5591795e5bba, 0xfa0eb83ec5d74cd1 },
	{ false, { 0, 0, 0 }, true, { 14, 176, 126 }, 8, 0x48317e9cdd4305ce, 0x7f730c45db82f1d1 },
	{ true, { 54, 178, 94 }, true, { 122, 218, 223 }, 20, 0xad30a983e61d1f44, 0x3a2064a8027d02af },
};

const ulong ZIG_ORIGINAL_WHOLE_DIGEST = 0xe1b89cd9c62c7827;
const ulong ZIG_ORIGINAL_PICTURES_DIGEST = 0xa5f2682be72b7694;

fn void recoloring_the_game_archive_matches_zig() @test => @pool()
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("hud_colors_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	char[] original = game_world.read_zs(mem, COMMON_ARCHIVE)!!.data;
	defer free(original);
	assert(whole_digest(original) == ZIG_ORIGINAL_WHOLE_DIGEST);
	assert(pictures_digest(original) == ZIG_ORIGINAL_PICTURES_DIGEST);
	char[] data = copy_of(original);
	defer free(data);
	foreach (index, recoloring : ZIG_RECOLORINGS)
	{
		data[..] = original[..];
		usz tinted = 0;
		if (recoloring.has_hearts) tinted += hud_colors::tint_hud_part(data, &hud_colors::HUD_PARTS[0], recoloring.hearts, &quiet)!!;
		if (recoloring.has_magic) tinted += hud_colors::tint_hud_part(data, &hud_colors::HUD_PARTS[1], recoloring.magic, &quiet)!!;
		assert(tinted == recoloring.pictures_tinted, "case %d: %d pictures", index, tinted);
		assert(pictures_digest(data) == recoloring.pictures_digest, "case %d: pictures differ", index);
		assert(whole_digest(data) == recoloring.whole_file_digest, "case %d: file differs", index);
	}
}

fn void the_patch_emits_zigs_recolored_archive_only_when_a_hud_color_is_chosen() @test
{
	if (!fs::exists(GAME_ROMFS))
	{
		io::printn("hud_colors_test: extracted romfs not found, skipped");
		return;
	}
	Progress quiet = progress::silent();
	World* game_world = world::init(mem, GAME_ROMFS, &quiet)!!;
	defer game_world.free();
	DynamicArenaAllocator keep;
	keep.init(mem, 1024 * 1024);
	defer keep.free();
	ScratchArena scratch;
	scratch.init(mem);
	defer scratch.free();
	PatchSet patches;
	patches.init(&keep, &scratch, game_world);
	defer patches.free();

	// no HUD color: nothing read, nothing emitted (another group's color doesn't count)
	Cosmetics untouched = cosmetics::GAME_DEFAULTS;
	untouched.choose_color(NAVI_GLOW, { 1, 2, 3 });
	hud_colors::patch_hud_colors(&patches, &untouched, &quiet)!!;
	assert(patches.current.len() == 0);

	// Zig's case 2: black hearts, white magic
	Cosmetics chosen = cosmetics::GAME_DEFAULTS;
	chosen.choose_color(HEARTS, { 0, 0, 0 });
	chosen.choose_color(MAGIC_METER, { 255, 255, 255 });
	hud_colors::patch_hud_colors(&patches, &chosen, &quiet)!!;
	assert(patches.current.len() == 1);
	patchset::Patched patched = patches.current.get(COMMON_ARCHIVE)!!;
	assert(patched.compressed);
	assert(patched.data.len == 244460000);
	assert(patches.original_length.get(COMMON_ARCHIVE)!! == 244460000);
	assert(whole_digest(patched.data) == ZIG_RECOLORINGS[2].whole_file_digest);
}
