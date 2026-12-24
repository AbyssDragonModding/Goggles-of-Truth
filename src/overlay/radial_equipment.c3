<*
 The equipment radial menu's items (experimental, off by default: the overlay's "Equipment radial menu" setting).
 Holding a button combo in game opens a ring of the items Link owns and can use at his age; choosing one asks
 Longshot's ModAPI to equip it (src/overlay/equip_bridge.c3; not connected yet, see there).

 Two menus:
   GEAR  (Left Trigger + D-pad Up by default): the Lens of Truth, the masks, the Iron and Hover Boots, and as adult the
         Goron and Zora Tunics. The remake's D-pad Up slot ("accessory") holds the Lens and the masks.
   ITEMS (Left Trigger + D-pad Down by default): Link's regular items. Child: Deku Stick, Deku Nuts, Slingshot,
         Boomerang, Magic Beans. Adult: Hookshot or Longshot, the Fairy Bow and its Fire, Ice and Light Arrows, the
         Megaton Hammer. Both ages: Bombs, Bombchus, Lens of Truth, Din's Fire, Farore's Wind.

 Owned: an item the tracker follows is owned when its tracker entry has reached the item's level (the tracker counts
 the player's own clicks and, with Track save on, what the save holds). Deku Sticks, Deku Nuts, Magic Beans and
 Bombchus have no tracker entry: they are owned when the last save read (Track save) has one of their IsGet flags.

 Each item names the game's actor (`actor_name`), which is what Longshot's ModAPI takes (items.selectNativeItem for the
 Quick Select item, items.setEquipment for an equipment slot). This module is pure data and rules: no game, no window.
*>
module goggles::overlay::radial_equipment;
import goggles::core::seedchecklist;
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
	<* what the wedge says *>
	String label;
	<* the game's actor name: what the ModAPI equips, and the item icon's name in the icon cache *>
	String actor_name;
	EquipTarget target;
	RadialMenuKind menu;
	AgeRule ages;
	<* the tracker entry that says it is owned ("" when the tracker doesn't follow it) *>
	String tracker_entry_id;
	<* that entry's lowest level that means this item (1: its first tier) *>
	char tracker_min_level;
	<* and its highest (0: none): the Hookshot is level 1 only, level 2 is the Longshot *>
	char tracker_max_level;
	<* a second tracker entry it also needs ("" for none): an arrow needs the Bow *>
	String also_needs_tracker_entry_id;
	<* items the tracker doesn't follow: the save's Bool flags that mean it is owned, "|" between alternatives *>
	String save_flags;
}

<* Every item of both menus, in the order their wedges go round clockwise from the top. At most 64 (a bit mask holds
   which are owned from the save). *>
