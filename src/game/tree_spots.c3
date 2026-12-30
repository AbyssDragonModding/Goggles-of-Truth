// Tree Shuffle (0.9.2, written in C3: not in the Zig reference, OotrR or Clawshot): which of the game's trees are checks,
// and the saved flag that says a tree's item was taken. The game scan (game/world), the generator (patches, the tree
// actors and their drops) and the Checklist tab's Track save (core/seedchecklist) all read it here.
//
// Which trees. The trees Link can roll into to shake something loose are the game's Obj_Tree actors (dump:
// Pack/Actor/Obj_Tree_*.pack): Obj_Tree_A_01 (the common broadleaf tree), Obj_Tree_A_02 (the same tree with its own
// collision) and Obj_Tree_Tutorial_A_01 (Kokiri Forest's tree by the training area, which Navi teaches rolling at). Their
// AI (Land_Tree_BeechMiddle_A_01.root) shakes the tree when Link bumps or rolls into it and drops once per visit what
// its placement's Drop__DropActor names, or one of its drop table's rupees and hearts. The checks are in Hyrule Field,
// Kokiri Forest, Hyrule Castle and the Market. Left out:
// - the placements with Drop__DropTable None (two in each Hyrule Field file, Hyrule Castle's static tree, child
//   Kakariko's and Zora's Fountain's): the game made them drop nothing, so they stand where a drop would be lost;
// - the Desert Colossus palm trees (Obj_Gerudo_PalmTree_A_01): they are linked to other placements and have no
//   leaves to turn;
// - adult Kakariko's tree, as its pots are (game/world: the area has a second adult version).
//
// The taken flag. A tree has no save key of its own (its ActorGameDataSetting is AlwaysRespawn, and the save data has
// no Bool64bitKey row for it), and it must stay standing once its item is taken, only green again. So each shuffled
// tree gets a new saved Bool, "Rando_TreeTaken_<its placement hash>" (generator/gamedata adds it), set by the tree's
// drop once its item is picked up (pickups_tree_drops). The tree's placement shows only while the flag is false, a
// copy of the game's green tree only once it is true (patches_trees).
module goggles::game::tree_spots;
import std::io;

<* The trees that are checks with Tree Shuffle on (see above). *>
const String[*] SHUFFLED_TREE_ACTORS = { "Obj_Tree_A_01", "Obj_Tree_A_02", "Obj_Tree_Tutorial_A_01" };

<* Is `actor` one of the trees Tree Shuffle makes checks of? *>
fn bool is_shuffled_tree(String actor)
{
	foreach (tree : SHUFFLED_TREE_ACTORS)
	{
		if (tree == actor) return true;
	}
	return false;
}

<* A placement's Drop__DropTable that drops nothing: such trees stay as they are (see above). *>
const String NO_DROP_TABLE = "None";

<* The item a tree counts as in the item pool when its placement names no drop of its own: its drop table's usual rupee. *>
const String TREE_VANILLA_ITEM = "Rupee_Green";

<* The taken flag's name, before the placement hash in decimal. *>
const String TREE_TAKEN_FLAG_PREFIX = "Rando_TreeTaken_";
<* The prefix plus the longest ulong in decimal (20 digits) fits. *>
const usz TREE_TAKEN_FLAG_BUFFER_LEN = TREE_TAKEN_FLAG_PREFIX.len + 20;

<*
 The saved Bool set once the item of the tree with placement hash `placement_hash` is taken ("Rando_TreeTaken_" and the
 hash in decimal), written into `buffer`.
*>
fn String tree_taken_flag_name(char[TREE_TAKEN_FLAG_BUFFER_LEN]* buffer, ulong placement_hash)
{
	// why !!: the buffer holds the prefix and 20 digits, and no ulong has more than 20 decimal digits
	return (String)io::bprintf(buffer, "%s%d", TREE_TAKEN_FLAG_PREFIX, placement_hash)!!;
}

<* tree_taken_flag_name, allocated with `allocator`. *>
fn String tree_taken_flag(Allocator allocator, ulong placement_hash)
{
	return string::format(allocator, "%s%d", TREE_TAKEN_FLAG_PREFIX, placement_hash);
}
