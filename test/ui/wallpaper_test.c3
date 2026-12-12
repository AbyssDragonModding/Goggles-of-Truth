// Tests for goggles::ui::wallpaper (src/ui/wallpaper.c3). Zig's wallpaper.zig has no tests; these pin the PNG files the
// frozen Zig src/ui/wallpaper.zig (0.8.9, Zig 0.17.1, Debug and ReleaseFast alike) made, printed by a throwaway Zig
// program: length and SHA-256 for the window's size (640x420), the launcher's splash (480x230) and odd sizes.
module goggles::tests::ui::wallpaper;
import goggles::ui::wallpaper, goggles::formats::png;
import std::hash::sha256;

struct ZigWallpaper @local
{
	uint width;
	uint height;
	usz length;
	String sha256;
}

const ZigWallpaper[*] ZIG_WALLPAPERS @local = {
	{ 640, 420, 80847, "1aa2d6a11a456b6d3590eab3a106f937d6e93fae3ce962bacb1016336d7740a8" },
	{ 480, 230, 61827, "1b787b4fb8000a15e9c74f30ee1b0c9fd25e730e86cb090bf4fe9e77ec2e00c7" },
	{ 1, 1, 69, "c4b7dc25d5a77b8c29e93205058065af6d8f78871778969eea8977ec0f4abacb" },
	{ 2, 3, 84, "b360584ed32471e67d19f359286395db096a8cfb83a673ea335b5a66799033d5" },
	{ 7, 1, 87, "90c51a67e0e4f0f0e912577154cc2a5b9c9960ada2f98c4c72a8015ad4f734a9" },
	{ 33, 17, 1461, "943be2deca01bbf0e3e56b45057f484f452359a3945b351150beb95fc96175a4" },
	{ 100, 100, 10512, "265a50b8e9bbae3f1792ad893e6fb3ac0b3790fe8283fc45483c480ab34420f4" },
	{ 3, 500, 276, "747d17f3a7744fca04e1f647e3add7438746e80f9961b9997d049675295203cc" },
};

fn String hex_of(char[] bytes) @local
{
	DString text;
	text.tinit();
	foreach (b : bytes) text.appendf("%02x", b);
	return text.str_view();
}

fn void the_wallpaper_files_are_the_zig_ones_byte_for_byte() @test
{
	foreach (expected : ZIG_WALLPAPERS)
	{
		@pool()
		{
			char[] file = wallpaper::png(mem, expected.width, expected.height);
			defer mem::free(file);
			assert(file.len == expected.length, "%dx%d: %d bytes, Zig %d", expected.width, expected.height, file.len, expected.length);
			char[32] digest = sha256::hash(file);
			assert(hex_of(&digest) == expected.sha256, "%dx%d differs from Zig", expected.width, expected.height);
		};
	}
}

fn void the_wallpaper_is_an_rgb_png_of_the_size_asked() @test
{
	char[] file = wallpaper::png(mem, 5, 4);
	defer mem::free(file);
	assert(file[:8] == png::SIGNATURE[..]);
	// IHDR: width, height (big-endian), 8 bits, colour type 2 (RGB)
	assert(file[12:4] == "IHDR");
	assert(file[16:8] == (char[]){ 0, 0, 0, 5, 0, 0, 0, 4 });
	assert(file[24] == 8 && file[25] == 2);
	assert(file[file.len - 8:4] == "IEND");
}