const RadialEquipmentItem[*] RADIAL_EQUIPMENT_ITEMS = {
	// GEAR: D-pad Up's accessory slot (the Lens and the masks), then the boots, then the adult tunics
	{ .label = "Lens of Truth", .actor_name = "Armor_GlassTruth", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "lens_of_truth", .tracker_min_level = 1 },
	{ .label = "Keaton Mask", .actor_name = "Armor_Child_Mask_Keaton", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "keaton_mask", .tracker_min_level = 1 },
	{ .label = "Skull Mask", .actor_name = "Armor_Child_Mask_Skull", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "skull_mask", .tracker_min_level = 1 },
	{ .label = "Spooky Mask", .actor_name = "Armor_Child_Mask_Spooky", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "spooky_mask", .tracker_min_level = 1 },
	{ .label = "Bunny Hood", .actor_name = "Armor_Child_Mask_Bunny", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "bunny_hood", .tracker_min_level = 1 },
	{ .label = "Goron Mask", .actor_name = "Armor_Child_Mask_Goron", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "goron_mask", .tracker_min_level = 1 },
	{ .label = "Zora Mask", .actor_name = "Armor_Child_Mask_Zora", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "zora_mask", .tracker_min_level = 1 },
	{ .label = "Gerudo Mask", .actor_name = "Armor_Child_Mask_Gerudo", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "gerudo_mask", .tracker_min_level = 1 },
	{ .label = "Mask of Truth", .actor_name = "Armor_Child_Mask_Truth", .target = ACCESSORY_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "mask_of_truth", .tracker_min_level = 1 },
	{ .label = "Iron Boots", .actor_name = "Armor_Adult_HeavyBoot", .target = BOOTS_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "iron_boots", .tracker_min_level = 1 },
	{ .label = "Hover Boots", .actor_name = "Armor_Adult_HoverBoot", .target = BOOTS_SLOT, .menu = GEAR, .ages = BOTH_AGES, .tracker_entry_id = "hover_boots", .tracker_min_level = 1 },
	{ .label = "Goron Tunic", .actor_name = "Armor_Adult_Goron", .target = TUNIC_SLOT, .menu = GEAR, .ages = ADULT_ONLY, .tracker_entry_id = "goron_tunic", .tracker_min_level = 1 },
	{ .label = "Zora Tunic", .actor_name = "Armor_Adult_Zora", .target = TUNIC_SLOT, .menu = GEAR, .ages = ADULT_ONLY, .tracker_entry_id = "zora_tunic", .tracker_min_level = 1 },
	// ITEMS: child's, then adult's, then both ages'
	{ .label = "Deku Stick", .actor_name = "Item_DekuStick", .target = QUICK_SELECT, .menu = ITEMS, .ages = CHILD_ONLY, .save_flags = "IsGet.Item_DekuStick|IsGet.Item_DekuStickBundle_Small|IsGet.Item_StickBag_Small|IsGet.Item_StickBag_Medium|IsGet.Item_StickBag_Large" },
	{ .label = "Deku Nuts", .actor_name = "Item_DekuNut", .target = QUICK_SELECT, .menu = ITEMS, .ages = CHILD_ONLY, .save_flags = "IsGet.Item_DekuNut|IsGet.Item_NutBag_Small|IsGet.Item_NutBag_Medium|IsGet.Item_NutBag_Large" },
	{ .label = "Slingshot", .actor_name = "Weapon_Range_SlingShot", .target = QUICK_SELECT, .menu = ITEMS, .ages = CHILD_ONLY, .tracker_entry_id = "slingshot", .tracker_min_level = 1 },
	{ .label = "Boomerang", .actor_name = "Item_Boomerang", .target = QUICK_SELECT, .menu = ITEMS, .ages = CHILD_ONLY, .tracker_entry_id = "boomerang", .tracker_min_level = 1 },
	{ .label = "Magic Beans", .actor_name = "Item_MagicBean", .target = QUICK_SELECT, .menu = ITEMS, .ages = CHILD_ONLY, .save_flags = "IsGet.Item_MagicBean" },
	{ .label = "Hookshot", .actor_name = "Item_Hookshot", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .tracker_entry_id = "hookshot", .tracker_min_level = 1, .tracker_max_level = 1 },
	{ .label = "Longshot", .actor_name = "Item_Longshot", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .tracker_entry_id = "hookshot", .tracker_min_level = 2 },
	{ .label = "Fairy Bow", .actor_name = "Weapon_Range_Bow", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .tracker_entry_id = "bow", .tracker_min_level = 1 },
	{ .label = "Fire Arrows", .actor_name = "Item_Arrow_Fire", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .tracker_entry_id = "fire_arrow", .tracker_min_level = 1, .also_needs_tracker_entry_id = "bow" },
	{ .label = "Ice Arrows", .actor_name = "Item_Arrow_Ice", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .tracker_entry_id = "ice_arrow", .tracker_min_level = 1, .also_needs_tracker_entry_id = "bow" },
	{ .label = "Light Arrows", .actor_name = "Item_Arrow_Light", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .tracker_entry_id = "light_arrow", .tracker_min_level = 1, .also_needs_tracker_entry_id = "bow" },
	{ .label = "Megaton Hammer", .actor_name = "Item_Hammer", .target = QUICK_SELECT, .menu = ITEMS, .ages = ADULT_ONLY, .tracker_entry_id = "megaton_hammer", .tracker_min_level = 1 },
	{ .label = "Bombs", .actor_name = "Item_Bomb", .target = QUICK_SELECT, .menu = ITEMS, .ages = BOTH_AGES, .tracker_entry_id = "bomb_bag", .tracker_min_level = 1 },
	{ .label = "Bombchus", .actor_name = "Item_Bombchu", .target = QUICK_SELECT, .menu = ITEMS, .ages = BOTH_AGES, .save_flags = "IsGet.Item_Bombchu|IsGet.Item_BombchuBundle_Small|IsGet.Item_BombchuBundle_Medium|IsGet.Item_BombchuBundle_Large" },
	{ .label = "Lens of Truth", .actor_name = "Armor_GlassTruth", .target = ACCESSORY_SLOT, .menu = ITEMS, .ages = BOTH_AGES, .tracker_entry_id = "lens_of_truth", .tracker_min_level = 1 },
	{ .label = "Din's Fire", .actor_name = "Item_DinFire", .target = QUICK_SELECT, .menu = ITEMS, .ages = BOTH_AGES, .tracker_entry_id = "dins_fire", .tracker_min_level = 1 },
	{ .label = "Farore's Wind", .actor_name = "Item_FaroreWind", .target = QUICK_SELECT, .menu = ITEMS, .ages = BOTH_AGES, .tracker_entry_id = "farores_wind", .tracker_min_level = 1 },
};
const usz RADIAL_EQUIPMENT_ITEM_COUNT = RADIAL_EQUIPMENT_ITEMS.len;
$assert RADIAL_EQUIPMENT_ITEM_COUNT <= 64;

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

