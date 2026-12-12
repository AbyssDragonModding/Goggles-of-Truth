// Tests for goggles::formats::astc (src/formats/astc.c3): the Zig tests of src/formats/astc.zig on the public API, and
// parity checks against a throwaway program built from the frozen astc.zig (release 0.8.9), pinned as FNV-1a 64 of the
// decoded output:
// - 200 000 generated blocks (a splitmix64 stream: random bits, every block mode, void extents, LDR endpoint modes of
//   1..4 partitions, every footprint the game uses plus two outside 4..12);
// - one texture of each of the 12 ASTC footprints the game uses, every block of every mip level, read from the romfs
//   (skipped when the romfs isn't on this machine).
// During the translation the same comparison also ran on 20 000 000 generated blocks, 3 000 000 more from another
// generator, and every distinct block (30 959 017) of 1949 of the game's .bntx files: all identical.
// (The helpers' own sweeps are in astc_internals_test.c3.)
module goggles::tests::formats::astc;
import goggles::formats::astc;
import goggles::formats::zstd;
import goggles::core::bytes;
import std::io, std::io::file;

const String ROMFS = "D:/Emulation/ROMS/Switch 2/The Legend of Zelda Ocarina of Time_extracted/romfs/";

// ----------------------------------------------------------------------------------------------- the Zig tests

fn void a_dual_plane_block_with_a_part_filled_last_group_of_quints_decodes_as_the_game_shows_it() @test
{
	// a block of the game's Animal_Fish_Bass icon (block 7, 21): mode 0x452 (4x4 weights, dual plane, quints), endpoint
	// mode 10. Its 32 weights end in a group of quints that isn't full; reading the missing bits from the endpoint data
	// instead of as zeros gave a stray transparent texel. Expected: the texels another decoder (texture2ddecoder) gives
	char[astc::BLOCK_SIZE] block = { 0x52, 0x44, 0xab, 0xfa, 0xb8, 0x20, 0x98, 0xe9, 0x85, 0xfc, 0x1a, 0x85, 0xff, 0xa0, 0xf9, 0x07 };
	char[4][16] other_decoder = {
		{ 105, 102, 94, 0 },  { 189, 184, 170, 191 }, { 217, 212, 196, 255 }, { 217, 212, 196, 255 },
		{ 161, 157, 145, 0 }, { 189, 184, 170, 191 }, { 217, 212, 196, 255 }, { 217, 212, 196, 255 },
		{ 161, 157, 145, 0 }, { 161, 157, 145, 128 }, { 217, 212, 196, 255 }, { 217, 212, 196, 255 },
		{ 133, 129, 120, 0 }, { 133, 129, 120, 64 },  { 217, 212, 196, 255 }, { 217, 212, 196, 255 },
	};
	// what the Zig reference gives, exactly
	char[4][16] zig_reference = {
		{ 105, 102, 94, 0 },  { 189, 185, 171, 191 }, { 217, 212, 196, 255 }, { 217, 212, 196, 255 },
		{ 161, 157, 145, 0 }, { 189, 185, 171, 191 }, { 217, 212, 196, 255 }, { 217, 212, 196, 255 },
		{ 161, 157, 145, 0 }, { 161, 157, 145, 128 }, { 217, 212, 196, 255 }, { 217, 212, 196, 255 },
		{ 133, 130, 119, 0 }, { 133, 130, 119, 64 },  { 217, 212, 196, 255 }, { 217, 212, 196, 255 },
	};
	astc::Rgba[astc::TEXELS_PER_BLOCK] texels;
	astc::decode_block(&block, &texels);
	foreach (i, texel : texels)
	{
		char[4] got = { texel.r, texel.g, texel.b, texel.a };
		// decoders may round the last step differently: within 2
		for (int channel = 0; channel < 4; channel++)
		{
			int difference = (int)got[channel] - (int)other_decoder[i][channel];
			assert(difference >= -2 && difference <= 2);
		}
		assert(got == zig_reference[i]);
	}
}

fn void a_solid_block_decodes_to_its_colour() @test
{
	astc::Rgba color = { .r = 10, .g = 200, .b = 30, .a = 128 };
	astc::Rgba[astc::TEXELS_PER_BLOCK] texels;
	char[astc::BLOCK_SIZE] block = astc::solid_block(color);
	astc::decode_block(&block, &texels);
	foreach (texel : texels) assert(texel.equals(color));
}

