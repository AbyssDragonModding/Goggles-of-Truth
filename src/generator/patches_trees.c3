// Tree Shuffle's stage edits (0.9.2, written in C3: not in the Zig reference, OotrR or Clawshot). A tree holding a
// random item has autumn leaves until its item is taken, then the game's green leaves for good.
//
// How the swap works (the method chosen, and why):
// - each shuffled tree has a saved Bool of its own, Rando_TreeTaken_<its placement hash> (game/tree_spots), false in a
//   new save (patch_tree_taken_flags);
// - the tree's placement becomes the autumn tree (pickups autumn_tree_actor) with Presence {that flag, IsNegation}:
//   it is there only while the flag is false. Its drop table goes (it would drop rupees and nuts next to the item) and
//   its Drop__DropActor is the item's tree drop (pickups tree_drop_actor), which falls out when the tree is rolled into,
//   as the game's Hyrule Field tree drops its blue rupee, and sets the flag at the end of its item get;
// - beside it, a copy of the game's green tree placement (green_tree_twin: a new Hash and Phive placement ID, the same
//   place) with Presence {that flag}: it is there only once the flag is set. Rolling into it drops what the game's
//   tree drops.
// So the tree is autumn, holding its item, each time its area loads until the item is picked up, and green from then
// on, in that save, whatever happens after. An item left lying, or lost in water, sets nothing: it is back in its
// tree the next time the area loads, as a gold pot comes back with its item (pickups_pot_saves).
//
// Why not one tree whose leaves change: the trees' AI has no node that changes a material or texture (the only texture
// swap the game has is the photo snapshot's), and a placement's Presence is the game's own way to show one of two
// actors by a saved flag (the shops' boards, the pots holding an item there is one of). A Presence names its flag, so
// each tree needs a flag of its own, set by its own drop: no AI node hands a string on to what it drops.
// Placements are only read when their area loads: the tree turns green the next time Link comes back.
//
// Not tested in-game yet.
module goggles::generator::patches;
import goggles::formats::byml;
import goggles::core::progress;
import goggles::game::world, goggles::game::tree_spots;
import goggles::generator::patchset, goggles::generator::gamedata, goggles::generator::pickups;
import std::collections::list;

