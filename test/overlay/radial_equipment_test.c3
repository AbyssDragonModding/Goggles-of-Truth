// Tests for the equipment radial menu (experimental): which items each of its two menus shows for Link's age and what
// the player owns (src/overlay/radial_equipment.c3), and the stub bridge to Longshot's ModAPI (equip_bridge.c3).
module goggles::tests::overlay::radial_equipment;
import goggles::overlay::radial_equipment, goggles::overlay::equip_bridge;
import goggles::core::seedchecklist;

<* Tracker levels with entry `id` at `level` (the others 0). *>
fn void set_tracker_level(char[] levels, String id, char level) @local
{
	levels[seedchecklist::tracker_entry_index(id)!!] = level;
}

<* The labels a menu shows, joined with ", " (in scratch memory), to compare in one line. *>
fn String shown_labels(RadialMenuKind menu, LinkAge age, char[] levels, ulong save_owned_mask) @local
{
	usz[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] shown;
	usz count = radial_equipment::items_to_show(menu, age, levels, save_owned_mask, &shown);
	DString joined;
	joined.init(tmem);
	foreach (position, item_index : shown[:count])
	{
		if (position > 0) joined.append(", ");
		joined.append(radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index].label);
	}
	return joined.str_view();
}

<* The mask of the save-only items (the ones the tracker doesn't follow) named in `labels`. *>
fn ulong save_mask_of(String[] labels) @local
{
	ulong mask = 0;
	foreach (usz item_index, item : radial_equipment::RADIAL_EQUIPMENT_ITEMS)
	{
		foreach (label : labels) if (item.label == label && item.save_flags.len > 0) mask |= 1UL << item_index;
	}
	return mask;
}

<* Every tracker entry an item names exists: a typo would hide the item for good. *>
fn void every_radial_item_names_a_real_tracker_entry_or_save_flags() @test
{
	foreach (item : radial_equipment::RADIAL_EQUIPMENT_ITEMS)
	{
		assert(item.actor_name.len > 0);
		if (item.tracker_entry_id.len > 0)
		{
			assert(@ok(seedchecklist::tracker_entry_index(item.tracker_entry_id)), "unknown tracker entry %s", item.tracker_entry_id);
			assert(item.tracker_min_level >= 1);
		}
		else
		{
			assert(item.save_flags.starts_with("IsGet."), "%s has neither a tracker entry nor save flags", item.label);
		}
		if (item.also_needs_tracker_entry_id.len > 0) assert(@ok(seedchecklist::tracker_entry_index(item.also_needs_tracker_entry_id)));
	}
}

fn void nothing_owned_shows_empty_menus() @test => @pool()
{
	char[seedchecklist::TRACKER_ENTRY_COUNT] levels;
	assert(shown_labels(GEAR, CHILD, &levels, 0) == "");
	assert(shown_labels(ITEMS, ADULT, &levels, 0) == "");
}

<* Everything owned: the gear menu for each age (the tunics only as adult). *>
fn void the_gear_menu_shows_the_lens_masks_boots_and_adult_tunics() @test => @pool()
{
	char[seedchecklist::TRACKER_ENTRY_COUNT] levels;
	foreach (id : (String[]){ "lens_of_truth", "keaton_mask", "bunny_hood", "mask_of_truth", "iron_boots", "hover_boots",
		"goron_tunic", "zora_tunic" }) set_tracker_level(&levels, id, 1);
	assert(shown_labels(GEAR, CHILD, &levels, 0) == "Lens of Truth, Keaton Mask, Bunny Hood, Mask of Truth, Iron Boots, Hover Boots");
	assert(shown_labels(GEAR, ADULT, &levels, 0)
		== "Lens of Truth, Keaton Mask, Bunny Hood, Mask of Truth, Iron Boots, Hover Boots, Goron Tunic, Zora Tunic");
	// only what is owned: no Hover Boots
	set_tracker_level(&levels, "hover_boots", 0);
	assert(!shown_labels(GEAR, ADULT, &levels, 0).contains("Hover Boots"));
}

<* Everything owned: the items menu filtered by age; an unknown age shows both ages' items. *>
fn void the_items_menu_shows_each_ages_own_items() @test => @pool()
{
	char[seedchecklist::TRACKER_ENTRY_COUNT] levels;
	foreach (id : (String[]){ "slingshot", "boomerang", "bow", "fire_arrow", "ice_arrow", "light_arrow", "megaton_hammer",
		"bomb_bag", "lens_of_truth", "dins_fire", "farores_wind" }) set_tracker_level(&levels, id, 1);
	set_tracker_level(&levels, "hookshot", 2);
	ulong save_owned = save_mask_of({ "Deku Stick", "Deku Nuts", "Magic Beans", "Bombchus" });
	assert(shown_labels(ITEMS, CHILD, &levels, save_owned)
		== "Deku Stick, Deku Nuts, Slingshot, Boomerang, Magic Beans, Bombs, Bombchus, Lens of Truth, Din's Fire, Farore's Wind");
	assert(shown_labels(ITEMS, ADULT, &levels, save_owned)
		== "Longshot, Fairy Bow, Fire Arrows, Ice Arrows, Light Arrows, Megaton Hammer, Bombs, Bombchus, Lens of Truth, Din's Fire, Farore's Wind");
	String both = shown_labels(ITEMS, UNKNOWN, &levels, save_owned);
	assert(both.contains("Slingshot") && both.contains("Megaton Hammer"));
}

fn void the_hookshot_becomes_the_longshot_and_arrows_need_the_bow() @test => @pool()
{
	char[seedchecklist::TRACKER_ENTRY_COUNT] levels;
	set_tracker_level(&levels, "hookshot", 1);
	set_tracker_level(&levels, "fire_arrow", 1);
	assert(shown_labels(ITEMS, ADULT, &levels, 0) == "Hookshot");
	set_tracker_level(&levels, "bow", 1);
	assert(shown_labels(ITEMS, ADULT, &levels, 0) == "Hookshot, Fairy Bow, Fire Arrows");
	set_tracker_level(&levels, "hookshot", 2);
	assert(shown_labels(ITEMS, ADULT, &levels, 0) == "Longshot, Fairy Bow, Fire Arrows");
}

<* Deku Sticks, Nuts, Beans and Bombchus come from the save only: the tracker doesn't follow them. *>
fn void items_the_tracker_doesnt_follow_come_from_the_save() @test => @pool()
{
	char[seedchecklist::TRACKER_ENTRY_COUNT] levels;
	assert(shown_labels(ITEMS, CHILD, &levels, save_mask_of({ "Bombchus" })) == "Bombchus");
	assert(shown_labels(ITEMS, ADULT, &levels, save_mask_of({ "Deku Stick" })) == "");
}

fn void the_stub_bridge_never_equips_and_keeps_the_request() @test => @pool()
{
	StubEquipBridge stub;
	EquipBridge bridge = &stub;
	assert(!bridge.is_connected());
	RadialEquipmentItem* hover_boots = &radial_equipment::RADIAL_EQUIPMENT_ITEMS[10];
	assert(hover_boots.label == "Hover Boots");
	assert(bridge.request_equip(hover_boots) == NOT_CONNECTED);
	assert(stub.request_count == 1 && stub.has_last_request && stub.last_request.actor_name == "Armor_Adult_HoverBoot");
	assert(equip_bridge::modapi_call_text(tmem, hover_boots) == "items.setEquipment(\"boots\", \"Armor_Adult_HoverBoot\")");
	foreach (&item : radial_equipment::RADIAL_EQUIPMENT_ITEMS)
	{
		if (item.label != "Din's Fire") continue;
		assert(equip_bridge::modapi_call_text(tmem, item) == "items.selectNativeItem(\"Item_DinFire\")");
	}
}
