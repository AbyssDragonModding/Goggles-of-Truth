// goggles::formats::texture_encode: an artist's picture made into a game texture's image (every mip level, block
// compressed and laid out block linear the way bntx wants it), and a small asset file that keeps such images, so a
// seed only copies them. Written in C3 for 0.9 (not in the Zig reference): the Archipelago item's textures
// (archipelago/item_model) and the gold pots' (generator/pickups_gold_pots, made by scripts/import_gold_pot_textures).
//
// Encodings: a colour map as BC1 (sRGB), a grey map as BC4 (its red), a normal map as BC5 (its red and green: X and
// Y; the game's shader rebuilds Z, as from its own normal maps). Each mip level is half the one before, every texel
// the average of the texels under it.
//
// The texture set file (little-endian): TEXTURE_SET_MAGIC, the version, the texture count, then for each texture its
// map name (4 bytes, zero padded), format, width, height, mip count, channel sources (4 bytes) and each level's size;
// then each texture's levels in turn.
module goggles::formats::texture_encode;
import goggles::formats::png, goggles::formats::bc1, goggles::formats::bc4, goggles::formats::bntx, goggles::core::bytes;
import std::collections::list, std::math;

<* Not a texture set file of this version, or one cut short. *>
excuse BROKEN_TEXTURE_SET;

<* BNTX format words written here besides bntx::FORMAT_BC1_SRGB: BC4 and BC5 with plain (not sRGB) values. *>
const uint FORMAT_BC4_UNORM = 0x1d01;
const uint FORMAT_BC5_UNORM = 0x1e01;

const String TEXTURE_SET_MAGIC @local = "GOTTEXST";
const uint TEXTURE_SET_VERSION @local = 1;
<* The longest map name a texture set keeps (Alb, Nrm, Rgh, Mtl, AO). *>
const usz MAP_NAME_SIZE @local = 4;
const uint MAX_LEVELS @local = 16;

enum MapKind : char
{
	ALBEDO,
	NORMAL,
	GREY,
}

<* One texture, encoded: its map name, format, size, channel sources and every mip level (block linear). *>
struct EncodedTexture
{
	String name;
	uint format;
	uint width;
	uint height;
	char[4] channel_sources;
	char[][] levels;
}

<*
 PNG file `png_file` as a `side` x `side` texture of `mip_count` levels, encoded for `kind` (its format and channel
 sources left for the caller).

 @return? png::NOT_PNG, png::UNSUPPORTED_PNG
*>
fn char[][]? levels_from_png(Allocator allocator, char[] png_file, uint side, uint mip_count, MapKind kind)
{
	png::DecodedPicture picture = png::decode_any_to_rgba(allocator, png_file)!;
	return levels_from_pixels(allocator, picture.pixels, picture.width, picture.height, side, mip_count, kind);
}

<* RGBA `pixels` (`width` x `height`) as a `side` x `side` texture of `mip_count` levels, encoded for `kind`. *>
fn char[][] levels_from_pixels(Allocator allocator, char[] pixels, uint width, uint height, uint side, uint mip_count, MapKind kind)
{
	char[] level_pixels = resampled(allocator, pixels, width, height, side, side);
	char[][] levels = alloc::new_array(allocator, char[], (sz)mip_count);
	foreach (usz level, &level_image : levels)
	{
		if (level > 0)
		{
			uint half_side = math::max(1u, side / 2);
			level_pixels = resampled(allocator, level_pixels, side, side, half_side, half_side);
			side = half_side;
		}
		*level_image = encode_level(allocator, level_pixels, side, side, kind);
	}
	return levels;
}

<*
 RGBA `pixels` (`width` x `height`) resampled to `new_width` x `new_height`: each new texel the average of the old
 texels its area covers (whole texels: those it touches).
*>
fn char[] resampled(Allocator allocator, char[] pixels, uint width, uint height, uint new_width, uint new_height)
{
	char[] result = alloc::new_array(allocator, char, (sz)new_width * new_height * 4);
	for (uint y = 0; y < new_height; y++)
	{
		uint first_row = (uint)((ulong)y * height / new_height);
		uint end_row = math::max(first_row + 1, (uint)(((ulong)y + 1) * height / new_height));
		for (uint x = 0; x < new_width; x++)
		{
			uint first_column = (uint)((ulong)x * width / new_width);
			uint end_column = math::max(first_column + 1, (uint)(((ulong)x + 1) * width / new_width));
			ulong[4] sums;
			ulong count = 0;
			for (uint row = first_row; row < end_row; row++)
			{
				for (uint column = first_column; column < end_column; column++)
				{
					usz at = ((usz)row * width + column) * 4;
					for (usz channel = 0; channel < 4; channel++) sums[channel] += pixels[at + channel];
					count++;
				}
			}
			usz target = ((usz)y * new_width + x) * 4;
			for (usz channel = 0; channel < 4; channel++) result[target + channel] = (char)((sums[channel] + count / 2) / count);
		}
	}
	return result;
}

