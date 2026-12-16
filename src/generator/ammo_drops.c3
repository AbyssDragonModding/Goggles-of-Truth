// Ammo drops give three times as much (every seed). New in 0.9.0, written in C3 (not in the Zig reference, OotrR
// or Clawshot).
//
// The pots, grass, rocks, crates and enemies drop by kind (their drop tables' Type and DropCreateCount: "a bomb",
// "a ranged weapon refill"), and the game spawns that kind's pickup: Obj_Bomb, Obj_ArrowBundle_Small, Obj_DekuSeed...
// How much one pickup gives is in its own PouchContentParam (Pack/Actor/<pickup>.pack.zs): a bundle's BundleActorNum
// (3 arrows, 3 seeds, 5 Bombchus), or one item for a pickup that isn't a bundle (Obj_Bomb, Obj_DekuNut). So each
// pickup here is made to give three times its amount:
//
// - a bundle: BundleActorNum x 3 (arrows 9 / 15 / 30, seeds 9, Bombchus 15);
// - Obj_Bomb and Obj_DekuNut: made a bundle of three of their own item, the way Obj_DekuSeed is a bundle of
//   Item_DekuSeed (IsBundle, BundleActor = its PouchActor, and the stock and bag fields the item's own parameters
//   set cleared, as Obj_DekuSeed clears them).
//
// Raising DropCreateCount instead would spawn three pickups side by side; a check's item lying on the ground uses
// these pickups too, so it gives three times as much as well. The items got from chests and hand-overs (Item_ and
// TBox_ actors) are left as they are. Deku Sticks are left too: a single one lying around is what gives their bag
// (IsAbleToGetBagIfGet, basebags); a Deku Nut lying around doesn't (Obj_DekuNut turns it off), so nuts are tripled.
//
// The game's item table (RSDB PouchActorInfo) repeats each pickup's amount in its row (BundleActor, BundleActorNum,
// and the stock and bag fields of a single item), and that row is what counts: with only the parameters changed a
// dropped bomb still gave one (0.9.0 tests FEAT090AMMO3, AM1 and AM2). So each pickup's row is changed the same way
// (triple_row), a single item's row made like Obj_Bombchu's (a bundle of its item, nothing stockable).
//
// The pickup's parameter file is named after the pickup, and the same file is in other packs too: Pouch_Bomb,
// Pouch_Bombchu and Pouch_DekuNut (the pouch's own actors) and the chests' TBox_ArrowBundle_* (dump: Pack/Actor).
// The Pouch_ packs get the changed file as well, so no copy of the pickup's parameters disagrees with its row; the
// chests' arrow packs are left alone (their own rows are TBox_ ones), so arrows found in a chest keep their amount.
// Its one resource size entry is raised once by its growth.
//
// Memory: everything lives in the step's scratch memory (patches.allocator), never freed piece by piece.
module goggles::generator::ammo_drops;
import goggles::formats::byml, goggles::formats::sarc, goggles::formats::restbl;
import goggles::game::world;
import goggles::generator::patchset, goggles::generator::pickups;
import goggles::core::progress, goggles::core::bytes;

<* How many times its usual amount a drop gives. *>
const int AMOUNT_FACTOR = 3;

<* A pickup the drops spawn (its own pack and parameter file are named after it) and the other actor whose pack has the
   same parameter file, or "". *>
struct AmmoPickup
{
	String actor;
	String shared_with;
}

const AmmoPickup[*] AMMO_PICKUPS = {
	{ "Obj_Bomb", "Pouch_Bomb" },
	{ "Obj_Bombchu", "Pouch_Bombchu" },
	{ "Obj_ArrowBundle_Small", "" },
	{ "Obj_ArrowBundle_Medium", "" },
	{ "Obj_ArrowBundle_Large", "" },
	{ "Obj_DekuSeed", "" },
	{ "Obj_DekuNut", "Pouch_DekuNut" },
};

fn String pack_path_of(Allocator allocator, String actor) => string::format(allocator, "Pack/Actor/%s.pack.zs", actor);

fn String param_path_of(Allocator allocator, String actor)
	=> string::format(allocator, "Component/PouchContentParam/%s.game__component__PouchContentParam.bgyml", actor);

