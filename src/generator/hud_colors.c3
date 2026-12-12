// The screen's hearts and magic meter colors (Cosmetics tab, the HUD section).
// Translated from src/generator/hud_colors.zig (Zig reference 0.8.9).
//
// Where the color is. The hearts and the magic meter are pictures in the Common layout's texture archive
// (UI/Layout2Archive/Common...bntx.zs, 244 MB unpacked, the same archive the title screen's subtitle is drawn into:
// titlelogo), drawn as they are, with no lighting. Their color is in the pictures themselves (no layout material tints
// them), so the pictures are recolored:
// - Hearts: the heart (HeartW_00_ASTC4x4), its glow (HeartGlowW_00..04) and its sparkles (HeartKiraKira_00..05).
//   The gold rim and glow of Double Defense (HeartFrame*, HeartGlowBase_*) keep their gold, and the heart piece
//   screen's crystal hearts and the map's heart piece icons keep their own colors.
// - Magic: the meter's fill (MpGaugeCenter_00), its glow and flash (MpGaugeGlow_*, MpGaugeFlash_*) and its sparkles
//   (MpKiraKira_*). Its frame and grey back (MpGaugeBase*) are not colored.
//
// Recoloring: an image editor's Overlay blend mode, the chosen color as a solid layer over the picture (the W3C
// Compositing and Blending spec's Overlay, `overlay_channel`), channel by channel on each texel's own color: a dark
// channel (half or below) is multiplied with the color's (2 x base x color) and a light one screened
// (1 - 2 x (1 - base) x (1 - color)). Darker texels stay darker (the heart's swirl and shading), and white (glow
// cores, highlights) and black stay as they are. The picture's own color shows through, as in an image editor: a
// blue over the red heart gives a rose or purple heart. (Until 0.8.9 the blend's base was each texel's lightness,
// the picture turned grey, so the old color didn't mix in.) A texel's alpha is kept.
//
// Writing it back in place. The pictures are ASTC 4x4, which this project reads but does not write. Each is written
// as BC3 sRGB instead (formats/bc3: colors and the picture's alpha), which also keeps 4x4 texels in 16 bytes: every
// block goes back where its ASTC block was and only the texture's format word changes (bntx::set_format_in_place),
// so nothing else in the archive moves and its size stays the same.
//
// Cost. Recoloring the pictures (about 200 thousand texels) takes a few milliseconds on one thread; unpacking and
// packing the archive is most of the time, about a second, and every seed with these colors carries a copy of the
// archive (as every seed with the title screen's subtitle already does). Cosmetics never change where items are.
//
// Float math: all of it is 32-bit, as in Zig (every literal carries `f`), so the texels, and the BC3 blocks written
// from them, are the Zig code's byte for byte.
module goggles::generator::hud_colors;
import goggles::generator::patchset;
import goggles::settings::cosmetics;
import goggles::core::progress;
import goggles::core::bytes;
import goggles::formats::astc;
import goggles::formats::bc1;
import goggles::formats::bc3;
import goggles::formats::bntx;
import std::math;

const String TEXTURE_FOLDER = "UI/Layout2Archive";
const String COMMON_ARCHIVE_PREFIX = "Common.";
const String TEXTURE_ARCHIVE_SUFFIX = ".bntx.zs";

<* One color option's pictures in the Common archive. Zig: HudPart. *>
struct HudPart
{
	ColorOptionKey option;
	<* every picture tinted *>
	String[] textures;
}

const HudPart[2] HUD_PARTS = {
	{
		.option = HEARTS,
		.textures = {
			"HeartW_00_ASTC4x4",
			"HeartGlowW_00", "HeartGlowW_01", "HeartGlowW_02", "HeartGlowW_03", "HeartGlowW_04",
			"HeartKiraKira_00", "HeartKiraKira_01", "HeartKiraKira_02", "HeartKiraKira_03", "HeartKiraKira_04",
			"HeartKiraKira_05",
		},
	},
	{
		.option = MAGIC_METER,
		.textures = {
			"MpGaugeCenter_00", "MpGaugeGlow_00", "MpGaugeGlow_01", "MpGaugeFlash_00", "MpGaugeFlash_01",
			"MpKiraKira_00", "MpKiraKira_01", "MpKiraKira_02",
		},
	},
};

