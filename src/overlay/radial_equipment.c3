<*
 The equipment radial menu's items (experimental, off by default: the overlay's "Equipment radial menu" setting, which
 only Longshot offers: equipping goes through Longshot's ModAPI). Holding a button combo in game opens one ring; choosing
 an item asks Longshot's ModAPI to equip it (src/overlay/equip_bridge.c3: through the companion Longshot mod Install to
 game adds).

 One ring (Left Trigger + D-pad Up, or Page Up, by default) with two sections, each a nested ring:
   EQUIPMENT: Deku Shield (child), Hylian Shield, Kokiri Sword (child), Master Sword (adult), Biggoron's Sword or the
              Giant's Knife (adult, one slot), Mirror Shield (adult), Kokiri Tunic, Goron and Zora Tunics (adult), Iron
              and Hover Boots (adult), the Lens of Truth, and the mask slot (the mask Link holds; child only, except the
              Bunny Hood, which both ages wear).
   ITEMS:     Slingshot (child), Bombs, Boomerang (child), Bombchus, Bottle (a nested ring of the bottles Link has, up to
              five), Hookshot or Longshot (adult, one slot), Fairy Bow, Fire, Ice and Light Arrows, Megaton Hammer (adult),
              Farore's Wind, Din's Fire, Nayru's Love.

 Has it: each item has a `has_item` switch (RadialOwnedItems), false until the save says the player has it, so a new
 game's rings are empty and each item joins once the save holds one of its flags:
   - most items: an IsGet flag, which stays set once obtained;
   - the masks: what Link holds now (PouchData.<mask>.StockNum above 0): the mask quest lends one mask at a time, and a
     mask sold back keeps its IsGet flag, so the slot shows the mask he has borrowed and changes with it;
   - the bottles: each of the game's five bottle slots (PlayerStatus.AssignableItem.BottleInfo.Bottle<A-E>.IsValid).
 What each bottle holds (its Enum PlayerStatus.AssignableItem.BottleInfo.Bottle<A-E>.BottleItem: Empty, RedPotion,
 Fairy...) is read too (RadialOwnedItems.bottle_contents), so each bottle's wedge shows what is in it.
 The overlay reads the seed's newest save (gamesave::SaveWatcher) and recomputes the switches from it
 (`owned_items_of_save`); the overlay testbed hands its own flags instead (`owned_items_of_flag_names`). Only the save
 counts: not the tracker's clicks.

 Each item names the game's actor (`actor_name`), which is what Longshot's ModAPI takes (items.selectNativeItem for the
 Quick Select item, items.setEquipment for an equipment slot). A bottle is sent by its slot's name ("BottleA"), as the
 game names the bottle on the item button; Quick Select itself names it by its contents (Item_Bottle_Fairy...), so the
 companion mod reads what that slot holds when the choice arrives and selects that name. This module is pure data and
 rules: no game, no window.
*>
module goggles::overlay::radial_equipment;
import goggles::platform::gamesave;
import std::math;

<* The ring's two sections (each opens a nested ring of its items). *>
enum RadialSection : char
{
	<* swords, shields, tunics, boots, the Lens of Truth and the mask (the ring's left side) *>
	EQUIPMENT,
	<* Link's Quick Select items (the ring's right side) *>
	ITEMS,
}

<* Link's age as the overlay knows it. UNKNOWN when the game's memory can't be read: both ages' items show then. *>
enum LinkAge : char
{
	UNKNOWN,
	CHILD,
	ADULT,
}

<* Which ages can use an item. *>
enum AgeRule : char
{
	BOTH_AGES,
	CHILD_ONLY,
	ADULT_ONLY,
}

