// BNTX texture archives (UI/Layout2Archive/*.bntx.zs, UI/Tex/Icon/*.bntx.zs): finding one texture's image data and the
// place of each of its blocks in it, so blocks can be rewritten in place. Translated from the Zig src/formats/bntx.zig
// (release 0.8.9).
//
// Read from the remake's Title archive (the layout's pictures): a "BNTX" file whose platform header ("Ounc", the
// Switch 2) holds the texture count at 0x24 and the address of a table of BRTI (texture info) addresses at 0x28. Each
// BRTI gives the texture's format, size, mip count, block height (the low 3 bits of its size-range word) and the
// address of its mip offsets, which are absolute file offsets into the BRTD data block.
//
// Image data is block linear, as on the Switch: GOBs of 512 bytes (64 bytes x 8 rows), stacked `block height` GOBs
// tall, row by row of such stacks. Inside a GOB the Switch 2 orders its 16-byte elements differently from the Switch:
// element (x, y) of the GOB's 4 x 8 is at bits y0, y1, x0, y2, x1 of its index (lowest first), where the Switch has
// y0, x0, y1, y2, x1. Found by trying every order on the title logo (Title Logo_USEU_00): this one gives the smoothest
// picture (95.8% of neighbouring empty blocks alike, the Switch's 90.3%), and blocks written with the Switch's order
// showed as broken letters (test report, 0.8.4). A compressed texture's "pixels" here are its 4x4 blocks (16 bytes
// each for ASTC 4x4).
// Reading supports 2D textures, mip level 0 (of any array layer: `Texture.layer_data_offset`).
//
// Malformed files give bytes::INVALID_DATA (Zig: error.InvalidData). Where Zig would stop on an overflowing offset
// (an address above sz::max, an image block before the start of the file), this returns INVALID_DATA instead.
module goggles::formats::bntx;
import goggles::core::bytes;

const String FILE_MAGIC @local = "BNTX";
const String TEXTURE_INFO_MAGIC @local = "BRTI";
const String IMAGE_DATA_MAGIC @local = "BRTD";
const String RELOCATION_TABLE_MAGIC @local = "_RLT";
const sz TEXTURE_COUNT_OFFSET @local = 0x24;
const sz TEXTURE_INFO_TABLE_OFFSET @local = 0x28;

<* BNTX format words (high byte: the type, low byte: the encoding): ASTC 4x4 is type 0x2d. *>
const uint FORMAT_ASTC_4X4_TYPE = 0x2d;
<* BC1 with sRGB encoding (type 0x1a, encoding 06): what `rebuild_with_image` writes for a recolored texture. *>
const uint FORMAT_BC1_SRGB = 0x1a06;
const uint FORMAT_BC3_SRGB = 0x1c06;