fn void a_solid_block_reads_back_as_its_colour_and_is_recognised_as_transparent_only_at_alpha_0() @test
{
	astc::Rgba purple = { .r = 176, .g = 92, .b = 255, .a = 255 };
	char[astc::BLOCK_SIZE] block = astc::solid_block(purple);
	assert(astc::solid_color(&block)!!.equals(purple));
	assert(!astc::is_fully_transparent(&block));
	char[astc::BLOCK_SIZE] clear = astc::solid_block({ .r = 255, .g = 255, .b = 255, .a = 0 });
	assert(astc::is_fully_transparent(&clear));
	// bit for bit the game's own empty block (the most common block of Logo_USEU_00): white, alpha 0, no extent
	// (0x0000FFFF_FFFFFFFF_FFFFFFFF_FFFFFDFC little endian)
	assert(clear == (char[16]){ 0xFC, 0xFD, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00 });
}

fn void transparent_void_extent_blocks_are_recognised() @test
{
	// void extent, LDR, no extent coordinates (all ones), colour RGBA16 = (0, 0, 0, 0)
	uint128 bits = 0x1FC | (0b11 << 10);
	bits |= (((uint128)1 << 52) - 1) << 12;
	char[astc::BLOCK_SIZE] block = little_endian_block(bits);
	assert(astc::is_fully_transparent(&block));
	// the same with alpha 0xFFFF: opaque
	block = little_endian_block(bits | ((uint128)0xFFFF << 112));
	assert(!astc::is_fully_transparent(&block));
}

// ----------------------------------------------------------------------------------------------- edge cases

fn void hdr_void_extents_and_footprints_outside_4_to_12_give_the_error_colour() @test
{
	astc::Rgba[astc::MAX_FOOTPRINT_TEXELS] texels;
	// an HDR void extent (bit 9 set): not a solid colour, and the error colour when decoded
	char[astc::BLOCK_SIZE] hdr = little_endian_block(0x1FC | (1 << 9) | (0b11 << 10) | ((uint128)0x3C00 << 64));
	assert(!astc::is_fully_transparent(&hdr));
	assert(@catch(astc::solid_color(&hdr)) == astc::NOT_SOLID_BLOCK);
	astc::decode_block_of_footprint(&hdr, 4, 4, &texels);
	foreach (texel : texels[:16]) assert(texel.equals(astc::ERROR_COLOR));

	// a good solid block in a 3x5 or 13x4 footprint: the error colour over exactly that many texels
	char[astc::BLOCK_SIZE] gray = astc::solid_block({ .r = 128, .g = 128, .b = 128, .a = 255 });
	astc::Rgba untouched = { .r = 1, .g = 2, .b = 3, .a = 4 };
	texels[..] = untouched;
	astc::decode_block_of_footprint(&gray, 3, 5, &texels);
	foreach (i, texel : texels) assert(texel.equals(i < 15 ? astc::ERROR_COLOR : untouched));
	texels[..] = untouched;
	astc::decode_block_of_footprint(&gray, 13, 4, &texels);
	foreach (i, texel : texels) assert(texel.equals(i < 52 ? astc::ERROR_COLOR : untouched));
	// and 12x12 is fine
	astc::decode_block_of_footprint(&gray, 12, 12, &texels);
	foreach (texel : texels) assert(texel.equals({ .r = 128, .g = 128, .b = 128, .a = 255 }));

	// a reserved block mode (low 11 bits 0): the error colour
	char[astc::BLOCK_SIZE] reserved;
	astc::decode_block_of_footprint(&reserved, 8, 8, &texels);
	foreach (texel : texels[:64]) assert(texel.equals(astc::ERROR_COLOR));
}

// ----------------------------------------------------------------------------------------------- parity with Zig

fn char[astc::BLOCK_SIZE] little_endian_block(uint128 bits) @local
{
	char[astc::BLOCK_SIZE] block;
	for (usz i = 0; i < astc::BLOCK_SIZE; i++) block[i] = (char)(bits >> (8 * i));
	return block;
}

<* FNV-1a 64 over bytes. *>
struct DecodedOutputHash @local
{
	ulong value;
}

fn DecodedOutputHash new_output_hash() @local => { 0xcbf29ce484222325 };

fn void DecodedOutputHash.add(&self, char[] data)
{
	foreach (b : data)
	{
		self.value ^= b;
		self.value *= 0x100000001b3;
	}
}

<*
 Adds everything the public API says about one block to `hash`: its texels in the footprint (RGBA each), whether it
 is fully transparent, and its solid colour (1, RGBA) or none (five zeros). The Zig program hashed the same bytes.
