// The Lake Hylia tree's vines take the Longshot once the Longshot is owned, wherever it was found.
// New in 0.9.0 (at the end of this file): the Water Temple gate's hookshot switch works once the Iron Boots are owned.
// Translated from src/generator/longshot_vines.zig (Zig reference 0.8.9).
//
// Why: an invisible wall that only blocks the Hookshot and Longshot (FldObj_AirWall_Hookshot, in Hyrule Field's
// child and adult stage files at the Lake Hylia tree) is there while WaterTemple_Room07_00 is false (its Presence,
// IsNegation). The game sets that flag when the Water Temple's Longshot chest is opened
// (Logic/WaterTemple_Level_Room_07_Prefab_aa21: ActorLogicTreasureBox Obj_TBox_A_02_07f0 -> TriggerGameDataSetBoolTrue),
// so with the Longshot found anywhere else the vines never latched (report from another randomizer's developer: the
// Lake Hylia tree Gold Skulltula; a save latches with only that flag turned on, and doesn't with only it off).
//
// The wall's Presence now reads the Longshot's own saved IsGet flag instead (the flag the game sets whenever the
// Longshot reaches the pouch, as bought shop shelves use theirs), so it goes when the Longshot is got from any spot,
// and stays for a player who only has the Hookshot, as the game intends. Not setting WaterTemple_Room07_00 at the
// start: it also moves the Water Temple room's dungeon progress (TriggerDungeonRoomStepForward). The flag is left
// as it is, so opening the Longshot chest still does what it did. Not tested in-game yet.
module goggles::generator::longshot_vines;
import goggles::generator::patchset;
import goggles::game::world;
import goggles::formats::byml;
import goggles::core::bytes;
import goggles::core::progress;

<* The stage files with the wall (child and adult Hyrule Field, which holds Lake Hylia). *>
const String[2] STAGE_FILES_WITH_THE_WALL = {
	"Banc/HyruleField/HyruleField_Child_Dynamic.bcett.byml.zs",
	"Banc/HyruleField/HyruleField_Adult_Dynamic.bcett.byml.zs",
};
const String WALL_ACTOR = "FldObj_AirWall_Hookshot";
<* The game's condition: set by opening the Water Temple's Longshot chest. *>
const String LONGSHOT_CHEST_FLAG = "WaterTemple_Room07_00";
<* The condition it gets: the Longshot owned. *>
const String LONGSHOT_OWNED_FLAG = "IsGet.Item_Longshot";

<*
 Points each wall's Presence at the Longshot's IsGet flag. Returns how many walls were changed (one per stage file;
 a note when one isn't found, as the game files may differ). bytes::INVALID_DATA when a stage file isn't a BYML
 dictionary with an Actors array. Zig: patch.
*>
fn usz? patch(World* game_world, PatchSet* patches, Progress* progress)
{
	return point_walls_at_owned_flag(game_world, patches, progress, WALL_ACTOR, LONGSHOT_CHEST_FLAG, LONGSHOT_OWNED_FLAG,
		"Longshot wall at the Lake Hylia tree");
}

<*
 Points the Presence of every `wall_actor` that reads `game_flag` at `owned_flag` instead (IsNegation stays: the wall
 is there while the item is NOT owned), in both Hyrule Field stage files. Returns how many walls were changed; a note
 naming `wall_description` when a stage file has none, as the game files may differ.
*>
fn usz? point_walls_at_owned_flag(World* game_world, PatchSet* patches, Progress* progress, String wall_actor,
	String game_flag, String owned_flag, String wall_description) @private
{
	Allocator allocator = patches.allocator;
	usz walls_changed = 0;
	foreach (stage_file : STAGE_FILES_WITH_THE_WALL)
	{
		if (!game_world.files.exists(stage_file)) continue;
		Latest original = patches.read(stage_file)!;
		Dict*? root = byml::load_dict(allocator, original.data);
		if (catch root) return bytes::INVALID_DATA~;
		Array*? actors = root.get_array("Actors");
		if (catch actors) return bytes::INVALID_DATA~;
		usz walls_in_file = 0;
		foreach (actor_value : actors.items)
		{
			Dict*? actor = actor_value.as_dict();
			if (catch actor) continue;
			if (!mem::equals(actor.get_string("Gyaml") ?? "", wall_actor)) continue;
			Dict*? presence = actor.get_dict("Presence");
			if (catch presence) continue;
			if (!mem::equals(presence.get_string("FlagName") ?? "", game_flag)) continue;
			// IsNegation stays true: the wall is there while the item is NOT owned
			presence.put("FlagName", byml::string_value(owned_flag));
			walls_in_file++;
		}
		if (walls_in_file == 0)
		{
			progress.log("note: no %s in %s; left as it is", wall_description, stage_file);
			continue;
		}
		patches.emit_zs(stage_file, original, byml::dump_default(allocator, byml::dict_value(root))!)!;
		walls_changed += walls_in_file;
	}
	return walls_changed;
}

// The Water Temple's gate at the bottom of Lake Hylia: its hookshot switch works once the Iron Boots are owned. New
// in 0.9.0, written in C3.
//
// Why: an invisible wall that blocks everything (FldObj_AirWall_All, in Hyrule Field's child and adult stage files)
// sits on the gate's hookshot switch (Obj_LakeHrl_SwitchHit_A_01) while SageOfWater_IsAfter_Step03_Exp is false (its
// Presence, IsNegation). The Water Temple quest reaches Step03 when Link first walks into the Ice Cavern (its area
// intro, Goto_IceCave), where the game hands out the Iron Boots; so with the Iron Boots found anywhere else the
// switch never lit up for the Hookshot, and the temple stayed shut until the Ice Cavern had been visited (0.9.0
// report). The gate's own logic (Logic/HyruleField_LakeHylia_Common_Prefab_6a9d) asks only for the Iron Boots worn
// and the switch hit.
//
// The wall's Presence now reads the Iron Boots' saved IsGet flag (IsGet.Armor_Adult_HeavyBoot, the Checklist's
// Iron Boots flag), so it goes as soon as they are owned, wherever they were found. Nothing is written to the save
// data and the quest is left alone.
const String GATE_SWITCH_WALL_ACTOR = "FldObj_AirWall_All";
<* The game's condition: the Water Temple quest past its Ice Cavern step. *>
const String ICE_CAVERN_REACHED_FLAG = "SageOfWater_IsAfter_Step03_Exp";
<* The condition it gets: the Iron Boots owned. *>
const String IRON_BOOTS_OWNED_FLAG = "IsGet.Armor_Adult_HeavyBoot";

<*
 Points the wall on the Water Temple gate's hookshot switch at the Iron Boots' IsGet flag. Returns how many walls were
 changed (one per stage file). bytes::INVALID_DATA when a stage file isn't a BYML dictionary with an Actors array.
*>
fn usz? open_water_temple_gate_switch(World* game_world, PatchSet* patches, Progress* progress)
{
	return point_walls_at_owned_flag(game_world, patches, progress, GATE_SWITCH_WALL_ACTOR, ICE_CAVERN_REACHED_FLAG,
		IRON_BOOTS_OWNED_FLAG, "wall on the Water Temple gate's switch");
}