<* Has tracker entry `entry_id` reached at least `min_level` (and at most `max_level`, 0 for no limit)? An id the
   tracker doesn't have never counts. *>
fn bool tracker_level_in_range(char[] tracker_levels, String entry_id, char min_level, char max_level) @local
{
	usz? entry_index = seedchecklist::tracker_entry_index(entry_id);
	if (catch entry_index) return false;
	if (entry_index >= tracker_levels.len) return false;
	char level = tracker_levels[entry_index];
	return level >= min_level && (max_level == 0 || level <= max_level);
}

<*
 Does the player own item `item_index` of RADIAL_EQUIPMENT_ITEMS? `tracker_levels` is the checklist's (one per
 seedchecklist::TRACKER_ENTRIES), `save_owned_mask` what the last save read said of the items the tracker doesn't
 follow (`save_owned_mask_of`).
*>
fn bool is_item_owned(usz item_index, char[] tracker_levels, ulong save_owned_mask)
{
	if (item_index >= RADIAL_EQUIPMENT_ITEM_COUNT) return false;
	RadialEquipmentItem* item = &RADIAL_EQUIPMENT_ITEMS[item_index];
	if (item.tracker_entry_id.len == 0) return (save_owned_mask >> item_index) & 1 != 0;
	if (!tracker_level_in_range(tracker_levels, item.tracker_entry_id, item.tracker_min_level, item.tracker_max_level)) return false;
	if (item.also_needs_tracker_entry_id.len > 0 && !tracker_level_in_range(tracker_levels, item.also_needs_tracker_entry_id, 1, 0)) return false;
	return true;
}

<* Which of the items the tracker doesn't follow `save` holds: bit `i` set for RADIAL_EQUIPMENT_ITEMS[i]. *>
fn ulong save_owned_mask_of(GameSave* save)
{
	ulong mask = 0;
	foreach (usz item_index, item : RADIAL_EQUIPMENT_ITEMS)
	{
		if (item.save_flags.len == 0) continue;
		String remaining_flags = item.save_flags;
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
			if (save.flag(flag_name))
			{
				mask |= 1UL << item_index;
				break;
			}
		}
	}
	return mask;
}

<*
 The items menu `menu` shows now: owned, and usable at `age`. Their indexes into RADIAL_EQUIPMENT_ITEMS are written
 into `out` in wedge order; returns how many.
*>
fn usz items_to_show(RadialMenuKind menu, LinkAge age, char[] tracker_levels, ulong save_owned_mask, usz[] out)
{
	usz count = 0;
	foreach (usz item_index, item : RADIAL_EQUIPMENT_ITEMS)
	{
		if (count >= out.len) break;
		if (item.menu != menu) continue;
		if (!item.ages.allows(age)) continue;
		if (!is_item_owned(item_index, tracker_levels, save_owned_mask)) continue;
		out[count++] = item_index;
	}
	return count;
}