<*
 Tree `actor` (a placement of one of game/tree_spots' trees, placed as `placement_hash`) holding the item whose
 world-context actor is `world_actor` (an Ice Trap's own trap item, a progressive line's pickup): the autumn tree
 dropping the item, there until the tree's taken flag is set (see the top of this file). Its placement hash goes into
 `taken_hashes` (its flag is added to the save data after the stage files: patch_tree_taken_flags).
*>
fn void? patch_shuffled_tree(Allocator a, PickupCloner* cloner, List{ulong}* taken_hashes, byml::Dict* actor,
	ulong placement_hash, String world_actor) @private
{
	byml::Dict* dynamic = actor.ensure_dict("Dynamic");
	// the tree's drop table goes: it would drop its rupees and nuts next to the item
	(void)dynamic.remove("Drop__DropTable");
	String taken_flag = tree_spots::tree_taken_flag(a, placement_hash);
	String drop = cloner.tree_drop_actor(world_actor, placement_hash, taken_flag)!;
	// no drop of its own (logged): the item's pot drop, which drops the item but can't turn the tree green, so the tree
	// stays as it is (no autumn leaves, no flag) and drops the item each time its area loads
	if (drop.ptr == null)
	{
		dynamic.put("Drop__DropActor", byml::string_value(cloner.pot_drop_actor(world_actor)!));
		return;
	}
	dynamic.put("Drop__DropActor", byml::string_value(drop));
	String autumn = cloner.autumn_tree_actor(actor.get_string("Gyaml") ?? "")!;
	if (autumn.ptr != null) actor.put("Gyaml", byml::string_value(autumn));
	actor.put("Presence", byml::dict_value(tree_presence(a, taken_flag, true)));
	taken_hashes.push(placement_hash);
}

<* A placement's Presence on taken flag `taken_flag`: there while it is false (`while_not_taken`), or once it is true. *>
fn byml::Dict* tree_presence(Allocator a, String taken_flag, bool while_not_taken) @private
{
	byml::Dict* presence = byml::dict_create(a);
	presence.put("FlagName", byml::string_value(taken_flag));
	presence.put("IsCheckLazy", byml::bool_value(false));
	presence.put("IsNegation", byml::bool_value(while_not_taken));
	return presence;
}

<*
 The green tree that takes shuffled tree `actor`'s place once its item is taken: a copy of the game's placement (taken
 before patch_shuffled_tree changes it) with Presence {its taken flag} and a new Hash and Phive placement ID
 (green_twin_hash). Its drop is the game's.
*>
fn byml::Value green_tree_twin(Allocator a, byml::Dict* actor, ulong placement_hash) @private
{
	byml::Value twin = byml::dict_value(actor).clone(a);
	ulong twin_hash = green_twin_hash(placement_hash);
	twin.dict.put("Hash", (actor.get("Hash") ?? byml::uint64_value(0)).same_int_type((int128)twin_hash));
	if (try phive = twin.dict.get_dict("Phive"))
	{
		if (try placement = phive.get_dict("Placement"))
		{
			if (try id = placement.get("ID")) placement.put("ID", id.same_int_type((int128)twin_hash));
		}
	}
	twin.dict.put("Presence", byml::dict_value(tree_presence(a, tree_spots::tree_taken_flag(a, placement_hash), false)));
	return twin;
}

<*
 The green twin's placement hash for the tree placed as `placement_hash`: splitmix64's mix of it (fixed, so the same
 seed makes the same files; never the tree's own). append_green_tree_twins checks it is free in its stage file.
*>
fn ulong green_twin_hash(ulong placement_hash)
{
	ulong mixed = placement_hash + 0x9E37_79B9_7F4A_7C15;
	mixed = (mixed ^ (mixed >> 30)) * 0xBF58_476D_1CE4_E5B9;
	mixed = (mixed ^ (mixed >> 27)) * 0x94D0_49BB_1331_11EB;
	mixed ^= mixed >> 31;
	return mixed == placement_hash ? ~mixed : mixed;
}

<*
 Appends the green twins `twins` (green_tree_twin) to stage file `rel`'s placements `actors`. Fails
 (patchset::NOT_AS_EXPECTED) when a twin's hash is already a placement's there (no seed is then made rather than one
 where two placements share a hash).
*>
fn usz? append_green_tree_twins(byml::Array* actors, byml::Value[] twins, String rel, Progress* progress) @private
{
	foreach (twin : twins)
	{
		int128 twin_hash = twin.dict.get_int("Hash") ?? 0;
		foreach (value : actors.items)
		{
			if (try dict = value.as_dict())
			{
				if ((dict.get_int("Hash") ?? -1) == twin_hash)
				{
					return progress.fail(patchset::NOT_AS_EXPECTED, "Tree Shuffle: %s already has a placement %d", rel, twin_hash)~;
				}
			}
		}
		actors.append(twin);
	}
	return twins.len;
}

<*
 Adds the shuffled trees' taken flags (game/tree_spots; the trees placed as `taken_hashes`) to the save data, false in
 a new save. Returns how many were added.

 @return? patchset::NOT_AS_EXPECTED
*>
fn usz? patch_tree_taken_flags(Allocator a, World* game_world, PatchSet* patches, ulong[] taken_hashes, Progress* progress) @private
{
	if (taken_hashes.len == 0) return 0;
	String save_data_rel = game_world.find(a, "GameData", "GameDataList")!;
	Latest save_data_orig = patches.read(save_data_rel)!;
	gamedata::GameDataPatcher save_data = gamedata::patcher_init(a, save_data_rel, save_data_orig.data,
		save_data_orig.dictionary, progress)!;
	usz added = 0;
	foreach (placement_hash : taken_hashes)
	{
		if (save_data.add_saved_bool(tree_spots::tree_taken_flag(a, placement_hash), false)!) added++;
	}
	save_data.finish(patches)!;
	return added;
}