// ----------------------------------------------------------------------------------------------- the pictures

<* True for a picture this file can rewrite in place: ASTC 4x4, one mip level. Zig: isRewritableInPlace. *>
fn bool is_rewritable_in_place(Texture texture) @local
{
	return texture.format >> 8 == bntx::FORMAT_ASTC_4X4_TYPE && texture.mip_count == 1;
}

<*
 One channel of the Overlay blend: `base` (0-1) under `top` (0-1). The W3C Compositing and Blending spec's
 Overlay(base, top) = HardLight(top, base): Multiply(top, 2 * base) when base <= 0.5, else Screen(top, 2 * base - 1),
 which is 1 - 2 * (1 - base) * (1 - top). Zig: overlayChannel.
*>
fn float overlay_channel(float base, float top)
{
	return base <= 0.5f ? 2.0f * base * top : 1.0f - 2.0f * (1.0f - base) * (1.0f - top);
}

<* `texel` with `tint` overlaid on it (see the file's comment). Zig: overlayTintedTexel. *>
fn char[3] overlay_tinted_texel(char[3] texel, Rgb tint)
{
	float[3] top = tint.to_unit_floats();
	char[3] overlaid;
	for (usz channel = 0; channel < 3; channel++)
	{
		overlaid[channel] = byte_of(overlay_channel(unit_of(texel[channel]), top[channel]));
	}
	return overlaid;
}

<* A channel byte as 0-1. *>
fn float unit_of(char channel) @local => (float)channel / 255.0f;

<* A 0-1 channel as a byte: clamped, then rounded half away from zero (Zig's @round). *>
fn char byte_of(float unit) @local => (char)math::round(math::clamp(unit, 0.0f, 1.0f) * 255.0f);

<*
 Rewrites picture `texture` of BNTX file `data` in place: every texel tinted with `tint` (its alpha kept), each block
 written as BC3 over its ASTC block, then the texture's format set to BC3 sRGB. Fails with bytes::INVALID_DATA when a
 block lies past the file's end (blocks before it are already rewritten). Zig: tintPictureInPlace.
*>
fn void? tint_picture_in_place(char[] data, Texture texture, Rgb tint)
{
	astc::Rgba[astc::MAX_FOOTPRINT_TEXELS] block_texels;
	Rgb8[bc1::TEXELS_PER_BLOCK] colors;
	char[bc1::TEXELS_PER_BLOCK] alphas;
	for (uint block_y = 0; block_y < texture.blocks_high(); block_y++)
	{
		for (uint block_x = 0; block_x < texture.blocks_wide(); block_x++)
		{
			usz block_offset = texture.block_offset(block_x, block_y);
			if (block_offset + astc::BLOCK_SIZE > data.len) return bytes::INVALID_DATA~;
			char[astc::BLOCK_SIZE]* block = (char[astc::BLOCK_SIZE]*)&data[block_offset];
			astc::decode_block_of_footprint(block, 4, 4, &block_texels);
			for (usz texel_index = 0; texel_index < bc1::TEXELS_PER_BLOCK; texel_index++)
			{
				astc::Rgba texel = block_texels[texel_index];
				alphas[texel_index] = texel.a;
				colors[texel_index] = overlay_tinted_texel({ texel.r, texel.g, texel.b }, tint);
			}
			*block = bc3::encode_block(&colors, &alphas);
		}
	}
	bntx::set_format_in_place(data, texture, bntx::FORMAT_BC3_SRGB)!;
}

<*
 Tints `part`'s pictures in BNTX file `data` (changed in place) with `chosen`. Returns how many pictures were tinted;
 a picture that isn't in the archive or isn't ASTC 4x4 is skipped with a warning. Fails only with bytes::INVALID_DATA
 (Zig's BntxError). Zig: tintHudPart.
*>
fn usz? tint_hud_part(char[] data, HudPart* part, Rgb chosen, Progress* progress)
{
	usz tinted_count = 0;
	foreach (texture_name : part.textures)
	{
		Texture texture;
		if (!bntx::find_texture(data, texture_name, &texture)!)
		{
			progress.log("warning: hud colors: %s is not in the game; it keeps its color", texture_name);
			continue;
		}
		if (!is_rewritable_in_place(texture))
		{
			progress.log("warning: hud colors: %s is not the expected kind of picture; it keeps its color", texture_name);
			continue;
		}
		tint_picture_in_place(data, texture, chosen)!;
		tinted_count++;
	}
	return tinted_count;
}

// ------------------------------------------------------------------------------------------------- the patch

// Zig: commonArchivePath returned null when the game has none.
excuse NO_COMMON_ARCHIVE;

<*
 The Common texture archive's romfs path (allocated with `allocator`), or NO_COMMON_ARCHIVE when the game has none
 (a folder that can't be listed counts as none, as in Zig). Zig: commonArchivePath.
*>
fn String? common_archive_path(PatchSet* patches, Allocator allocator) @local
{
	String[]? names = patches.world.files.list_dir(allocator, TEXTURE_FOLDER);
	if (catch names) return NO_COMMON_ARCHIVE~;
	foreach (name : names)
	{
		if (name.starts_with(COMMON_ARCHIVE_PREFIX) && name.ends_with(TEXTURE_ARCHIVE_SUFFIX))
		{
			return string::format(allocator, "%s/%s", TEXTURE_FOLDER, name);
		}
	}
	return NO_COMMON_ARCHIVE~;
}

<*
 Recolors the hearts and magic meter whose colors are chosen. Only warns (never fails the seed): pictures that can't
 be read keep the game's colors. Faults are patchset's (reading the archive). Zig: patchHudColors.
*>
fn void? patch_hud_colors(PatchSet* patches, Cosmetics* chosen_cosmetics, Progress* progress)
{
	if (!chosen_cosmetics.changes_hud_colors()) return;
	// its own scratch memory: the archive is 244 MB unpacked, freed once its patched copy is handed over
	DynamicArenaAllocator file_arena = patches.file_arena();
	defer file_arena.free();
	Allocator allocator = &file_arena;
	String? found_archive = common_archive_path(patches, allocator);
	if (catch found_archive)
	{
		progress.log("warning: hud colors: no %s/%s..%s texture archive; the hearts and magic keep their colors",
			TEXTURE_FOLDER, COMMON_ARCHIVE_PREFIX, TEXTURE_ARCHIVE_SUFFIX);
		return;
	}
	String archive = found_archive;
	// the latest version: the title screen's subtitle may already be drawn into it (titlelogo)
	patchset::Latest original = patches.read_into(allocator, archive)!;
	char[] data = alloc::alloc_array(allocator, char, original.data.len);
	data[..] = original.data[..];
	usz pictures_recolored = 0;
	foreach (&part : HUD_PARTS)
	{
		Rgb? chosen = chosen_cosmetics.chosen_color(part.option);
		if (catch chosen) continue;
		usz? tinted = tint_hud_part(data, part, chosen, progress);
		if (catch failure = tinted)
		{
			// tint_hud_part fails only with INVALID_DATA (Zig's switch had that one case)
			if (failure != bytes::INVALID_DATA) return failure~;
			// a picture laid out past the archive's end: nothing is written, so no half-recolored archive
			progress.log("warning: hud colors: %s isn't laid out as expected; the hearts and magic keep their colors", archive);
			return;
		}
		pictures_recolored += tinted;
	}
	if (pictures_recolored == 0) return;
	patches.emit_zs(archive, original, data)!;
	progress.log("Cosmetics: hearts and magic colors changed (%d pictures)", pictures_recolored);
}
