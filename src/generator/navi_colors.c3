// Navi's colors (Cosmetics tab): the color Navi glows with, and her glow when the game warns about an enemy.
// Translated from src/generator/navi_colors.zig (Zig reference 0.8.9).
//
// Two places in the game color Navi, and the patch changes both (the Playable Linkle mod gives its fairy a
// golden-green glow by changing the same two places, and nothing else of Navi's: that is how they were found).
//
// 1. Her glow effects (what the player sees). ELink2/elink2.Product.110.belnk.zs (formats/elink.c3) says which
//    effect Navi plays when: waiting beside Link, her trail, talking, pointing at things and people, targeting,
//    and her cutscene glows. Each of those calls can set Red, Green and Blue, which multiply the effect's own
//    color (1.0 when not set; the game sets none for Navi). The patch gives each of her calls the chosen color
//    (0-1 each) as those three multipliers, in both of Navi's users: Npc_Navi (in play) and Dm_Npc_Navi
//    (cutscenes). Which calls get which option is decided by the effect they play (`glow_option_of_effect`):
//    the enemy effects (Attention/LockOn_Enemy, LockOn_St/Ed_Enemy) get the enemy glow, the rest the usual glow.
//    The enemy effects keep their own warning color underneath, so the chosen color tints it (multiplied: a blue
//    over red turns dark). The table only stores numbers in its direct-value list, so each channel is the nearest
//    number already there (at most 0.013 off between 0 and 1); changed records are appended (the file grows by a
//    few kilobytes, and the size table with it).
//
// 2. Her body (a small part of the look). Model/Npc_Navi.Npc_Navi.bfres takes its color from a material
//    animation, Npc_Navi_Color, in Model/Npc_Navi.anim.bfres.zs. It has two variations, Status_Default (her usual
//    color) and Status_Red (the game turns her red, for example when Link targets an enemy), each setting the same
//    color parameter on her two body materials. A shader parameter's constant there is four (u32 byte offset, f32
//    value) pairs, one per channel: (0, red), (4, green), (8, blue), (12, alpha). The game's values are
//      Status_Default  (0.73, 0.68, 0.60, 1.0)    twice (one per body material)
//      Status_Red      (1.0, 0.0283, 0.0283, 1.0) twice
//    The patch looks for those exact runs of pairs and writes the chosen red, green and blue into the three value
//    slots. Nothing moves, so that file keeps its size.
//
// A part not found (another game version) is reported in the log and that part keeps the game's colors.
//
// What it was not: recoloring the glow particle effects themselves (Effect/static...vsetb) loaded but changed
// nothing visible, and so did the body's 1x1 albedo textures. Not changed: her wings' own glow textures
// (Tex/Npc_Navi_Wings_Emc.00/.01). Cosmetics never change where items are (settings/cosmetics.c3).
//
// Faults (Zig PatchError): what patchset's read_into and emit_zs report (world::GAME_FILES, bytes::INVALID_DATA,
// mem::OUT_OF_MEMORY). A table that isn't laid out as expected is only a warning, as in Zig.
module goggles::generator::navi_colors;
import goggles::generator::patchset;
import goggles::settings::cosmetics;
import goggles::formats::elink;
import goggles::core::bytes;
import goggles::core::progress;
import std::core::bitorder;

// Zig: gameColorBits returned null for an option that isn't Navi's.
excuse NOT_A_NAVI_OPTION;
// Zig: glowOptionOfEffect returned null for an effect that isn't one of Navi's glows.
excuse NOT_A_GLOW_EFFECT;

<* Navi's material animations: Npc_Navi_Color (Status_Default, Status_Red) and her wing animations. *>
const String NAVI_ANIMATION_FILE = "Model/Npc_Navi.anim.bfres.zs";

<* How many times each color's run of pairs is in the game's file (one per body material). *>
const usz EXPECTED_RUNS_PER_COLOR @private = 2;

<* The length of one run: four (offset, value) pairs of 4-byte words. *>
const usz COLOR_RUN_LENGTH = 4 * 8;

<*
 Each of Navi's options' color as the game's file keeps it: the bit patterns of the red, green, blue and alpha
 floats.
 @return? NOT_A_NAVI_OPTION : "for an option that isn't Navi's (the tunics' colors are textures)"
