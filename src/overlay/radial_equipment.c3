<*
 The equipment radial menu's items (experimental, off by default: the overlay's "Equipment radial menu" setting, which
 only Longshot offers: equipping goes through Longshot's ModAPI). Holding a button combo in game opens a ring of the
 items Link has and can use at his age; choosing one asks Longshot's ModAPI to equip it (src/overlay/equip_bridge.c3:
 through the companion Longshot mod Install to game adds).

 Two menus:
   GEAR  (Left Trigger + D-pad Up by default): the Lens of Truth, the masks, and as adult the Iron and Hover Boots and
         the Goron and Zora Tunics (the game puts boots only on adult Link). The remake's D-pad Up slot ("accessory")
         holds the Lens and the masks.
   ITEMS (Left Trigger + D-pad Down by default): Link's regular items. Child: Deku Stick, Deku Nuts, Slingshot,
         Boomerang, Magic Beans. Adult: Hookshot or Longshot, the Fairy Bow and its Fire, Ice and Light Arrows, the
         Megaton Hammer. Both ages: Bombs, Bombchus, Din's Fire, Farore's Wind.
         (The Lens of Truth is gear only: it goes on D-pad Up, as the masks.)

 Has it: each item has a `has_item` switch (RadialOwnedItems), false until the save says the player has it, so a new
 game's menus are empty and each item joins its ring once the save holds one of its IsGet flags. The masks go by what
 Link holds now instead (PouchData.<mask>.StockNum above 0): the mask quest lends one mask at a time, and a mask sold
 back keeps its IsGet flag, so the ring shows the mask he has borrowed and changes with it. The overlay reads the
 seed's newest save (gamesave::SaveWatcher) and recomputes the switches from it (`owned_items_of_save`); the overlay
 testbed hands its own flags instead (`owned_items_of_flag_names`). Only the save counts: not the tracker's clicks.

 Each item names the game's actor (`actor_name`), which is what Longshot's ModAPI takes (items.selectNativeItem for the
 Quick Select item, items.setEquipment for an equipment slot). This module is pure data and rules: no game, no window.
*>
module goggles::overlay::radial_equipment;
import goggles::platform::gamesave;

