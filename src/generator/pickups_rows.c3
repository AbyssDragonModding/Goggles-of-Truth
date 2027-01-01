// goggles::generator::pickups, second file: how high the items rest and how big they are shown (the model boxes of
// ActorInfo and the measured corrections), the RSDB rows of every new actor (`finish`), and the two patches that change
// existing actors' rows (raise_actor_memory_to_fit, patch_song_models). Translated from src/generator/pickups.zig
// (Zig reference 0.8.9); the builders are in pickups.c3.
module goggles::generator::pickups;
import goggles::formats::byml, goggles::formats::sarc, goggles::formats::restbl;
import goggles::game::world;
import goggles::generator::patchset;
import goggles::core::progress, goggles::core::bytes;
import std::collections::list, std::collections::map, std::sort, std::math;

<* The game has no model box for the actor (Zig: model_bottom's null). *>
excuse NO_MODEL_BOX;

// ------------------------------------------------------------------------------------------------ model boxes

<*
 How far below (negative) or above its origin `actor`'s model starts: ActorInfo's ModelAabbMin.Y. A clone made
 here answers with the model it borrows (the item's, or the harp for songs), a walk-over copy with its source's.
 NO_MODEL_BOX when the game has no model box for it (Zig: null).

 Why: the game's world pickups (Obj_*) have their origin at the model's bottom, the item-get models (Item_*) at
 its middle, the arrow shelf below it; an item put in another one's place floated or sank by the difference
 (a heart high above a Goron Shop shelf, an item half inside a Lost Woods stump). patches moves the placement
 by it, so the new model's bottom rests where the old one's did. Zig: modelBottom.
*>
fn float? PickupCloner.model_bottom(&self, String actor)
{
	self.load_model_bottoms()!;
	String model_actor = self.model_actor_of(actor);
	float? bottom = self.model_bottoms.get(or_else(display_box_actor_of(model_actor), model_actor));
	if (catch bottom) return NO_MODEL_BOX~;
	return bottom;
}

<* An item whose own row has the worn box, and the actor whose box it is drawn with. *>
struct DisplayBoxActor @private
{
	String item;
	String box_from;
}

<*
 Items whose own ActorInfo row has the model box of how Link wears them, not how the item is shown: the
 Gauntlets' box is the pair on his arms, 1.17 m up and 1.6 m wide, while the same model and animations are
 drawn around the origin (their Pouch_ actor's box, -0.21 to +0.22). A pickup with the worn box rested a metre
 off and wasn't drawn at all (the game culls a model by its box; HEIGHTTEST1). Pickups take the display box.
*>
const DisplayBoxActor[*] DISPLAY_BOX_ACTORS @private = {
	{ .item = "Item_Gauntlet_Silver", .box_from = "Pouch_Gauntlet_Silver" },
	{ .item = "Item_Gauntlet_Gold", .box_from = "Pouch_Gauntlet_Gold" },
	// The Goron Bracelet's own box is only its middle (-0.03 to +0.04 m); its Pouch_ actor, the same model and
	// animations, has the box of the whole bracelet as drawn (-0.12 to +0.13), so it rests like the Gauntlets.
	{ .item = "Item_Gauntlet_Goron", .box_from = "Pouch_Gauntlet_Goron" },
};

<*
 Items whose own row has their worn box and no Pouch_ actor to lend a display box: the Lens of Truth's box is
 where it sits on Link's eye, 0.92 to 1.04 m above its origin, while as a pickup it is drawn around the origin
 (Item_Common_Animation, as the Gauntlets are). Rested on that box, it was put 0.25 m into the ground and not
 seen: test report, seed BWNKNDCCY3, the Lens on Kokiri Forest's rupee spot 7 by the shop could be picked up
 but wasn't there (and HEIGHTTEST1 "barely seen in the stream"). Their box is moved down onto the origin, the
 same size: for the resting height (model_bottom) and for the pickup's ActorInfo row (the game culls by it).
*>
const String[*] RECENTRED_BOX_ACTORS @private = { "Item_GlassTruth" };
<* the two corners of a model box *>
const String[*] BOX_KEYS @private = { "ModelAabbMin", "ModelAabbMax" };

fn bool is_recentred(String model_actor) @private
{
	foreach (name : RECENTRED_BOX_ACTORS)
	{
		if (name == model_actor) return true;
	}
	return false;
}

<* The actor whose box `item` is drawn with, or a null String. Zig: displayBoxActorOf. *>
fn String display_box_actor_of(String item) @private
{
	foreach (entry : DISPLAY_BOX_ACTORS)
	{
		if (entry.item == item) return entry.box_from;
	}
	return NO_NAME;
}

<* A shop shelf's top above its origin. *>
struct ShelfTop @private
{
	String location;
	float top;
}

<*
 The shop shelves' shelf tops: for each shuffleable shelf, how far above its origin the shelf it stands on is
 (metres, up). An item put on the shelf rests there (patches' restOnOriginalModelBottom), instead of where
 the shelf item's model box says its bottom is, which many shelf models get wrong: the Deku Stick's box is
 the stick lying down (from -0.38 m), the arrows' and Deku Seeds' boxes reach 0.13 to 0.16 m below them, the
 pots stand lower than their shelf.

 Each shop row (the shelves at one height, both cabinets) has one shelf top: the average of the tops its
 trusted shelves give (row height + their own offset), which agree within 2 cm where measured, except the
 Potion Shops' upper row (4 cm between jars and pots: both are now 2 cm off). Trusted: measured in-game, the
 Deku Stick 0.045 and Deku Seed bundles 0.06 (Kokiri Shop against the nut bundles and recovery heart,
 HEIGHTTEST1) and the Potion Shops' pots 0.04 (SHELFTEST1); model box confirmed in-game, the recovery heart
 (0.034), the Deku Nut bundles and the jars (a Heart Container on the Poe jar shelf sat right, SHELFTEST1).
 A row with no trusted shelf (the Zora Shop's upper one: pots and arrows) takes the average offset its shelf
 models get in the rows that have one. The Bombchu Shop's shelves are in no measured row: their model box
 stays (not in the table). Each shop's copies in the child, adult and alternative stage files stand alike
 (one Kokiri Shop shelf differs by 1 cm between child and adult). Worked out from the shelves' heights in the
 stage files (the first copy of each shop); before this table, each shelf model had a guess of its own.
*>
const ShelfTop[*] SHELF_TOPS @private = {
	{ .location = "Goron Shop Item 1", .top = 0.034f },
	{ .location = "Goron Shop Item 2", .top = 0.090f },
	{ .location = "Goron Shop Item 3", .top = -0.002f },
	{ .location = "Goron Shop Item 4", .top = 0.003f },
	{ .location = "Goron Shop Item 5", .top = 0.095f },
	{ .location = "Goron Shop Item 6", .top = 0.095f },
	{ .location = "Goron Shop Item 7", .top = 0.007f },
	{ .location = "Goron Shop Item 8", .top = 0.007f },

	{ .location = "Kakariko Bazaar Item 1", .top = 0.024f },
	{ .location = "Kakariko Bazaar Item 2", .top = -0.001f },
	{ .location = "Kakariko Bazaar Item 3", .top = 0.057f },
	{ .location = "Kakariko Bazaar Item 4", .top = 0.043f },
	{ .location = "Kakariko Bazaar Item 5", .top = 0.007f },
	{ .location = "Kakariko Bazaar Item 6", .top = 0.007f },
	{ .location = "Kakariko Bazaar Item 7", .top = 0.048f },
	{ .location = "Kakariko Bazaar Item 8", .top = 0.048f },

	{ .location = "Kakariko Potion Shop Item 1", .top = 0.019f },
	{ .location = "Kakariko Potion Shop Item 2", .top = 0.019f },
	{ .location = "Kakariko Potion Shop Item 3", .top = -0.001f },
	{ .location = "Kakariko Potion Shop Item 4", .top = -0.002f },
	{ .location = "Kakariko Potion Shop Item 5", .top = 0.020f },
	{ .location = "Kakariko Potion Shop Item 6", .top = 0.018f },
	{ .location = "Kakariko Potion Shop Item 7", .top = -0.002f },
	{ .location = "Kakariko Potion Shop Item 8", .top = -0.002f },

	{ .location = "Kokiri Shop Item 1", .top = 0.038f },
	{ .location = "Kokiri Shop Item 2", .top = 0.063f },
	{ .location = "Kokiri Shop Item 3", .top = -0.007f },
	{ .location = "Kokiri Shop Item 4", .top = 0.005f },
	{ .location = "Kokiri Shop Item 5", .top = 0.053f },
	{ .location = "Kokiri Shop Item 6", .top = 0.059f },
	{ .location = "Kokiri Shop Item 7", .top = 0.004f },
	{ .location = "Kokiri Shop Item 8", .top = 0.042f },

	{ .location = "Market Bazaar Item 1", .top = 0.024f },
	{ .location = "Market Bazaar Item 2", .top = -0.001f },
	{ .location = "Market Bazaar Item 3", .top = 0.057f },
	{ .location = "Market Bazaar Item 4", .top = 0.043f },
	{ .location = "Market Bazaar Item 5", .top = 0.007f },
	{ .location = "Market Bazaar Item 6", .top = 0.007f },
	{ .location = "Market Bazaar Item 7", .top = 0.048f },
	{ .location = "Market Bazaar Item 8", .top = 0.048f },

	{ .location = "Market Potion Shop Item 1", .top = 0.019f },
	{ .location = "Market Potion Shop Item 2", .top = 0.019f },
	{ .location = "Market Potion Shop Item 3", .top = -0.001f },
	{ .location = "Market Potion Shop Item 4", .top = -0.002f },
	{ .location = "Market Potion Shop Item 5", .top = 0.020f },
	{ .location = "Market Potion Shop Item 6", .top = 0.018f },
	{ .location = "Market Potion Shop Item 7", .top = -0.002f },
	{ .location = "Market Potion Shop Item 8", .top = -0.002f },

	{ .location = "Zora Shop Item 1", .top = 0.043f },
	{ .location = "Zora Shop Item 2", .top = 0.043f },
	{ .location = "Zora Shop Item 3", .top = -0.001f },
	{ .location = "Zora Shop Item 4", .top = 0.027f },
	{ .location = "Zora Shop Item 5", .top = 0.019f },
	{ .location = "Zora Shop Item 6", .top = 0.019f },
	{ .location = "Zora Shop Item 7", .top = -0.002f },
	{ .location = "Zora Shop Item 8", .top = -0.020f },
};

<*
 How far above its origin shop shelf `location` (its check's name) has its shelf top; NOT_FOUND for a shelf the
 table doesn't know (its model box gives it then). Zig: PickupCloner.shelfTopAboveOrigin (null when unknown).
*>
fn float? shelf_top_above_origin(String location)
{
	foreach (entry : SHELF_TOPS)
	{
		if (entry.location == location) return entry.top;
	}
	return NOT_FOUND~;
}

<* A measured height correction for the actor whose model is shown. *>
struct MeasuredLift @private
{
	String model_actor;
	double lift;
}

<*
 Height corrections for shop shelves only (metres at full size, up; scaled with the item), by the actor whose
 model is shown. The magic arrows' boxes reach 0.37 m below the arrow drawn on a shelf: with the true shelf
 tops above, every arrow test (Fire and Ice on the seed shelf, Light on the stick and heart shelves; HEIGHTTEST1,
 HEIGHTTEST2, TEST075) comes within 1 cm of where it looked right. Sheik's harp rests with its origin on the
 shelf (SONGSHOP1, TEST075), though its box is centred on it. Ground pickups don't use these: the arrows there
 replace items of their own kind of box.
*>
const MeasuredLift[*] SHELF_MEASURED_LIFT @private = {
	{ .model_actor = "Item_Arrow_Fire", .lift = -0.37 },
	{ .model_actor = "Item_Arrow_Ice", .lift = -0.37 },
	{ .model_actor = "Item_Arrow_Light", .lift = -0.37 },
	{ .model_actor = HARP, .lift = -0.25 },
	// The scales are drawn about 0.22 m below their box on a shelf: a Silver Scale on the Market Potion Shop's
	// Half Milk shelf sank 0.04 m low by its box, then its top stood 0.15 m below where its box puts it next to
	// the seated jars (test reports, seeds FBRZU9NLY4 and SHELFMALON1; measured from the screenshots, to confirm
	// with SHELFTEST1). The Golden Scale is the same kind of model.
	{ .model_actor = "Item_Scale_Silver", .lift = 0.22 },
	{ .model_actor = "Item_Scale_Gold", .lift = 0.22 },
	// The Bomb Bag's cushion is drawn about 0.05 m below its box: on the Market Bazaar's Deku Stick shelf it dipped
	// into the shelf (about 20 px of its 112 px height; test report, SHELFTEST1), while Farore's Wind sat right on
	// the same shelf. The bigger bags are the same model.
	{ .model_actor = "Item_BombBag_Small", .lift = 0.05 },
	{ .model_actor = "Item_BombBag_Medium", .lift = 0.05 },
	{ .model_actor = "Item_BombBag_Large", .lift = 0.05 },
	// Estimated from screenshots, to confirm in-game (test report, seed PROGFINAL01). The Quiver is drawn far below
	// its box (0 to 0.55 m) on a shelf: on the Market Bazaar's arrow shelf (Item 4) only its feather tips showed
	// above the shelf's "x 10" board, about 0.25 m too low by the shield and nuts next to it. The bigger one is the
	// same model.
	{ .model_actor = "Item_Quiver_Medium", .lift = 0.25 },
	{ .model_actor = "Item_Quiver_Large", .lift = 0.25 },
	// Slightly sunk into the Market Potion Shop's shelves, about 3 cm by the jars next to them: the Fairy Ocarina
	// lying on the lower left shelf (Item 3), the Deku Seed Bag on the upper one (Item 2), the Stone of Agony on
	// the upper right (Item 6). The Ocarina of Time and the bigger bag are the same models.
	{ .model_actor = "Item_Ocarina_Fairy", .lift = 0.03 },
	{ .model_actor = "Item_Ocarina_Time", .lift = 0.03 },
	{ .model_actor = "Item_BulletBag_Medium", .lift = 0.03 },
	{ .model_actor = "Item_BulletBag_Large", .lift = 0.03 },
	{ .model_actor = "Item_AgonyStone", .lift = 0.03 },
};

<* The shelf-only correction for `actor`'s model (0 when there is none). Zig: shelfMeasuredLift. *>
fn double PickupCloner.shelf_measured_lift(&self, String actor)
{
	String model_actor = self.model_actor_of(actor);
	foreach (entry : SHELF_MEASURED_LIFT)
	{
		if (entry.model_actor == model_actor) return entry.lift;
	}
	return 0;
}

<* The actor whose model `actor` shows: a walk-over copy's source, a clone's item (or borrowed model). Zig: modelActorOf. *>
fn String PickupCloner.model_actor_of(&self, String actor)
{
	String model_actor = self.item_actor_of(actor);
	// a progressive item's stand-in (progressive_pickups) shows the model its key item borrows (the first
	// tier's): it rests and is boxed like that item. Only these: the key rings' pickups keep resting as they
	// were tested in-game
	if (try shown = self.shown_models.get(model_actor)) return shown;
	return model_actor;
}

<* The item `actor` is a pickup of: a walk-over copy's source, a clone's item (or borrowed model); `actor` itself otherwise. *>
fn String PickupCloner.item_actor_of(&self, String actor) @private
{
	String model_actor = actor;
	foreach (row : self.auto_rows)
	{
		if (row.clone == model_actor) model_actor = row.src;
	}
	foreach (row : self.rows)
	{
		if (row.clone == model_actor) model_actor = self.model_src.get(row.clone) ?? row.src;
	}
	return model_actor;
}

<*
 The pickups and shelves made from key item `item` rest, scale and are boxed exactly as those of item actor
 `old_actor` always have (model_actor_of): the height, shelf and box corrections are all keyed by it. Zig: restLike.
*>
fn void PickupCloner.rest_like(&self, String item, String old_actor)
{
	// an item that itself rests like another (the Bronze Scale, like the Silver Scale) passes that one on
	String shown = self.shown_models.get(old_actor) ?? old_actor;
	self.shown_models.set(self.keep_text(item), self.keep_text(shown));
	// and its own extra height (lift_more) along with it
	if (try lift = self.extra_lifts.get(old_actor)) self.extra_lifts.set(self.keep_text(item), lift);
}

<*
 Height corrections measured in the game, for models the model box gets wrong (metres, up), by the actor
 whose model is shown. Add a line when a test seed shows an item still floating or sinking.
*>
const MeasuredLift[*] MEASURED_EXTRA_LIFT @private = {
	// HEIGHTTEST1: the Iron Boots sank about a quarter of their height into the ground (their box starts at
	// 0); the Hover Boots are the same kind of worn model
	{ .model_actor = "Item_HeavyBoot", .lift = 0.10 },
	{ .model_actor = "Item_HoverBoot", .lift = 0.10 },
	// (the Lens of Truth's 0.10 m here made up for resting it on its worn box: RECENTRED_BOX_ACTORS now)
};

<*
 A shop shelf's item shown at this scale: big models (Heart Containers, the Hammer, the Gauntlets: a model box
 side over SHOP_BIG_ITEM_SIZE) at half size, so they fit the shelf (test request, HEIGHTTEST1); 1 otherwise.
 Zig: shopShelfScale.
*>
fn double? PickupCloner.shop_shelf_scale(&self, String shelf_actor)
{
	self.load_model_bottoms()!;
	String model_actor = self.model_actor_of(shelf_actor);
	if (model_actor == HARP) return SONG_SHELF_HARP_SCALE;
	// the size as drawn (DISPLAY_BOX_ACTORS): the Gauntlets' own box is the worn pair, 1.6 m wide
	float? longest = self.model_sizes.get(or_else(display_box_actor_of(model_actor), model_actor));
	if (catch longest) return 1.0;
	return longest > SHOP_BIG_ITEM_SIZE ? SHOP_BIG_ITEM_SCALE : 1.0;
}
const float SHOP_BIG_ITEM_SIZE @private = 0.5f;
const double SHOP_BIG_ITEM_SCALE @private = 0.5;

<*
 A song's shelf (Songs Anywhere) shows Sheik's harp. It is a flat frame (0.59 m wide, 0.5 m tall, 0.12 m
 thick): halved like the other big items, and seen edge-on, it was a thin sliver on the shelf (SONGSHOP1).
 At 0.75 it was still a little small (TEST075); at 0.9 it is 0.53 m wide, like the shelf's half-size arrows.
*>
const double SONG_SHELF_HARP_SCALE @private = 0.9;

<*
 The turn (radians, about the vertical axis) added to a shelf's own so its item faces the shop: the harp's
 flat side faces along its model's Z axis, a quarter turn from how the shelves show their items; 0 for
 every other item (they already face the front). Zig: shopShelfTurn.
*>
fn double PickupCloner.shop_shelf_turn(&self, String shelf_actor)
{
	return self.model_actor_of(shelf_actor) == HARP ? math::PI / 2.0 : 0.0;
}

<* The measured correction for `actor`'s model (0 when there is none). Zig: measuredExtraLift. *>
fn double PickupCloner.measured_extra_lift(&self, String actor)
{
	// a key item's own extra height (lift_more) comes first: the table is per shown model
	if (try lift = self.extra_lifts.get(self.item_actor_of(actor))) return lift;
	String model_actor = self.model_actor_of(actor);
	foreach (entry : MEASURED_EXTRA_LIFT)
	{
		if (entry.model_actor == model_actor) return entry.lift;
	}
	return 0;
}

<* A row's name: its __RowId, else its ActorName. *>
fn String? row_name(Dict* row) @private
{
	if (try id = row.get_string("__RowId")) return id;
	return row.get_string("ActorName");
}

<* The rows of RSDB table `table_name` (its latest version read in `allocator`), and that version. *>
fn Array*? read_rsdb_rows(Allocator allocator, World* game_world, PatchSet* patches, String table_name, String* rel, Latest* original) @private
{
	*rel = game_world.find(allocator, "RSDB", table_name)!;
	*original = patches.read(*rel)!;
	byml::Document document = byml::load(allocator, original.data)!;
	if (!document.has_root) return bytes::INVALID_DATA~;
	Array*? rows = document.root.as_array();
	if (catch rows) return bytes::INVALID_DATA~;
	return rows;
}

<* Reads the model boxes of ActorInfo once (model_bottoms and model_sizes). Zig: loadModelBottoms. *>
fn void? PickupCloner.load_model_bottoms(&self)
{
	if (self.model_bottoms_loaded) return;
	Allocator scratch = self.patches.allocator;
	String rel;
	Latest original;
	Array* rows = read_rsdb_rows(scratch, self.world, self.patches, "ActorInfo", &rel, &original)!;
	// why both maps start empty here: a failed read leaves them unread, as Zig's model_bottoms stays null
	self.model_bottoms.clear();
	self.model_sizes.clear();
	foreach (row_value : rows.items)
	{
		Dict*? row = row_value.as_dict();
		if (catch row) continue;
		String? name = row_name(row);
		if (catch name) continue;
		Dict*? box_min = row.get_dict("ModelAabbMin");
		if (catch box_min) continue;
		double? bottom = box_min.get("Y").as_float();
		if (catch bottom) continue;
		String kept_name = self.keep_text(name);
		self.model_bottoms.set(kept_name, (float)bottom);
		if (try box_max = row.get_dict("ModelAabbMax"))
		{
			double longest = 0;
			foreach (axis : BOX_AXES)
			{
				double? low = box_min.get(axis).as_float();
				if (catch low) continue;
				double? high = box_max.get(axis).as_float();
				if (catch high) continue;
				longest = zig_max(longest, high - low);
			}
			self.model_sizes.set(kept_name, (float)longest);
			// a worn box moved onto the origin (RECENTRED_BOX_ACTORS): its bottom is half its height down
			if (is_recentred(name))
			{
				double? top = box_max.get("Y").as_float();
				if (catch top) continue;
				self.model_bottoms.set(kept_name, (float)(-(top - bottom) / 2.0));
			}
		}
	}
	self.model_bottoms_loaded = true;
}

<* Zig's @max on two f64: the larger; a NaN loses to the other number. *>
fn double zig_max(double first, double second) @private
{
	if (math::is_nan(first)) return second;
	if (math::is_nan(second)) return first;
	return first > second ? first : second;
}

// ------------------------------------------------------------------------------------------------ RSDB rows

<* One RSDB table being written: its name, file, the version read, and its rows. Zig: RsdbTable. *>
struct RsdbTable @private
{
	String name;
	String rel;
	Latest original;
	Array* rows;
}

<* The row whose __RowId is `id`, or null. Zig: PickupCloner.findRow. *>
fn Dict* find_row(Array* rows, String id)
{
	foreach (row_value : rows.items)
	{
		Dict*? row = row_value.as_dict();
		if (catch row) continue;
		if ((row.get_string("__RowId") ?? "") == id) return row;
	}
	return null;
}

<* Inserts `row` keeping the rows sorted by __RowId (bisect_left over the ids, bytes compared). Zig: insertSorted. *>
fn void insert_sorted(Array* rows, Dict* row, String id) @private
{
	sz insert_at = rows.items.len();
	foreach (index, row_value : rows.items)
	{
		String row_id = "";
		if (try existing = row_value.as_dict()) row_id = existing.get_string("__RowId") ?? "";
		if (row_id.compare_to(id) >= 0)
		{
			insert_at = index;
			break;
		}
	}
	rows.items.insert_at(insert_at, byml::dict_value(row));
}

<* A deep copy of `row` in `allocator`. *>
fn Dict* copy_row(Allocator allocator, Dict* row) @private => byml::dict_value(row).clone(allocator).dict;

<* The two corners of an ActorInfo row's model box. *>
const String[2] MODEL_BOX_KEYS @private = { "ModelAabbMin", "ModelAabbMax" };
const String[3] AXES @private = { "X", "Y", "Z" };

<* Scales corner `key` ({X, Y, Z}) of `row`'s model box by `factor`; a row without it is left as it is. *>
fn void scale_box_corner(Dict* row, String key, float factor) @private
{
	Dict*? corner = row.get_dict(key);
	if (catch corner) return;
	foreach (axis : AXES)
	{
		double? coordinate = corner.get(axis).as_float();
		if (try coordinate) corner.put(axis, byml::float_value((float)coordinate * factor));
	}
}

<* Lowers the top (ModelAabbMax's Y) of an ActorInfo row's model box to `top`, if it is higher. *>
fn void lower_box_top(Dict* row, float top) @private
{
	Dict*? corner = row.get_dict("ModelAabbMax");
	if (catch corner) return;
	double? height = corner.get("Y").as_float();
	if (try height) if (height > top) corner.put("Y", byml::float_value(top));
}

<* The RSDB rows of every clone (ActorInfo, GameActorInfo, PouchActorInfo). Zig: finish. *>
fn void? PickupCloner.finish(&self)
{
	if (self.rows.len() == 0 && self.auto_rows.len() == 0 && self.restyled.len() == 0) return;
	Allocator a = self.patches.allocator;
	String[3] table_names = { "ActorInfo", "GameActorInfo", "PouchActorInfo" };
	RsdbTable[3] tables;
	foreach (i, table_name : table_names)
	{
		tables[i].name = table_name;
		tables[i].rows = read_rsdb_rows(a, self.world, self.patches, table_name, &tables[i].rel, &tables[i].original)!;
	}
	foreach (r : self.rows)
	{
		foreach (&t : tables)
		{
			if (find_row(t.rows, r.clone) != null) continue;
			Dict* row;
			if (r.display)
			{
				// a chest display actor: the template's ActorInfo row with the model actor's model fields (its
				// animations' too when they were taken), the item's ActorName, and at least each one's memory;
				// the item's pouch row
				if (t.name == "PouchActorInfo")
				{
					Dict* base = find_row(t.rows, r.display_item);
					if (base == null) continue;
					row = copy_row(a, base);
				}
				else
				{
					Dict* base = find_row(t.rows, r.template);
					if (base == null) continue;
					row = copy_row(a, base);
					if (t.name == "ActorInfo")
					{
						Dict* model_row = find_row(t.rows, r.src);
						if (model_row != null)
						{
							foreach (model_key : KEY_ITEM_MODEL_KEYS)
							{
								if (model_key == "AnimationResources" && !r.display_animation_from_model) continue;
								if (try value = model_row.get(model_key)) row.put(model_key, value.clone(a));
							}
							raise_memory_to_fit(row, model_row);
						}
						Dict* item_row = find_row(t.rows, r.display_item);
						if (item_row != null)
						{
							if (try actor_name = item_row.get("ActorName"))
							{
								row.put("ActorName", actor_name.clone(a));
							}
							else
							{
								row.put("ActorName", byml::string_value(r.display_item));
							}
							raise_memory_to_fit(row, item_row);
						}
					}
				}
			}
			else if (r.key_item)
			{
				// a new key item: the template's rows, with the model's fields and its own ActorName
				Dict* base = find_row(t.rows, r.template);
				if (base == null)
				{
					self.progress.log("warning: no %s row for %s", t.name, r.template);
					continue;
				}
				row = copy_row(a, base);
				if (t.name == "ActorInfo")
				{
					Dict* model_row = find_row(t.rows, r.src);
					if (model_row != null)
					{
						foreach (model_key : KEY_ITEM_MODEL_KEYS)
						{
							if (try value = model_row.get(model_key)) row.put(model_key, value.clone(a));
						}
					}
					// its own copy of the model's file (use_model_project), maybe cut (cut_model_box) and scaled
					// (scale_model_box)
					if (try project = self.model_projects.get(r.clone)) row.put("ModelProjectName", byml::string_value(project));
					if (try top = self.model_box_tops.get(r.clone)) lower_box_top(row, top);
					if (try factor = self.model_box_scales.get(r.clone))
					{
						foreach (box_key : MODEL_BOX_KEYS) scale_box_corner(row, box_key, factor);
					}
					row.put("ActorName", byml::string_value(r.clone));
					if (model_row != null) raise_memory_to_fit(row, model_row);
					// its animations from another item (animate_like)
					if (try donor = self.animation_donors.get(r.clone))
					{
						Dict* donor_row = find_row(t.rows, donor);
						if (donor_row == null)
						{
							self.progress.log("warning: no %s row for %s", t.name, donor);
						}
						else
						{
							(void)row.remove("AnimationResources");
							if (try value = donor_row.get("AnimationResources")) row.put("AnimationResources", value.clone(a));
							raise_memory_to_fit(row, donor_row);
						}
					}
				}
			}
			else if (t.name == "PouchActorInfo")
			{
				// the row describes the item; an item without one falls back on the template's (as OotrR does),
				// so the pickup is still a pouch item
				Dict* base = find_row(t.rows, r.src);
				if (base == null) base = find_row(t.rows, r.template);
				if (base == null) continue;
				row = copy_row(a, base);
				// a world pickup of an item that isn't basic is got the big way, as its pouch parameters say
				// (world_actor's GET_TYPE_LARGE): the songs' own rows say Small
				bool is_world_pickup = !r.clone.starts_with(FAIRY_PREFIX) && !r.clone.starts_with(SHOP_PREFIX) && !self.prices.has_key(r.clone);
				if (is_world_pickup && !is_basic_pickup_source(r.src) && (row.get_string("PouchGetType") ?? "") == "Small")
				{
					row.put("PouchGetType", byml::string_value("Large"));
				}
				if (try price = self.prices.get(r.clone))
				{
					Value buying = row.get("BuyingPrice") ?? byml::int_value(0);
					Value selling = row.get("SellingPrice") ?? byml::int_value(0);
					row.put("BuyingPrice", buying.same_int_type(price));
					row.put("SellingPrice", selling.same_int_type(1));
				}
			}
			else
			{
				Dict* base = find_row(t.rows, r.template);
				if (base == null)
				{
					self.progress.log("warning: no %s row for %s", t.name, r.template);
					continue;
				}
				row = copy_row(a, base);
				if (t.name == "ActorInfo")
				{
					Dict* source_row = find_row(t.rows, r.src);
					if (source_row != null)
					{
						foreach (row_key : ROW_FROM_ITEM)
						{
							if (r.animation_from_template && row_key == "AnimationResources") continue;
							if (r.effects_from_template && (row_key == "ELinkUserName" || row_key == "SLinkUserName")) continue;
							if (try value = source_row.get(row_key)) row.put(row_key, value.clone(a));
						}
					}
					// a borrowed model (songs): its model fields, the item's name
					if (try borrowed_model = self.model_src.get(r.clone))
					{
						Dict* model_row = find_row(t.rows, borrowed_model);
						if (model_row != null)
						{
							foreach (model_key : MODEL_ROW_KEYS)
							{
								if (try value = model_row.get(model_key)) row.put(model_key, value.clone(a));
							}
						}
					}
					// a model whose item row has its worn box (the Gauntlets): the display actor's box. By the
					// model shown (model_actor_of), so a progressive stand-in's pickup or shelf with the Goron
					// Bracelet's model gets the box the Goron Bracelet's own pickup gets
					String box_actor = display_box_actor_of(self.model_actor_of(r.clone));
					if (box_actor.ptr != null)
					{
						Dict* box_row = find_row(t.rows, box_actor);
						if (box_row != null)
						{
							foreach (box_key : BOX_KEYS)
							{
								if (try value = box_row.get(box_key)) row.put(box_key, value.clone(a));
							}
						}
					}
					// a worn box with no display actor (the Lens of Truth): moved down onto the origin
					if (is_recentred(self.model_actor_of(r.clone))) recentre_box(a, row);
					Value actor_name = byml::string_value(r.src);
					if (source_row != null) actor_name = source_row.get("ActorName") ?? byml::string_value(r.src);
					row.put("ActorName", actor_name);
					if (source_row != null) raise_memory_to_fit(row, source_row);
				}
			}
			row.put("__RowId", byml::string_value(r.clone));
			insert_sorted(t.rows, row, r.clone);
		}
	}
	// after the clones: a walk-over copy may copy a clone's rows
	foreach (r : self.auto_rows)
	{
		foreach (&t : tables)
		{
			if (find_row(t.rows, r.clone) != null) continue;
			Dict* source_row = find_row(t.rows, r.src);
			if (source_row == null) continue;
			Dict* row = copy_row(a, source_row);
			// a copy with its own model project (pickups_gold_pots: the gold pots)
			if (t.name == "ActorInfo")
			{
				if (try project = self.model_projects.get(r.clone)) row.put("ModelProjectName", byml::string_value(project));
			}
			if (r.without_effects) (void)row.remove("ELinkUserName");
			if (r.memory_from.ptr != null && t.name == "ActorInfo")
			{
				Dict* donor = find_row(t.rows, r.memory_from);
				if (donor != null) raise_memory_to_fit(row, donor);
			}
			row.put("__RowId", byml::string_value(r.clone));
			insert_sorted(t.rows, row, r.clone);
		}
	}
	// actors given another's model: its model fields and at least its memory, everything else their own
	foreach (r : self.restyled)
	{
		RsdbTable* t = &tables[0]; // ActorInfo
		Dict* row = find_row(t.rows, r.actor);
		if (row == null) continue;
		Dict* model_row = find_row(t.rows, r.model_actor);
		if (model_row == null) continue;
		foreach (model_key : MODEL_ROW_KEYS)
		{
			if (try value = model_row.get(model_key)) row.put(model_key, value.clone(a));
		}
		if (try variation = model_row.get("ModelVariationFmabName")) row.put("ModelVariationFmabName", variation.clone(a));
		// the actor's own animation files stay (its own moves, such as the dig prize's rise out of the hole), and
		// the model's are added: a model can name a pose in them (the Hookshot's ModelInfo poses it with
		// Weapon_Pose_Hook from Item_Hookshot_Animation)
		add_missing_animation_resources(a, row, model_row);
		// at least the model actor's memory (the Hookshot's render memory is larger than the Piece of Heart's).
		// The Graveyard crash in testing was the size table, not this (dress_in_model_of)
		raise_memory_to_fit(row, model_row);
	}
	foreach (t : tables)
	{
		self.patches.emit_zs(t.rel, t.original, byml::dump_default(a, byml::array_value(t.rows))!)!;
	}
}

<*
 Moves `row`'s model box (ModelAabbMin / Max) down so it is centred on the origin, keeping its size
 (RECENTRED_BOX_ACTORS says why). Zig: recentreBox.
*>
fn void recentre_box(Allocator allocator, Dict* row) @private
{
	Dict*? box_min = row.get_dict("ModelAabbMin");
	if (catch box_min) return;
	Dict*? box_max = row.get_dict("ModelAabbMax");
	if (catch box_max) return;
	Value? low_value = box_min.get("Y");
	if (catch low_value) return;
	double? low = low_value.as_float();
	if (catch low) return;
	Value? high_value = box_max.get("Y");
	if (catch high_value) return;
	double? high = high_value.as_float();
	if (catch high) return;
	double centre = (low + high) / 2.0;
	Dict* new_min = copy_row(allocator, box_min);
	Dict* new_max = copy_row(allocator, box_max);
	new_min.put("Y", same_float(low_value, low - centre));
	new_max.put("Y", same_float(high_value, high - centre));
	row.put("ModelAabbMin", byml::dict_value(new_min));
	row.put("ModelAabbMax", byml::dict_value(new_max));
}

<* `x` as the same kind of float as `like` (a box keeps the game's own number type). Zig: sameFloat. *>
fn Value same_float(Value like, double x) @private
{
	return like.kind == DOUBLE ? byml::double_value(x) : byml::float_value((float)x);
}

<*
 Appends to `row`'s AnimationResources each entry of `donor`'s it lacks (an entry names an animation file,
 {ModelProjectName: ...}), keeping `row`'s own first. Zig: addMissingAnimationResources.
*>
fn void add_missing_animation_resources(Allocator allocator, Dict* row, Dict* donor) @private
{
	Value? donor_value = donor.get("AnimationResources");
	if (catch donor_value) return;
	Array*? donor_list = donor_value.as_array();
	if (catch donor_list) return;
	Value? own_value = row.get("AnimationResources");
	if (catch own_value)
	{
		row.put("AnimationResources", byml::array_value(donor_list).clone(allocator));
		return;
	}
	Array*? own = own_value.as_array();
	if (catch own) return;
	foreach (entry : donor_list.items)
	{
		Dict*? entry_dict = entry.as_dict();
		if (catch entry_dict) continue;
		String? name = entry_dict.get_string("ModelProjectName");
		if (catch name) continue;
		bool present = false;
		foreach (mine : own.items)
		{
			Dict*? mine_dict = mine.as_dict();
			if (catch mine_dict) continue;
			String? mine_name = mine_dict.get_string("ModelProjectName");
			if (catch mine_name) continue;
			if (mine_name == name) present = true;
		}
		if (!present) own.items.push(entry.clone(allocator));
	}
}

<*
 Raises `row`'s memory sizes (InstanceHeapSize, PreActorRenderInfoHeapSize) to at least `donor`'s: an actor given
 another actor's components needs the memory that actor has, or the game overruns it creating the actor.
 Zig: raiseMemoryToFit.
*>
fn void raise_memory_to_fit(Dict* row, Dict* donor) @private
{
	foreach (heap_key : HEAP_KEYS)
	{
		Value? needed = donor.get(heap_key);
		if (catch needed) continue;
		Value current = row.get(heap_key) ?? needed;
		int128 current_size = current.as_int() ?? 0;
		int128 needed_size = needed.as_int() ?? 0;
		row.put(heap_key, current.same_int_type(current_size > needed_size ? current_size : needed_size));
	}
}

<*
 For a patch that gives `actor` the components of `donor` after the RSDB rows are written (the Dodongo boulder):
 raises `actor`'s ActorInfo memory sizes to at least `donor`'s (raise_memory_to_fit). False when either has no row.
 Zig: raiseActorMemoryToFit.
*>
fn bool? raise_actor_memory_to_fit(World* game_world, PatchSet* patches, String actor, String donor)
{
	Allocator a = patches.allocator;
	String rel;
	Latest original;
	Array* rows = read_rsdb_rows(a, game_world, patches, "ActorInfo", &rel, &original)!;
	Dict* row = find_row(rows, actor);
	if (row == null) return false;
	Dict* donor_row = find_row(rows, donor);
	if (donor_row == null) return false;
	raise_memory_to_fit(row, donor_row);
	patches.emit_zs(rel, original, byml::dump_default(a, byml::array_value(rows))!)!;
	return true;
}

fn int compare_names_by_bytes(String first, String second) @private => first.compare_to(second);

<*
 Gives the song items themselves Sheik's harp model, so a song shows as a harp wherever it is found (chests,
 character gifts, scrubs, shop shelves, Gold Skulltula drops). Each Item_Melody_* pack has its own ModelInfo file
 naming the rupee model; it gets the harp's ModelInfo, and its ActorInfo row the harp's model fields. The
 song-teaching scenes never show the item's model. Returns the number of songs changed. Zig: patchSongModels.
*>
fn usz? patch_song_models(World* game_world, PatchSet* patches, Restbl* table, Progress* progress)
{
	Allocator a = patches.allocator;
	PackFiles harp_files = list_pack_files(a, patches.read(pack_of(a, HARP)).data)!;
	char[]? harp_param = harp_files.get(param_of(a, HARP));
	if (catch harp_param) return warn_no_harp(progress);
	Dict*? harp_components = byml::load_dict(a, harp_param)!.get_dict("Components");
	if (catch harp_components) return warn_no_harp(progress);
	String? harp_ref = harp_components.get_string("ModelInfoRef");
	if (catch harp_ref) return warn_no_harp(progress);
	char[]? harp_info = harp_files.get(ref_file(harp_ref));
	if (catch harp_info) return warn_no_harp(progress);
	uint? harp_size = table.get_size(ref_file(harp_ref));

	List{String} songs;
	songs.init(a);
	foreach (actor : game_world.actor_packs.values(a))
	{
		if (actor.starts_with("Item_Melody_")) songs.push(actor);
	}
	String[] sorted_songs = songs.array_view();
	quicksort(sorted_songs, &compare_names_by_bytes);

	List{String} changed;
	changed.init(a);
	foreach (song : sorted_songs)
	{
		String pack = pack_of(a, song);
		Latest raw = patches.read(pack)!;
		PackFiles files = list_pack_files(a, raw.data)!;
		char[]? song_param = files.get(param_of(a, song));
		if (catch song_param) continue;
		Dict*? components = byml::load_dict(a, song_param)!.get_dict("Components");
		if (catch components) continue;
		String? ref = components.get_string("ModelInfoRef");
		if (catch ref) continue;
		String path = ref_file(ref);
		char[]? current = files.get(path);
		if (catch current) continue;
		if (!mem::equals(current, harp_info))
		{
			sarc::NewFile[1] replaced = { { .name = path, .data = harp_info } };
			char[] data = rebuild_with(a, raw.data, &replaced, {})!;
			patches.emit_zs(pack, raw, data)!;
			if (try old = table.get_size(path))
			{
				if (try harp_bytes = harp_size)
				{
					if (harp_bytes > old) table.set_size(path, harp_bytes);
				}
			}
		}
		changed.push(song);
	}
	if (changed.len() == 0) return 0;

	String rel;
	Latest original;
	Array* rows = read_rsdb_rows(a, game_world, patches, "ActorInfo", &rel, &original)!;
	Dict* harp_row = find_row(rows, HARP);
	if (harp_row == null)
	{
		progress.log("warning: no ActorInfo row for %s; song models only partly changed", HARP);
		return (usz)changed.len();
	}
	foreach (song : changed)
	{
		Dict* row = find_row(rows, song);
		if (row == null) continue;
		foreach (model_key : MODEL_ROW_KEYS)
		{
			if (try value = harp_row.get(model_key)) row.put(model_key, value.clone(a));
		}
	}
	patches.emit_zs(rel, original, byml::dump_default(a, byml::array_value(rows))!)!;
	return (usz)changed.len();
}

fn usz warn_no_harp(Progress* progress) @private
{
	progress.log("warning: the harp model was not found; songs keep the rupee model in chests and gifts");
	return 0;
}