*>
fn uint[4]? game_color_bits(ColorOptionKey key)
{
	switch (key)
	{
		// Status_Default: (0.73, 0.68, 0.60, 1.0)
		case NAVI_GLOW: return { 0x3f3ae148, 0x3f2e147b, 0x3f19999a, 0x3f800000 };
		// Status_Red: (1.0, 0.0283, 0.0283, 1.0)
		case NAVI_RED_GLOW: return { 0x3f800000, 0x3ce82257, 0x3ce82257, 0x3f800000 };
		// the tunics' colors are textures (generator/tunic_colors)
		default: return NOT_A_NAVI_OPTION~;
	}
}

<* True when `animation_bytes` at `run_start` holds the run of pairs (0, r) (4, g) (8, b) (12, a) with exactly these
   bits. *>
fn bool holds_color_run(char[] animation_bytes, usz run_start, uint[4] color_bits)
{
	if (run_start + COLOR_RUN_LENGTH > animation_bytes.len) return false;
	foreach (usz channel_index, channel_bits : color_bits)
	{
		usz pair_start = run_start + channel_index * 8;
		uint channel_byte_offset = bitorder::read(animation_bytes[pair_start:4], UIntLE);
		uint value_bits = bitorder::read(animation_bytes[pair_start + 4:4], UIntLE);
		if (channel_byte_offset != channel_index * 4 || value_bits != channel_bits) return false;
	}
	return true;
}

<*
 Writes the chosen color into every run of the option's game color in `animation_bytes` (4-byte aligned, as the
 file's values are). Returns how many runs were changed (0 for an option that isn't Navi's).
*>
fn usz recolor_color_runs(char[] animation_bytes, ColorOptionKey key, Rgb chosen)
{
	uint[4]? color_bits = game_color_bits(key);
	if (catch color_bits) return 0;
	float[3] chosen_unit = chosen.to_unit_floats();
	usz runs_changed = 0;
	for (usz run_start = 0; run_start + COLOR_RUN_LENGTH <= animation_bytes.len; run_start += 4)
	{
		if (!holds_color_run(animation_bytes, run_start, color_bits)) continue;
		// red, green and blue only: the alpha stays the game's (1.0)
		foreach (usz channel_index, channel_value : chosen_unit)
		{
			usz value_start = run_start + channel_index * 8 + 4;
			bitorder::write(bitcast(channel_value, uint), animation_bytes[value_start:4], UIntLE);
		}
		runs_changed++;
		run_start += COLOR_RUN_LENGTH - 4;
	}
	return runs_changed;
}

<*
 Writes the chosen Navi colors into her glow effects (the effect-link table) and her body's color animation.
 Only warns (never fails the seed): a part that can't be found keeps the game's colors. Zig: patchNaviColors.
*>
fn void? patch_navi_colors(PatchSet* patches, Cosmetics* chosen_cosmetics, Progress* progress)
{
	if (!chosen_cosmetics.changes_navi_colors()) return;
	usz effects_tinted = patch_navi_glow_effects(patches, chosen_cosmetics, progress)!;
	usz body_colors_changed = patch_navi_body_colors(patches, chosen_cosmetics, progress)!;
	progress.log("Cosmetics: Navi's colors changed (%d glow effects, %d body colors)", effects_tinted, body_colors_changed);
}

<* Body colors changed (one per option found in the animation). *>
fn usz? patch_navi_body_colors(PatchSet* patches, Cosmetics* chosen_cosmetics, Progress* progress) @private
{
	if (!patches.world.files.exists(NAVI_ANIMATION_FILE))
	{
		progress.log("warning: Navi's colors: %s is not in the game; her body keeps its colors", NAVI_ANIMATION_FILE);
		return 0;
	}
	DynamicArenaAllocator file_arena = patches.file_arena();
	defer file_arena.free();
	Allocator file_allocator = &file_arena;
	Latest original = patches.read_into(file_allocator, NAVI_ANIMATION_FILE)!;
	char[] patched_bytes = alloc::alloc_array(file_allocator, char, original.data.len);
	patched_bytes[..] = original.data[..];
	usz colors_changed = 0;
	foreach (spec : cosmetics::COLOR_OPTION_SPECS)
	{
		if (!mem::equals(spec.group, "Navi")) continue;
		Rgb? chosen = chosen_cosmetics.chosen_color(spec.key);
		if (catch chosen) continue;
		usz runs_changed = recolor_color_runs(patched_bytes, spec.key, chosen);
		if (runs_changed != EXPECTED_RUNS_PER_COLOR)
		{
			progress.log("warning: Navi's colors: %s found %d times in %s (expected %d)", spec.label, runs_changed,
				NAVI_ANIMATION_FILE, EXPECTED_RUNS_PER_COLOR);
		}
		if (runs_changed > 0) colors_changed++;
	}
	if (colors_changed == 0) return 0;
	patches.emit_zs(NAVI_ANIMATION_FILE, original, patched_bytes)!;
	return colors_changed;
}