*>
fn void hash_block_output(DecodedOutputHash* hash, char[astc::BLOCK_SIZE]* block, uint footprint_width, uint footprint_height) @local
{
	astc::Rgba[astc::MAX_FOOTPRINT_TEXELS] texels;
	astc::decode_block_of_footprint(block, footprint_width, footprint_height, &texels);
	foreach (texel : texels[:footprint_width * footprint_height])
	{
		char[4] rgba = { texel.r, texel.g, texel.b, texel.a };
		hash.add(&rgba);
	}
	char[1] transparent = { astc::is_fully_transparent(block) ? 1 : 0 };
	hash.add(&transparent);
	char[5] solid;
	if (try color = astc::solid_color(block)) solid = { 1, color.r, color.g, color.b, color.a };
	hash.add(&solid);
}

<* splitmix64, as the Zig program used. *>
struct BlockGenerator @local
{
	ulong state;
}

fn ulong BlockGenerator.next(&self)
{
	self.state += 0x9E3779B97F4A7C15;
	ulong z = self.state;
	z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
	z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
	return z ^ (z >> 31);
}

<* The block modes whose weight grid fits a 4x4 footprint with 24..96 weight bits (printed by the Zig program). *>
const uint128[*] VALID_4X4_BLOCK_MODES @local = {
	0x013, 0x022, 0x023, 0x032, 0x033, 0x042, 0x043, 0x051, 0x052, 0x053, 0x15f, 0x1af, 0x1bf, 0x1ce, 0x1cf, 0x1de,
	0x1df, 0x201, 0x202, 0x203, 0x211, 0x212, 0x213, 0x221, 0x222, 0x223, 0x231, 0x232, 0x233, 0x241, 0x242, 0x243,
	0x251, 0x252, 0x253, 0x32e, 0x32f, 0x33e, 0x33f, 0x34d, 0x34e, 0x34f, 0x35d, 0x35e, 0x35f, 0x38e, 0x38f, 0x39e,
	0x39f, 0x3ad, 0x3ae, 0x3af, 0x3bd, 0x3be, 0x3bf, 0x3cd, 0x3ce, 0x3cf, 0x3dd, 0x3de, 0x3df, 0x402, 0x403, 0x411,
	0x412, 0x413, 0x421, 0x422, 0x423, 0x431, 0x432, 0x433, 0x441, 0x442, 0x443, 0x451, 0x452, 0x453, 0x51f, 0x52e,
	0x52f, 0x53e, 0x53f, 0x54e, 0x54f, 0x55d, 0x55e, 0x55f, 0x58e, 0x58f, 0x59e, 0x59f, 0x5ae, 0x5af, 0x5bd, 0x5be,
	0x5bf, 0x5cd, 0x5ce, 0x5cf, 0x5dd, 0x5de, 0x5df, 0x601, 0x602, 0x603, 0x611, 0x612, 0x613, 0x621, 0x622, 0x631,
	0x70d, 0x70e, 0x70f, 0x71d, 0x71e, 0x71f, 0x72d, 0x72e, 0x72f, 0x73d, 0x73e, 0x73f, 0x74d, 0x74e, 0x74f, 0x75d,
	0x75e, 0x75f, 0x78d, 0x78e, 0x78f, 0x79d, 0x79e, 0x79f, 0x7ad, 0x7ae, 0x7af, 0x7bd, 0x7be, 0x7bf, 0x7cd, 0x7ce,
	0x7dd,
};

<* The ASTC footprints the BNTX format words name, 4x4 to 12x12. *>
const uint[2][14] GAME_FOOTPRINTS @local = {
	{ 4, 4 }, { 5, 4 }, { 5, 5 }, { 6, 5 }, { 6, 6 }, { 8, 5 }, { 8, 6 },
	{ 8, 8 }, { 10, 5 }, { 10, 6 }, { 10, 8 }, { 10, 10 }, { 12, 10 }, { 12, 12 },
};