<*
 The pickup's PouchContentParam `param` made to give AMOUNT_FACTOR times its amount (see the top of the file). Returns
 its new amount; NOT_AS_EXPECTED when it is neither a bundle with an amount nor a single item with a PouchActor.

 @return? patchset::NOT_AS_EXPECTED
*>
fn int? triple_amount(byml::Dict* param)
{
	bool is_bundle = (param.get_int("IsBundle") ?? 0) != 0;
	if (is_bundle)
	{
		byml::Value? count_value = param.get("BundleActorNum");
		if (catch count_value) return patchset::NOT_AS_EXPECTED~;
		int128? count = count_value.as_int();
		if (catch count) return patchset::NOT_AS_EXPECTED~;
		if (count <= 0) return patchset::NOT_AS_EXPECTED~;
		int tripled = (int)count * AMOUNT_FACTOR;
		param.put("BundleActorNum", count_value.same_int_type(tripled));
		return tripled;
	}
	String? pouch_actor = param.get_string("PouchActor");
	if (catch pouch_actor) return patchset::NOT_AS_EXPECTED~;
	if (pouch_actor.len == 0) return patchset::NOT_AS_EXPECTED~;
	param.put("IsBundle", byml::bool_value(true));
	param.put("BundleActor", byml::string_value(pouch_actor));
	param.put("BundleActorNum", byml::int_value(AMOUNT_FACTOR));
	param.put("BundleIsUseUniqueName", byml::bool_value(false));
	param.put("EnableStock", byml::bool_value(false));
	param.put("MaxNumGameData", byml::string_value(""));
	param.put("SmallBagActor", byml::string_value(""));
	return AMOUNT_FACTOR;
}

<*
 The item table row `row` of a pickup made to give `amount` of `bundle_actor` (the pickup's changed parameters'
 BundleActor and BundleActorNum): a bundle row, without a single item's stock and bag fields (as Obj_Bombchu's row).
*>
fn void triple_row(byml::Dict* row, String bundle_actor, int amount)
{
	byml::Value count = row.get("BundleActorNum") ?? byml::int_value(1);
	row.put("BundleActor", byml::string_value(bundle_actor));
	row.put("BundleActorNum", count.same_int_type(amount));
	foreach (single_item_key : SINGLE_ITEM_ROW_KEYS) (void)row.remove(single_item_key);
}

<* A single item's item table fields, which a bundle's row doesn't have (Obj_Bomb's against Obj_Bombchu's). *>
const String[3] SINGLE_ITEM_ROW_KEYS @local = { "PouchStockable", "MaxNumGameData", "SmallBagActor" };

<*
 Puts `new_param` in place of the file `param_path` of the pack `pack_path` and emits the pack; false (nothing emitted)
 when the pack has no such file.

 @return? bytes::INVALID_DATA
*>
fn bool? replace_param(PatchSet* patches, String pack_path, Latest pack, String param_path, char[] new_param, Progress* progress) @local
{
	Allocator allocator = patches.allocator;
	sarc::EntryList? files_in_pack = sarc::list_files(allocator, pack.data);
	if (catch files_in_pack) return progress.fail(bytes::INVALID_DATA, "ammo drops: %s isn't a pack this version can read", pack_path)~;
	bool found = false;
	foreach (file : files_in_pack) if ((String)file.name == param_path) found = true;
	if (!found) return false;
	char[]? new_pack = sarc::rebuild(allocator, pack.data, { { .name = (char[])param_path, .data = new_param } }, {});
	if (catch new_pack) return progress.fail(bytes::INVALID_DATA, "ammo drops: %s couldn't be rebuilt", pack_path)~;
	patches.emit_zs(pack_path, pack, new_pack)!;
	return true;
}

<*
 Makes every pickup of AMMO_PICKUPS give AMOUNT_FACTOR times its amount; returns how many it changed. A pickup this
 game doesn't have, or whose parameters aren't as expected, is left as it is (the log says so).

 @return? bytes::INVALID_DATA, world::GAME_FILES