// ------------------------------------------------------------------------------------- glow effects (ELink)

<* The effect-link table: which effect each actor plays when, with its color multipliers. *>
const String EFFECT_LINK_FILE = "ELink2/elink2.Product.110.belnk.zs";

<* Navi's two users in the effect-link table: in play, and in cutscenes. *>
const String[*] NAVI_EFFECT_USERS @private = { "Npc_Navi", "Dm_Npc_Navi" };

<* Navi's effects that glow her usual color: waiting beside Link, her trail, talking, pointing at things and
   people (Gimmick), and her cutscene glows. These are the effects the Playable Linkle mod tints. *>
const String[*] USUAL_GLOW_EFFECTS @private = {
	"Npc_Navi_Wait_00",                      "Npc_Navi_Wait_01",
	"Npc_Navi_Trail_00",                     "Npc_Navi_Trail_01",
	"Npc_Navi_Talk_00",                      "Npc_Navi_Talk_01",
	"Npc_Navi_Attention_Gimmick_00",         "Npc_Navi_LockOn_Gimmick_00",
	"Npc_Navi_LockOn_St_Gimmick_00",         "Npc_Navi_LockOn_Ed_Gimmick_00",
	"Npc_Navi_FarGlow_Demo_00",              "Npc_Navi_WeakSoftParticleGlow_Demo_00",
	"Npc_Navi_SlowGlow_Demo_00",
};

<* Navi's effects for enemies: she flies over to one (Attention) and Link targets it (LockOn, St/Ed: the start and
   end of targeting). "_01" are the ones inside Lord Jabu-Jabu's belly. *>
const String[*] ENEMY_GLOW_EFFECTS @private = {
	"Npc_Navi_Attention_Enemy_00", "Npc_Navi_Attention_Enemy_01",
	"Npc_Navi_LockOn_Enemy_00",    "Npc_Navi_LockOn_Enemy_01",
	"Npc_Navi_LockOn_St_Enemy_00", "Npc_Navi_LockOn_Ed_Enemy_00",
};

<* Which option colors the effect `effect_name`.
   @return? NOT_A_GLOW_EFFECT : "for an effect that isn't a glow, such as a water splash" *>
fn ColorOptionKey? glow_option_of_effect(String effect_name)
{
	foreach (glow_effect : USUAL_GLOW_EFFECTS)
	{
		if (mem::equals(effect_name, glow_effect)) return NAVI_GLOW;
	}
	foreach (glow_effect : ENEMY_GLOW_EFFECTS)
	{
		if (mem::equals(effect_name, glow_effect)) return NAVI_RED_GLOW;
	}
	return NOT_A_GLOW_EFFECT~;
}

<* The effect-link table with Navi's glow effects tinted the chosen colors. *>
struct TintedEffectLinks
{
	<* the changed file (allocated in the allocator given to `tint_navi_glow_effects`; free with
	   `alloc::free(allocator, file_bytes.ptr)`) *>
	char[] file_bytes;
	usz effects_tinted;
}

<* The index of the asset parameter `param_name`; a missing one means the table isn't laid out as expected (Zig:
   `(try table.assetParamIndex(name)) orelse return error.InvalidData`). *>
fn char? required_asset_param_index(ElinkTable* table, String param_name) @private
{
	char? param_index = table.asset_param_index(param_name);
	if (catch failure = param_index)
	{
		if (failure == elink::NOT_FOUND) return bytes::INVALID_DATA~;
		return failure~;
	}
	return param_index;
}

