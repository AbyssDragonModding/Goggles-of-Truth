// World pickups for items that only exist as get-demo actors. Translated from src/generator/pickups.zig (Zig
// reference 0.8.9). The module is split in two files: this one builds the new actors' packs and size-table entries;
// pickups_rows.c3 holds the height and shelf tables and writes the new actors' RSDB rows (`finish`).
//
// Items lying in the world (freestanding spots, rupee spots, boss Heart Container spots, Gold Skulltula drops) must
// be Obj_Item_Base actors: those are the ones the player can walk up to and collect. Most key items only have an
// Item_* actor (what the item-get cutscene shows in Link's hands); placed in the world it just lies there.
//
// For each such item this builds a new actor "Obj_Rando_<item>" cloned from Obj_Arrow_Fire (Lake Hylia's freestanding
// Fire Arrows, an Obj_Item_Base pickup that gives a key item):
// - pack: the template pack + the item's own component files, a new ActorParam whose model / name / animation /
//   parameter-table / effect refs come from the item, and a new PouchContentParam ("PouchActor" = the item);
// - RSDB: ActorInfo and GameActorInfo rows cloned from the template with the item's model fields and ActorName, and a
//   PouchActorInfo row cloned from the item;
// - RESTBL: entries for the new pack and the new files inside it.
//
// Walk-over pickups ("Obj_RandoAuto_"): Obj_Arrow_Fire, and so every clone, needs A; every shuffled item lying in the
// world gets a copy of its pickup with the walk-over attention setting of Obj_Rupee_Green (a Skulltula on a wall drops
// its item in mid-air, where Link climbing can touch it but can't press A). Pickups with their own AI (heart pieces)
// keep needing A.
//
// Adapted from OotrR (https://github.com/Mozencaz/OotrR, src/oot_rando/game/item_forms.py and
// patching/soul_adapter.py; MIT License, Copyright (c) 2026 Mozencaz): the token-based Gold Skulltula drops, the
// shop shelves, reading an item through its $parent chain (resolved_components), the game parameter merge, and the
// new key items (key_item). See THIRD_PARTY.md.
//
// Gold Skulltula drops ("Obj_RandoGS_") are built on the token's own pickup, as OotrR does: the drop floats like a
// token, is collected by touching it, and keeps the token's AI, which sets the Skulltula's save flag when the drop's
// get event ends; so the event plays on every pickup (PlayGetEventManyTimes), even for items without an IsGet flag.
//
// Shop shelves ("Shop_Rando_", Items Shuffled Per Shop), after OotrR's item forms: the arrow shelf with the item's
// model, name and animations, a pouch setting that only names the item, the item's game parameters and its own price.
//
// Memory: the cloner's own state (the names of the actors it made, its rows and tables) lives in `patches.keep`, so it
// spans every patch step; everything a build reads or writes on the way lives in the step's scratch
// (`patches.allocator`), as in Zig.
module goggles::generator::pickups;
import goggles::formats::byml, goggles::formats::sarc, goggles::formats::restbl, goggles::formats::ainb;
import goggles::game::world;
import goggles::generator::patchset, goggles::generator::flows;
import goggles::core::progress, goggles::core::bytes;
import goggles::logic::progressive;
import std::collections::list, std::collections::map;

const String TEMPLATE_ACTOR = "Obj_Arrow_Fire";
const String PREFIX = "Obj_Rando_";
const String[*] COPIED_REFS = { "ActorNameRef", "ModelInfoRef", "AnimationRef", "GameParameterTableRef", "ELinkRef", "SLinkRef", "CaptureRef" };
const String[*] ROW_FROM_ITEM = { "FmdbName", "ModelProjectName", "AnimationResources", "ModelAabbMax", "ModelAabbMin", "ELinkUserName", "SLinkUserName" };
const String[*] HEAP_KEYS = { "InstanceHeapSize", "PreActorRenderInfoHeapSize" };

<*
 Songs have no model of their own (Item_Melody_* points at the rupee model as a placeholder), so song pickups
 borrow Sheik's harp, the model her song scenes use. The name and get text stay the song's.
*>
const String HARP = "Dm_Item_Sheik_Harp";
const String[*] MODEL_ROW_KEYS = { "FmdbName", "ModelProjectName", "ModelAabbMax", "ModelAabbMin" };

const String TOKEN_TEMPLATE = "Obj_Token_Gold";
const String TOKEN_PREFIX = "Obj_RandoGS_";
const String[*] TOKEN_REFS = { "ActorNameRef", "ModelInfoRef", "AnimationRef", "GameParameterTableRef", "ELinkRef", "SLinkRef", "CaptureRef", "ASRef" };
<* the token's golden aura and hum: the item's own, or none *>
const String[*] TOKEN_LINKS = { "ELinkRef", "SLinkRef" };

<*
 Shuffle Fountain Fairies: a fountain fairy's item flies about as the fairy did. The pickup is a copy of the fairy
 itself (Obj_Fairy: its flight AI, BSA brain, physics, animations, glow and sound) that shows the item's model,
 carries the item's name and gives the item when touched (a fairy is a pouch content picked up by touch, as an item
 is). What makes it a fairy is taken out: its healing (CureParam), its bottle use and price; and it is saved as a
 world item is (NoRespawn), so its placement's save key is set once it's taken (patches gives every fountain
 fairy a key). New, not tested in-game yet: the fairy's animations are its own bones', so the item's model may not
 flap, only fly.
*>
const String FAIRY_TEMPLATE = "Obj_Fairy";
const String FAIRY_PREFIX = "Obj_RandoFly_";
<* what the flying item takes from the item: its model, name and capture settings (the rest is the fairy's) *>
const String[*] FAIRY_REFS = { "ActorNameRef", "ModelInfoRef", "CaptureRef" };
<* the fairy's game parameters that make it a healing fairy, left out of the flying item's *>
const String[*] FAIRY_ONLY_PARAMETERS = { "CureParam", "AssignableItemParam", "PriceParam" };
<*
 The fairy's brain (Obj_Fairy.brain.root: QueryIsOtherFairyCaptured, then IsEnableEscapeTimer) sends every fairy
 of a fountain away once one of them is caught: its escape brain verb runs Insect_EscapeFreeMove, which flies the
 fairy off, and it stays gone until the area's actors are reset (0.8.8 report: after one flying item was taken
 the others flew away and came back only after time travel). The flying item's scheduler runs the fairy's own
 roaming for that verb instead, so the other items keep flying about where they are.
*>
const String FAIRY_ESCAPE_ACTION_CONTAINER = "Work/Game/BSA/ActionSeqContainer/Insect_EscapeFreeMove.game__bsa__ActionSeqContainer.gyml";
const String FAIRY_ROAM_ACTION_CONTAINER = "Work/Game/BSA/ActionSeqContainer/Obj_Fairy_RoamFreeMove.game__bsa__ActionSeqContainer.gyml";

<*
 In the fairy's scheduler parameters (BrainVerbs: brain verb -> ActionSeqContainer), every verb that ran the escape
 runs the roaming instead. Returns how many were changed (0: not the fairy's scheduler as expected).
 Zig: keepFlyingItemRoamingInsteadOfEscaping.
*>
fn usz keep_flying_item_roaming_instead_of_escaping(Dict* scheduler)
{
	Array*? brain_verbs = scheduler.get_array("BrainVerbs");
	if (catch brain_verbs) return 0;
	bool roams_already = false;
	foreach (verb : brain_verbs.items)
	{
		if (verb.kind != DICT) continue;
		String? container = verb.dict.get_string("ActionSeqContainer");
		if (catch container) continue;
		if (container == FAIRY_ROAM_ACTION_CONTAINER) roams_already = true;
	}
	// why: the roaming container must be one the fairy already runs, so the copy loads nothing new
	if (!roams_already) return 0;
	usz changed_verb_count = 0;
	foreach (verb : brain_verbs.items)
	{
		if (verb.kind != DICT) continue;
		String? container = verb.dict.get_string("ActionSeqContainer");
		if (catch container) continue;
		if (container != FAIRY_ESCAPE_ACTION_CONTAINER) continue;
		verb.dict.put("ActionSeqContainer", byml::string_value(FAIRY_ROAM_ACTION_CONTAINER));
		changed_verb_count++;
	}
	return changed_verb_count;
}

<* a placed item saved for good once taken (the world pickups' own, through Obj_Item_Base) *>
const String SAVED_ONCE_TAKEN_SETTING = "?Component/ActorGameDataSetting/NoRespawn.game__component__ActorGameDataSetting.bgyml";

const String SHOP_TEMPLATE = "Shop_ArrowBundle_01";
const String SHOP_PREFIX = "Shop_Rando_";
const String[*] SHOP_REFS = { "ModelInfoRef", "AnimationRef", "ActorNameRef", "ASRef" };

<*
 World pickups take the rupee's physics instead of the Fire Arrows': Obj_Arrow_Fire's body is a solid object
 that blocks the player (LayerEntity Object, contact HitToBlockable), so an item under water (Kokiri Forest's
 rupees by Mido) had a box Link stood on above it and couldn't swim down to (test report: the Ocarina in the
 Kokiri Forest water; only the Boomerang got it). A rupee's body (DropItem_0: SmallObject, HitOnlyGroundAndObject)
 only rests on the ground; its pickup area (Rupee_Tgt_0) is a little larger than the arrows'.
*>
const String WORLD_PHYSICS_SOURCE = "Obj_Rupee_Green";
const String WORLD_PHYSICS_REF = "?Component/Physics/Rupee.engine__component__PhysicsParam.bgyml";
const String[*] WORLD_PHYSICS_FILES = {
	"Component/Physics/Rupee.engine__component__PhysicsParam.bgyml",
	"Phive/ControllerSetParam/Rupee.phive__ControllerSetParam.bgyml",
	"Phive/RigidBodyEntityParam/DropItem_0.phive__RigidBodyEntityParam.bgyml",
	"Phive/ShapeParam/Rupee_Body_0.phive__ShapeParam.bgyml",
	"Phive/ShapeParam/Rupee_Tgt_0.phive__ShapeParam.bgyml",
	"Phive/ContactCollectionEntityParam/HitOnlyGroundAndObject.phive__ContactCollectionEntityParam.bgyml",
};

<*
 The game's own pickups whose body is a solid block instead of a rupee's. Why: the Ocarina of Time's pickup (the
 one Zelda throws into the Hyrule Castle moat) is a 2 x 2 x 2 m stone box (Physics/ObjectDefault -> ControllerSet
 Box: LayerEntity GroundObject, Mass 2000, contact HitAll), so lying at a randomized spot it was an invisible wall
 Link couldn't walk into to collect it (test report: the Ocarina in Kokiri Forest). It was used as it is, so the
 rupee physics every built pickup gets (WORLD_PHYSICS_SOURCE) never reached it. These are built like any other world
 pickup (keeping their own model, name and pouch settings), which gives them the rupee's body. Dump check: no other
 Obj_ pickup with pouch settings has the Box / HitAll body.
*>
const String[*] NATIVE_PICKUPS_WITH_SOLID_BODY = { "Obj_Ocarina_Time" };

<*
 The game's own pickups that hover where they appear instead of falling: the Skulltula token (its own body and
 AI keep it where its Skulltula died), the Piece of Heart and the Heart Container (their HeartPiece / Heart bodies).
 Dropped by a pot, they stayed in the air where it broke (test reports, FEAT086POTK), so Potsanity's drops build
 them on the rupee's body (falling_copy), as the Ocarina of Time's pickup is for every placement.
*>
const String[*] NATIVE_PICKUPS_THAT_HOVER = { "Obj_Token_Gold", "Obj_Heart_Piece", "Obj_Heart_Container" };
<*
 the name start of those falling copies: their own, so they never take the name of the game's own pickup's
 walk-over copy (Obj_RandoAuto_Token_Gold) or of another world pickup
*>
const String FALL_PREFIX = "Obj_RandoFall_";

fn bool hovers_where_it_appears(String actor) => flows::contains(&NATIVE_PICKUPS_THAT_HOVER, actor);

fn bool is_native_pickup_with_solid_body(String actor) => flows::contains(&NATIVE_PICKUPS_WITH_SOLID_BODY, actor);