<* One mip level (RGBA `pixels`, `width` x `height`) encoded for `kind`, block linear with one-GOB blocks. *>
fn char[] encode_level(Allocator allocator, char[] pixels, uint width, uint height, MapKind kind)
{
	usz block_size = kind == NORMAL ? bc4::BC5_BLOCK_SIZE : kind == GREY ? bc4::BLOCK_SIZE : bc1::BLOCK_SIZE;
	usz blocks_wide = ((usz)width + 3) / 4;
	usz blocks_high = ((usz)height + 3) / 4;
	usz width_bytes = blocks_wide * block_size;
	// zeroed: the padding to whole GOBs
	char[] level = alloc::new_array(allocator, char, (sz)bntx::level_size_with_one_gob_blocks(width_bytes, blocks_high));
	for (usz block_y = 0; block_y < blocks_high; block_y++)
	{
		for (usz block_x = 0; block_x < blocks_wide; block_x++)
		{
			bc1::Rgb8[bc1::TEXELS_PER_BLOCK] colors;
			char[bc4::TEXELS_PER_BLOCK] reds;
			char[bc4::TEXELS_PER_BLOCK] greens;
			for (usz texel = 0; texel < 16; texel++)
			{
				// past the edge of a small level: the edge texel again
				usz x = math::min(block_x * 4 + texel % 4, (usz)width - 1);
				usz y = math::min(block_y * 4 + texel / 4, (usz)height - 1);
				char[] rgba = pixels[(y * width + x) * 4 : 4];
				colors[texel] = { rgba[0], rgba[1], rgba[2] };
				reds[texel] = rgba[0];
				greens[texel] = rgba[1];
			}
			usz offset = bntx::block_linear_byte_offset(block_x * block_size, block_y, width_bytes, 1);
			switch (kind)
			{
				case ALBEDO: level[offset:bc1::BLOCK_SIZE] = bc1::encode_block(&colors)[..];
				case NORMAL: level[offset:bc4::BC5_BLOCK_SIZE] = bc4::encode_bc5_block(&reds, &greens)[..];
				case GREY: level[offset:bc4::BLOCK_SIZE] = bc4::encode_block(&reds)[..];
			}
		}
	}
	return level;
}

// ------------------------------------------------------------------------------------------------- texture set file

<* `textures` as a texture set file (see the top of the file). Map names are at most MAP_NAME_SIZE bytes. *>
fn char[] encode_texture_set(Allocator allocator, EncodedTexture[] textures)
{
	Buffer out;
	out.init(allocator);
	out.append((char[])TEXTURE_SET_MAGIC);
	out.append_u32(TEXTURE_SET_VERSION);
	out.append_u32((uint)textures.len);
	foreach (&texture : textures)
	{
		assert(texture.name.len <= MAP_NAME_SIZE);
		char[MAP_NAME_SIZE] name;
		name[:texture.name.len] = ((char[])texture.name)[..];
		out.append(&name);
		out.append_u32(texture.format);
		out.append_u32(texture.width);
		out.append_u32(texture.height);
		out.append_u32((uint)texture.levels.len);
		out.append(&texture.channel_sources);
		foreach (level : texture.levels) out.append_u32((uint)level.len);
	}
	foreach (&texture : textures)
	{
		foreach (level : texture.levels) out.append(level);
	}
	return out.to_owned_slice();
}

<*
 The textures of texture set file `data`. Their names and levels point into `data`; the lists are allocated with
 `allocator`.

 @return? BROKEN_TEXTURE_SET
*>
fn EncodedTexture[]? decode_texture_set(Allocator allocator, char[] data)
{
	EncodedTexture[]? textures = read_texture_set(allocator, data);
	if (catch failure = textures) return failure == mem::OUT_OF_MEMORY ? failure~ : BROKEN_TEXTURE_SET~;
	return textures;
}

fn EncodedTexture[]? read_texture_set(Allocator allocator, char[] data) @local
{
	if (data.len < TEXTURE_SET_MAGIC.len || (String)data[:TEXTURE_SET_MAGIC.len] != TEXTURE_SET_MAGIC) return BROKEN_TEXTURE_SET~;
	sz at = TEXTURE_SET_MAGIC.len;
	if (next_u32(data, &at)! != TEXTURE_SET_VERSION) return BROKEN_TEXTURE_SET~;
	uint texture_count = next_u32(data, &at)!;
	if (texture_count > 64) return BROKEN_TEXTURE_SET~;
	EncodedTexture[] textures = alloc::new_array(allocator, EncodedTexture, texture_count);
	List{uint}[] level_sizes = alloc::new_array(allocator, List{uint}, texture_count);
	foreach (usz index, &texture : textures)
	{
		char[] name = bytes::slice_at(data, at, at + (sz)MAP_NAME_SIZE)!;
		at += (sz)MAP_NAME_SIZE;
		usz name_length = 0;
		while (name_length < MAP_NAME_SIZE && name[name_length] != 0) name_length++;
		texture.name = (String)name[:name_length];
		texture.format = next_u32(data, &at)!;
		texture.width = next_u32(data, &at)!;
		texture.height = next_u32(data, &at)!;
		uint level_count = next_u32(data, &at)!;
		if (level_count > MAX_LEVELS) return BROKEN_TEXTURE_SET~;
		texture.channel_sources[..] = bytes::slice_at(data, at, at + 4)![..];
		at += 4;
		texture.levels = alloc::new_array(allocator, char[], level_count);
		level_sizes[index].init(allocator);
		for (uint level = 0; level < level_count; level++) level_sizes[index].push(next_u32(data, &at)!);
	}
	foreach (usz index, &texture : textures)
	{
		foreach (usz level, &level_image : texture.levels)
		{
			sz size = level_sizes[index][(sz)level];
			*level_image = bytes::slice_at(data, at, at + size)!;
			at += size;
		}
	}
	return textures;
}

fn uint? next_u32(char[] data, sz* at) @local
{
	uint value = bytes::u32_at(data, *at)!;
	*at += 4;
	return value;
}