<* Where the ModAPI puts an item: the Quick Select item (items.selectNativeItem), or one of the equipment slots of
   items.setEquipment (Longshot's EquipmentSlot names: "weapon", "shield", "tunic", "accessory", "boots"). *>
enum EquipTarget : char
{
	QUICK_SELECT,
	WEAPON_SLOT,
	SHIELD_SLOT,
	TUNIC_SLOT,
	ACCESSORY_SLOT,
	BOOTS_SLOT,
}

<* The ModAPI's name of an equipment slot ("" for the Quick Select item, which has no slot). *>
fn String EquipTarget.slot_name(self)
{
	switch (self)
	{
		case QUICK_SELECT: return "";
		case WEAPON_SLOT: return "weapon";
		case SHIELD_SLOT: return "shield";
		case TUNIC_SLOT: return "tunic";
		case ACCESSORY_SLOT: return "accessory";
		case BOOTS_SLOT: return "boots";
	}
}

<* One item of the radial menu. *>
struct RadialEquipmentItem
{
	<* its name (the overlay's log, the tests, a wedge without an icon) *>
	String label;
	<* the game's actor name: what the ModAPI equips, and (without `icon_name`) the item icon's name in the icon cache *>
	String actor_name;
	EquipTarget target;
	RadialSection section;
	AgeRule ages;
	<* the save's flags that mean the player has it, "|" between alternatives (any one of them): Bool flags
	   ("IsGet.Item_Hookshot"), or an Int count that must be above 0 ("PouchData.Armor_Child_Mask_Keaton.StockNum") *>
	String save_flags;
	<* flags it also needs ("" for none): an arrow needs the Bow *>
	String also_needs_save_flags;
	<* flags that hide it ("" for none): the Hookshot once the Longshot has replaced it, the Giant's Knife once
	   Biggoron's Sword has *>
	String replaced_by_save_flags;
	<* one of the five bottles: they share the Items ring's Bottle wedge, which opens a nested ring of them *>
	bool in_bottle_ring;
	<* the icon cache's name of its icon, when it isn't `actor_name` ("" for none): the bottles' slots have no icon of
	   their own *>
	String icon_name;
}

<* The icon cache's name of item `self`'s icon. *>
fn String RadialEquipmentItem.icon_actor_name(&self) => self.icon_name.len > 0 ? self.icon_name : self.actor_name;

<* The Items ring's Bottle wedge: its name, and the icon it shows. *>
const String BOTTLE_WEDGE_LABEL = "Bottle";
const String BOTTLE_WEDGE_ICON_NAME = "Item_Bottle";

<* Every item, by section, in the order their wedges go round clockwise from the top (the bottles' wedge where the
   first bottle is). *>
const RadialEquipmentItem[*] RADIAL_EQUIPMENT_ITEMS = {
	// EQUIPMENT
	{ .label = "Deku Shield", .actor_name = "Weapon_Shield_Deku", .target = SHIELD_SLOT, .section = EQUIPMENT, .ages = CHILD_ONLY, .save_flags = "IsGet.Weapon_Shield_Deku" },
	{ .label = "Hylian Shield", .actor_name = "Weapon_Shield_Hylian", .target = SHIELD_SLOT, .section = EQUIPMENT, .ages = BOTH_AGES, .save_flags = "IsGet.Weapon_Shield_Hylian" },
	{ .label = "Kokiri Sword", .actor_name = "Weapon_Sword_Kokiri", .target = WEAPON_SLOT, .section = EQUIPMENT, .ages = CHILD_ONLY, .save_flags = "IsGet.Weapon_Sword_Kokiri" },
	{ .label = "Master Sword", .actor_name = "Weapon_Sword_Master", .target = WEAPON_SLOT, .section = EQUIPMENT, .ages = ADULT_ONLY, .save_flags = "IsGet.Weapon_Sword_Master" },
	{ .label = "Biggoron's Sword", .actor_name = "Weapon_Sword_Biggoron", .target = WEAPON_SLOT, .section = EQUIPMENT, .ages = ADULT_ONLY, .save_flags = "IsGet.Weapon_Sword_Biggoron" },
	{ .label = "Giant's Knife", .actor_name = "Weapon_Sword_Giant", .target = WEAPON_SLOT, .section = EQUIPMENT, .ages = ADULT_ONLY, .save_flags = "IsGet.Weapon_Sword_Giant", .replaced_by_save_flags = "IsGet.Weapon_Sword_Biggoron" },
	{ .label = "Mirror Shield", .actor_name = "Weapon_Shield_Mirror", .target = SHIELD_SLOT, .section = EQUIPMENT, .ages = ADULT_ONLY, .save_flags = "IsGet.Weapon_Shield_Mirror" },
	{ .label = "Kokiri Tunic", .actor_name = "Armor_Adult_Normal", .target = TUNIC_SLOT, .section = EQUIPMENT, .ages = BOTH_AGES, .save_flags = "IsGet.Armor_Adult_Normal" },
	{ .label = "Goron Tunic", .actor_name = "Armor_Adult_Goron", .target = TUNIC_SLOT, .section = EQUIPMENT, .ages = ADULT_ONLY, .save_flags = "IsGet.Armor_Adult_Goron" },
	{ .label = "Zora Tunic", .actor_name = "Armor_Adult_Zora", .target = TUNIC_SLOT, .section = EQUIPMENT, .ages = ADULT_ONLY, .save_flags = "IsGet.Armor_Adult_Zora" },
	{ .label = "Iron Boots", .actor_name = "Armor_Adult_HeavyBoot", .target = BOOTS_SLOT, .section = EQUIPMENT, .ages = ADULT_ONLY, .save_flags = "IsGet.Armor_Adult_HeavyBoot" },
	{ .label = "Hover Boots", .actor_name = "Armor_Adult_HoverBoot", .target = BOOTS_SLOT, .section = EQUIPMENT, .ages = ADULT_ONLY, .save_flags = "IsGet.Armor_Adult_HoverBoot" },
	{ .label = "Lens of Truth", .actor_name = "Armor_GlassTruth", .target = ACCESSORY_SLOT, .section = EQUIPMENT, .ages = BOTH_AGES, .save_flags = "IsGet.Armor_GlassTruth" },
	// the mask slot: Link holds one mask at a time, so one of these shows
	{ .label = "Keaton Mask", .actor_name = "Armor_Child_Mask_Keaton", .target = ACCESSORY_SLOT, .section = EQUIPMENT, .ages = CHILD_ONLY, .save_flags = "PouchData.Armor_Child_Mask_Keaton.StockNum" },
	{ .label = "Skull Mask", .actor_name = "Armor_Child_Mask_Skull", .target = ACCESSORY_SLOT, .section = EQUIPMENT, .ages = CHILD_ONLY, .save_flags = "PouchData.Armor_Child_Mask_Skull.StockNum" },
	{ .label = "Spooky Mask", .actor_name = "Armor_Child_Mask_Spooky", .target = ACCESSORY_SLOT, .section = EQUIPMENT, .ages = CHILD_ONLY, .save_flags = "PouchData.Armor_Child_Mask_Spooky.StockNum" },
	{ .label = "Bunny Hood", .actor_name = "Armor_Child_Mask_Bunny", .target = ACCESSORY_SLOT, .section = EQUIPMENT, .ages = BOTH_AGES, .save_flags = "PouchData.Armor_Child_Mask_Bunny.StockNum" },
	{ .label = "Goron Mask", .actor_name = "Armor_Child_Mask_Goron", .target = ACCESSORY_SLOT, .section = EQUIPMENT, .ages = CHILD_ONLY, .save_flags = "PouchData.Armor_Child_Mask_Goron.StockNum" },
	{ .label = "Zora Mask", .actor_name = "Armor_Child_Mask_Zora", .target = ACCESSORY_SLOT, .section = EQUIPMENT, .ages = CHILD_ONLY, .save_flags = "PouchData.Armor_Child_Mask_Zora.StockNum" },
	{ .label = "Gerudo Mask", .actor_name = "Armor_Child_Mask_Gerudo", .target = ACCESSORY_SLOT, .section = EQUIPMENT, .ages = CHILD_ONLY, .save_flags = "PouchData.Armor_Child_Mask_Gerudo.StockNum" },
	{ .label = "Mask of Truth", .actor_name = "Armor_Child_Mask_Truth", .target = ACCESSORY_SLOT, .section = EQUIPMENT, .ages = CHILD_ONLY, .save_flags = "PouchData.Armor_Child_Mask_Truth.StockNum" },
	// ITEMS
	{ .label = "Slingshot", .actor_name = "Weapon_Range_SlingShot", .target = QUICK_SELECT, .section = ITEMS, .ages = CHILD_ONLY, .save_flags = "IsGet.Weapon_Range_SlingShot" },
	{ .label = "Bombs", .actor_name = "Item_Bomb", .target = QUICK_SELECT, .section = ITEMS, .ages = BOTH_AGES, .save_flags = "IsGet.Item_BombBag_Small|IsGet.Item_BombBag_Medium|IsGet.Item_BombBag_Large" },
	{ .label = "Boomerang", .actor_name = "Item_Boomerang", .target = QUICK_SELECT, .section = ITEMS, .ages = CHILD_ONLY, .save_flags = "IsGet.Item_Boomerang" },
	{ .label = "Bombchus", .actor_name = "Item_Bombchu", .target = QUICK_SELECT, .section = ITEMS, .ages = BOTH_AGES, .save_flags = "IsGet.Item_Bombchu|IsGet.Item_BombchuBundle_Small|IsGet.Item_BombchuBundle_Medium|IsGet.Item_BombchuBundle_Large" },
	// the Bottle wedge's nested ring: the game's five bottle slots
	{ .label = "Bottle 1", .actor_name = "BottleA", .target = QUICK_SELECT, .section = ITEMS, .ages = BOTH_AGES, .save_flags = "PlayerStatus.AssignableItem.BottleInfo.BottleA.IsValid", .in_bottle_ring = true, .icon_name = BOTTLE_WEDGE_ICON_NAME },
	{ .label = "Bottle 2", .actor_name = "BottleB", .target = QUICK_SELECT, .section = ITEMS, .ages = BOTH_AGES, .save_flags = "PlayerStatus.AssignableItem.BottleInfo.BottleB.IsValid", .in_bottle_ring = true, .icon_name = BOTTLE_WEDGE_ICON_NAME },
	{ .label = "Bottle 3", .actor_name = "BottleC", .target = QUICK_SELECT, .section = ITEMS, .ages = BOTH_AGES, .save_flags = "PlayerStatus.AssignableItem.BottleInfo.BottleC.IsValid", .in_bottle_ring = true, .icon_name = BOTTLE_WEDGE_ICON_NAME },
	{ .label = "Bottle 4", .actor_name = "BottleD", .target = QUICK_SELECT, .section = ITEMS, .ages = BOTH_AGES, .save_flags = "PlayerStatus.AssignableItem.BottleInfo.BottleD.IsValid", .in_bottle_ring = true, .icon_name = BOTTLE_WEDGE_ICON_NAME },
	{ .label = "Bottle 5", .actor_name = "BottleE", .target = QUICK_SELECT, .section = ITEMS, .ages = BOTH_AGES, .save_flags = "PlayerStatus.AssignableItem.BottleInfo.BottleE.IsValid", .in_bottle_ring = true, .icon_name = BOTTLE_WEDGE_ICON_NAME },
	{ .label = "Hookshot", .actor_name = "Item_Hookshot", .target = QUICK_SELECT, .section = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Hookshot", .replaced_by_save_flags = "IsGet.Item_Longshot" },
	{ .label = "Longshot", .actor_name = "Item_Longshot", .target = QUICK_SELECT, .section = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Longshot" },
	{ .label = "Fairy Bow", .actor_name = "Weapon_Range_Bow", .target = QUICK_SELECT, .section = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Weapon_Range_Bow" },
	{ .label = "Fire Arrows", .actor_name = "Item_Arrow_Fire", .target = QUICK_SELECT, .section = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Arrow_Fire", .also_needs_save_flags = "IsGet.Weapon_Range_Bow" },
	{ .label = "Ice Arrows", .actor_name = "Item_Arrow_Ice", .target = QUICK_SELECT, .section = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Arrow_Ice", .also_needs_save_flags = "IsGet.Weapon_Range_Bow" },
	{ .label = "Light Arrows", .actor_name = "Item_Arrow_Light", .target = QUICK_SELECT, .section = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Arrow_Light", .also_needs_save_flags = "IsGet.Weapon_Range_Bow" },
	{ .label = "Megaton Hammer", .actor_name = "Item_Hammer", .target = QUICK_SELECT, .section = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Hammer" },
	{ .label = "Farore's Wind", .actor_name = "Item_FaroreWind", .target = QUICK_SELECT, .section = ITEMS, .ages = BOTH_AGES, .save_flags = "IsGet.Item_FaroreWind" },
	{ .label = "Din's Fire", .actor_name = "Item_DinFire", .target = QUICK_SELECT, .section = ITEMS, .ages = BOTH_AGES, .save_flags = "IsGet.Item_DinFire" },
	{ .label = "Nayru's Love", .actor_name = "Item_NayruLove", .target = QUICK_SELECT, .section = ITEMS, .ages = BOTH_AGES, .save_flags = "IsGet.Item_NayruLove" },
};
const usz RADIAL_EQUIPMENT_ITEM_COUNT = RADIAL_EQUIPMENT_ITEMS.len;

<* The game's five bottle slots, by the names the game and Longshot give them. *>
const String[*] BOTTLE_SLOT_NAMES = { "BottleA", "BottleB", "BottleC", "BottleD", "BottleE" };
const usz BOTTLE_SLOT_COUNT = BOTTLE_SLOT_NAMES.len;

<*
 What a bottle holds: the game's name of it (the values of the save's Enum ...BottleInfo.Bottle<A-E>.BottleItem), what
 the overlay calls it, and the icon cache's icon for it. UNKNOWN: not read (no save read yet, or a save without it).
*>
enum BottleContents : char (String save_name, String label, String icon_name)
{
	UNKNOWN { "", "contents not known yet", "Item_Bottle" },
	EMPTY { "Empty", "empty", "Item_Bottle" },
	RED_POTION { "RedPotion", "Red Potion", "Item_Bottle_RedPotion" },
	GREEN_POTION { "GreenPotion", "Green Potion", "Item_Bottle_GreenPotion" },
	BLUE_POTION { "BluePotion", "Blue Potion", "Item_Bottle_BluePotion" },
	BLUE_FIRE { "BlueFire", "Blue Fire", "Item_Bottle_BlueFire" },
	FISH { "Fish", "Fish", "Item_Bottle_Fish" },
	RUTOS_LETTER { "Letter", "Ruto's Letter", "Item_Bottle_Letter" },
	BIG_POE { "BigPoe", "Big Poe", "Item_Bottle_BigPoe" },
	POE { "Poe", "Poe", "Item_Bottle_Poe" },
	BUG { "Bug", "Bug", "Item_Bottle_Bug" },
	FAIRY { "Fairy", "Fairy", "Item_Bottle_Fairy" },
	// a full bottle of Lon Lon Milk (two drinks): the icon cache has one Milk icon for it
	MILK { "MaxMilk", "Lon Lon Milk", "Item_Bottle_Milk" },
	HALF_MILK { "HalfMilk", "Half Milk", "Item_Bottle_HalfMilk" },
}

<* The save's Enum flag of what bottle slot `slot` (0 to 4: BottleA to BottleE) holds. In scratch memory. *>
fn String bottle_contents_flag_name(usz slot)
	=> string::tformat("PlayerStatus.AssignableItem.BottleInfo.%s.BottleItem", BOTTLE_SLOT_NAMES[slot]);

<*
 Which items the player has: `has_item[i]` is RADIAL_EQUIPMENT_ITEMS[i]'s switch ("hasLensOfTruth", "hasHoverBoots",
 ...). All false at first (a zeroed value), so nothing shows until a save says so. And what each bottle slot holds
 (UNKNOWN at first).
*>
struct RadialOwnedItems
{
	bool[RADIAL_EQUIPMENT_ITEM_COUNT] has_item;
	BottleContents[BOTTLE_SLOT_COUNT] bottle_contents;
}

<* The bottle slot (0 to 4) of bottle item `self`; NOT_FOUND for an item that isn't a bottle. *>
fn usz? RadialEquipmentItem.bottle_slot(&self)
{
	if (!self.in_bottle_ring) return NOT_FOUND~;
	foreach (usz slot, slot_name : BOTTLE_SLOT_NAMES) if (slot_name == self.actor_name) return slot;
	return NOT_FOUND~;
}

<* Can Link use `rule`'s items at `age`? An unknown age allows every item (better too many wedges than none). *>
fn bool AgeRule.allows(self, LinkAge age)
{
	switch (self)
	{
		case BOTH_AGES: return true;
		case CHILD_ONLY: return age != ADULT;
		case ADULT_ONLY: return age != CHILD;
	}
}

<* Answers whether a save holds flag `flag_name` (a Bool "IsGet.Item_Hookshot" set, or a count "PouchData.<actor>.StockNum"
   above 0); `source` is the save it reads. *>
alias SaveFlagLookup = fn bool(void* source, String flag_name);

<* Does `lookup` find any of `flags` ("|" between them) set? "" never matches. *>
fn bool any_flag_set(String flags, SaveFlagLookup lookup, void* source) @local
{
	String remaining_flags = flags;
	while (remaining_flags.len > 0)
	{
		sz? separator = remaining_flags.index_of_char('|');
		String flag_name = remaining_flags;
		if (try separator)
		{
			flag_name = remaining_flags[:separator];
			remaining_flags = remaining_flags[separator + 1..];
		}
		else
		{
			remaining_flags = "";
		}
		if (lookup(source, flag_name)) return true;
	}
	return false;
}

<* Each item's `has_item` switch from the flags `lookup` finds in `source`. *>
fn RadialOwnedItems owned_items_from(SaveFlagLookup lookup, void* source)
{
	RadialOwnedItems owned;
	foreach (usz item_index, item : RADIAL_EQUIPMENT_ITEMS)
	{
		if (!any_flag_set(item.save_flags, lookup, source)) continue;
		if (item.also_needs_save_flags.len > 0 && !any_flag_set(item.also_needs_save_flags, lookup, source)) continue;
		if (any_flag_set(item.replaced_by_save_flags, lookup, source)) continue;
		owned.has_item[item_index] = true;
	}
	return owned;
}

<* A count flag ("PouchData.<actor>.StockNum") counts when above 0, as the tracker reads counts; any other is a Bool. *>
fn bool game_save_has_flag(void* save, String flag_name) @local
{
	GameSave* game_save = save;
	if (flag_name.ends_with(".StockNum")) return (game_save.number(flag_name) ?? 0) > 0;
	return game_save.flag(flag_name);
}

<* The items `save` (a save the game wrote) says the player has. *>
fn RadialOwnedItems owned_items_of_save(GameSave* save) => @pool()
{
	RadialOwnedItems owned = owned_items_from(&game_save_has_flag, save);
	for (usz slot = 0; slot < BOTTLE_SLOT_COUNT; slot++)
	{
		String flag_name = bottle_contents_flag_name(slot);
		foreach (contents : BottleContents::values)
		{
			if (contents != UNKNOWN && save.enum_is(flag_name, contents.save_name)) owned.bottle_contents[slot] = contents;
		}
	}
	return owned;
}

fn bool flag_names_hold(void* held_flags, String flag_name) @local
{
	foreach (held : *(String[]*)held_flags) if (held == flag_name) return true;
	return false;
}

<* The items a save holding exactly the flags `held_flags` would say the player has (the overlay testbed's; a count
   flag named there counts as 1). A bottle's contents are named as "<its Enum flag>=<the value's name>"
   ("PlayerStatus.AssignableItem.BottleInfo.BottleA.BottleItem=Fairy"). *>
fn RadialOwnedItems owned_items_of_flag_names(String[] held_flags) => @pool()
{
	RadialOwnedItems owned = owned_items_from(&flag_names_hold, &held_flags);
	for (usz slot = 0; slot < BOTTLE_SLOT_COUNT; slot++)
	{
		foreach (contents : BottleContents::values)
		{
			if (contents == UNKNOWN) continue;
			String held_name = string::tformat("%s=%s", bottle_contents_flag_name(slot), contents.save_name);
			foreach (held : held_flags) if (held == held_name) owned.bottle_contents[slot] = contents;
		}
	}
	return owned;
}

<* The first of item `item`'s save flags ("IsGet.Item_Hookshot"): the one flag that gives it alone. *>
fn String RadialEquipmentItem.first_save_flag(&self)
{
	sz? separator = self.save_flags.index_of_char('|');
	if (try separator) return self.save_flags[:separator];
	return self.save_flags;
}

<*
 The items section `section` shows now: the player has it, and Link can use it at `age`. Their indexes into
 RADIAL_EQUIPMENT_ITEMS are written into `out` in wedge order (the bottles among them, which the view gathers under
 the Bottle wedge); returns how many.
*>
fn usz items_to_show(RadialSection section, LinkAge age, RadialOwnedItems* owned, usz[] out)
{
	usz count = 0;
	foreach (usz item_index, item : RADIAL_EQUIPMENT_ITEMS)
	{
		if (count >= out.len) break;
		if (item.section != section) continue;
		if (!item.ages.allows(age)) continue;
		if (!owned.has_item[item_index]) continue;
		out[count++] = item_index;
	}
	return count;
}

<*
 Of a ring's `wedge_count` wedges, whose middles are at `first_middle_angle` + `step` * i (radians, as egui's
 RadialMenuRing lays them out), the one whose middle is nearest `angle`. When the controller opens a section, the
 highlight moves to the wedge of its new ring facing the section (an outer ring is centred on its section), so the
 choice stays on the side that was opened. 0 for an empty ring.
*>
fn usz wedge_nearest_angle(usz wedge_count, float first_middle_angle, float step, float angle)
{
	float full_turn = (float)math::PI * 2.0f;
	usz nearest = 0;
	float nearest_distance = float::inf;
	for (usz wedge = 0; wedge < wedge_count; wedge++)
	{
		float difference = first_middle_angle + step * (float)wedge - angle;
		difference -= full_turn * math::floor(difference / full_turn + 0.5f);
		float distance = math::abs(difference);
		if (distance < nearest_distance - 1e-4f)
		{
			nearest_distance = distance;
			nearest = wedge;
		}
	}
	return nearest;
}
