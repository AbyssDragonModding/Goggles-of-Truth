// Tests for goggles::formats::bntx (src/formats/bntx.c3).
//
// The first test is the Zig module's own test. The others pin what the frozen Zig src/formats/bntx.zig (release
// 0.8.9, Zig 0.17.1) produced, printed by throwaway Zig programs: a digest over 300,000 random block-linear offsets,
// a small synthetic BNTX file (read, found, rebuilt with a new image, its format set in place), and three of the
// game's files (an item icon, a 9-mip texture, the Title layout archive). The same harness compared C3 and Zig line
// for line on 649 game files with truncated and mutated copies (see docs/api/bntx.md).
//
// Tests that read the game's romfs (GAME_ROMFS) return early when it is missing, so the suite runs on any computer.
module goggles::tests::formats::bntx;
import goggles::formats::bntx;
import goggles::formats::zstd;
import goggles::core::bytes;
import goggles::core::hash;
import goggles::core::fs;
import std::hash::sha256;

const String GAME_ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

fn bool sha256_hex_is(char[] data, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(hash::sha256_digest(data));
	return (String)digest_hex[..] == expected_hex;
}

fn bool digest_is(Sha256* sha, String expected_hex) @local
{
	char[64] digest_hex = hash::hex_lower(sha.final());
	return (String)digest_hex[..] == expected_hex;
}

<* Byte-for-byte equality (`==` on two slices compares where they point, not their bytes). *>
fn bool same_bytes(char[] got, char[] expected) @local => (String)got == (String)expected;

fn void hash_u64s(Sha256* sha, ulong[] values) @local => sha.update(((char*)values.ptr)[:values.len * 8]);

// ---------------------------------------------------------------------------------------------------- Zig's test

fn void block_linear_offsets_follow_the_switch_2_gob_layout() @test
{
	// inside the first GOB: y0 is bit 0 of the element index, y1 bit 1, x0 bit 2, y2 bit 3, x1 bit 4
	assert(bntx::block_linear_offset(0, 0, 366, 16) == 0);
	assert(bntx::block_linear_offset(0, 1, 366, 16) == 16);
	assert(bntx::block_linear_offset(0, 2, 366, 16) == 32);
	assert(bntx::block_linear_offset(1, 0, 366, 16) == 64);
	assert(bntx::block_linear_offset(0, 4, 366, 16) == 128);
	assert(bntx::block_linear_offset(2, 0, 366, 16) == 256);
	assert(bntx::block_linear_offset(3, 7, 366, 16) == 496);
	// the next GOB down in the same block, then the next GOB column (a whole block of 16 GOBs further)
	assert(bntx::block_linear_offset(0, 8, 366, 16) == 512);
	assert(bntx::block_linear_offset(4, 0, 366, 16) == 512 * 16);
	// the next row of blocks: past all 92 GOB columns of 16 GOBs (the Title logo text: 366 blocks wide)
	assert(bntx::block_linear_offset(0, 128, 366, 16) == 512 * 16 * 92);
}

// ------------------------------------------------------------------------------------------ pinned Zig outputs

ulong split_state @local;

<* SplitMix64, the parity harness's generator. *>
fn ulong next_random() @local
{
	split_state += 0x9E3779B97F4A7C15;
	ulong z = split_state;
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
	return z ^ (z >> 31);
}

fn void random_block_linear_offsets_and_level_sizes_match_zig() @test
{
	split_state = 4242;
	uint[6] block_heights = { 1, 2, 4, 8, 16, 32 };
	Sha256 sha;
	sha.init();
	for (int case_index = 0; case_index < 300_000; case_index++)
	{
		uint width_elements = (uint)(next_random() % 4096 + 1);
		uint x = (uint)(next_random() % width_elements);
		uint y = (uint)(next_random() % 4096);
		uint block_height_gobs = block_heights[next_random() % 6];
		ulong element_offset = bntx::block_linear_offset(x, y, width_elements, block_height_gobs);
		usz x_bytes = (usz)(next_random() % 65536);
		usz width_bytes = (usz)(next_random() % 65536 + 1);
		ulong byte_offset = bntx::block_linear_byte_offset(x_bytes, y, width_bytes, block_height_gobs);
		ulong level_size = bntx::level_size_with_one_gob_blocks(width_bytes, y);
		if (case_index == 0)
		{
			// the harness's first line: "bl 214 2605 228 2 -> 9510800 | 28340 7255 -> 19364820 | 19027968"
			assert(x == 214 && y == 2605 && width_elements == 228 && block_height_gobs == 2);
			assert(element_offset == 9510800 && byte_offset == 19364820 && level_size == 19027968);
		}
		ulong[3] values = { element_offset, byte_offset, level_size };
		hash_u64s(&sha, &values);
	}
	assert(digest_is(&sha, "d1457d8b0beb16024318ce1121957960d52110536ce7c8aaf151302b7791ffa6"));
}