*>
fn usz? triple_ammo_drops(World* game_world, PatchSet* patches, Restbl* resource_sizes, Progress* progress)
{
	Allocator allocator = patches.allocator;
	usz changed = 0;
	String table_path = game_world.find(allocator, "RSDB", "PouchActorInfo")!;
	Latest original_table = patches.read(table_path)!;
	byml::Document? table = byml::load(allocator, original_table.data);
	if (catch table) return progress.fail(bytes::INVALID_DATA, "ammo drops: %s isn't readable", table_path)~;
	byml::Array*? rows = table.has_root ? table.root.as_array() : bytes::INVALID_DATA~;
	if (catch rows) return progress.fail(bytes::INVALID_DATA, "ammo drops: %s isn't a list of rows", table_path)~;
	foreach (pickup : AMMO_PICKUPS)
	{
		String pack_path = pack_path_of(allocator, pickup.actor);
		String param_path = param_path_of(allocator, pickup.actor);
		if (!game_world.files.exists(pack_path))
		{
			progress.log("warning: ammo drops: %s not in this game; its drops stay as they are", pack_path);
			continue;
		}
		Latest pack = patches.read(pack_path)!;
		sarc::EntryList? files_in_pack = sarc::list_files(allocator, pack.data);
		if (catch files_in_pack) return progress.fail(bytes::INVALID_DATA, "ammo drops: %s isn't a pack this version can read", pack_path)~;
		char[] original_param;
		bool found = false;
		foreach (file : files_in_pack)
		{
			if ((String)file.name != param_path) continue;
			original_param = file.data;
			found = true;
		}
		if (!found)
		{
			progress.log("warning: ammo drops: %s has no %s; its drops stay as they are", pack_path, param_path);
			continue;
		}
		byml::Document? document = byml::load(allocator, original_param);
		if (catch document) return progress.fail(bytes::INVALID_DATA, "ammo drops: %s in %s isn't readable", param_path, pack_path)~;
		byml::Dict*? param = document.has_root ? document.root.as_dict() : bytes::INVALID_DATA~;
		if (catch param) return progress.fail(bytes::INVALID_DATA, "ammo drops: %s in %s isn't readable", param_path, pack_path)~;
		int? amount = triple_amount(param);
		if (catch amount)
		{
			progress.log("warning: ammo drops: %s is neither a bundle nor a single item; its drops stay as they are", pickup.actor);
			continue;
		}
		byml::Dict* row = pickups::find_row(rows, pickup.actor);
		if (row == null)
		{
			progress.log("warning: ammo drops: %s has no row in %s; its drops stay as they are", pickup.actor, table_path);
			continue;
		}
		triple_row(row, param.get_string("BundleActor") ?? "", amount);
		byml::Value new_root = byml::dict_value(param);
		char[] new_param = byml::dump(allocator, &new_root, document.version, document.big_endian)!;
		replace_param(patches, pack_path, pack, param_path, new_param, progress)!;
		if (pickup.shared_with.len > 0)
		{
			String shared_pack_path = pack_path_of(allocator, pickup.shared_with);
			if (!game_world.files.exists(shared_pack_path))
			{
				progress.log("warning: ammo drops: %s not in this game; %s may stay as it is", shared_pack_path, pickup.actor);
			}
			else
			{
				Latest shared_pack = patches.read(shared_pack_path)!;
				if (!replace_param(patches, shared_pack_path, shared_pack, param_path, new_param, progress)!)
				{
					progress.log("warning: ammo drops: %s has no %s; %s may stay as it is", shared_pack_path, param_path, pickup.actor);
				}
			}
		}
		if (new_param.len > original_param.len)
		{
			if (try listed_size = resource_sizes.get_size(param_path))
			{
				resource_sizes.set_size(param_path, listed_size + (uint)(new_param.len - original_param.len));
			}
		}
		changed++;
	}
	patches.emit_zs(table_path, original_table, byml::dump(allocator, &&byml::array_value(rows), table.version, table.big_endian)!)!;
	progress.log("Ammo drops: %d pickups give %d times their amount (bombs, Bombchus, arrows, Deku Seeds, Deku Nuts)", changed, AMOUNT_FACTOR);
	return changed;
}