<*
 Gives each of Navi's glow effect calls the chosen color of its option as its Red, Green and Blue multipliers.
 @return? bytes::INVALID_DATA : "the file isn't laid out as expected (or Navi's users or the color parameters are missing)"
*>
fn TintedEffectLinks? tint_navi_glow_effects(Allocator allocator, char[] original, Cosmetics* chosen_cosmetics)
{
	ElinkTable table = elink::parse(original)!;
	char effect_param = required_asset_param_index(&table, "RuntimeAssetName")!;
	char[3] channel_params = {
		required_asset_param_index(&table, "Red")!,
		required_asset_param_index(&table, "Green")!,
		required_asset_param_index(&table, "Blue")!,
	};
	// each option's color as three direct-value words, found once (Zig: ?[3]u32 per option)
	uint[3][cosmetics::COLOR_OPTION_COUNT] option_channel_words;
	bool[cosmetics::COLOR_OPTION_COUNT] option_has_channel_words;
	foreach (key : ColorOptionKey::values)
	{
		Rgb? chosen = chosen_cosmetics.chosen_color(key);
		if (catch chosen) continue;
		foreach (usz channel_index, channel_value : chosen.to_unit_floats())
		{
			option_channel_words[key.ordinal][channel_index] = elink::direct_value_word(table.nearest_direct_value(channel_value)!);
		}
		option_has_channel_words[key.ordinal] = true;
	}

	ElinkWriter writer;
	writer.init(allocator, &table);
	defer writer.free();
	usz effects_tinted = 0;
	foreach (user_name : NAVI_EFFECT_USERS)
	{
		usz? user_pos = table.find_user(user_name);
		if (catch failure = user_pos)
		{
			if (failure == elink::NOT_FOUND) return bytes::INVALID_DATA~;
			return failure~;
		}
		usz call_count = table.asset_call_count(user_pos)!;
		for (usz call_index = 0; call_index < call_count; call_index++)
		{
			AssetCall call = table.asset_call(user_pos, call_index)!;
			if (call.is_container) continue;
			AssetParams params = table.read_asset_params(call.param_start)!;
			if (!params.has(effect_param)) continue;
			// Zig: `(try table.nameOfValue(word)) orelse continue`: a word that isn't a name is skipped, a damaged
			// table still fails
			char[]? effect_name = table.name_of_value(params.value_words[effect_param]);
			if (catch failure = effect_name)
			{
				if (failure == elink::NOT_FOUND) continue;
				return failure~;
			}
			ColorOptionKey? option_key = glow_option_of_effect((String)effect_name);
			if (catch option_key) continue;
			if (!option_has_channel_words[option_key.ordinal]) continue;
			uint[3] channel_words = option_channel_words[option_key.ordinal];
			foreach (usz channel_index, channel_param : channel_params) params.set(channel_param, channel_words[channel_index]);
			writer.repoint_call(call, &params)!;
			effects_tinted++;
		}
	}
	return { .file_bytes = writer.finish()!, .effects_tinted = effects_tinted };
}

<* Glow effect calls tinted. *>
fn usz? patch_navi_glow_effects(PatchSet* patches, Cosmetics* chosen_cosmetics, Progress* progress) @private
{
	if (!patches.world.files.exists(EFFECT_LINK_FILE))
	{
		progress.log("warning: Navi's colors: %s is not in the game; her glow keeps its colors", EFFECT_LINK_FILE);
		return 0;
	}
	DynamicArenaAllocator file_arena = patches.file_arena();
	defer file_arena.free();
	Allocator file_allocator = &file_arena;
	Latest original = patches.read_into(file_allocator, EFFECT_LINK_FILE)!;
	TintedEffectLinks? tinted = tint_navi_glow_effects(file_allocator, original.data, chosen_cosmetics);
	if (catch failure = tinted)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		// Zig's error set here is {OutOfMemory, InvalidData}: everything else elink reports is InvalidData there
		progress.log("warning: Navi's colors: %s isn't laid out as expected; her glow keeps its colors", EFFECT_LINK_FILE);
		return 0;
	}
	if (tinted.effects_tinted == 0) return 0;
	patches.emit_zs(EFFECT_LINK_FILE, original, tinted.file_bytes)!;
	return tinted.effects_tinted;
}