fn void astc_footprints_cover_types_0x2d_to_0x3a() @test
{
	uint[2] footprint;
	assert(bntx::astc_footprint(0x2d06, &footprint) && footprint == (uint[2]){ 4, 4 });
	assert(bntx::astc_footprint(0x3400, &footprint) && footprint == (uint[2]){ 8, 8 });
	assert(bntx::astc_footprint(0x3aff, &footprint) && footprint == (uint[2]){ 12, 12 });
	assert(!bntx::astc_footprint(0x2cff, &footprint));
	assert(!bntx::astc_footprint(0x3b00, &footprint));
	assert(!bntx::astc_footprint(bntx::FORMAT_BC1_SRGB, &footprint));
	assert(footprint == (uint[2]){ 12, 12 }); // untouched on false
	Sha256 sha;
	sha.init();
	for (uint format = 0; format < 0x10000; format++)
	{
		if (!bntx::astc_footprint(format, &footprint)) continue;
		uint[3] values = { format, footprint[0], footprint[1] };
		sha.update(((char*)&values)[:12]);
	}
	assert(digest_is(&sha, "519b645fb861f89b97025795b0f997baf42cdbde15c939516227f13061c54c25"));
}

<*
 A small single-texture BNTX file laid out as the game's: header, texture table at 0x100, BRTI at 0x200 (2 mips,
 ASTC 4x4 sRGB, 16x8, block height 16 GOBs, channels 2, 2, 2, 5), name at 0x300, mip offsets at 0x380, BRTD at 0xFF0
 with 0x400 image bytes from 0x1000, and a relocation table at 0x2000 with two sections (the second is the image's).
*>
fn char[] make_synthetic_file(Allocator allocator) @local
{
	char[] file = alloc::alloc_array(allocator, char, 0x2040);
	file[..] = 0;
	file[:4] = ((char[])"BNTX")[..];
	bytes::put_u32(file, 0x18, 0x2000);
	bytes::put_u32(file, 0x1C, 0x2040);
	bytes::put_u32(file, 0x24, 1);
	bytes::put_u64(file, 0x28, 0x100);
	bytes::put_u64(file, 0x100, 0x200);
	file[0x200:4] = ((char[])"BRTI")[..];
	bytes::put_u16(file, 0x216, 2);
	bytes::put_u32(file, 0x21C, 0x2d06);
	bytes::put_u32(file, 0x224, 16);
	bytes::put_u32(file, 0x228, 8);
	bytes::put_u32(file, 0x234, 0x00010004);
	bytes::put_u32(file, 0x250, 0x400);
	file[0x258:4] = ((char[])x"02020205")[..];
	bytes::put_u64(file, 0x260, 0x300);
	bytes::put_u64(file, 0x270, 0x380);
	bytes::put_u16(file, 0x300, 7);
	file[0x302:7] = ((char[])"TestTex")[..];
	bytes::put_u64(file, 0x380, 0x1000);
	bytes::put_u64(file, 0x388, 0x1200);
	file[0xFF0:4] = ((char[])"BRTD")[..];
	bytes::put_u64(file, 0xFF8, 0x1010);
	foreach (usz index, &byte : file[0x1000:0x400]) *byte = (char)(index * 13 + 1);
	file[0x2000:4] = ((char[])"_RLT")[..];
	bytes::put_u32(file, 0x2004, 0x2000);
	bytes::put_u32(file, 0x2008, 2);
	bytes::put_u32(file, 0x2010 + 12, 0xFF0);
	bytes::put_u32(file, 0x2028 + 8, 0xFF0);
	bytes::put_u32(file, 0x2028 + 12, 0x1010);
	return file;
}

<* The harness's level image: byte i is i * 31 + level * 7 + 5. *>
fn char[] make_level_image(Allocator allocator, usz size, usz level) @local
{
	char[] image = alloc::alloc_array(allocator, char, (sz)size);
	foreach (usz index, &byte : image) *byte = (char)(index * 31 + level * 7 + 5);
	return image;
}

fn void a_synthetic_file_reads_rebuilds_and_changes_format_as_in_zig() @test
{
	char[] file = make_synthetic_file(mem);
	defer alloc::free(mem, file.ptr);
	assert(sha256_hex_is(file, "93b4e7ed64197deff608e392a5d3d51cefc94848355ffcd991b86fc65ffcdb30"));

	assert(bntx::texture_count(file)!! == 1);
	Texture texture = bntx::texture_at(file, 0)!!;
	assert((String)texture.name == "TestTex");
	assert(texture.format == 0x2d06 && texture.width == 16 && texture.height == 8);
	assert(texture.block_height_gobs == 16 && texture.mip_count == 2);
	assert(texture.data_offset == 4096 && texture.data_size == 1024 && texture.info_offset == 512);
	assert(texture.channel_sources == (char[4]){ 2, 2, 2, 5 });
	assert(texture.blocks_wide() == 4 && texture.blocks_high() == 2);
	assert(texture.block_offset(3, 1) == 4432);
	assert(@catch(bntx::texture_at(file, 1)) == bytes::INVALID_DATA);

	Texture found;
	assert(bntx::find_texture(file, "TestTex", &found)!!);
	assert(found.info_offset == 512);
	assert(!bntx::find_texture(file, "Missing", &found)!!);

	// rebuilt as BC1 with images of the same size: only the format, block height and mip/size fields change
	char[][2] levels = {
		make_level_image(mem, bntx::level_size_with_one_gob_blocks((16 / 4) * 8, 8 / 4), 0),
		make_level_image(mem, bntx::level_size_with_one_gob_blocks((8 / 4) * 8, 4 / 4), 1),
	};
	defer { foreach (level : levels) alloc::free(mem, level.ptr); }
	char[] rebuilt = bntx::rebuild_with_image(mem, file, bntx::FORMAT_BC1_SRGB, &levels)!!;
	defer alloc::free(mem, rebuilt.ptr);
	assert(rebuilt.len == 8256);
	assert(sha256_hex_is(rebuilt, "5e7a8912839dd04274b4248b4f403c5dc14e53552edbd930687d925f6e4b44ed"));
	assert(same_bytes(rebuilt[0x18:8], x"0020000040200000"));
	assert(same_bytes(rebuilt[0x210:0x50], x"000000000000020000000000061a000000000000100000000800000000000000000000000000010000000000000000000000000000000000000000000000000000040000000000000202020500000000"));
	assert(same_bytes(rebuilt[0x380:0x10], x"00100000000000000012000000000000"));
	assert(same_bytes(rebuilt[0xFF0:0x10], x"42525444000000001010000000000000"));
	assert(same_bytes(rebuilt[0x2000:0x40], x"5f524c54002000000200000000000000000000000000000000000000f00f000000000000000000000000000000000000f00f0000101000000000000000000000"));
	Texture reread = bntx::texture_at(rebuilt, 0)!!;
	assert(reread.format == 0x1a06 && reread.block_height_gobs == 1 && reread.data_offset == 4096 && reread.data_size == 1024);

	// a bigger image moves the relocation table to the next 4 KiB
	char[] big_level = make_level_image(mem, 0x1100, 0);
	defer alloc::free(mem, big_level.ptr);
	char[][2] grown_levels = { big_level, levels[1] };
	char[] grown = bntx::rebuild_with_image(mem, file, bntx::FORMAT_BC1_SRGB, &grown_levels)!!;
	defer alloc::free(mem, grown.ptr);
	assert(grown.len == 12352);
	assert(sha256_hex_is(grown, "d111bf384dc1a56d8f5363a741f1b8f71456df468149cd34ad6feb6fdecb2fe5"));
	// one level for a two-mip texture
	assert(@catch(bntx::rebuild_with_image(mem, file, 1, grown_levels[:1])) == bytes::INVALID_DATA);

	bntx::set_format_in_place(file, texture, bntx::FORMAT_BC3_SRGB)!!;
	assert(sha256_hex_is(file, "fb3707d4495d9c2d95c4ee413ea1e2e5359b7a35d1c3a9563b13097e5a463c48"));
	Texture misplaced = texture;
	misplaced.info_offset = 4;
	assert(@catch(bntx::set_format_in_place(file, misplaced, 1)) == bytes::INVALID_DATA);
}

fn void damaged_files_are_invalid_data() @test
{
	char[] file = make_synthetic_file(mem);
	defer alloc::free(mem, file.ptr);
	assert(@catch(bntx::texture_count(file[:0x3F])) == bytes::INVALID_DATA);
	assert(@catch(bntx::texture_count("NOPE0000000000000000000000000000000000000000000000000000000000000000")) == bytes::INVALID_DATA);
	// cut inside the BRTI, then before the end of the image
	assert(@catch(bntx::texture_at(file[:0x240], 0)) == bytes::INVALID_DATA);
	assert(@catch(bntx::texture_at(file[:0x1300], 0)) == bytes::INVALID_DATA);
	// an address above sz::max (Zig would stop on the overflowing addition after it)
	bytes::put_u64(file, 0x100, ulong::max - 4);
	assert(@catch(bntx::texture_at(file, 0)) == bytes::INVALID_DATA);
	Texture found;
	assert(@catch(bntx::find_texture(file, "TestTex", &found)) == bytes::INVALID_DATA);
}

// --------------------------------------------------------------------------------------------- the game's files

<* The romfs file at `relative_path`, decompressed, or an empty slice (ptr null) when the romfs or the file is missing. *>
fn char[] read_romfs_bntx(String relative_path) @local
{
	@pool()
	{
		String zsdic_path = GAME_ROMFS.tconcat("Pack/ZsDic.pack.zs");
		String path = GAME_ROMFS.tconcat(relative_path);
		if (!fs::exists(zsdic_path) || !fs::exists(path)) return {};
		char[] zsdic_pack = fs::read_all(tmem, zsdic_path)!!;
		char[] compressed = fs::read_all(tmem, path)!!;
		zstd::Context context;
		context.init(mem, zsdic_pack)!!;
		defer context.free();
		return context.decompress(mem, compressed)!!.data;
	};
}

<* The harness's level images for every mip of `texture`, as BC1 (8 bytes a 4x4 block) with one-GOB blocks. *>
fn char[][] make_bc1_levels(Allocator allocator, Texture texture) @local
{
	char[][] levels = alloc::alloc_array(allocator, char[], texture.mip_count);
	foreach (usz level, &image : levels)
	{
		uint width = max(texture.width >> (uint)level, 1u);
		uint height = max(texture.height >> (uint)level, 1u);
		*image = make_level_image(allocator,
			bntx::level_size_with_one_gob_blocks((usz)((width + 3) / 4 * 8), (usz)((height + 3) / 4)), level);
	}
	return levels;
}

fn void free_levels(Allocator allocator, char[][] levels) @local
{
	foreach (level : levels) alloc::free(allocator, level.ptr);
	alloc::free(allocator, levels.ptr);
}

fn void the_hookshot_icon_reads_and_rebuilds_as_in_zig() @test
{
	char[] file = read_romfs_bntx("UI/Tex/Icon/Item_Hookshot.bntx.zs");
	if (!file.ptr) return;
	defer alloc::free(mem, file.ptr);
	assert(sha256_hex_is(file, "8780ed7a7d425742b437c6f34f7a2136434046fdf63a2fc66bd912418a92c430"));
	Texture texture = bntx::texture_at(file, 0)!!;
	assert((String)texture.name == "Item_Hookshot");
	assert(texture.format == 0x2d06 && texture.width == 341 && texture.height == 341 && texture.block_height_gobs == 16);
	assert(texture.mip_count == 1 && texture.data_offset == 4096 && texture.data_size == 180224);
	assert(texture.channel_sources == bntx::DEFAULT_CHANNEL_SOURCES && texture.info_offset == 496);
	uint[2] footprint;
	assert(bntx::astc_footprint(texture.format, &footprint) && footprint == (uint[2]){ 4, 4 });
	assert(texture.block_offset(85, 85) == 181456);

	char[][] levels = make_bc1_levels(mem, texture);
	defer free_levels(mem, levels);
	char[] rebuilt = bntx::rebuild_with_image(mem, file, bntx::FORMAT_BC1_SRGB, levels)!!;
	defer alloc::free(mem, rebuilt.ptr);
	assert(rebuilt.len == 69736);
	assert(sha256_hex_is(rebuilt, "7b2f387d0e326d35e12393b56174dc988b3e6850ad43037be280cf141b7b5bf5"));
	Texture reread = bntx::texture_at(rebuilt, 0)!!;
	assert(reread.format == 0x1a06 && reread.block_height_gobs == 1 && reread.data_size == 61952);
}

fn void a_nine_mip_texture_rebuilds_as_in_zig() @test
{
	char[] file = read_romfs_bntx("Tex/2dVolume_Texture_00_Density_Fi.bntx.zs");
	if (!file.ptr) return;
	defer alloc::free(mem, file.ptr);
	assert(sha256_hex_is(file, "8dd6c8b7fa302342828c07cbe54eadadee83f59193ef50d950a4503634b60eee"));
	Texture texture = bntx::texture_at(file, 0)!!;
	assert(texture.format == 0x1d01 && texture.mip_count == 9 && texture.block_height_gobs == 8);
	assert(texture.channel_sources == (char[4]){ 2, 2, 2, 2 });
	char[][] levels = make_bc1_levels(mem, texture);
	defer free_levels(mem, levels);
	char[] rebuilt = bntx::rebuild_with_image(mem, file, bntx::FORMAT_BC1_SRGB, levels)!!;
	defer alloc::free(mem, rebuilt.ptr);
	assert(rebuilt.len == 53360);
	assert(sha256_hex_is(rebuilt, "a4c3b7b4ef77607d762c7c12a0121dbb417b8abbcb6b3fac5b30e839fcc04446"));
}

fn void the_title_archive_lists_its_35_textures_as_in_zig() @test
{
	char[] file = read_romfs_bntx("UI/Layout2Archive/Title.Product.100.Nin_Ounce_NVN2.bntx.zs");
	if (!file.ptr) return;
	defer alloc::free(mem, file.ptr);
	assert(sha256_hex_is(file, "382ddc274f0d1932723731e5abfda4e4e1873fa307f2584d764273d895634047"));
	uint count = bntx::texture_count(file)!!;
	assert(count == 35);
	// the harness's digest over every texture's name and fields
	Sha256 sha;
	sha.init();
	for (uint index = 0; index < count; index++)
	{
		Texture texture = bntx::texture_at(file, index)!!;
		sha.update(texture.name);
		ulong[8] fields = {
			texture.format, texture.width, texture.height, texture.block_height_gobs, texture.mip_count,
			texture.data_offset, texture.data_size, texture.info_offset,
		};
		hash_u64s(&sha, &fields);
		sha.update(&texture.channel_sources);
	}
	assert(digest_is(&sha, "9863f8a18865312655230f83352ede54a692c2e08ca9343bc2744fb93e2cf424"));

	Texture logo;
	assert(bntx::find_texture(file, "Logo_USEU_00", &logo)!!);
	assert(logo.format == 0x2d06 && logo.width == 1664 && logo.height == 1280 && logo.block_height_gobs == 16);
	assert(logo.data_offset == 27680768 && logo.data_size == 2555904 && logo.info_offset == 29000);
	assert(logo.block_offset(415, 319) == 30232560);
	// a multi-texture archive can't be rebuilt; its format can be set in place
	char[][1] one_level = { file[:16] };
	assert(@catch(bntx::rebuild_with_image(mem, file, 1, &one_level)) == bytes::INVALID_DATA);
	bntx::set_format_in_place(file, logo, bntx::FORMAT_BC3_SRGB)!!;
	assert(same_bytes(file[logo.info_offset + 0x18:8], x"01000000061c0000"));
}