<*
 Where each output channel comes from when a Texture is made by hand (Zig's field default): the stored R, G, B, A.
 C3 structs have no field defaults, so set `.channel_sources = bntx::DEFAULT_CHANNEL_SOURCES` explicitly.
*>
const char[4] DEFAULT_CHANNEL_SOURCES = { 2, 3, 4, 5 };

<* ASTC's types run from 4x4 (0x2d) to 12x12 (0x3a), in this order of block footprints. *>
const uint[2][14] ASTC_FOOTPRINTS @local = {
	{ 4, 4 }, { 5, 4 }, { 5, 5 }, { 6, 5 }, { 6, 6 }, { 8, 5 }, { 8, 6 },
	{ 8, 8 }, { 10, 5 }, { 10, 6 }, { 10, 8 }, { 10, 10 }, { 12, 10 }, { 12, 12 },
};

<*
 The block footprint (width, height in texels) of an ASTC format word. Returns false (and leaves `footprint` alone) for
 any other format (Zig: null).
*>
fn bool astc_footprint(uint format, uint[2]* footprint)
{
	uint format_type = format >> 8;
	if (format_type < FORMAT_ASTC_4X4_TYPE || format_type >= FORMAT_ASTC_4X4_TYPE + ASTC_FOOTPRINTS.len) return false;
	*footprint = ASTC_FOOTPRINTS[format_type - FORMAT_ASTC_4X4_TYPE];
	return true;
}

<*
 The image data of one mip level in GOB rows of one GOB (block height 1, as the game's tunic textures and the Linkle
 mod's have): its 8-row strips of `width_bytes`, each padded to whole GOBs.
*>
fn usz level_size_with_one_gob_blocks(usz width_bytes, usz element_rows)
{
	return ((width_bytes + 63) / 64) * ((element_rows + 7) / 8) * 512;
}

<* One texture's level-0 image: where it is and how it is laid out. *>
struct Texture
{
	char[] name; // a view into the file's data
	uint format;
	uint width;
	uint height;
	uint block_height_gobs; // GOBs per block (2^block_height_log2)
	uint mip_count;
	uint layer_count; // array layers (BRTI 0x30): 1 but for texture arrays, such as a tree billboard's 4 views
	usz data_offset; // absolute offset of mip level 0 in the file
	usz data_size;
	// Where each output channel (R, G, B, A) comes from: 0 = zero, 1 = one, 2..5 = the stored R, G, B, A (the game's
	// white song icons store R and repeat it: 2, 2, 2, 5). By hand: DEFAULT_CHANNEL_SOURCES.
	char[4] channel_sources;
	usz info_offset; // absolute offset of its BRTI (texture info), for `set_format_in_place`
}

<*
 Where array layer `layer` (below `layer_count`) of the texture starts: the layers' mip chains are the same size and
 one after another, so each takes an equal share of the image.
*>
fn usz Texture.layer_data_offset(self, uint layer) => self.data_offset + (usz)layer * (self.data_size / self.layer_count);

<* The texture's width in compression blocks (4x4 for ASTC 4x4). *>
fn uint Texture.blocks_wide(self) => (self.width + 3) / 4;

<* The texture's height in compression blocks. *>
fn uint Texture.blocks_high(self) => (self.height + 3) / 4;

<* The file offset of block (`block_x`, `block_y`) of a texture with 16-byte blocks. *>
fn usz Texture.block_offset(self, uint block_x, uint block_y)
{
	return self.data_offset + block_linear_offset(block_x, block_y, self.blocks_wide(), self.block_height_gobs);
}

<*
 The offset of element (`x`, `y`) in a block-linear image `width_elements` wide, of 16-byte elements, with blocks
 `block_height_gobs` GOBs tall (the Switch 2's order inside a GOB, see above).
*>
fn usz block_linear_offset(uint x, uint y, uint width_elements, uint block_height_gobs)
{
	const usz BYTES_PER_ELEMENT = 16;
	return block_linear_byte_offset((usz)x * BYTES_PER_ELEMENT, y, (usz)width_elements * BYTES_PER_ELEMENT, block_height_gobs);
}

<*
 The offset of byte `x_bytes` of row `y` in a block-linear image whose rows are `width_bytes` long, with blocks
 `block_height_gobs` GOBs tall: the Switch 2's order inside a GOB (see above) at the level of bytes, so it serves
 8-byte elements (BC1) as well as 16-byte ones. The Playable Linkle mod's BC1 tunic textures read as a clean picture
 with this order and as a scrambled one with the Switch's.
*>
fn usz block_linear_byte_offset(usz x_bytes, usz y, usz width_bytes, usz block_height_gobs)
{
	const usz GOB_WIDTH_BYTES = 64;
	const usz GOB_HEIGHT_ROWS = 8;
	const usz GOB_SIZE = 512;
	usz width_in_gobs = (width_bytes + GOB_WIDTH_BYTES - 1) / GOB_WIDTH_BYTES;
	usz block_rows = GOB_HEIGHT_ROWS * block_height_gobs;
	usz gob_address = (y / block_rows) * GOB_SIZE * block_height_gobs * width_in_gobs
		+ (x_bytes / GOB_WIDTH_BYTES) * GOB_SIZE * block_height_gobs
		+ ((y % block_rows) / GOB_HEIGHT_ROWS) * GOB_SIZE;
	usz x_in_gob = x_bytes % GOB_WIDTH_BYTES; // 0..63
	usz y_in_gob = y % GOB_HEIGHT_ROWS; // 0..7
	// byte bits 0..3 stay; then y0, y1, x4, y2, x5
	usz byte_in_gob = (x_in_gob & 15) | (y_in_gob & 1) << 4 | ((y_in_gob >> 1) & 1) << 5
		| ((x_in_gob >> 4) & 1) << 6 | (y_in_gob >> 2) << 7 | ((x_in_gob >> 5) & 1) << 8;
	return gob_address + byte_in_gob;
}

<* How many textures BNTX file `data` holds. *>
fn uint? texture_count(char[] data)
{
	if (data.len < 0x40 || (String)data[:4] != FILE_MAGIC) return bytes::INVALID_DATA~;
	return bytes::u32_at(data, TEXTURE_COUNT_OFFSET);
}

<* Texture `index` (below `texture_count`) of BNTX file `data`. Its name points into `data`. *>
fn Texture? texture_at(char[] data, uint index)
{
	if (index >= texture_count(data)!) return bytes::INVALID_DATA~;
	sz table = file_address_at(data, TEXTURE_INFO_TABLE_OFFSET)!;
	sz info = file_address_at(data, table + (sz)index * 8)!;
	if (!has_magic_at(data, info, TEXTURE_INFO_MAGIC)!) return bytes::INVALID_DATA~;
	sz name_at = file_address_at(data, info + 0x60)!;
	ushort name_length = bytes::u16_at(data, name_at)!;
	sz mip_table = file_address_at(data, info + 0x70)!;
	char[] channel_bytes = bytes::slice_at(data, info + 0x58, info + 0x5C)!;
	Texture texture = {
		.name = bytes::slice_at(data, name_at + 2, name_at + 2 + name_length)!,
		.format = bytes::u32_at(data, info + 0x1C)!,
		.width = bytes::u32_at(data, info + 0x24)!,
		.height = bytes::u32_at(data, info + 0x28)!,
		.block_height_gobs = (uint)1 << (bytes::u32_at(data, info + 0x34)! & 7),
		.mip_count = bytes::u16_at(data, info + 0x16)!,
		.layer_count = max(bytes::u32_at(data, info + 0x30)!, 1u),
		.data_offset = (usz)file_address_at(data, mip_table)!,
		.data_size = bytes::u32_at(data, info + 0x50)!,
		.info_offset = (usz)info,
	};
	texture.channel_sources[..] = channel_bytes[:4];
	// data_offset + data_size > data.len, without wrapping
	if (texture.data_size > data.len || texture.data_offset > data.len - texture.data_size) return bytes::INVALID_DATA~;
	return texture;
}

<*
 A copy of single-texture BNTX file `original` whose image is `level_images` (every mip level, each already block
 linear with one-GOB blocks and padded to whole GOBs: `level_size_with_one_gob_blocks`) in format `new_format`. The
 texture keeps its name, size, mip count, array layers and channels. A texture array's images are its layers one
 after another, each layer's whole mip chain (`mip count` levels) before the next layer's; the mip offsets point at
 the first layer's levels (the next layers follow at the layer's size: with one-GOB blocks every level is whole GOBs,
 so a layer's chain needs no more alignment). What moves: the image's size (BRTI 0x50), the mip offsets, the
 BRTD block's size, and the relocation table after it (its position, its own position field and its image section's
 size), and the file's size. This is the layout of the game's own files and of the Linkle mod's BC1 tunic textures,
 which differ from the game's only in these fields.
 The result is owned by `allocator`.
*>
fn char[]? rebuild_with_image(Allocator allocator, char[] original, uint new_format, char[][] level_images)
{
	if (texture_count(original)! != 1) return bytes::INVALID_DATA~;
	sz table = file_address_at(original, TEXTURE_INFO_TABLE_OFFSET)!;
	sz info = file_address_at(original, table)!;
	usz mip_count = bytes::u16_at(original, info + 0x16)!;
	usz layer_count = (usz)max(bytes::u32_at(original, info + 0x30)!, 1u);
	if (level_images.len != mip_count * layer_count) return bytes::INVALID_DATA~;
	sz mip_table = file_address_at(original, info + 0x70)!;
	sz image_start = file_address_at(original, mip_table)!;
	// the image data block: "BRTD", 4 bytes, its size (u64), then the image
	if (image_start < 0x10) return bytes::INVALID_DATA~; // Zig: the subtraction below overflows
	sz image_block = image_start - 0x10;
	if (!has_magic_at(original, image_block, IMAGE_DATA_MAGIC)!) return bytes::INVALID_DATA~;
	sz relocation_table = bytes::u32_at(original, 0x18)!;
	if (relocation_table < image_start || relocation_table > original.len) return bytes::INVALID_DATA~;
	if (!has_magic_at(original, relocation_table, RELOCATION_TABLE_MAGIC)!) return bytes::INVALID_DATA~;
	char[] relocation_bytes = original[relocation_table..];

	sz image_size = 0;
	foreach (level_image : level_images) image_size += level_image.len;
	sz new_relocation_table = bytes::align_up(image_start + image_size, 0x1000);
	sz new_length = new_relocation_table + relocation_bytes.len;
	char[] out = alloc::alloc_array(allocator, char, new_length);
	out[:image_start] = original[:image_start];
	sz level_start = image_start;
	foreach (usz level, level_image : level_images)
	{
		out[level_start:level_image.len] = level_image[..];
		if (level < mip_count) bytes::put_u64(out, mip_table + 8 * (sz)level, (ulong)level_start);
		level_start += level_image.len;
	}
	foreach (&padding_byte : out[level_start:new_relocation_table - level_start]) *padding_byte = 0;
	out[new_relocation_table..] = relocation_bytes[..];

	if (catch failure = finish_rebuilt_headers(out, original, new_format, info, image_size, image_block,
		new_relocation_table, new_length, relocation_table))
	{
		alloc::free(allocator, out.ptr);
		return failure~;
	}
	return out;
}

<*
 The header fields `rebuild_with_image` rewrites once the image and the relocation table are in place (Zig's tail of
 rebuildWithImage; split out so the copy is freed on any fault).
*>
fn void? finish_rebuilt_headers(char[] out, char[] original, uint new_format, sz info, sz image_size, sz image_block,
	sz new_relocation_table, sz new_length, sz relocation_table) @local
{
	bytes::put_u32(out, info + 0x1C, new_format);
	// block height: one GOB (the low 3 bits are its log2)
	bytes::put_u32(out, info + 0x34, bytes::u32_at(original, info + 0x34)! & ~(uint)7);
	bytes::put_u32(out, info + 0x50, u32_or_invalid(image_size)!);
	bytes::put_u64(out, image_block + 8, (ulong)(new_relocation_table - image_block));
	bytes::put_u32(out, 0x18, u32_or_invalid(new_relocation_table)!);
	bytes::put_u32(out, 0x1C, u32_or_invalid(new_length)!);
	// the relocation table: its own position, then sections of 0x18 bytes {u64, position u32, size u32, u32, u32}
	bytes::put_u32(out, new_relocation_table + 4, u32_or_invalid(new_relocation_table)!);
	uint section_count = bytes::u32_at(original, relocation_table + 8)!;
	for (sz section_index = 0; section_index < section_count; section_index++)
	{
		sz section = new_relocation_table + 0x10 + 0x18 * section_index;
		if (bytes::u32_at(out, section + 8)! == image_block)
		{
			bytes::put_u32(out, section + 12, u32_or_invalid(new_relocation_table - image_block)!);
		}
	}
}

<*
 Sets texture `texture`'s format word (read from `data` by `texture_at` / `find_texture`) to `new_format`, in place.
 Only for a format of the same block size and bytes per block, whose image takes the same bytes in the same
 block-linear places: ASTC 4x4 and BC3 (both 4x4 texels in 16 bytes), so a picture can be rewritten as BC3 over its
 ASTC blocks without anything else in the archive moving.
*>
fn void? set_format_in_place(char[] data, Texture texture, uint new_format)
{
	if (!has_magic_at(data, (sz)texture.info_offset, TEXTURE_INFO_MAGIC)!) return bytes::INVALID_DATA~;
	bytes::put_u32(data, (sz)texture.info_offset + 0x1C, new_format);
}

<*
 Looks for the texture named `name` in BNTX file `data`: true and `found` filled in when there is one, false when the
 file has none by that name (Zig: null), a fault when the file is malformed.
*>
fn bool? find_texture(char[] data, String name, Texture* found)
{
	uint count = texture_count(data)!;
	for (uint index = 0; index < count; index++)
	{
		Texture texture = texture_at(data, index)!;
		if ((String)texture.name == name)
		{
			*found = texture;
			return true;
		}
	}
	return false;
}

// ---------------------------------------------------------------------------------------------------------- helpers

<*
 The u64 file address stored at `offset`, as an offset. INVALID_DATA when it is above sz::max (Zig's std.math.cast to
 usize can't fail on 64-bit, but such an address then overflows Zig's next addition).
*>
fn sz? file_address_at(char[] data, sz offset) @local
{
	ulong address = bytes::u64_at(data, offset)!;
	if (address > (ulong)sz::max) return bytes::INVALID_DATA~;
	return (sz)address;
}

<* True when the 4 bytes at `offset` are `magic`; INVALID_DATA when they are outside the data. *>
fn bool? has_magic_at(char[] data, sz offset, String magic) @local
{
	if (offset < 0) return bytes::INVALID_DATA~;
	return (String)bytes::slice_at(data, offset, offset + 4)! == magic;
}

<* `value` as a u32 field, or INVALID_DATA when it doesn't fit (Zig: std.math.cast(u32, ...) orelse InvalidData). *>
fn uint? u32_or_invalid(sz value) @local
{
	if (value < 0 || value > uint::max) return bytes::INVALID_DATA~;
	return (uint)value;
}