<* Generated block `index` (of nine kinds in turn) and its footprint. *>
fn void generate_block(ulong index, BlockGenerator* generator, char[astc::BLOCK_SIZE]* block, uint* footprint_width, uint* footprint_height) @local
{
	ulong low = generator.next();
	ulong high = generator.next();
	ulong choice = generator.next();
	uint128 bits = ((uint128)high << 64) | low;
	uint128 every_mode = (index / 9) % 2048;
	uint128[10] ldr_endpoint_modes = { 0, 1, 4, 5, 6, 8, 9, 10, 12, 13 };
	uint128 ldr_endpoint_mode = ldr_endpoint_modes[(choice >> 50) % 10];
	uint128 valid_mode = VALID_4X4_BLOCK_MODES[(choice >> 54) % (ulong)VALID_4X4_BLOCK_MODES.len];
	uint128 partition_count_bits = (uint128)(1 + (choice >> 2) % 3) << 11;
	uint128 partition_seed_bits = (uint128)((choice >> 13) & 0x3FF) << 13;
	switch (index % 9)
	{
		case 1: // a random block mode
			bits = (bits & ~(uint128)0x7FF) | (choice & 0x7FF);
		case 2: // every block mode in turn
			bits = (bits & ~(uint128)0x7FF) | every_mode;
		case 3: // every block mode, random partition count, seed and endpoint-mode bits
			bits = (bits & ~(((uint128)1 << 29) - 1)) | every_mode | ((uint128)((choice >> 11) & 3) << 11)
				| partition_seed_bits | ((uint128)((choice >> 23) & 0x3F) << 23);
		case 4: // a void extent, LDR or HDR
			bits = (bits & ~(uint128)0x1FF) | 0x1FC;
		case 5: // every block mode, one partition, any endpoint mode
			bits = (bits & ~(((uint128)1 << 17) - 1)) | every_mode | ((uint128)((choice >> 13) & 0xF) << 13);
		case 6: // one partition, an LDR endpoint mode
			bits = (bits & ~(((uint128)1 << 17) - 1)) | valid_mode | (ldr_endpoint_mode << 13);
		case 7: // 2..4 partitions sharing an LDR endpoint mode
			bits = (bits & ~(((uint128)1 << 29) - 1)) | valid_mode | partition_count_bits | partition_seed_bits
				| (ldr_endpoint_mode << 25);
		case 8: // 2..4 partitions, an endpoint-mode class each
			bits = (bits & ~(((uint128)1 << 29) - 1)) | valid_mode | partition_count_bits | partition_seed_bits
				| ((uint128)(1 + (choice >> 5) % 3) << 23) | ((uint128)((choice >> 23) & 0xF) << 25);
		default: // random bits
			break;
	}
	*block = little_endian_block(bits);
	ulong footprint_pick = (choice >> 32) % 28;
	ulong outside_pick = (choice >> 40) & 63;
	if (outside_pick == 0)
	{
		*footprint_width = 13;
		*footprint_height = 4;
	}
	else if (outside_pick == 1)
	{
		*footprint_width = 3;
		*footprint_height = 5;
	}
	else if (footprint_pick < 14)
	{
		*footprint_width = GAME_FOOTPRINTS[footprint_pick][0];
		*footprint_height = GAME_FOOTPRINTS[footprint_pick][1];
	}
	else
	{
		*footprint_width = 4;
		*footprint_height = 4;
	}
}

fn void generated_blocks_decode_as_in_zig() @test
{
	BlockGenerator generator = { 0x6F6F7461737463 };
	DecodedOutputHash hash = new_output_hash();
	ulong error_colored = 0;
	char[astc::BLOCK_SIZE] block;
	uint footprint_width;
	uint footprint_height;
	for (ulong index = 0; index < 200_000; index++)
	{
		generate_block(index, &generator, &block, &footprint_width, &footprint_height);
		hash_block_output(&hash, &block, footprint_width, footprint_height);
		astc::Rgba[astc::MAX_FOOTPRINT_TEXELS] texels;
		astc::decode_block_of_footprint(&block, footprint_width, footprint_height, &texels);
		if (texels[0].equals(astc::ERROR_COLOR)) error_colored++;
	}
	assert(hash.value == 0x5934aca5a84c46a1);
	assert(error_colored == 145_787);
}

// ----------------------------------------------------------------------------------------------- the game's textures

struct PinnedTexture @local
{
	String relative_path;
	uint footprint_width;
	uint footprint_height;
	usz block_count;
	ulong output_hash;
}