<* Which of the two menus. *>
enum RadialMenuKind : char
{
	<* the Lens of Truth, masks, boots and tunics *>
	GEAR,
	<* Link's regular items *>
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
   items.setEquipment (Longshot's EquipmentSlot names: "accessory", "boots", "tunic"). *>
enum EquipTarget : char
{
	QUICK_SELECT,
	ACCESSORY_SLOT,
	BOOTS_SLOT,
	TUNIC_SLOT,
}

<* The ModAPI's name of an equipment slot ("" for the Quick Select item, which has no slot). *>
fn String EquipTarget.slot_name(self)
{
	switch (self)
	{
		case QUICK_SELECT: return "";
		case ACCESSORY_SLOT: return "accessory";
		case BOOTS_SLOT: return "boots";
		case TUNIC_SLOT: return "tunic";
	}
}

<* One item of a radial menu. *>
struct RadialEquipmentItem
{
	<* its name (the overlay's log, the tests; the ring shows only its icon) *>
	String label;
	<* the game's actor name: what the ModAPI equips, and the item icon's name in the icon cache *>
	String actor_name;
	EquipTarget target;
	RadialMenuKind menu;
	AgeRule ages;
	<* the save's flags that mean the player has it, "|" between alternatives (any one of them): Bool flags
	   ("IsGet.Item_Hookshot"), or an Int count that must be above 0 ("PouchData.Armor_Child_Mask_Keaton.StockNum") *>
	String save_flags;
	<* flags it also needs ("" for none): an arrow needs the Bow *>
	String also_needs_save_flags;
	<* flags that hide it ("" for none): the Hookshot, once the Longshot has replaced it *>
	String replaced_by_save_flags;
}

<* Every item of both menus, in the order their wedges go round clockwise from the top. *>
const RadialEquipmentItem[*] RADIAL_EQUIPMENT_ITEMS = {
	// GEAR: D-pad Up's accessory slot (the Lens and the masks), then the boots, then the adult tunics
	{ .label = "Lens of Truth", .actor_name = "Armor_GlassTruth", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .save_flags = "IsGet.Armor_GlassTruth" },
	{ .label = "Keaton Mask", .actor_name = "Armor_Child_Mask_Keaton", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .save_flags = "PouchData.Armor_Child_Mask_Keaton.StockNum" },
	{ .label = "Skull Mask", .actor_name = "Armor_Child_Mask_Skull", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .save_flags = "PouchData.Armor_Child_Mask_Skull.StockNum" },
	{ .label = "Spooky Mask", .actor_name = "Armor_Child_Mask_Spooky", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .save_flags = "PouchData.Armor_Child_Mask_Spooky.StockNum" },
	{ .label = "Bunny Hood", .actor_name = "Armor_Child_Mask_Bunny", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .save_flags = "PouchData.Armor_Child_Mask_Bunny.StockNum" },
	{ .label = "Goron Mask", .actor_name = "Armor_Child_Mask_Goron", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .save_flags = "PouchData.Armor_Child_Mask_Goron.StockNum" },
	{ .label = "Zora Mask", .actor_name = "Armor_Child_Mask_Zora", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .save_flags = "PouchData.Armor_Child_Mask_Zora.StockNum" },
	{ .label = "Gerudo Mask", .actor_name = "Armor_Child_Mask_Gerudo", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .save_flags = "PouchData.Armor_Child_Mask_Gerudo.StockNum" },
	{ .label = "Mask of Truth", .actor_name = "Armor_Child_Mask_Truth", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .save_flags = "PouchData.Armor_Child_Mask_Truth.StockNum" },
	{ .label = "Iron Boots", .actor_name = "Armor_Adult_HeavyBoot", .target = BOOTS_SLOT, .menu = GEAR, .ages = ADULT_ONLY, .save_flags = "IsGet.Armor_Adult_HeavyBoot" },
	{ .label = "Hover Boots", .actor_name = "Armor_Adult_HoverBoot", .target = BOOTS_SLOT, .menu = GEAR, .ages = ADULT_ONLY, .save_flags = "IsGet.Armor_Adult_HoverBoot" },
	{ .label = "Goron Tunic", .actor_name = "Armor_Adult_Goron", .target = TUNIC_SLOT, .menu = GEAR, .ages = ADULT_ONLY, .save_flags = "IsGet.Armor_Adult_Goron" },
	{ .label = "Zora Tunic", .actor_name = "Armor_Adult_Zora", .target = TUNIC_SLOT, .menu = GEAR, .ages = ADULT_ONLY, .save_flags = "IsGet.Armor_Adult_Zora" },
	// ITEMS: child's, then adult's, then both ages'
	{ .label = "Deku Stick", .actor_name = "Item_DekuStick", .target = QUICK_SELECT, .menu = ITEMS, .ages = CHILD_ONLY, .save_flags = "IsGet.Item_DekuStick|IsGet.Item_DekuStickBundle_Small|IsGet.Item_StickBag_Small|IsGet.Item_StickBag_Medium|IsGet.Item_StickBag_Large" },
	{ .label = "Deku Nuts", .actor_name = "Item_DekuNut", .target = QUICK_SELECT, .menu = ITEMS, .ages = CHILD_ONLY, .save_flags = "IsGet.Item_DekuNut|IsGet.Item_NutBag_Small|IsGet.Item_NutBag_Medium|IsGet.Item_NutBag_Large" },
	{ .label = "Slingshot", .actor_name = "Weapon_Range_SlingShot", .target = QUICK_SELECT, .menu = ITEMS, .ages = CHILD_ONLY, .save_flags = "IsGet.Weapon_Range_SlingShot" },
	{ .label = "Boomerang", .actor_name = "Item_Boomerang", .target = QUICK_SELECT, .menu = ITEMS, .ages = CHILD_ONLY, .save_flags = "IsGet.Item_Boomerang" },
	{ .label = "Magic Beans", .actor_name = "Item_MagicBean", .target = QUICK_SELECT, .menu = ITEMS, .ages = CHILD_ONLY, .save_flags = "IsGet.Item_MagicBean" },
	{ .label = "Hookshot", .actor_name = "Item_Hookshot", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Hookshot", .replaced_by_save_flags = "IsGet.Item_Longshot" },
	{ .label = "Longshot", .actor_name = "Item_Longshot", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Longshot" },
	{ .label = "Fairy Bow", .actor_name = "Weapon_Range_Bow", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Weapon_Range_Bow" },
	{ .label = "Fire Arrows", .actor_name = "Item_Arrow_Fire", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Arrow_Fire", .also_needs_save_flags = "IsGet.Weapon_Range_Bow" },
	{ .label = "Ice Arrows", .actor_name = "Item_Arrow_Ice", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Arrow_Ice", .also_needs_save_flags = "IsGet.Weapon_Range_Bow" },
	{ .label = "Light Arrows", .actor_name = "Item_Arrow_Light", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Arrow_Light", .also_needs_save_flags = "IsGet.Weapon_Range_Bow" },
	{ .label = "Megaton Hammer", .actor_name = "Item_Hammer", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .save_flags = "IsGet.Item_Hammer" },
	{ .label = "Bombs", .actor_name = "Item_Bomb", .target = QUICK_SELECT, .menu = ITEMS, .ages = BOTH_AGES, .save_flags = "IsGet.Item_BombBag_Small|IsGet.Item_BombBag_Medium|IsGet.Item_BombBag_Large" },
	{ .label = "Bombchus", .actor_name = "Item_Bombchu", .target = QUICK_SELECT, .menu = ITEMS, .ages = BOTH_AGES, .save_flags = "IsGet.Item_Bombchu|IsGet.Item_BombchuBundle_Small|IsGet.Item_BombchuBundle_Medium|IsGet.Item_BombchuBundle_Large" },
	{ .label = "Din's Fire", .actor_name = "Item_DinFire", .target = QUICK_SELECT, .menu = ITEMS, .ages = BOTH_AGES, .save_flags = "IsGet.Item_DinFire" },
	{ .label = "Farore's Wind", .actor_name = "Item_FaroreWind", .target = QUICK_SELECT, .menu = ITEMS, .ages = BOTH_AGES, .save_flags = "IsGet.Item_FaroreWind" },
};
const usz RADIAL_EQUIPMENT_ITEM_COUNT = RADIAL_EQUIPMENT_ITEMS.len;

<*
 Which items the player has: `has_item[i]` is RADIAL_EQUIPMENT_ITEMS[i]'s switch ("hasLensOfTruth", "hasHoverBoots",
 ...). All false at first (a zeroed value), so nothing shows until a save says so.
*>
struct RadialOwnedItems
{
	bool[RADIAL_EQUIPMENT_ITEM_COUNT] has_item;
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
fn RadialOwnedItems owned_items_of_save(GameSave* save) => owned_items_from(&game_save_has_flag, save);

fn bool flag_names_hold(void* held_flags, String flag_name) @local
{
	foreach (held : *(String[]*)held_flags) if (held == flag_name) return true;
	return false;
}

<* The items a save holding exactly the flags `held_flags` would say the player has (the overlay testbed's; a count
   flag named there counts as 1). *>
fn RadialOwnedItems owned_items_of_flag_names(String[] held_flags) => owned_items_from(&flag_names_hold, &held_flags);

<* The first of item `item`'s save flags ("IsGet.Item_Hookshot"): the one flag that gives it alone. *>
fn String RadialEquipmentItem.first_save_flag(&self)
{
	sz? separator = self.save_flags.index_of_char('|');
	if (try separator) return self.save_flags[:separator];
	return self.save_flags;
}

<*
 The items menu `menu` shows now: the player has it, and Link can use it at `age`. Their indexes into
 RADIAL_EQUIPMENT_ITEMS are written into `out` in wedge order; returns how many.
*>
fn usz items_to_show(RadialMenuKind menu, LinkAge age, RadialOwnedItems* owned, usz[] out)
{
	usz count = 0;
	foreach (usz item_index, item : RADIAL_EQUIPMENT_ITEMS)
	{
		if (count >= out.len) break;
		if (item.menu != menu) continue;
		if (!item.ages.allows(age)) continue;
		if (!owned.has_item[item_index]) continue;
		out[count++] = item_index;
	}
	return count;
}
