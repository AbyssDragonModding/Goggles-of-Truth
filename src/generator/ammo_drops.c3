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
// The pickup's parameter file is named after the pickup and may be in other packs as well; its resource size entry is
// raised once by its growth, as hardcore's drop tables are.
//
// Memory: everything lives in the step's scratch memory (patches.allocator), never freed piece by piece.
module goggles::generator::ammo_drops;
import goggles::formats::byml, goggles::formats::sarc, goggles::formats::restbl;
import goggles::game::world;
import goggles::generator::patchset;
import goggles::core::progress, goggles::core::bytes;

<* How many times its usual amount a drop gives. *>
const int AMOUNT_FACTOR = 3;

<* A pickup the drops spawn: its pack and its PouchContentParam's name in it. *>
struct AmmoPickup
{
	String actor;
}

const AmmoPickup[*] AMMO_PICKUPS = {
	{ "Obj_Bomb" },
	{ "Obj_Bombchu" },
	{ "Obj_ArrowBundle_Small" },
	{ "Obj_ArrowBundle_Medium" },
	{ "Obj_ArrowBundle_Large" },
	{ "Obj_DekuSeed" },
	{ "Obj_DekuNut" },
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
 Makes every pickup of AMMO_PICKUPS give AMOUNT_FACTOR times its amount; returns how many it changed. A pickup this
 game doesn't have, or whose parameters aren't as expected, is left as it is (the log says so).

 @return? bytes::INVALID_DATA, world::GAME_FILES
*>
fn usz? triple_ammo_drops(World* game_world, PatchSet* patches, Restbl* resource_sizes, Progress* progress)
{
	Allocator allocator = patches.allocator;
	usz changed = 0;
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
		byml::Value new_root = byml::dict_value(param);
		char[] new_param = byml::dump(allocator, &new_root, document.version, document.big_endian)!;
		char[]? new_pack = sarc::rebuild(allocator, pack.data, { { .name = (char[])param_path, .data = new_param } }, {});
		if (catch new_pack) return progress.fail(bytes::INVALID_DATA, "ammo drops: %s couldn't be rebuilt", pack_path)~;
		patches.emit_zs(pack_path, pack, new_pack)!;
		if (new_param.len > original_param.len)
		{
			if (try listed_size = resource_sizes.get_size(param_path))
			{
				resource_sizes.set_size(param_path, listed_size + (uint)(new_param.len - original_param.len));
			}
		}
		changed++;
	}
	progress.log("Ammo drops: %d pickups give %d times their amount (bombs, Bombchus, arrows, Deku Seeds, Deku Nuts)", changed, AMOUNT_FACTOR);
	return changed;
}