<* One texture file per footprint the game uses: every block of every mip level of each of its ASTC textures. *>
const PinnedTexture[*] PINNED_TEXTURES @local = {
	{ "UI/Tex/Icon/Animal_Fish_Bass.bntx.zs", 4, 4, 11264, 0x413bc03d64392f37 },
	{ "Tex/Etc_MoonDemo_A_Alb.bntx.zs", 5, 4, 18016, 0x9ce4a25a7db67e8a },
	{ "Tex/Eyebrow_Npc_Hylia_WU_Sheik_Nrm.bntx.zs", 5, 5, 33824, 0xd9b3af722926ff55 },
	{ "Tex/Eyelash_CmnTex_Chara_Nrm.bntx.zs", 6, 5, 12800, 0xab3c14d57156ecba },
	{ "Tex/Chimney_Graveyard_Assets_B_Alb.bntx.zs", 6, 6, 5344, 0x9c03dae41b0ee307 },
	{ "Tex/CmnTex_Map_DetailMap_Wood_A_Alb.bntx.zs", 8, 5, 4704, 0xfb819d099e0d0133 },
	{ "Tex/CmnTex_Map_CityPartsFar_House_E_04_Alb.bntx.zs", 8, 6, 7872, 0x193124865a45025c },
	{ "Tex/CmnTex_Map_CityPropsSet_Land_GerudoValley_Table_A_01_Alb.bntx.zs", 8, 8, 5344, 0x09a63d57a8a8c25c },
	{ "Tex/CmnTex_Map_Destructed_Wood_Section_A_01_Alb.bntx.zs", 10, 8, 4736, 0x11be174eb8021fa2 },
	{ "Tex/CmnTex_Chara_Mt_Skin_Npc_Hylia_WF_001_Alb.bntx.zs", 10, 10, 5376, 0xe516777878180ee6 },
	{ "Tex/CmnTex_Map_GeneralHgt_Gn0.bntx.zs", 12, 10, 3680, 0x1f917301676f6538 },
	{ "Tex/Etc_Zora_SceneConnectBG_A_Emc.bntx.zs", 12, 12, 5632, 0xaa0b4d05d6300dee },
};

fn bool romfs_is_here() @local
{
	if (file::is_dir(ROMFS)) return true;
	io::printn("[astc_test] romfs not found: skipping the real-texture checks");
	return false;
}

<*
 Hashes every block of every ASTC texture in BNTX file `data` (texture by texture, each one's image data in 16-byte
 steps, its whole size: every mip level), as the Zig program did; returns the block count. Reads the BNTX header as
 formats/bntx.zig does (texture count at 0x24, BRTI table at 0x28; format at BRTI + 0x1C, image size at + 0x50, mip
 offsets at + 0x70). Checks every texture is ASTC of `footprint_width` x `footprint_height`.
*>
fn usz hash_texture_blocks(DecodedOutputHash* hash, char[] data, uint footprint_width, uint footprint_height) @local
{
	assert((String)data[:4] == "BNTX");
	uint texture_count = bytes::u32_at(data, 0x24)!!;
	sz info_table = (sz)bytes::u64_at(data, 0x28)!!;
	usz block_count = 0;
	for (uint index = 0; index < texture_count; index++)
	{
		sz info = (sz)bytes::u64_at(data, info_table + (sz)index * 8)!!;
		assert((String)data[info:4] == "BRTI");
		uint format = bytes::u32_at(data, info + 0x1C)!!;
		uint footprint_index = (format >> 8) - 0x2d;
		assert(footprint_index < GAME_FOOTPRINTS.len);
		assert(GAME_FOOTPRINTS[footprint_index][0] == footprint_width && GAME_FOOTPRINTS[footprint_index][1] == footprint_height);
		sz image_offset = (sz)bytes::u64_at(data, (sz)bytes::u64_at(data, info + 0x70)!!)!!;
		sz image_size = bytes::u32_at(data, info + 0x50)!!;
		char[] image = data[image_offset:image_size];
		for (usz at = 0; at + astc::BLOCK_SIZE <= image.len; at += astc::BLOCK_SIZE)
		{
			hash_block_output(hash, (char[astc::BLOCK_SIZE]*)&image[at], footprint_width, footprint_height);
			block_count++;
		}
	}
	return block_count;
}

fn void one_game_texture_of_each_footprint_decodes_as_in_zig() @test
{
	if (!romfs_is_here()) return;
	foreach (texture : PINNED_TEXTURES)
	{
		@pool()
		{
			String path = ROMFS.tconcat(texture.relative_path);
			char[] compressed = file::load(tmem, path)!!;
			char[] data = zstd::decompress_plain(tmem, compressed)!!;
			DecodedOutputHash hash = new_output_hash();
			usz block_count = hash_texture_blocks(&hash, data, texture.footprint_width, texture.footprint_height);
			assert(block_count == texture.block_count, "%s: %d blocks", texture.relative_path, block_count);
			assert(hash.value == texture.output_hash, "%s: hash %016x", texture.relative_path, hash.value);
		};
	}
}