<*
 The game's own pickups that never remember being collected, so they only stay gone at their own spot. Why: Ruto's
 Letter's pickup (Obj_Bottle_Letter) has ActorGameDataSetting AlwaysRespawn, unlike every rupee and Obj_Arrow_Fire
 (NoRespawn), and at its own spot in Hyrule Field the scene's logic module
 (Logic/HyruleField_LakeHylia_Child_Prefab_9e98) deletes that one placement once Get_StoneOfWater_GetRutoLetter is
 set. Put on another spot (a rupee's), nothing deleted it, and it came back after saving and reloading: a second
 bottle for free (0.8.6 report, seed BaouSeed0dot8dot4: the letter at Hyrule Field Freestanding Rupee 21). Moved
 off their own spot, these are built like any other world pickup (keeping their model, name and pouch settings),
 on Obj_Arrow_Fire's NoRespawn setting, so the spot's save key keeps them gone. Ruto's Letter from a chest or a
 gift doesn't set that flag either, so nothing else needs it. Dump check: the small keys are AlwaysRespawn too, but
 they remember being collected through their own dungeon room (their placements' DefaultDungeonRoomIndex), not
 through this setting, so they aren't listed.
 The Skulltula token (Obj_Token_Gold) never saves itself either, though it inherits NoRespawn: its AI
 (Item_Token_Gold.root: OneShotGoldTokenDeadAfter, then its death procedure) ends it as a token whose Skulltula's
 flag says it was taken, not as a collected pickup, so its spot's save key was never set. Lying at a pot's or a
 freestanding item's spot (Tokensanity with Freestanding Items / Potsanity), it was back on every visit and each
 pickup added to the count (0.8.8 report, seed Q3BME284ZU). At a Gold Skulltula it stays the game's own
 (token_actor), where the Skulltula's flag keeps it gone.
*>
const String[*] NATIVE_PICKUPS_THAT_NEVER_SAVE = { "Obj_Bottle_Letter", "Obj_Token_Gold" };

fn bool never_saves_being_collected(String actor) => flows::contains(&NATIVE_PICKUPS_THAT_NEVER_SAVE, actor);

<*
 Is the world actor `actor` placed as a pickup built for the randomizer (true) or as it is (false)?
 `moved_off_own_spot`: the item isn't the spot's own (a vanilla pickup at its own spot always stays the game's).
 Zig: isPlacedAsBuiltPickup.
*>
fn bool is_placed_as_built_pickup(String actor, bool moved_off_own_spot)
{
	if (!actor.starts_with("Obj_")) return true;
	if (is_native_pickup_with_solid_body(actor)) return true;
	return moved_off_own_spot && never_saves_being_collected(actor);
}

const String AUTO_PREFIX = "Obj_RandoAuto_";
const String AUTO_SOURCE = "Obj_Rupee_Green";
const String AUTO_ATTENTION = "Component/AttentionSenderParam/AutoPickUpItem.game__component__AttentionSenderParam.bgyml";
const String AUTO_ATTENTION_REF = "?Component/AttentionSenderParam/AutoPickUpItem.game__component__AttentionSenderParam.bgyml";
const String[*] AUTO_FILES = {
	AUTO_ATTENTION,
	"Attention/ClientParam/Auto_Item_Catch.game__attention__ClientParam.bgyml",
	"Attention/ClientParam/LookOnly_Middle_Small.game__attention__ClientParam.bgyml",
};

// ------------------------------------------------------------------------------------------------ paths

fn String pack_of(Allocator allocator, String name) => string::format(allocator, "Pack/Actor/%s.pack.zs", name);

<* The size-table key of a pack (the path without ".zs"). *>
fn String pack_key(Allocator allocator, String name) => string::format(allocator, "Pack/Actor/%s.pack", name);

fn String param_of(Allocator allocator, String name) => string::format(allocator, "Actor/%s.engine__actor__ActorParam.bgyml", name);

<* The largest size-table entry (Zig: std.math.maxInt(u32)). *>
const uint MAX_SIZE @private = 0xFFFF_FFFF;

<*
 The size-table entry for a parameter file that grew from `old_length` to `new_length` bytes, whose entry was
 `old_size`. Why not old_size plus the bytes it grew: a parameter file's entry is the memory its parsed objects
 take, several times its bytes (Dampe's ActorHolderParam: 1344 bytes, entry 8040), and grows with its entries.
 Dampe's list of held actors grown from 7 to 17 with its entry grown by its 1464 new bytes crashed the game loading
 the Graveyard (GeneralFormatAsync, test report FEAT086DIG). It grows in proportion, with a quarter more to spare.
 Zig: scaledParamSize.
*>
fn uint scaled_param_size(uint old_size, usz new_length, usz old_length)
{
	if (old_length == 0 || new_length <= old_length) return old_size;
	ulong scaled = (ulong)old_size * (ulong)new_length / (ulong)old_length;
	ulong spared = scaled + scaled / 4;
	return spared > (ulong)MAX_SIZE ? MAX_SIZE : (uint)spared;
}

<* "?Component/X/Y.bgyml" -> "Component/X/Y.bgyml" (every leading '?' trimmed, as Zig's trimStart). *>
fn String ref_file(String ref)
{
	usz start = 0;
	while (start < ref.len && ref[start] == '?') start++;
	return ref[start..];
}

<* "Component/X/Y.game__x.bgyml" -> "Work/Component/X/Y.game__x.gyml" (the form $parent / PouchActor use). *>
fn String work_path(Allocator allocator, String file_path)
{
	if (!file_path.ends_with(".bgyml")) return file_path;
	return string::format(allocator, "Work/%s.gyml", file_path[:file_path.len - ".bgyml".len]);
}

<*
 The inverse of work_path: a reference -> the file inside the pack ("?X.bgyml" -> "X.bgyml", "Work/X.gyml" ->
 "X.bgyml"), or a null String for anything else. Zig: packPathOfWork.
*>
fn String pack_path_of_work(Allocator allocator, String ref)
{
	if (ref.starts_with("?")) return ref[1..];
	if (ref.starts_with("Work/") && ref.ends_with(".gyml"))
	{
		return string::format(allocator, "%s.bgyml", ref["Work/".len : ref.len - "Work/".len - ".gyml".len]);
	}
	return NO_NAME;
}

<* The null String: "no actor" where Zig returned null (test with `.ptr == null`). *>
const String NO_NAME = {};

<* `text`, or `fallback` when `text` is a null String (Zig: `orelse`). *>
fn String or_else(String text, String fallback) @inline => text.ptr == null ? fallback : text;

// ------------------------------------------------------------------------------------------------ pack files

<* A pack's files by name (views into the pack's bytes). Zig: Files. *>
struct PackFiles
{
	sarc::Entry[] entries;
}

<* The first file named `name`; NOT_FOUND when the pack has none. *>
fn char[]? PackFiles.get(&self, String name)
{
	foreach (entry : self.entries)
	{
		if ((String)entry.name == name) return entry.data;
	}
	return NOT_FOUND~;
}

fn bool PackFiles.has(&self, String name) => @ok(self.get(name));

<* The files of pack `data` (a SARC); every malformed archive is INVALID_DATA. Zig: listFiles. *>
fn PackFiles? list_pack_files(Allocator allocator, char[] data)
{
	sarc::EntryList? listed = sarc::list_files(allocator, data);
	if (catch failure = listed)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return bytes::INVALID_DATA~;
	}
	return { .entries = listed.array_view() };
}

<* `data` rebuilt with `replace` and `add`, checked to read back. Zig: rebuildWith. *>
fn char[]? rebuild_with(Allocator allocator, char[] data, sarc::NewFile[] replace, sarc::NewFile[] add)
{
	char[]? rebuilt = sarc::rebuild(allocator, data, replace, add);
	if (catch failure = rebuilt)
	{
		if (failure == mem::OUT_OF_MEMORY) return failure~;
		return bytes::INVALID_DATA~;
	}
	// sanity: must parse
	list_pack_files(allocator, rebuilt)!;
	return rebuilt;
}

<* The BYML version of `data` (7 for anything too short to have one). Zig: versionOf. *>
fn ushort version_of(char[] data)
{
	if (data.len < 4) return 7;
	if (data[0] == 'B') return (ushort)data[2] << 8 | (ushort)data[3];
	return (ushort)data[2] | (ushort)data[3] << 8;
}

<* `value` written back with the version of `like` (little-endian). *>
fn char[]? dump_like(Allocator allocator, Dict* value, char[] like) @private
{
	Value root = byml::dict_value(value);
	return byml::dump(allocator, &root, version_of(like), false);
}

<* The new files of a pack being built. *>
alias NewFileList = List{sarc::NewFile};

fn bool is_listed(NewFileList* files, String name) @private
{
	foreach (file : *files)
	{
		if ((String)file.name == name) return true;
	}
	return false;
}

<*
 The "Components" of a pack file and of every file it inherits from through `$parent` (inside the same pack), the
 child's own entries winning. Why: many items only inherit what makes them an item. The bigger bags, quivers and
 wallets take their PouchContentRef from the smaller one's ActorParam (Item_StickBag_Medium from
 Item_StickBag_Small), so reading only the item's own file made a Gold Skulltula drop of a Bigger Deku Stick Bag with
 no pouch settings at all: its pickup played and gave nothing (OotrR resolves the chain the same way,
 item_forms.resolve_components). Allocated with `allocator`; the file itself must be in the pack.
 Zig: resolvedComponents.
*>
fn Dict*? resolved_components(Allocator allocator, PackFiles files, String path)
{
	Dict* resolved = byml::dict_create(allocator);
	String current = path;
	// a chain is a handful of files long (Item_Quiver_Large > _Medium > _Small > Item_EventObject_Base); the limit only
	// guards against a loop
	for (usz depth = 0; current.ptr != null; depth++)
	{
		if (depth >= 16) break;
		char[]? file_bytes = files.get(current);
		if (catch file_bytes) break;
		Dict* document = byml::load_dict(allocator, file_bytes)!;
		if (try components = document.get_dict("Components"))
		{
			foreach (entry : components.entries)
			{
				if (!resolved.contains(entry.key)) resolved.put(entry.key, entry.value);
			}
		}
		String? parent = document.get_string("$parent");
		if (catch parent) break;
		current = pack_path_of_work(allocator, parent);
	}
	return resolved;
}

<*
 The animation list `animation_ref` (an AnimationRef, "?Component/AnimationParam/X.bgyml") names in `files` is
 empty (the Dummy one the medallions and stones use); false when the file isn't in the pack.
 Zig: animationListIsEmpty.
*>
fn bool? animation_list_is_empty(Allocator allocator, PackFiles files, String animation_ref) @private
{
	char[]? animation_bytes = files.get(ref_file(animation_ref));
	if (catch animation_bytes) return false;
	Dict* param = byml::load_dict(allocator, animation_bytes)!;
	Array*? resources = param.get_array("AnimationResources");
	if (catch resources) return true;
	return resources.len() == 0;
}

// ------------------------------------------------------------------------------------------------ the cloner's records

<* One new actor whose RSDB rows `finish` writes. A zeroed record has Zig's defaults. Zig: RowClone. *>
struct RowClone
{
	String clone;
	String src;
	String template;
	<* a new key item (key_item): its own ActorName, `src` only lends the model, the pouch row is the template's *>
	bool key_item;
	<*
	 a chest display actor (build_chest_display): `src` lends the model fields, `display_item` the ActorName and the
	 pouch row; the animations' row field comes from `src` too only when its animations were taken
	*>
	bool display;
	String display_item;
	bool display_animation_from_model;
	<*
	 a world pickup of an item with no animations of its own: its row keeps the template's AnimationResources,
	 as its ActorParam keeps the template's AnimationRef (build says why)
	*>
	bool animation_from_template;
	<*
	 a flying fountain-fairy item (fairy_actor): its row keeps the fairy's glow and sound (ELink/SLink user names),
	 as its ActorParam keeps the fairy's ELinkRef and SLinkRef
	*>
	bool effects_from_template;
}

<* A copy of an actor whose rows are its source's. Zig: AutoRow. *>
struct AutoRow
{
	String clone;
	String src;
	<* an actor whose memory the copy needs at least too (the big tier chest runs the small tier chest's AI); null: none *>
	String memory_from;
	<* the copy plays none of its source's effects: its row has no ELinkUserName (ice_traps: the trap's sensor, a copy
	   of the Sun's Song's) *>
	bool without_effects;
}

<* An existing actor (`actor`) given the model of `model_actor`. Zig: Restyled. *>
struct Restyled
{
	String actor;
	String model_actor;
}

<* A size-table entry that may be unknown (Zig: ?u32). *>
struct MaybeSize
{
	bool known;
	uint size;
}

<* A size-table entry to set. Zig: SizeEntry. *>
struct SizeEntry
{
	String path;
	MaybeSize size;
}

alias SizeEntryList = List{SizeEntry};

<*
 New key items (key rings, dungeon boss keys) are built like OotrR's: the Forest Medallion's pack (a key item that
 is shown and held up like any other), with the model of the item they stand for (soul_adapter.build_item_files).
*>
const String KEY_ITEM_TEMPLATE = "Item_Medal_Forest";
<* ActorInfo fields a key item takes from the actor lending its model (OotrR's list). *>
const String[*] KEY_ITEM_MODEL_KEYS = { "FmdbName", "ModelProjectName", "ModelAabbMax", "ModelAabbMin", "ModelVariationFmabName", "AnimationResources", "ASInfoAutoPlayMaterials" };
<* What a key item takes from the actor lending its model so it is posed and turns like that item (key_item). *>
const String[*] KEY_ITEM_ANIMATION_REFS = { "ASRef", "ASInfoRef", "AnimationRef" };
<*
 Generated actor names stay within the length OotrR saw working in the game: an item get of a 30- or 33-character
 generated actor crashed (null read, Link holding nothing), 25 characters worked.
*>
const usz MAX_KEY_ITEM_NAME = 25;

<* The game's small chest that checks what the player owns (world::conditional_chest_actor). *>
const String SMALL_TIER_CHEST = "Obj_TBox_A_06";
<* "Obj_TBox_A_02" -> "Obj_TBox_A_02_Tier": the big chest that checks what the player owns (big_tier_chest) *>
const String BIG_TIER_CHEST_SUFFIX = "_Tier";
<* The refs of Obj_TBox_A_06's ActorParam besides its AIInfoRef: what makes it check (dump: Obj_TBox_A_06.pack) *>
const String[*] TIER_CHECK_REFS = { "ActorHolderRef", "DropRef", "AffiliationRef" };

<* The files of Obj_TBox_A_06's that its check parts read: the holder, the drop logic and its blackboard table. *>
const String[*] TIER_CHECK_FILES @private = {
	"Component/ActorHolderParam/Obj_TBox_A_06.game__component__ActorHolderParam.bgyml",
	"Component/DropParam/Obj_TBox_A_06.game__component__DropParam.bgyml",
	"Component/Blackboard/BlackboardParamTable/Drop_TreasureBox_A_06.engine__component__BlackboardParamTable.bgyml",
	"Component/ActorHolderParam/Obj_TBox.game__component__ActorHolderParam.bgyml",
	"Component/DropParam/Obj_TBox.game__component__DropParam.bgyml",
	"Component/DropParam/Default.game__component__DropParam.bgyml",
	"Component/Blackboard/BlackboardParamTable/Drop_TreasureBox.engine__component__BlackboardParamTable.bgyml",
};

<* A file of Obj_TBox_A_06's that its check parts read. Zig: isTierCheckFile. *>
fn bool is_tier_check_file(String name) => flows::contains(&TIER_CHECK_FILES, name);

alias ActorNameMap = HashMap{String, String};
alias PriceMap = HashMap{String, long};
alias HeightMap = HashMap{String, float};

<*
 Builds the new actors items need where they lie, are dropped, fly or are sold, and their RSDB rows. Zig:
 PickupCloner. Everything it keeps lives in `patches.keep`; release the maps and lists with `free` (Zig never did:
 its state was in the generation arena).
*>
struct PickupCloner
{
	Allocator allocator;
	World* world;
	PatchSet* patches;
	Restbl* restbl;
	Progress* progress;
	<* pot drops as the Zig reference built them: no faster fall (add_faster_fall), for the parity scenarios only *>
	bool zig_pot_drops;
	<* "<kind>|<actor>[|price]" -> clone name (a null String: it could not be built) *>
	ActorNameMap made;
	List{RowClone} rows;
	<* clone -> the actor whose model it borrows (songs) *>
	ActorNameMap model_src;
	List{AutoRow} auto_rows;
	<* existing actors given another actor's model (dress_in_model_of) *>
	List{Restyled} restyled;
	<* key item -> the item actor its pickups and shelves rest, scale and are boxed like (rest_like) *>
	ActorNameMap shown_models;
	<* key item -> the model project its model is loaded from instead of the lent model's own (use_model_project) *>
	ActorNameMap model_projects;
	<* key item -> how much smaller or bigger its model file is than the lent model's (scale_model_box) *>
	HeightMap model_box_scales;
	<* key item -> the height its model file is cut off at, before any scaling (cut_model_box) *>
	HeightMap model_box_tops;
	<* key item -> the item actor whose item-get animations it takes instead of the lent model's (animate_like) *>
	ActorNameMap animation_donors;
	<* key item -> how much higher than the item it rests like its pickups lie (metres; lift_more, passed on by rest_like) *>
	HeightMap extra_lifts;
	<* shop shelf clone -> its price *>
	PriceMap prices;
	<* model_bottoms and model_sizes were read (Zig: model_bottoms != null) *>
	bool model_bottoms_loaded;
	<* actor -> the lowest point of its model above its origin (ActorInfo's ModelAabbMin.Y), read once (model_bottom) *>
	HeightMap model_bottoms;
	<* actor -> the longest side of its model box (ActorInfo ModelAabbMax - ModelAabbMin), read with model_bottoms *>
	HeightMap model_sizes;
	<* placements raised or lowered by patches' restOnOriginalModelBottom, and the largest move (for the log) *>
	usz heights_moved;
	double largest_height_move;
}

<* Zig: PickupCloner.init. *>
fn void PickupCloner.init(&self, World* game_world, PatchSet* patches, Restbl* table, Progress* progress)
{
	Allocator keep = patches.keep; // the cloner's state spans every patch step
	*self = {
		.allocator = keep,
		.world = game_world,
		.patches = patches,
		.restbl = table,
		.progress = progress,
	};
	self.made.init(keep);
	self.rows.init(keep);
	self.model_src.init(keep);
	self.auto_rows.init(keep);
	self.restyled.init(keep);
	self.shown_models.init(keep);
	self.model_projects.init(keep);
	self.model_box_scales.init(keep);
	self.model_box_tops.init(keep);
	self.animation_donors.init(keep);
	self.extra_lifts.init(keep);
	self.prices.init(keep);
	self.model_bottoms.init(keep);
	self.model_sizes.init(keep);
}

<* Frees the cloner's maps and lists (the names in them stay in `keep`). *>
fn void PickupCloner.free(&self)
{
	self.made.free();
	self.rows.free();
	self.model_src.free();
	self.auto_rows.free();
	self.restyled.free();
	self.shown_models.free();
	self.model_projects.free();
	self.model_box_scales.free();
	self.model_box_tops.free();
	self.animation_donors.free();
	self.extra_lifts.free();
	self.prices.free();
	self.model_bottoms.free();
	self.model_sizes.free();
}

fn String PickupCloner.key_of(&self, String kind, String actor)
{
	return string::format(self.allocator, "%s|%s", kind, actor);
}

fn String PickupCloner.priced_key_of(&self, String kind, String actor, long price)
{
	return string::format(self.allocator, "%s|%s|%d", kind, actor, price);
}

<* A copy of `text` that outlives the patch step (the caller's string may be in the step's scratch memory). *>
fn String PickupCloner.keep_text(&self, String text) => text.copy(self.allocator);

<* The clone made for `made_key` (a null String when it couldn't be built); it must have been recorded. *>
fn String PickupCloner.made_for(&self, String made_key) => self.made.get(made_key) ?? NO_NAME;

// ------------------------------------------------------------------------------------------------ size table

<* The size for a new path: the fallback path's entry plus `delta` (never less), or unknown when `path` already has
   one (or the fallback has none). Zig: newSize. *>
fn MaybeSize PickupCloner.new_size(&self, String path, String fallback, long delta)
{
	if (@ok(self.restbl.get_size(path))) return {};
	uint? base = self.restbl.get_size(fallback);
	if (catch base) return {};
	long growth = delta > 0 ? delta : 0;
	return { .known = true, .size = base + (uint)growth };
}

<*
 The size for a new parameter file (a .bgyml read into the game's objects) of `new_length` bytes made from one of
 `old_length` bytes whose entry is `fallback`'s: scaled_param_size. Unknown as for new_size. Zig: newParamSize.
*>
fn MaybeSize PickupCloner.new_param_size(&self, String path, String fallback, usz new_length, usz old_length)
{
	if (@ok(self.restbl.get_size(path))) return {};
	uint? base = self.restbl.get_size(fallback);
	if (catch base) return {};
	return { .known = true, .size = scaled_param_size(base, new_length, old_length) };
}

fn void PickupCloner.set_sizes(&self, SizeEntry[] entries, bool only_new)
{
	foreach (entry : entries)
	{
		if (!entry.size.known) continue;
		if (only_new && @ok(self.restbl.get_size(entry.path))) continue;
		if (self.restbl.is_crc_taken(entry.path))
		{
			self.progress.log("warning: size-table hash collision for %s; skipped", entry.path);
			continue;
		}
		self.restbl.set_size(entry.path, entry.size.size);
	}
}

<* `length_after - length_before` as Zig's i64 difference of two lengths. *>
fn long length_delta(usz length_after, usz length_before) @private @inline => (long)length_after - (long)length_before;

// ------------------------------------------------------------------------------------------------ restyled actors

<*
 Gives the game's own actor `target` the model of `item_actor` (a world-context actor; songs show Sheik's harp),
 keeping everything else it has: its AI, its own animations and how other actors know it. For an actor that must
 stay itself (Dampé's dig prize, which only he can bring up and which plays its own rise out of the hole).
 The pack gets the model's ModelInfo; its ActorInfo row the model's fields and at least its memory (finish).
 False (with a warning) when the model can't be read. Zig: dressInModelOf.
*>
fn bool? PickupCloner.dress_in_model_of(&self, String target, String item_actor)
{
	Allocator a = self.patches.allocator;
	String model_actor = item_actor.starts_with("Item_Melody_") ? HARP : item_actor;
	String model_pack = pack_of(a, model_actor);
	if (!self.world.files.exists(model_pack) && !self.patches.current.has_key(model_pack))
	{
		self.progress.log("warning: no pack for %s; %s keeps its model", model_actor, target);
		return false;
	}
	PackFiles model_files = list_pack_files(a, self.patches.read(model_pack).data)!;
	String model_param_path = param_of(a, model_actor);
	if (!model_files.has(model_param_path))
	{
		self.progress.log("warning: %s has no ActorParam; %s keeps its model", model_actor, target);
		return false;
	}
	Dict* model_components = resolved_components(a, model_files, model_param_path)!;
	String? model_info_ref = model_components.get_string("ModelInfoRef");
	if (catch model_info_ref)
	{
		self.progress.log("warning: %s has no model; %s keeps its model", model_actor, target);
		return false;
	}

	String target_pack = pack_of(a, target);
	Latest target_raw = self.patches.read(target_pack)!;
	PackFiles target_files = list_pack_files(a, target_raw.data)!;
	String target_param_path = param_of(a, target);
	char[]? target_param_bytes = target_files.get(target_param_path);
	if (catch target_param_bytes) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no ActorParam", target)~;
	Dict* target_param = byml::load_dict(a, target_param_bytes)!;
	Dict* components = target_param.ensure_dict("Components");
	components.put("ModelInfoRef", byml::string_value(model_info_ref));
	// no effects: Dampé's prize inherits the Piece of Heart's glow (ELink, user Obj_Heart_Piece), which looked
	// wrong on another item's model (test report, FEAT086DIG). An empty ref overrides the inherited one, as the
	// prize's own LiftableRef and CaptureRef do.
	components.put("ELinkRef", byml::string_value(""));
	// the model's ModelInfo files (one, or a chain of $parents) that the pack lacks
	NewFileList add;
	add.init(a);
	foreach (entry : model_files.entries)
	{
		if (!((String)entry.name).starts_with("Component/ModelInfo/") || target_files.has((String)entry.name)) continue;
		add.push({ .name = entry.name, .data = entry.data });
	}
	char[] new_param = dump_like(a, target_param, target_param_bytes)!;
	sarc::NewFile[1] replaced = { { .name = target_param_path, .data = new_param } };
	char[] new_pack = rebuild_with(a, target_raw.data, &replaced, add.array_view())!;
	self.patches.emit_zs(target_pack, target_raw, new_pack)!;
	// The size table has an entry for each file inside a pack too, which the game reserves to load it. The
	// ActorParam grew (504 to 604 bytes for Dampé's prize), and with its entry left at the old size the game
	// overran it creating the actor (test reports, DIGREWARD1 and DIGTEST2: the Graveyard crashed whatever model
	// it was given, more memory in ActorInfo made no difference). Its entry grows in proportion (scaled_param_size);
	// an added file without an entry of its own gets one.
	if (try old_size = self.restbl.get_size(target_param_path))
	{
		// the file's own entry, updated in place (set_sizes is for new paths: it skips a path whose hash is taken)
		self.restbl.set_size(target_param_path, scaled_param_size(old_size, new_param.len, target_param_bytes.len));
	}
	SizeEntryList entries;
	entries.init(a);
	foreach (file : add)
	{
		if (@ok(self.restbl.get_size((String)file.name))) continue;
		entries.push({ .path = (String)file.name, .size = self.new_size((String)file.name, target_param_path, (long)file.data.len) });
	}
	self.set_sizes(entries.array_view(), false);
	self.restyled.push({ .actor = self.keep_text(target), .model_actor = self.keep_text(model_actor) });
	return true;
}

// ------------------------------------------------------------------------------------------------ basic items

<* The basic items (basic_pickups: the ones got without the item-get scene) by their name without its Obj_, Item_ or
   TBox_ prefix (world::canon): rupees, hearts, magic jars, ammo and the Gold Skulltula token. *>
const String[*] BASIC_PICKUP_ITEMS = {
	"Rupee_Green", "Rupee_Blue", "Rupee_Red", "Rupee_Purple", "Rupee_Gold",
	"Heart", "Heart_Piece", "Heart_Container", "MagicJar_Small", "MagicJar_Large", "Token_Gold",
	"ArrowBundle_Small", "ArrowBundle_Medium", "ArrowBundle_Large", "DekuSeedBundle", "ScrubBusinessSeed",
	"BombBundle_Small", "BombchuBundle_Small", "BombchuBundle_Medium", "BombchuBundle_Large",
	"DekuStickBundle_Small", "DekuNutBundle",
};

<* The pouch parameters' GetType for the big item get (KeyItemDefault's and every equipment item's: "Large"). *>
const uint GET_TYPE_LARGE = 1746592023;

<*
 Whether pouch parameter file `path` in `files`, or a file it inherits from through `$parent` inside the pack, names a
 GetType (without one an item is got the small way). False when a file of the chain isn't there or can't be read.
*>
fn bool pouch_names_get_type(Allocator allocator, PackFiles files, String path)
{
	String current = path;
	// a chain is a few files long (Obj_X > Item_X > KeyItemDefault > Default); the limit only guards against a loop
	for (usz depth = 0; depth < 16; depth++)
	{
		char[]? file_bytes = files.get(current);
		if (catch file_bytes) return false;
		Dict*? document = byml::load_dict(allocator, file_bytes);
		if (catch document) return false;
		if (document.contains("GetType")) return true;
		String? parent = document.get_string("$parent");
		if (catch parent) return false;
		current = pack_path_of_work(allocator, parent);
	}
	return false;
}

<* Is the item actor `src` (Item_Shield_Hylian, Obj_Rupee_Red...) one of the basic items? *>
fn bool is_basic_pickup_source(String src)
{
	String name = world::canon(src);
	foreach (basic : BASIC_PICKUP_ITEMS) if (name == basic) return true;
	return false;
}

// ------------------------------------------------------------------------------------------------ pickup sounds

<* A pack whose pouch parameters name a pickup jingle of their own, and the name of that parameter file inside it (a
   chest's rupee, TBox_Rupee_Red, keeps the world rupee's file, Obj_Rupee_Red). *>
struct JinglePouch
{
	String pack_actor;
	String pouch_file_actor;
}

<* The rupees whose pickup plays a jingle of their own (their pouch parameters name it over RupeeDefault's): the ones
   lying in the world and the ones in chests. *>
const JinglePouch[*] RUPEES_WITH_OWN_PICKUP_JINGLE = {
	{ "Obj_Rupee_Blue", "Obj_Rupee_Blue" }, { "Obj_Rupee_Red", "Obj_Rupee_Red" },
	{ "Obj_Rupee_Purple", "Obj_Rupee_Purple" }, { "Obj_Rupee_Gold", "Obj_Rupee_Gold" },
	{ "TBox_Rupee_Blue", "Obj_Rupee_Blue" }, { "TBox_Rupee_Red", "Obj_Rupee_Red" },
	{ "TBox_Rupee_Purple", "Obj_Rupee_Purple" }, { "TBox_Rupee_Gold", "Obj_Rupee_Gold" },
};
<* The Gold Skulltula token, whose pickup plays a jingle of its own too; every token copy (Obj_Rando_Token_Gold and
   the others) keeps its pouch parameters under the token's, so it plays it as well. *>
const String TOKEN_PICKUP_ACTOR = "Obj_Token_Gold";
<* The plain rupee chime (RupeeDefault's), which the token gets in place of its jingle. *>
const String PLAIN_PICKUP_CHIME = "Item_PickedUp_Rupee_Green";

<*
 The Blue, Red, Purple and Gold Rupees (lying in the world or in a chest) and the Gold Skulltula token picked up with
 the Green Rupee's chime (every seed, since 0.9.2). Each of them names a jingle of its own in its pouch parameters
 (PickedUpEmitXlinkKey: Item_PickedUp_Rupee_Red, Item_PickedUp_Token_Gold and so on), which the pickup itself plays,
 not its item get: with the item-get scene gone for basic items it was the one fanfare left (0.9.2 in-game tests: a
 Red and a Purple Rupee still played a small fanfare, then the tokens did, then the Blue Rupee and a chest's Purple
 Rupee). The rupees' own key is removed, so they inherit RupeeDefault's; the token's parent (Default) names no sound,
 so its key becomes the rupee chime instead. Runs before any pickup copy is made, so the copies start from the
 changed packs. Returns how many packs changed; an actor the game lacks, or without its own key, is left as it is.
*>
fn usz? PickupCloner.quiet_pickup_jingles(&self)
{
	Allocator a = self.patches.allocator;
	usz changed = 0;
	JinglePouch[RUPEES_WITH_OWN_PICKUP_JINGLE.len + 1] quieted;
	quieted[:RUPEES_WITH_OWN_PICKUP_JINGLE.len] = RUPEES_WITH_OWN_PICKUP_JINGLE[..];
	quieted[RUPEES_WITH_OWN_PICKUP_JINGLE.len] = { TOKEN_PICKUP_ACTOR, TOKEN_PICKUP_ACTOR };
	foreach (jingle : quieted)
	{
		String rupee_pack = pack_of(a, jingle.pack_actor);
		if (!self.world.files.exists(rupee_pack) && !self.patches.current.has_key(rupee_pack)) continue;
		Latest rupee_raw = self.patches.read(rupee_pack)!;
		PackFiles rupee_files = list_pack_files(a, rupee_raw.data)!;
		String pouch_path = string::format(a, "Component/PouchContentParam/%s.game__component__PouchContentParam.bgyml", jingle.pouch_file_actor);
		char[]? pouch_bytes = rupee_files.get(pouch_path);
		if (catch pouch_bytes) continue;
		Dict* pouch = byml::load_dict(a, pouch_bytes)!;
		if (jingle.pack_actor == TOKEN_PICKUP_ACTOR)
		{
			if (catch pouch.get_string("PickedUpEmitXlinkKey")) continue;
			pouch.put("PickedUpEmitXlinkKey", byml::string_value(PLAIN_PICKUP_CHIME));
		}
		else if (!pouch.remove("PickedUpEmitXlinkKey"))
		{
			continue;
		}
		char[] new_pouch = dump_like(a, pouch, pouch_bytes)!;
		sarc::NewFile[1] replaced = { { .name = pouch_path, .data = new_pouch } };
		char[] new_pack = rebuild_with(a, rupee_raw.data, &replaced, {})!;
		self.patches.emit_zs(rupee_pack, rupee_raw, new_pack)!;
		// the file's own size-table entry, as in dress_in_model_of
		if (try old_size = self.restbl.get_size(pouch_path))
		{
			self.restbl.set_size(pouch_path, scaled_param_size(old_size, new_pouch.len, pouch_bytes.len));
		}
		changed++;
	}
	return changed;
}

// ------------------------------------------------------------------------------------------------ pot drops

<*
 Potsanity: what a pot drops for `world_actor` (a world-context actor): its walk-over world pickup
 (world_actor), or, when that pickup has the rupee's body and a model drawn around its origin instead of from its
 bottom (an Item_ model), a copy "Obj_RandoDrop_<item>" whose body and pickup area sit lower by the model's depth
 under its origin (plus measured_extra_lift), so the model rests on the floor. Why: a placed pickup is raised by
 its placement (patches' restOnOriginalModelBottom), but a dropped one comes to rest on its body, whose bottom is the
 actor's origin, and so lay half in the floor (test report, FEAT086POTK). Zig: potDropActor.
*>
fn String? PickupCloner.pot_drop_actor(&self, String world_actor)
{
	String base = hovers_where_it_appears(world_actor) ? self.falling_copy(world_actor)! : self.world_actor(world_actor, true)!;
	String made_key = self.key_of("drop", base);
	if (self.made.has_key(made_key)) return or_else(self.made_for(made_key), base);
	String built = self.build_pot_drop(base)!;
	self.made.set(made_key, built);
	return or_else(built, base);
}

<*
 A copy of `actor` (NATIVE_PICKUPS_THAT_HOVER) on the rupee's body, keeping its model, name and pouch settings;
 `actor` itself when none can be made. Zig: fallingCopy.
*>
fn String? PickupCloner.falling_copy(&self, String actor)
{
	String made_key = self.key_of("fall", actor);
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build(actor, TEMPLATE_ACTOR, FALL_PREFIX, 0)!);
	return or_else(self.made_for(made_key), actor);
}

const String DROP_PREFIX @private = "Obj_RandoDrop_";
<* the most a dropped model is lifted (metres): worn-armour boxes can be far off (restOnOriginalModelBottom) *>
const double MAX_DROP_LIFT @private = 0.5;
<* the rupee body's files a drop copy replaces, and the new names' stems *>
const String DROP_PHYSICS_PATH @private = "Component/Physics/Rupee.engine__component__PhysicsParam.bgyml";
const String DROP_CONTROLLER_PATH @private = "Phive/ControllerSetParam/Rupee.phive__ControllerSetParam.bgyml";
const String[*] DROP_SHAPE_PATHS @private = { "Phive/ShapeParam/Rupee_Body_0.phive__ShapeParam.bgyml", "Phive/ShapeParam/Rupee_Tgt_0.phive__ShapeParam.bgyml" };

<*
 Pot drops fall faster after their hop (since 0.9.2). Every item pickup's drop follows the game's DropBoundParam
 (Obj_Item_Base's): DropBoundY and SecondDropBoundY are Hermite curves of the pickup's height over its first bounce
 and its second, kept as (height, slope) pairs at even steps up to MaxX; past a curve's end the pickup keeps sinking
 at its last slope. A pot thrown at a wall breaks high up, and its item drifted down at that slope (0.9.2 in-game
 test: "they slowly fall down"; asked for 4 to 5 times faster, then 4.5 was "a bit too fast": 2). A drop copy gets its own DropBoundParam with each
 curve's last slope times FAST_FALL_FACTOR, through a parameter table of its own over the pickup's. The curves' read
 is from the data alone; not confirmed in-game yet.
*>
const String DROP_BOUND_PATH @private = "GameParameter/DropBoundParam/Obj_Item_Base.game__drop__DropBoundParam.bgyml";
const String[*] DROP_BOUND_CURVES @private = { "DropBoundY", "SecondDropBoundY" };
const float FAST_FALL_FACTOR @private = 2.0f;

<*
 `drop_bound` (DROP_BOUND_PATH's dictionary) with each curve's last slope times FAST_FALL_FACTOR. False when it has
 no such curve (left as it was).
*>
fn bool speed_up_drop_fall(Dict* drop_bound) @private
{
	bool changed = false;
	foreach (curve_name : DROP_BOUND_CURVES)
	{
		Dict*? curve = drop_bound.get_dict(curve_name);
		if (catch curve) continue;
		Array*? points = curve.get_array("Data");
		if (catch points) continue;
		if (points.len() < 2) continue;
		// (height, slope) pairs: the last value is the last slope
		Value* last_slope = points.items.get_ref(points.len() - 1);
		if (last_slope.kind != FLOAT) continue;
		last_slope.float32 *= FAST_FALL_FACTOR;
		changed = true;
	}
	return changed;
}

<* Zig: buildPotDrop. A null String when no lowered copy is needed or none can be made. *>
fn String? PickupCloner.build_pot_drop(&self, String base)
{
	Allocator a = self.patches.allocator;
	// without a model box nothing is lowered, but the drop still falls faster
	double lift = 0.0;
	float? bottom = self.model_bottom(base);
	if (catch failure = bottom)
	{
		if (failure != NO_MODEL_BOX) return failure~;
	}
	else
	{
		lift = min(max(0.0, -(double)bottom) + self.measured_extra_lift(base), MAX_DROP_LIFT);
	}
	// an actor the game doesn't have (no pack): dropped as it is
	String base_pack = pack_of(a, base);
	if (!self.world.files.exists(base_pack) && !self.patches.current.has_key(base_pack)) return NO_NAME;
	Latest raw = self.patches.read(base_pack)!;
	PackFiles files = list_pack_files(a, raw.data)!;
	String param_path = param_of(a, base);
	char[]? param_bytes = files.get(param_path);
	if (catch param_bytes) return NO_NAME;
	Dict* param = byml::load_dict(a, param_bytes)!;
	Dict* components = param.ensure_dict("Components");
	// lowered: only on the rupee's body (a body of its own rests as the game made it), and only when it shows
	String physics_ref = components.get_string("PhysicsRef") ?? NO_NAME;
	bool lowers_body = lift >= 0.02 && physics_ref.ptr != null && physics_ref == WORLD_PHYSICS_REF;
	// faster fall: when there is a parameter table to put the drop curves under. The curves are the pack's own, or
	// the rupee's (WORLD_PHYSICS_SOURCE) when the pack has none (a clone of an item without them, such as the Bombchus)
	char[]? drop_bound_bytes = files.get(DROP_BOUND_PATH);
	if (catch drop_bound_bytes)
	{
		drop_bound_bytes = list_pack_files(a, self.patches.read(pack_of(a, WORLD_PHYSICS_SOURCE)).data)!.get(DROP_BOUND_PATH);
	}
	String table_path = NO_NAME;
	if (try table_ref = resolved_components(a, files, param_path)!.get_string("GameParameterTableRef")) table_path = ref_file(table_ref);
	bool falls_faster = !self.zig_pot_drops && @ok(drop_bound_bytes) && table_path.ptr != null && files.has(table_path);
	// saving its pot's key once taken (pickups_pot_saves): every drop, but the Zig reference's
	bool saves_its_pot = !self.zig_pot_drops;
	if (!lowers_body && !falls_faster && !saves_its_pot) return NO_NAME;
	usz tail_at;
	if (base.starts_with("Obj_RandoAuto_"))
	{
		tail_at = "Obj_RandoAuto_".len;
	}
	else if (base.starts_with(PREFIX))
	{
		tail_at = PREFIX.len;
	}
	else if (base.starts_with(FALL_PREFIX))
	{
		tail_at = FALL_PREFIX.len;
	}
	else
	{
		sz? underscore = base.index_of_char('_');
		if (catch underscore) return NO_NAME;
		tail_at = (usz)underscore + 1;
	}
	String clone = string::format(self.allocator, "%s%s", DROP_PREFIX, base[tail_at..]);

	NewFileList add;
	add.init(a);
	SizeEntryList entries;
	entries.init(a);
	if (lowers_body) self.add_lowered_body(&add, &entries, files, components, clone, lift)!;
	if (falls_faster) self.add_faster_fall(&add, &entries, files, components, clone, table_path, drop_bound_bytes!!)!;
	if (saves_its_pot)
	{
		bool saves = self.add_pot_drop_save_parts(&add, &entries, files, resolved_components(a, files, param_path)!, components, clone)!;
		if (!saves && !lowers_body && !falls_faster) return NO_NAME;
	}
	// the ActorParam: the pickup's, with the new physics and parameter table
	char[] new_param = dump_like(a, param, param_bytes)!;
	String new_param_path = param_of(a, clone);
	add.push({ .name = new_param_path, .data = new_param });
	entries.push({ .path = new_param_path, .size = self.new_param_size(new_param_path, param_path, new_param.len, param_bytes.len) });

	char[] data = rebuild_with(a, raw.data, {}, add.array_view())!;
	self.patches.emit(pack_of(a, clone), data, data, raw.dictionary, true)!;
	String clone_key = pack_key(a, clone);
	entries.push({ .path = clone_key, .size = self.new_size(clone_key, pack_key(a, base), length_delta(data.len, raw.data.len)) });
	// `base` may be a clone made this run: its own pack's entry is new too, so fall back to the rupee's
	SizeEntry* last = entries.get_ref(entries.len() - 1);
	if (!last.size.known) last.size = self.new_size(clone_key, pack_key(a, TEMPLATE_ACTOR), (long)data.len);
	self.set_sizes(entries.array_view(), false);
	self.auto_rows.push({ .clone = clone, .src = self.keep_text(base) });
	return clone;
}

<*
 A drop copy's body and pickup area lowered by `lift` (build_pot_drop says why): new shapes, a controller set and
 physics naming them, and the ActorParam's components (`components`) pointing at the new physics.
*>
fn void? PickupCloner.add_lowered_body(&self, NewFileList* add, SizeEntryList* entries, PackFiles files, Dict* components,
	String clone, double lift) @private
{
	Allocator a = self.patches.allocator;
	// the shapes, lower by `lift` (every Y of the body capsule, the pickup cylinder and their boxes)
	String[DROP_SHAPE_PATHS.len] new_shape_paths;
	foreach (n, shape_path : DROP_SHAPE_PATHS)
	{
		char[]? shape_bytes = files.get(shape_path);
		if (catch shape_bytes) return;
		Dict* shape = byml::load_dict(a, shape_bytes)!;
		lower_shape(byml::dict_value(shape), (float)lift);
		char[] new_bytes = dump_like(a, shape, shape_bytes)!;
		String stem = n == 0 ? "Body" : "Tgt";
		new_shape_paths[n] = string::format(a, "Phive/ShapeParam/%s_%s.phive__ShapeParam.bgyml", clone, stem);
		add.push({ .name = new_shape_paths[n], .data = new_bytes });
		entries.push({ .path = new_shape_paths[n], .size = self.new_param_size(new_shape_paths[n], shape_path, new_bytes.len, shape_bytes.len) });
	}
	// the controller set, naming the new shapes
	char[]? controller_bytes = files.get(DROP_CONTROLLER_PATH);
	if (catch controller_bytes) return;
	Dict* controller = byml::load_dict(a, controller_bytes)!;
	Array*? shapes = controller.get_array("ShapeNamePathAry");
	if (catch shapes) return;
	foreach (entry_value : shapes.items)
	{
		Dict*? entry = entry_value.as_dict();
		if (catch entry) continue;
		String? path = entry.get_string("FilePath");
		if (catch path) continue;
		foreach (n, old_path : DROP_SHAPE_PATHS)
		{
			if (path == work_path(a, old_path)) entry.put("FilePath", byml::string_value(work_path(a, new_shape_paths[n])));
		}
	}
	char[] new_controller = dump_like(a, controller, controller_bytes)!;
	String new_controller_path = string::format(a, "Phive/ControllerSetParam/%s.phive__ControllerSetParam.bgyml", clone);
	add.push({ .name = new_controller_path, .data = new_controller });
	entries.push({ .path = new_controller_path, .size = self.new_param_size(new_controller_path, DROP_CONTROLLER_PATH, new_controller.len, controller_bytes.len) });
	// the physics, naming the new controller set
	char[]? physics_bytes = files.get(DROP_PHYSICS_PATH);
	if (catch physics_bytes) return;
	Dict* physics = byml::load_dict(a, physics_bytes)!;
	physics.put("ControllerSetPath", byml::string_value(work_path(a, new_controller_path)));
	char[] new_physics = dump_like(a, physics, physics_bytes)!;
	String new_physics_path = string::format(a, "Component/Physics/%s.engine__component__PhysicsParam.bgyml", clone);
	add.push({ .name = new_physics_path, .data = new_physics });
	entries.push({ .path = new_physics_path, .size = self.new_param_size(new_physics_path, DROP_PHYSICS_PATH, new_physics.len, physics_bytes.len) });
	// the ActorParam: the pickup's, with the new physics
	components.put("PhysicsRef", byml::string_value(string::format(a, "?%s", new_physics_path)));
}

<*
 A drop copy's faster fall (FAST_FALL_FACTOR says why): its own DropBoundParam, from the pack's (`drop_bound_bytes`)
 with each curve's last slope steeper, under a parameter table of its own whose parent is the pickup's
 (`table_path`), and the ActorParam's components (`components`) pointing at that table.
*>
fn void? PickupCloner.add_faster_fall(&self, NewFileList* add, SizeEntryList* entries, PackFiles files, Dict* components,
	String clone, String table_path, char[] drop_bound_bytes) @private
{
	Allocator a = self.patches.allocator;
	Dict* drop_bound = byml::load_dict(a, drop_bound_bytes)!;
	if (!speed_up_drop_fall(drop_bound)) return;
	char[] new_drop_bound = dump_like(a, drop_bound, drop_bound_bytes)!;
	String new_drop_bound_path = string::format(a, "GameParameter/DropBoundParam/%s.game__drop__DropBoundParam.bgyml", clone);
	add.push({ .name = new_drop_bound_path, .data = new_drop_bound });
	entries.push({ .path = new_drop_bound_path, .size = self.new_param_size(new_drop_bound_path, DROP_BOUND_PATH, new_drop_bound.len, drop_bound_bytes.len) });
	// the table: the pickup's as its parent, with only the drop curves its own (as Obj_Rupee_Green's table names
	// only its own physics controller over Obj_Item_Base's)
	char[] table_bytes = files.get(table_path)!!;
	Dict* table = byml::dict_create(a);
	table.put("$parent", byml::string_value(work_path(a, table_path)));
	table.put("Category", byml::load_dict(a, table_bytes)!.get("Category") ?? byml::string_value("GameParameterTableDefault"));
	Dict* table_components = table.ensure_dict("Components");
	table_components.put("DropBoundParam", byml::string_value(string::format(a, "?%s", new_drop_bound_path)));
	char[] new_table = byml::dump_default(a, byml::dict_value(table))!;
	String new_table_path = string::format(a, "GameParameter/GameParameterTable/%s.engine__actor__GameParameterTable.bgyml", clone);
	add.push({ .name = new_table_path, .data = new_table });
	entries.push({ .path = new_table_path, .size = self.new_param_size(new_table_path, table_path, new_table.len, table_bytes.len) });
	components.put("GameParameterTableRef", byml::string_value(string::format(a, "?%s", new_table_path)));
}

<*
 Every "Y" of a shape description's positions (centres, box corners) lowered by `lift`; its inertia (Tensor)
 and Axis are directions and sizes, not positions, and keep theirs. Zig: lowerShape.
*>
fn void lower_shape(Value value, float lift) @private
{
	switch (value.kind)
	{
		case DICT:
			foreach (&entry : value.dict.entries)
			{
				if (entry.key == "Tensor" || entry.key == "Axis") continue;
				if (entry.key == "Y" && entry.value.kind == FLOAT)
				{
					entry.value = byml::float_value(entry.value.float32 - lift);
				}
				else
				{
					lower_shape(entry.value, lift);
				}
			}
		case ARRAY:
			foreach (item : value.array.items) lower_shape(item, lift);
		default:
			break;
	}
}

// ------------------------------------------------------------------------------------------------ the actors to place

<*
 The actor to place in the world for `actor` (a world-context actor). `auto`: the pickup must be collected by
 touching it (every item that isn't the spot's own). Zig: worldActor.
*>
fn String? PickupCloner.world_actor(&self, String actor, bool auto)
{
	String base = actor;
	if (is_placed_as_built_pickup(actor, auto))
	{
		String made_key = self.key_of("world", actor);
		if (!self.made.has_key(made_key)) self.made.set(made_key, self.build(actor, TEMPLATE_ACTOR, PREFIX, 0)!);
		base = or_else(self.made_for(made_key), actor);
	}
	if (!auto || !base.starts_with("Obj_")) return base;
	String made_key = self.key_of("auto", base);
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build_auto(base)!);
	return or_else(self.made_for(made_key), base);
}

<* The Gold Skulltula drop for `actor` (the item's event actor): a token-based pickup. Zig: tokenActor. *>
fn String? PickupCloner.token_actor(&self, String actor)
{
	if (actor == "Item_Token_Gold" || actor == TOKEN_TEMPLATE) return TOKEN_TEMPLATE;
	String made_key = self.key_of("token", actor);
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build(actor, TOKEN_TEMPLATE, TOKEN_PREFIX, 0)!);
	String clone = self.made_for(made_key);
	if (clone.ptr != null) return clone;
	return self.world_actor(actor, true);
}

<*
 The flying fountain-fairy item for `actor` (the item's event actor): a copy of the fairy that gives the item
 (FAIRY_TEMPLATE says what it keeps). Falls back on the still world pickup when no copy can be made.
 Zig: fairyActor.
*>
fn String? PickupCloner.fairy_actor(&self, String actor)
{
	String made_key = self.key_of("fairy", actor);
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build(actor, FAIRY_TEMPLATE, FAIRY_PREFIX, 0)!);
	String clone = self.made_for(made_key);
	if (clone.ptr != null) return clone;
	return self.world_actor(actor, true);
}

<* A shelf actor that sells `actor` (the item's event actor) once for `price` rupees. Zig: shopActor. *>
fn String? PickupCloner.shop_actor(&self, String actor, long price)
{
	String made_key = self.priced_key_of("shop", actor, price);
	if (!self.made.has_key(made_key)) self.made.set(made_key, self.build(actor, SHOP_TEMPLATE, SHOP_PREFIX, price)!);
	String clone = self.made_for(made_key);
	if (clone.ptr != null) return clone;
	return self.progress.fail(patchset::NOT_AS_EXPECTED, "no shop shelf could be built for %s", actor)~;
}

// ------------------------------------------------------------------------------------------------ key items

<*
 Key item `actor` (made after this by key_item) loads its model from model project `project`, a copy of the lent
 model's file the caller writes (Model/<project>.<FmdbName>.bfres: the game names model files by project and model,
 and several projects of its own hold another's model name). Its ModelInfo and its RSDB row get the project; the
 model name stays the lent one's. For bronze_scale's tinted Bronze Scale.
*>
fn void PickupCloner.use_model_project(&self, String actor, String project)
{
	self.model_projects.set(self.keep_text(actor), self.keep_text(project));
}

<*
 Key item `actor`'s model file (use_model_project) is the lent model scaled by `factor`: its RSDB row's model box
 (ModelAabbMin and ModelAabbMax) is scaled with it. For ladder's Ladder, a shrunk Kokiri Forest ladder.
*>
fn void PickupCloner.scale_model_box(&self, String actor, float factor)
{
	self.model_box_scales.set(self.keep_text(actor), factor);
}

<*
 Key item `actor`'s model file is the lent model cut off above `top` (bfres::cut_above): its RSDB row's model box
 ends there (before scale_model_box's scaling). For ladder's Ladder, the bottom rungs of a Kokiri Forest ladder.
*>
fn void PickupCloner.cut_model_box(&self, String actor, float top)
{
	self.model_box_tops.set(self.keep_text(actor), top);
}

<*
 Key item `actor` (made after this by key_item) takes its animations from item `donor` instead of from the actor
 lending its model: the animation set (ASRef, ASInfoRef, AnimationRef) and its RSDB row's AnimationResources. For a
 model with none of its own, so it still turns in Link's hands: every chest plays the item's Rotate_GetDemo
 (Dm_SY_Treasurebox, Dm_SY_TreasureboxSmall), which Item_Common_Animation's turn of the Root bone answers. For
 ladder's Ladder (a Kokiri Forest ladder: scenery, no animations, but a Root bone), with the Silver Scale's, whose
 own pose (Item_Scale_Silver_Animation's Pose_Common) leaves Root and Skl_Root as they are.
*>
fn void PickupCloner.animate_like(&self, String actor, String donor)
{
	self.animation_donors.set(self.keep_text(actor), self.keep_text(donor));
}

<*
 Key item `item`'s pickups lie `lift` metres higher than those of the item it rests like (rest_like), and so do
 those of an item that rests like it in turn (the Progressive Scale's stand-in, like the Bronze Scale). For a key
 item whose shared resting height is off for it alone: the measured table (measured_extra_lift) is keyed by the
 shown model, which other key items share (the Ladder rests like the Silver Scale too).
*>
fn void PickupCloner.lift_more(&self, String item, float lift)
{
	self.extra_lifts.set(self.keep_text(item), lift);
}

<*
 Makes key item `actor` (e.g. Item_KeyRing_ForestTemple) with the model of `model` (Item_Dungeon_SmallKey or
 Item_Dungeon_BossKey): its pack, size table entries and (in finish) its RSDB rows. Its save flags, texts and
 what it does when got are keyitems'. Zig: keyItem.
*>
fn void? PickupCloner.key_item(&self, String actor, String model)
{
	if (actor.len > MAX_KEY_ITEM_NAME) return self.progress.fail(patchset::NOT_AS_EXPECTED, "key item name too long for the game: %s", actor)~;
	Allocator a = self.patches.allocator;
	Latest template_raw = self.patches.read(pack_of(a, KEY_ITEM_TEMPLATE))!;
	PackFiles template_files = list_pack_files(a, template_raw.data)!;
	PackFiles model_files = list_pack_files(a, self.patches.read(pack_of(a, model)).data)!;
	String template_param_path = param_of(a, KEY_ITEM_TEMPLATE);
	char[]? template_param_bytes = template_files.get(template_param_path);
	if (catch template_param_bytes) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no ActorParam", KEY_ITEM_TEMPLATE)~;
	// the model's ModelInfo: the file named after it, or else the one its ActorParam names. Why: the Fairy
	// Ocarina's display actor (Pouch_Ocarina_Fairy, a progressive pickup's model) uses Item_Ocarina_Fairy's
	String named_model_path = string::format(a, "Component/ModelInfo/%s.engine__component__ModelInfo.bgyml", model);
	String model_path = named_model_path;
	if (!model_files.has(named_model_path))
	{
		Dict* model_resolved = resolved_components(a, model_files, param_of(a, model))!;
		String? model_info_ref = model_resolved.get_string("ModelInfoRef");
		if (catch model_info_ref) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no ModelInfo", model)~;
		model_path = ref_file(model_info_ref);
	}
	char[]? model_bytes = model_files.get(model_path);
	if (catch model_bytes) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no ModelInfo", model)~;
	// its own copy of the model's file (use_model_project): the same model, loaded from another project
	if (try project = self.model_projects.get(actor))
	{
		Dict* model_info = byml::load_dict(a, model_bytes)!;
		if (!model_info.contains("ModelProjectName")) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s's ModelInfo has no ModelProjectName", model)~;
		model_info.put("ModelProjectName", byml::string_value(project));
		model_bytes = dump_like(a, model_info, model_bytes)!;
	}

	Dict* param = byml::load_dict(a, template_param_bytes)!;
	Dict* components = param.ensure_dict("Components");
	String new_model_path = string::format(a, "Component/ModelInfo/%s.engine__component__ModelInfo.bgyml", actor);
	components.put("ModelInfoRef", byml::string_value(string::format(a, "?%s", new_model_path)));
	// Why its own name: the game tells pouch items apart by their ActorName; with the template's, every new item
	// counted as the Forest Medallion and its IsGet flag was never set (OotrR, in-game test of the souls).
	if (!components.contains("ActorNameRef")) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no ActorNameRef", KEY_ITEM_TEMPLATE)~;
	components.put("ActorNameRef", byml::string_value(string::format(a, "?ActorSystem/ActorName/%s.engine__actor__ActorName.bgyml", actor)));
	NewFileList add;
	add.init(a);
	// Why the model's animation set: held up in Link's hands, the small key is posed by its own animations
	// (Pose_GetDemo, played through the common item AS). With the Forest Medallion's demo-only AS and empty
	// animation list, a key ring stood on its tip at the hand point and reached 0.56 m above Link's head (test
	// report). The RSDB row already takes the model's AnimationResources and memory sizes (finish).
	// (or animate_like's donor: the animations of another item)
	String animation_actor = self.animation_donors.get(actor) ?? model;
	PackFiles animation_files = model_files;
	if (animation_actor != model) animation_files = list_pack_files(a, self.patches.read(pack_of(a, animation_actor)).data)!;
	char[]? animation_param = animation_files.get(param_of(a, animation_actor));
	if (catch animation_param) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no ActorParam", animation_actor)~;
	Dict*? animation_components = byml::load_dict(a, animation_param)!.get_dict("Components");
	if (catch animation_components) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no components", animation_actor)~;
	foreach (ref_key : KEY_ITEM_ANIMATION_REFS)
	{
		String? ref = animation_components.get_string(ref_key);
		if (catch ref) continue;
		components.put(ref_key, byml::string_value(ref));
		String file = ref_file(ref);
		if (template_files.has(file)) continue;
		char[]? data = animation_files.get(file);
		if (catch data) continue; // found by the game elsewhere, as for the model itself
		if (!is_listed(&add, file)) add.push({ .name = file, .data = data });
	}
	char[] new_param = dump_like(a, param, template_param_bytes)!;
	String new_param_path = param_of(a, actor);

	add.push({ .name = new_param_path, .data = new_param });
	add.push({ .name = new_model_path, .data = model_bytes });
	// the template's own ActorParam and ModelInfo stay in the pack unused (the archive writer only replaces or
	// adds files); the game loads the actor by its own name
	char[] data = rebuild_with(a, template_raw.data, {}, add.array_view())!;
	self.patches.emit(pack_of(a, actor), data, data, template_raw.dictionary, true)!;

	String clone_key = pack_key(a, actor);
	SizeEntryList entries;
	entries.init(a);
	entries.push({ .path = clone_key, .size = self.new_size(clone_key, pack_key(a, KEY_ITEM_TEMPLATE), length_delta(data.len, template_raw.data.len)) });
	entries.push({ .path = new_param_path, .size = self.new_size(new_param_path, template_param_path, length_delta(new_param.len, template_param_bytes.len)) });
	entries.push({ .path = new_model_path, .size = self.new_size(new_model_path, model_path, 0) });
	self.set_sizes(entries.array_view(), false);
	self.rows.push({ .clone = self.keep_text(actor), .src = self.keep_text(model), .template = KEY_ITEM_TEMPLATE, .key_item = true });
}

// ------------------------------------------------------------------------------------------------ walk-over copies

<* A copy of pickup `src` that is collected by walking into it, or a null String if it already is (or has its own
   AI). Zig: buildAuto. *>
fn String? PickupCloner.build_auto(&self, String src)
{
	Allocator a = self.patches.allocator; // the step's scratch: only `clone` and the rows are kept
	Latest raw = self.patches.read(pack_of(a, src))!;
	PackFiles files = list_pack_files(a, raw.data)!;
	String src_param_path = param_of(a, src);
	char[]? src_param_bytes = files.get(src_param_path);
	if (catch src_param_bytes) return NO_NAME;
	Dict* param = byml::load_dict(a, src_param_bytes)!;
	Dict* components = param.ensure_dict("Components");
	String? ref = components.get_string("AttentionSenderRef");
	if (catch ref) return NO_NAME;
	if (ref.contains("AutoPickUpItem")) return NO_NAME; // Obj_Item_Base's walk-over setting
	if (components.contains("AIInfoRef")) return NO_NAME; // own AI (heart pieces): keeps needing A

	String tail = src.starts_with(PREFIX) ? src[PREFIX.len..] : src["Obj_".len..];
	String clone = string::format(self.allocator, "%s%s", AUTO_PREFIX, tail);
	components.put("AttentionSenderRef", byml::string_value(AUTO_ATTENTION_REF));

	Latest source = self.patches.read(pack_of(a, AUTO_SOURCE))!;
	PackFiles source_files = list_pack_files(a, source.data)!;
	NewFileList add;
	add.init(a);
	foreach (name : AUTO_FILES)
	{
		if (files.has(name)) continue;
		char[]? data = source_files.get(name);
		if (catch data) continue;
		add.push({ .name = name, .data = data });
	}
	char[] new_param = dump_like(a, param, src_param_bytes)!;
	String clone_param_path = param_of(a, clone);
	add.push({ .name = clone_param_path, .data = new_param });
	char[] data = rebuild_with(a, raw.data, {}, add.array_view())!;
	String clone_pack = pack_of(a, clone);
	self.patches.emit(clone_pack, data, data, raw.dictionary, true)!;

	String clone_key = pack_key(a, clone);
	SizeEntryList entries;
	entries.init(a);
	MaybeSize clone_pack_size;
	if (try pack_size = self.restbl.get_size(pack_key(a, src)))
	{
		long growth = length_delta(data.len, raw.data.len);
		clone_pack_size = { .known = true, .size = pack_size + (uint)(growth > 0 ? growth : 0) };
	}
	entries.push({ .path = clone_key, .size = clone_pack_size });
	entries.push({ .path = clone_param_path, .size = self.new_size(clone_param_path, src_param_path, length_delta(new_param.len, src_param_bytes.len)) });
	foreach (file : add)
	{
		bool listed = false;
		foreach (entry : entries)
		{
			if (entry.path == (String)file.name) listed = true;
		}
		if (listed || @ok(self.restbl.get_size((String)file.name))) continue;
		entries.push({ .path = (String)file.name, .size = self.new_size((String)file.name, AUTO_ATTENTION, (long)file.data.len) });
	}
	SizeEntry* first = entries.get_ref(0);
	if (!first.size.known)
	{
		// a clone's own pack size was added this run: work it out the way build did
		Latest template = self.patches.read(pack_of(a, TEMPLATE_ACTOR))!;
		first.size = self.new_size(clone_key, pack_key(a, TEMPLATE_ACTOR), length_delta(data.len, template.data.len));
	}
	self.set_sizes(entries.array_view(), true);
	self.auto_rows.push({ .clone = clone, .src = self.keep_text(src) });
	return clone;
}

// ------------------------------------------------------------------------------------------------ the clones

<*
 The new actor `clone_prefix` + `src` without its first word, built on `template` with `src`'s model, name and
 pouch settings (a world pickup, a Gold Skulltula drop, a flying fairy item or a shop shelf selling it for `price`
 rupees: `price` is only read for the shelf). A null String when it can't be built. Zig: build.
*>
fn String? PickupCloner.build(&self, String src, String template, String clone_prefix, long price)
{
	Allocator a = self.patches.allocator; // the step's scratch: only `clone` and the rows are kept
	bool token = template == TOKEN_TEMPLATE;
	bool shop = template == SHOP_TEMPLATE;
	bool fairy = template == FAIRY_TEMPLATE;
	String src_pack = pack_of(a, src);
	if (!self.world.files.exists(src_pack) && !self.patches.current.has_key(src_pack))
	{
		self.progress.log("warning: no pack for %s; it can't be made into a world pickup", src);
		return NO_NAME;
	}
	sz? underscore = src.index_of_char('_');
	if (catch underscore) return NO_NAME;
	String clone = string::format(self.allocator, "%s%s", clone_prefix, src[(usz)underscore + 1..]);
	Latest template_raw = self.patches.read(pack_of(a, template))!;
	PackFiles template_files = list_pack_files(a, template_raw.data)!;
	PackFiles item = list_pack_files(a, self.patches.read(src_pack).data)!;
	String src_param_path = param_of(a, src);
	String template_param_path = param_of(a, template);
	if (!item.has(src_param_path))
	{
		self.progress.log("warning: %s has no ActorParam; it can't be made into a world pickup", src);
		return NO_NAME;
	}
	char[]? template_param_bytes = template_files.get(template_param_path);
	if (catch template_param_bytes)
	{
		self.progress.log("warning: %s has no ActorParam; it can't be made into a world pickup", src);
		return NO_NAME;
	}
	// with what the item inherits through $parent (resolved_components says why)
	Dict* src_components = resolved_components(a, item, src_param_path)!;
	Dict* param = byml::load_dict(a, template_param_bytes)!;
	Dict* components = param.ensure_dict("Components");
	String[] refs;
	if (shop)
	{
		refs = &SHOP_REFS;
	}
	else if (token)
	{
		refs = &TOKEN_REFS;
	}
	else if (fairy)
	{
		refs = &FAIRY_REFS;
	}
	else
	{
		refs = &COPIED_REFS;
	}
	foreach (ref_key : refs)
	{
		if (try value = src_components.get(ref_key))
		{
			components.put(ref_key, value);
		}
		else if (token && flows::contains(&TOKEN_LINKS, ref_key))
		{
			(void)components.remove(ref_key);
		}
	}
	// An item with no animations of its own (the medallions and Spiritual Stones, whose scenes animate them, and
	// the key rings and boss keys built on the Forest Medallion) keeps the template's: those hold the common
	// item animations, the turn included, and their models have its Root bone. With the item's empty list the
	// pickup lay still (test report: key rings, medallions, stones on the ground).
	// a flying fairy item keeps the fairy's animations (its flight plays them), so its row keeps the fairy's too
	bool animation_from_template = fairy;
	if (fairy)
	{
		// saved as a world item is: its placement's save key is set once it's taken (the fairy's own setting
		// brings it back)
		components.put("ActorGameDataSetting", byml::string_value(SAVED_ONCE_TAKEN_SETTING));
	}
	if (!shop && !fairy)
	{
		if (try item_animation_ref = src_components.get_string("AnimationRef"))
		{
			if (animation_list_is_empty(a, item, item_animation_ref)!)
			{
				Dict* template_param = byml::load_dict(a, template_param_bytes)!;
				if (try template_components = template_param.get_dict("Components"))
				{
					if (try template_animation_ref = template_components.get("AnimationRef"))
					{
						components.put("AnimationRef", template_animation_ref);
						animation_from_template = true;
					}
				}
			}
		}
	}

	NewFileList model_files;
	model_files.init(a);
	String model_src = src.starts_with("Item_Melody_") ? HARP : src;
	if (model_src != src)
	{
		PackFiles borrowed_files = list_pack_files(a, self.patches.read(pack_of(a, model_src)).data)!;
		char[]? borrowed_param = borrowed_files.get(param_of(a, model_src));
		if (catch borrowed_param) return patchset::NOT_AS_EXPECTED~;
		Dict* borrowed_param_dict = byml::load_dict(a, borrowed_param)!;
		String borrowed_ref = NO_NAME;
		if (try borrowed_components = borrowed_param_dict.get_dict("Components"))
		{
			borrowed_ref = borrowed_components.get_string("ModelInfoRef") ?? NO_NAME;
		}
		if (borrowed_ref.ptr != null && borrowed_files.has(ref_file(borrowed_ref)))
		{
			components.put("ModelInfoRef", byml::string_value(borrowed_ref));
			model_files.push({ .name = ref_file(borrowed_ref), .data = borrowed_files.get(ref_file(borrowed_ref))!! });
		}
		else
		{
			model_src = src;
		}
	}

	// pouch content: inherit the item's own settings, but give the item itself
	String? pouch_template_ref = components.get_string("PouchContentRef");
	if (catch pouch_template_ref) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no PouchContentRef", template)~;
	String pouch_template_path = ref_file(pouch_template_ref);
	char[]? pouch_template_bytes = template_files.get(pouch_template_path);
	if (catch pouch_template_bytes) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no pouch parameters", template)~;
	Dict* pouch;
	if (token || shop || fairy)
	{
		pouch = byml::dict_create(a);
		pouch.put("DefaultAutoGet", byml::bool_value(true));
	}
	else
	{
		pouch = byml::load_dict(a, pouch_template_bytes)!;
	}
	String src_pouch_ref = src_components.get_string("PouchContentRef") ?? NO_NAME;
	if (src_pouch_ref.ptr != null) pouch.put("$parent", byml::string_value(work_path(a, ref_file(src_pouch_ref))));
	String pouch_actor = string::format(a, "Work/Actor/%s.engine__actor__ActorParam.gyml", src);
	if (!src.starts_with("Item_") && src_pouch_ref.ptr != null)
	{
		// an Obj_ source's own pouch parameters already name the item it gives
		if (try src_pouch_bytes = item.get(ref_file(src_pouch_ref)))
		{
			Dict* src_pouch = byml::load_dict(a, src_pouch_bytes)!;
			if (try named_actor = src_pouch.get_string("PouchActor"))
			{
				if (named_actor.len > 0) pouch_actor = named_actor;
			}
		}
	}
	pouch.put("PouchActor", byml::string_value(pouch_actor));
	// a progressive item lying in the world: its item get must play for every copy, as it is what hands over the
	// next tier (progressive_pickups); a key item's plays once otherwise
	if (self.world.chain_of_ground_pickup_item(src) != null) pouch.put("PlayGetEventManyTimes", byml::bool_value(true));
	// any other item that isn't basic, lying in the world: its item get plays every time too, even when Link already
	// has as many as he can carry. Why: the game plays a pickup's get only for the first of a kind (a second Deku
	// Shield got none) and never when the pouch is full (Default's IsPlayGetEventPouchMax false: a Hylian Shield
	// picked up with one on Link's back gave no scene and no fanfare, 0.9.2 in-game test). Basic items keep the
	// game's own setting: their get is the quick one anyway (basic_pickups).
	if (!token && !shop && !fairy && !is_basic_pickup_source(src))
	{
		pouch.put("PlayGetEventManyTimes", byml::bool_value(true));
		pouch.put("IsPlayGetEventPouchMax", byml::bool_value(true));
		// and its get is the big one. Why: the quick get (basic_pickups) takes every item the game gets the small way
		// (EventQueryPouchContentGetType 0), and an item whose pouch parameters name no GetType is one: the songs
		// (KeyItemMelody has none), so a song from a pot gave only the pick-up popup (0.9.2 in-game test)
		if (src_pouch_ref.ptr == null || !pouch_names_get_type(a, item, ref_file(src_pouch_ref)))
		{
			pouch.put("GetType", byml::uint_value(GET_TYPE_LARGE));
		}
	}
	if (token)
	{
		pouch.put("PlayGetEventManyTimes", byml::bool_value(true));
		pouch.put("IsPlayGetEventPouchMax", byml::bool_value(true));
	}
	(void)pouch.remove("IsPickedUpEmitXlinkKey");
	(void)pouch.remove("PickedUpEmitXlinkKey");
	String pouch_path = string::format(a, "Component/PouchContentParam/%s.game__component__PouchContentParam.bgyml", clone);
	components.put("PouchContentRef", byml::string_value(string::format(a, "?%s", pouch_path)));

	NewFileList add;
	add.init(a);
	// a flying fairy item's own parameter files, with their size entries
	SizeEntryList fairy_param_sizes;
	fairy_param_sizes.init(a);
	if (!token && !shop && !fairy)
	{
		// a world pickup: the rupee's physics (WORLD_PHYSICS_SOURCE says why)
		PackFiles physics_pack = list_pack_files(a, self.patches.read(pack_of(a, WORLD_PHYSICS_SOURCE)).data)!;
		foreach (name : WORLD_PHYSICS_FILES)
		{
			if (template_files.has(name)) continue;
			char[]? physics_file = physics_pack.get(name);
			if (catch physics_file) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no %s", WORLD_PHYSICS_SOURCE, name)~;
			add.push({ .name = name, .data = physics_file });
		}
		components.put("PhysicsRef", byml::string_value(WORLD_PHYSICS_REF));
	}
	foreach (entry : item.entries)
	{
		String name = (String)entry.name;
		if (template_files.has(name) || name.starts_with("Actor/") || name.starts_with("AI/")) continue;
		if (is_listed(&add, name)) continue;
		add.push({ .name = entry.name, .data = entry.data });
	}
	String table_path = string::format(a, "GameParameter/GameParameterTable/%s.engine__actor__GameParameterTable.bgyml", clone);
	if (token)
	{
		// the item's game parameters (bag sizes, equipment, ...) plus the pickup's own drop/physics ones
		char[]? base_bytes = template_files.get("GameParameter/GameParameterTable/Obj_Item_Base.engine__actor__GameParameterTable.bgyml");
		if (catch base_bytes) return self.progress.fail(patchset::NOT_AS_EXPECTED, "the token pack has no item parameter table")~;
		Dict* base = byml::load_dict(a, base_bytes)!;
		String src_table_path = NO_NAME;
		if (try src_ref = src_components.get_string("GameParameterTableRef")) src_table_path = pack_path_of_work(a, src_ref);
		bool has_table = src_table_path.ptr != null && item.has(src_table_path);
		Dict* table = has_table ? byml::load_dict(a, item.get(src_table_path)!!)! : byml::dict_create(a);
		(void)table.remove("$parent");
		if (!table.contains("Category")) table.put("Category", base.get("Category") ?? byml::string_value("GameParameterTableDefault"));
		// the pickup's own parameters (drop, physics, menu) stay; the item adds what it has beyond them (bag
		// capacity, equipment, ...), its inherited ones included. As OotrR merges them
		// (item_forms._merge_game_parameters).
		Dict* merged;
		if (try base_components = base.get_dict("Components"))
		{
			merged = byml::dict_value(base_components).clone(a).dict;
		}
		else
		{
			merged = byml::dict_create(a);
		}
		if (has_table)
		{
			Dict* item_table = resolved_components(a, item, src_table_path)!;
			foreach (entry : item_table.entries)
			{
				if (!merged.contains(entry.key)) merged.put(entry.key, entry.value);
			}
		}
		table.put("Components", byml::dict_value(merged));
		add.push({ .name = table_path, .data = byml::dump_default(a, byml::dict_value(table))! });
		components.put("GameParameterTableRef", byml::string_value(string::format(a, "?%s", table_path)));
	}
	if (fairy)
	{
		// the fairy's own parameters that fly it (InsectParam, ObjFairyParam: how high it flies), without the ones
		// that make it a healing fairy (FAIRY_ONLY_PARAMETERS), and the item's (bag sizes, equipment...)
		String? fairy_table_ref = components.get_string("GameParameterTableRef");
		if (catch fairy_table_ref) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no parameter table", template)~;
		char[]? fairy_table_bytes = template_files.get(ref_file(fairy_table_ref));
		if (catch fairy_table_bytes) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no parameter table", template)~;
		Dict* table = byml::load_dict(a, fairy_table_bytes)!;
		Dict* table_components = table.ensure_dict("Components");
		foreach (name : FAIRY_ONLY_PARAMETERS) (void)table_components.remove(name);
		if (try src_ref = src_components.get_string("GameParameterTableRef"))
		{
			String src_table_path = pack_path_of_work(a, src_ref);
			if (src_table_path.ptr != null && item.has(src_table_path))
			{
				Dict* item_table = resolved_components(a, item, src_table_path)!;
				foreach (entry : item_table.entries)
				{
					if (!table_components.contains(entry.key)) table_components.put(entry.key, entry.value);
				}
			}
		}
		add.push({ .name = table_path, .data = dump_like(a, table, fairy_table_bytes)! });
		components.put("GameParameterTableRef", byml::string_value(string::format(a, "?%s", table_path)));

		// its own brain parameters and scheduler: it roams where the fairy would fly away once another fairy of
		// its fountain is caught (keep_flying_item_roaming_instead_of_escaping says why)
		String? fairy_bsa_ref = components.get_string("BSARef");
		if (catch fairy_bsa_ref) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no BSARef", template)~;
		String fairy_bsa_path = ref_file(fairy_bsa_ref);
		char[]? fairy_bsa_bytes = template_files.get(fairy_bsa_path);
		if (catch fairy_bsa_bytes) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no brain parameters", template)~;
		Dict* bsa = byml::load_dict(a, fairy_bsa_bytes)!;
		String? fairy_scheduler_ref = bsa.get_string("SchedulerParamPath");
		if (catch fairy_scheduler_ref) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no scheduler", template)~;
		String fairy_scheduler_path = pack_path_of_work(a, fairy_scheduler_ref);
		if (fairy_scheduler_path.ptr == null) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no scheduler", template)~;
		char[]? fairy_scheduler_bytes = template_files.get(fairy_scheduler_path);
		if (catch fairy_scheduler_bytes) return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s has no scheduler", template)~;
		Dict* scheduler = byml::load_dict(a, fairy_scheduler_bytes)!;
		if (keep_flying_item_roaming_instead_of_escaping(scheduler) == 0)
		{
			return self.progress.fail(patchset::NOT_AS_EXPECTED, "%s's scheduler is not as expected (no escape to turn into roaming)", template)~;
		}

		String scheduler_path = string::format(a, "BSA/SchedulerParam/%s.game__bsa__SchedulerParam.bgyml", clone);
		char[] new_scheduler = dump_like(a, scheduler, fairy_scheduler_bytes)!;
		bsa.put("SchedulerParamPath", byml::string_value(work_path(a, scheduler_path)));
		String bsa_path = string::format(a, "Component/BSAParam/%s.game__component__BSAParam.bgyml", clone);
		char[] new_bsa = dump_like(a, bsa, fairy_bsa_bytes)!;
		components.put("BSARef", byml::string_value(string::format(a, "?%s", bsa_path)));
		add.push({ .name = scheduler_path, .data = new_scheduler });
		add.push({ .name = bsa_path, .data = new_bsa });
		// parameter files: their size entries are the fairy's own, grown in proportion (scaled_param_size)
		fairy_param_sizes.push({ .path = scheduler_path, .size = self.new_param_size(scheduler_path, fairy_scheduler_path, new_scheduler.len, fairy_scheduler_bytes.len) });
		fairy_param_sizes.push({ .path = bsa_path, .size = self.new_param_size(bsa_path, fairy_bsa_path, new_bsa.len, fairy_bsa_bytes.len) });
	}
	if (shop)
	{
		// the shelf's own parameters (put in pouch) with the item's added, a new price, bought once
		String? template_table_ref = components.get_string("GameParameterTableRef");
		if (catch template_table_ref) return self.progress.fail(patchset::NOT_AS_EXPECTED, "the shelf pack has no parameter table")~;
		char[]? template_table_bytes = template_files.get(ref_file(template_table_ref));
		if (catch template_table_bytes) return self.progress.fail(patchset::NOT_AS_EXPECTED, "the shelf pack has no parameter table")~;
		Dict* table = byml::load_dict(a, template_table_bytes)!;
		Dict* src_table;
		String src_ref = src_components.get_string("GameParameterTableRef") ?? NO_NAME;
		if (src_ref.ptr != null && item.has(ref_file(src_ref)))
		{
			src_table = byml::load_dict(a, item.get(ref_file(src_ref))!!)!;
		}
		else
		{
			src_table = byml::dict_create(a);
		}
		Dict* table_components = table.ensure_dict("Components");
		if (try src_table_components = src_table.get_dict("Components"))
		{
			foreach (entry : src_table_components.entries)
			{
				if (!table_components.contains(entry.key)) table_components.put(entry.key, entry.value);
			}
		}
		String price_path = string::format(a, "GameParameter/PriceParam/%s.game__pouchcontent__PriceParam.bgyml", clone);
		Dict* price_dict = byml::dict_create(a);
		price_dict.put("BuyingPrice", byml::int_value((int)price));
		price_dict.put("SellingPrice", byml::int_value(1));
		add.push({ .name = price_path, .data = byml::dump_default(a, byml::dict_value(price_dict))! });
		table_components.put("PriceParam", byml::string_value(string::format(a, "?%s", price_path)));
		add.push({ .name = table_path, .data = dump_like(a, table, template_table_bytes)! });
		components.put("GameParameterTableRef", byml::string_value(string::format(a, "?%s", table_path)));
		// bought once: the placement's Presence flag hides it (patches). NoRespawn, as OotrR sets it, only
		// acts when a pickup is collected, and a bought shelf stayed (0.5.0 test seed 4)
		self.prices.set(clone, price);
	}
	foreach (model_file : model_files)
	{
		if (!template_files.has((String)model_file.name)) add.push(model_file);
	}
	char[] new_param = dump_like(a, param, template_param_bytes)!;
	char[] new_pouch = dump_like(a, pouch, pouch_template_bytes)!;
	String clone_param_path = param_of(a, clone);
	add.push({ .name = clone_param_path, .data = new_param });
	add.push({ .name = pouch_path, .data = new_pouch });
	char[] data = rebuild_with(a, template_raw.data, {}, add.array_view())!;
	// a new file: its size entry is set below
	self.patches.emit(pack_of(a, clone), data, data, template_raw.dictionary, true)!;

	// resource size table entries for everything new
	SizeEntryList entries;
	entries.init(a);
	String clone_key = pack_key(a, clone);
	entries.push({ .path = clone_key, .size = self.new_size(clone_key, pack_key(a, template), length_delta(data.len, template_raw.data.len)) });
	entries.push({ .path = clone_param_path, .size = self.new_size(clone_param_path, template_param_path, length_delta(new_param.len, template_param_bytes.len)) });
	entries.push({ .path = pouch_path, .size = self.new_size(pouch_path, pouch_template_path, length_delta(new_pouch.len, pouch_template_bytes.len)) });
	entries.push_all(fairy_param_sizes.array_view());
	foreach (file : add)
	{
		bool listed = false;
		foreach (entry : entries)
		{
			if (entry.path == (String)file.name) listed = true;
		}
		if (listed || @ok(self.restbl.get_size((String)file.name))) continue;
		entries.push({ .path = (String)file.name, .size = self.new_size((String)file.name, pouch_template_path, (long)file.data.len) });
	}
	self.set_sizes(entries.array_view(), false);
	self.rows.push({ .clone = clone, .src = self.keep_text(src), .template = template, .animation_from_template = animation_from_template, .effects_from_template = fairy });
	if (model_src != src) self.model_src.set(clone, self.keep_text(model_src));
	return clone;
}

// ------------------------------------------------------------------------------------------------ chest display actors

<*
 The actor a chest holds for an item whose Item_ actor isn't drawn held up (the Ocarinas: equipment Link
 wears), built from its Pouch_ actor: "Item_Rando_<item>".

 Why: in a chest, the Ocarina's Item_ actor (equipment) and then its Pouch_ actor (a pouch display, Pouch_Item_Base)
 were both invisible held up (HEIGHTTEST1, ITEMTEST01). The items that do show are Item_EventObject_Base actors
 with the item-get animation set (the Hookshot, the Stone of Agony). So the display actor is the Stone of Agony's
 actor (template) with the Pouch_ actor's model, animations, pouch settings and ActorName: the game gives the
 item the ActorName names (the real Ocarina), as it does for the Pouch_ actor itself. The Stone of Agony's own
 parts (its capture icon and game parameters) are left out. Returns a null String if it can't be built.
 Zig: chestDisplayActor.
*>
fn String? PickupCloner.chest_display_actor(&self, String item_base)
{
	Allocator a = self.patches.allocator;
	String made_key = self.key_of("chest_display", item_base);
	if (self.made.has_key(made_key)) return self.made_for(made_key);
	String clone = string::format(self.allocator, "Item_Rando_%s", item_base);
	String pouch_actor = self.keep_text(string::format(a, "Pouch_%s", item_base));
	String built = self.build_chest_display(clone, { .model = pouch_actor, .animation = pouch_actor, .item = pouch_actor })!;
	self.made.set(made_key, built);
	return built;
}

<*
 Songs Anywhere: the actor a chest holds for a song, "Item_RSong_<song>" (Item_Melody_ZeldaLullaby ->
 Item_RSong_ZeldaLullaby), so the harp turns in Link's hands like any item.

 Why a display actor: three tries (0.7.5) that gave the song items (Item_Melody_*) the item-get animation set
 themselves all crashed Longshot creating the song item when a chest holding it loaded. The Ocarinas' chest
 display actor, the whole Stone of Agony actor with another item's parts, loads and spins (HEIGHTTEST1). This is
 the same: the Stone of Agony with Sheik's harp model, the song's ActorName (so the song is given) and pouch
 settings, and the Stone of Agony's own spin animations (Item_Common_Animation's turn, its skeleton-only pose,
 on Root and Skl_Root, which the harp has). Off with SONG_CHEST_SPIN_ENABLED if it crashes. A null String if not
 built. Zig: songChestActor.
*>
fn String? PickupCloner.song_chest_actor(&self, String song_actor)
{
	if (!SONG_CHEST_SPIN_ENABLED) return NO_NAME;
	if (!song_actor.starts_with("Item_Melody_")) return NO_NAME;
	String made_key = self.key_of("song_chest", song_actor);
	if (self.made.has_key(made_key)) return self.made_for(made_key);
	String clone = string::format(self.allocator, "Item_RSong_%s", song_actor["Item_Melody_".len..]);
	String built = self.build_chest_display(clone, {
		.model = HARP,
		.animation = NO_NAME,
		.item = self.keep_text(song_actor),
		.has_model_scale = true,
		.model_scale = SONG_CHEST_HARP_SCALE,
	})!;
	self.made.set(made_key, built);
	return built;
}

const bool SONG_CHEST_SPIN_ENABLED = true;
<* Sheik's harp is sized for Sheik: held up by Link it was far too big, and at 0.5 still touched his head (HEIGHTTEST1) *>
const float SONG_CHEST_HARP_SCALE @private = 0.35f;

<*
 Where a chest display actor's parts come from: the model (ModelInfoRef), the animations (AnimationRef; a null
 String: the template's own), and the item (ActorNameRef and PouchContentRef, and the ActorInfo ActorName and pouch
 row). `model_scale` (when `has_model_scale`): the model shown at this size (a copy of its ModelInfo with
 DebugModelScale, the scale field the game's own ModelInfo files use, e.g. the pigeons' 0.6). Zig: DisplayParts.
*>
struct DisplayParts @private
{
	String model;
	String animation;
	String item;
	bool has_model_scale;
	float model_scale;
}

const String DISPLAY_TEMPLATE @private = "Item_AgonyStone";
<* the three axes of a scale or box *>
const String[*] BOX_AXES = { "X", "Y", "Z" };
const String[*] DISPLAY_REFS_DROPPED @private = { "CaptureRef", "GameParameterTableRef" };

<* One part of a display actor: the ref `key` taken from `actor`'s ActorParam (a null String: the template's). *>
struct DisplayRefSource @private
{
	String key;
	String actor;
}

<* Zig: buildChestDisplay. *>
fn String? PickupCloner.build_chest_display(&self, String clone, DisplayParts parts)
{
	if (clone.len > MAX_KEY_ITEM_NAME)
	{
		self.progress.log("warning: %s is too long an actor name for the game; the chest keeps the item's own actor", clone);
		return NO_NAME;
	}
	Allocator a = self.patches.allocator;
	if (!self.world.files.exists(pack_of(a, DISPLAY_TEMPLATE))) return NO_NAME;
	Latest template_raw = self.patches.read(pack_of(a, DISPLAY_TEMPLATE))!;
	PackFiles template_files = list_pack_files(a, template_raw.data)!;
	String template_param_path = param_of(a, DISPLAY_TEMPLATE);
	char[]? template_param_bytes = template_files.get(template_param_path);
	if (catch template_param_bytes) return NO_NAME;

	Dict* param = byml::load_dict(a, template_param_bytes)!;
	Dict* components = param.ensure_dict("Components");
	NewFileList add;
	add.init(a);
	DisplayRefSource[4] ref_sources = {
		{ .key = "ModelInfoRef", .actor = parts.model },
		{ .key = "AnimationRef", .actor = parts.animation },
		{ .key = "ActorNameRef", .actor = parts.item },
		{ .key = "PouchContentRef", .actor = parts.item },
	};
	foreach (source : ref_sources)
	{
		if (source.actor.ptr == null) continue; // keep the template's
		String source_actor = source.actor;
		if (!self.world.files.exists(pack_of(a, source_actor))) return NO_NAME;
		PackFiles files = list_pack_files(a, self.patches.read(pack_of(a, source_actor)).data)!;
		char[]? source_param = files.get(param_of(a, source_actor));
		if (catch source_param) return NO_NAME;
		Dict*? source_components = byml::load_dict(a, source_param)!.get_dict("Components");
		if (catch source_components) return NO_NAME;
		String? ref = source_components.get_string(source.key);
		if (catch ref)
		{
			self.progress.log("warning: %s has no %s; the chest keeps the item's own actor", source_actor, source.key);
			return NO_NAME;
		}
		components.put(source.key, byml::string_value(ref));
		String file = ref_file(ref);
		// a file the template doesn't have: copied unchanged (its size entry is listed); a file neither pack holds
		// is found by the game elsewhere, as for the source actor itself
		if (!template_files.has(file) && !is_listed(&add, file))
		{
			if (try data = files.get(file)) add.push({ .name = file, .data = data });
		}
	}
	foreach (ref_key : DISPLAY_REFS_DROPPED) (void)components.remove(ref_key);
	SizeEntryList entries;
	entries.init(a);
	if (parts.has_model_scale)
	{
		// a ModelInfo of the clone's own: the model's, with DebugModelScale
		String? model_ref = components.get_string("ModelInfoRef");
		if (catch model_ref) return NO_NAME;
		String model_file = ref_file(model_ref);
		char[] original_info;
		bool found = false;
		foreach (file : add)
		{
			if ((String)file.name == model_file)
			{
				original_info = file.data;
				found = true;
			}
		}
		if (!found)
		{
			char[]? template_info = template_files.get(model_file);
			if (catch template_info) return NO_NAME;
			original_info = template_info;
		}
		Dict* info = byml::load_dict(a, original_info)!;
		Dict* scale = byml::dict_create(a);
		foreach (axis : BOX_AXES) scale.put(axis, byml::float_value(parts.model_scale));
		info.put("DebugModelScale", byml::dict_value(scale));
		char[] new_info = dump_like(a, info, original_info)!;
		String new_info_path = string::format(a, "Component/ModelInfo/%s.engine__component__ModelInfo.bgyml", clone);
		add.push({ .name = new_info_path, .data = new_info });
		components.put("ModelInfoRef", byml::string_value(string::format(a, "?%s", new_info_path)));
		entries.push({ .path = new_info_path, .size = self.new_size(new_info_path, model_file, length_delta(new_info.len, original_info.len)) });
	}
	char[] new_param = dump_like(a, param, template_param_bytes)!;
	String new_param_path = param_of(a, clone);
	add.push({ .name = new_param_path, .data = new_param });
	char[] data = rebuild_with(a, template_raw.data, {}, add.array_view())!;
	self.patches.emit(pack_of(a, clone), data, data, template_raw.dictionary, true)!;

	String clone_key = pack_key(a, clone);
	entries.push({ .path = clone_key, .size = self.new_size(clone_key, pack_key(a, DISPLAY_TEMPLATE), length_delta(data.len, template_raw.data.len)) });
	entries.push({ .path = new_param_path, .size = self.new_size(new_param_path, template_param_path, length_delta(new_param.len, template_param_bytes.len)) });
	self.set_sizes(entries.array_view(), false);
	self.rows.push({
		.clone = clone,
		.src = self.keep_text(parts.model),
		.template = DISPLAY_TEMPLATE,
		.display = true,
		.display_item = self.keep_text(parts.item),
		.display_animation_from_model = parts.animation.ptr != null,
	});
	return clone;
}

// ------------------------------------------------------------------------------------------------ big tier chests

<*
 Chest Size Matches Contents: the big chest (`big_chest`, Obj_TBox_A_02 or its _NoBake) that checks what the
 player owns, as the small Obj_TBox_A_06 does: owns Drop__CheckActor -> Drop__DropActor_Substitute, else
 Drop__DropActor (world::conditional_chest_actor). The game has no big one, and a progressive item in a big chest
 needs it. A null String when it can't be built (the chest then stays small).

 How: both chests are the small chest with parts of their own ($parent Obj_TBox_A_01). The big chest's own parts
 make its size (model, body, animations); Obj_TBox_A_06's four make the check (its AI, the holder of the second
 item, the drop logic reading Drop__CheckActor, its affiliation). So the new chest is the big chest's pack with
 an ActorParam whose $parent is the big chest and whose AIInfo, ActorHolder, Drop and Affiliation refs are
 Obj_TBox_A_06's, and Obj_TBox_A_06's files beside them. Its AI is a copy of Obj_TBox_A_06's with one body name
 changed: the small chest's touch sensor is GeneralSensor/Sensor, the big chest's GeneralSensor/EnemyCheck (dump:
 Obj_TBox_A_02 ControllerSetParam and its own AI). Its RSDB rows are the big chest's, with at least
 Obj_TBox_A_06's memory. Zig: bigTierChest.
*>
fn String? PickupCloner.big_tier_chest(&self, String big_chest)
{
	String made_key = self.key_of("big_tier_chest", big_chest);
	if (self.made.has_key(made_key)) return self.made_for(made_key);
	String built = self.build_big_tier_chest(big_chest)!;
	self.made.set(made_key, built);
	if (built.ptr != null) self.progress.log("Chest Size Matches Contents: made %s, a big chest that checks what you own", built);
	return built;
}

<* Zig: buildBigTierChest. *>
fn String? PickupCloner.build_big_tier_chest(&self, String big_chest)
{
	Allocator a = self.patches.allocator;
	String tier_chest = SMALL_TIER_CHEST;
	String clone = string::format(self.allocator, "%s%s", big_chest, BIG_TIER_CHEST_SUFFIX);
	if (clone.len > MAX_KEY_ITEM_NAME)
	{
		self.progress.log("warning: %s is too long an actor name for the game; big chests that check what you own stay small", clone);
		return NO_NAME;
	}
	if (!self.world.files.exists(pack_of(a, big_chest)) || !self.world.files.exists(pack_of(a, tier_chest))) return NO_NAME;
	Latest big_raw = self.patches.read(pack_of(a, big_chest))!;
	PackFiles big_files = list_pack_files(a, big_raw.data)!;
	PackFiles tier_files = list_pack_files(a, self.patches.read(pack_of(a, tier_chest)).data)!;
	String big_param_path = param_of(a, big_chest);
	String tier_param_path = param_of(a, tier_chest);
	char[]? big_param_bytes = big_files.get(big_param_path);
	if (catch big_param_bytes) return self.missing(big_chest, big_param_path);
	char[]? tier_param_bytes = tier_files.get(tier_param_path);
	if (catch tier_param_bytes) return self.missing(tier_chest, tier_param_path);
	Dict* tier_param = byml::load_dict(a, tier_param_bytes)!;
	Dict*? tier_components = tier_param.get_dict("Components");
	if (catch tier_components) return self.missing(tier_chest, "Components");

	NewFileList add;
	add.init(a);
	SizeEntryList entries;
	entries.init(a);

	// the AI: Obj_TBox_A_06's, with the big chest's sensor name
	String tier_ai_path = string::format(a, "AI/%s.root.ainb", tier_chest);
	char[]? tier_ai = tier_files.get(tier_ai_path);
	if (catch tier_ai) return self.missing(tier_chest, tier_ai_path);
	ainb::Repointed ai = ainb::repoint_string_constant(a, tier_ai, "RigidBodyName", "Sensor", "EnemyCheck")!;
	if (ai.count != 1)
	{
		self.progress.log("warning: %s's AI names its sensor %d times, not once; big chests that check what you own stay small", tier_chest, ai.count);
		return NO_NAME;
	}
	String ai_path = string::format(a, "AI/%s.root.ainb", clone);
	add.push({ .name = ai_path, .data = ai.data });
	entries.push({ .path = ai_path, .size = self.new_size(ai_path, tier_ai_path, length_delta(ai.data.len, tier_ai.len)) });

	// its AIInfo, naming that AI
	String tier_info_path = string::format(a, "AI/AIInfo/%s.engine__actor__AIInfo.bgyml", tier_chest);
	char[]? tier_info_bytes = tier_files.get(tier_info_path);
	if (catch tier_info_bytes) return self.missing(tier_chest, tier_info_path);
	Dict* info = byml::load_dict(a, tier_info_bytes)!;
	info.put("RootAIRef", byml::string_value(string::format(a, "Work/AI/Root/%s.root.ain", clone)));
	char[] info_bytes = dump_like(a, info, tier_info_bytes)!;
	String info_path = string::format(a, "AI/AIInfo/%s.engine__actor__AIInfo.bgyml", clone);
	add.push({ .name = info_path, .data = info_bytes });
	entries.push({ .path = info_path, .size = self.new_size(info_path, tier_info_path, length_delta(info_bytes.len, tier_info_bytes.len)) });

	// the ActorParam: the big chest's, with Obj_TBox_A_06's check parts
	Dict* param = byml::dict_create(a);
	param.put("$parent", byml::string_value(work_path(a, big_param_path)));
	Dict* components = byml::dict_create(a);
	components.put("AIInfoRef", byml::string_value(string::format(a, "?%s", info_path)));
	foreach (ref_key : TIER_CHECK_REFS)
	{
		String? ref = tier_components.get_string(ref_key);
		if (catch ref) return self.missing(tier_chest, ref_key);
		components.put(ref_key, byml::string_value(ref));
	}
	param.put("Components", byml::dict_value(components));
	char[] new_param = dump_like(a, param, big_param_bytes)!;
	String new_param_path = param_of(a, clone);
	add.push({ .name = new_param_path, .data = new_param });
	entries.push({ .path = new_param_path, .size = self.new_size(new_param_path, tier_param_path, length_delta(new_param.len, tier_param_bytes.len)) });

	// Obj_TBox_A_06's own files the big chest's pack lacks (its drop logic's blackboard table included). They keep
	// their names, which already have size entries (Obj_TBox_A_06 ships them)
	foreach (file : tier_files.entries)
	{
		String name = (String)file.name;
		if (big_files.has(name)) continue;
		if (name == tier_param_path || name == tier_ai_path || name == tier_info_path) continue;
		if (!is_tier_check_file(name)) continue;
		add.push({ .name = file.name, .data = file.data });
	}

	char[] data = rebuild_with(a, big_raw.data, {}, add.array_view())!;
	self.patches.emit(pack_of(a, clone), data, data, big_raw.dictionary, true)!;
	String clone_key = pack_key(a, clone);
	entries.push({ .path = clone_key, .size = self.new_size(clone_key, pack_key(a, big_chest), length_delta(data.len, big_raw.data.len)) });
	self.set_sizes(entries.array_view(), false);
	// `big_chest` may point into the stage file being patched, freed after its step: the row keeps a copy
	self.auto_rows.push({ .clone = clone, .src = self.keep_text(big_chest), .memory_from = tier_chest });
	return clone;
}

<* Logs that `actor` lacks `what` and gives up on the big tier chest (a null String). Zig: missing. *>
fn String PickupCloner.missing(&self, String actor, String what)
{
	self.progress.log("warning: %s has no %s; big chests that check what you own stay small", actor, what);
	return NO_NAME;
}
