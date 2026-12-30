// Tests for the equipment radial menu (experimental): which items each of its two sections (Equipment, Items) shows for
// Link's age and what the save holds (src/overlay/radial_equipment.c3), the bridges to Longshot's ModAPI
// (equip_bridge.c3), and the companion Longshot mod they write to (src/platform/longshot_radial_mod.c3). Files go only
// into a fresh folder under the system's temporary folder: no real Longshot profile is touched.
module goggles::tests::overlay::radial_equipment;
import goggles::overlay::radial_equipment, goggles::overlay::equip_bridge;
import goggles::core::fs, goggles::platform::longshot_radial_mod, goggles::platform::gamesave;
import std::io, std::time;

<* The labels a section shows for a save holding exactly `held_flags`, joined with ", " (in scratch memory). *>
fn String shown_labels(RadialSection section, LinkAge age, String[] held_flags) @local
{
	RadialOwnedItems owned = radial_equipment::owned_items_of_flag_names(held_flags);
	usz[radial_equipment::RADIAL_EQUIPMENT_ITEM_COUNT] shown;
	usz count = radial_equipment::items_to_show(section, age, &owned, &shown);
	DString joined;
	joined.init(tmem);
	foreach (position, item_index : shown[:count])
	{
		if (position > 0) joined.append(", ");
		joined.append(radial_equipment::RADIAL_EQUIPMENT_ITEMS[item_index].label);
	}
	return joined.str_view();
}

<* The item labelled `label` (there is one). *>
fn RadialEquipmentItem* item_labelled(String label) @local
{
	foreach (&item : radial_equipment::RADIAL_EQUIPMENT_ITEMS) if (item.label == label) return item;
	unreachable("no radial item %s", label);
}

<* Every item names its actor and the save's flags that give it (a typo would hide the item for good). *>
fn void every_radial_item_names_its_actor_and_save_flags() @test
{
	foreach (item : radial_equipment::RADIAL_EQUIPMENT_ITEMS)
	{
		assert(item.actor_name.len > 0);
		assert(item.save_flags.starts_with("IsGet.") || item.save_flags.starts_with("PouchData.")
			|| item.save_flags.starts_with("PlayerStatus.AssignableItem.BottleInfo."), "%s has no save flags", item.label);
		assert(item.first_save_flag().len > 0 && !item.first_save_flag().contains("|"));
		if (item.also_needs_save_flags.len > 0) assert(item.also_needs_save_flags.starts_with("IsGet."));
		if (item.replaced_by_save_flags.len > 0) assert(item.replaced_by_save_flags.starts_with("IsGet."));
		// a bottle goes on the item button by its slot, and shows the bottle's icon
		if (item.in_bottle_ring) assert(item.section == ITEMS && item.target == QUICK_SELECT && item.icon_actor_name() == "Item_Bottle");
		if (!item.in_bottle_ring) assert(item.icon_actor_name() == item.actor_name);
	}
}

<* Every has_item switch starts false: a new game's rings are empty. *>
fn void nothing_in_the_save_shows_empty_rings() @test => @pool()
{
	RadialOwnedItems owned;
	foreach (has : owned.has_item) assert(!has);
	assert(shown_labels(EQUIPMENT, CHILD, {}) == "");
	assert(shown_labels(ITEMS, ADULT, {}) == "");
	assert(shown_labels(ITEMS, UNKNOWN, { "IsGet.Item_Rupee_Blue" }) == "");
}

<* Each item's own first save flag alone turns its switch on (what the testbed's switches set). *>
fn void each_items_first_save_flag_turns_it_on() @test => @pool()
{
	foreach (usz item_index, item : radial_equipment::RADIAL_EQUIPMENT_ITEMS)
	{
		String[2] held = { item.first_save_flag(), item.also_needs_save_flags };
		usz held_count = item.also_needs_save_flags.len > 0 ? 2 : 1;
		RadialOwnedItems owned = radial_equipment::owned_items_of_flag_names(held[:held_count]);
		assert(owned.has_item[item_index], "%s isn't on with %s", item.label, item.first_save_flag());
	}
}

<* Everything in the save: the Equipment ring for each age. *>
fn void the_equipment_ring_shows_each_ages_own_equipment() @test => @pool()
{
	String[*] held = { "IsGet.Weapon_Shield_Deku", "IsGet.Weapon_Shield_Hylian", "IsGet.Weapon_Sword_Kokiri",
		"IsGet.Weapon_Sword_Master", "IsGet.Weapon_Sword_Giant", "IsGet.Weapon_Shield_Mirror", "IsGet.Armor_Adult_Normal",
		"IsGet.Armor_Adult_Goron", "IsGet.Armor_Adult_Zora", "IsGet.Armor_Adult_HeavyBoot", "IsGet.Armor_Adult_HoverBoot",
		"IsGet.Armor_GlassTruth" };
	assert(shown_labels(EQUIPMENT, CHILD, &held) == "Deku Shield, Hylian Shield, Kokiri Sword, Kokiri Tunic, Lens of Truth");
	assert(shown_labels(EQUIPMENT, ADULT, &held) == "Hylian Shield, Master Sword, Giant's Knife, Mirror Shield, Kokiri Tunic, "
		"Goron Tunic, Zora Tunic, Iron Boots, Hover Boots, Lens of Truth");
	// only what the save has: no Hover Boots
	assert(!shown_labels(EQUIPMENT, ADULT, held[:10]).contains("Hover Boots"));
}

<* Biggoron's Sword takes the Giant's Knife's place. *>
fn void biggorons_sword_replaces_the_giants_knife() @test => @pool()
{
	assert(shown_labels(EQUIPMENT, ADULT, { "IsGet.Weapon_Sword_Giant", "IsGet.Weapon_Sword_Biggoron" }) == "Biggoron's Sword");
}

<* The mask slot: the mask Link holds now (a mask sold back keeps its IsGet flag); only the Bunny Hood as adult. *>
fn void the_mask_slot_shows_the_mask_link_holds_now() @test => @pool()
{
	assert(shown_labels(EQUIPMENT, CHILD, { "IsGet.Armor_Child_Mask_Keaton" }) == "");
	assert(shown_labels(EQUIPMENT, CHILD, { "IsGet.Armor_Child_Mask_Keaton", "PouchData.Armor_Child_Mask_Skull.StockNum" }) == "Skull Mask");
	assert(shown_labels(EQUIPMENT, ADULT, { "PouchData.Armor_Child_Mask_Skull.StockNum" }) == "");
	assert(shown_labels(EQUIPMENT, ADULT, { "PouchData.Armor_Child_Mask_Bunny.StockNum" }) == "Bunny Hood");
}

<* Everything in the save: the Items ring filtered by age; an unknown age shows both ages' items. *>
fn void the_items_ring_shows_each_ages_own_items() @test => @pool()
{
	String[*] held = { "IsGet.Weapon_Range_SlingShot", "IsGet.Item_Boomerang", "IsGet.Weapon_Range_Bow",
		"IsGet.Item_Arrow_Fire", "IsGet.Item_Arrow_Ice", "IsGet.Item_Arrow_Light", "IsGet.Item_Hammer",
		"IsGet.Item_BombBag_Medium", "IsGet.Item_DinFire", "IsGet.Item_FaroreWind", "IsGet.Item_NayruLove",
		"IsGet.Item_Hookshot", "IsGet.Item_Longshot", "IsGet.Item_BombchuBundle_Small" };
	assert(shown_labels(ITEMS, CHILD, &held)
		== "Slingshot, Bombs, Boomerang, Bombchus, Farore's Wind, Din's Fire, Nayru's Love");
	assert(shown_labels(ITEMS, ADULT, &held) == "Bombs, Bombchus, Longshot, Fairy Bow, Fire Arrows, Ice Arrows, Light Arrows, "
		"Megaton Hammer, Farore's Wind, Din's Fire, Nayru's Love");
	String both = shown_labels(ITEMS, UNKNOWN, &held);
	assert(both.contains("Slingshot") && both.contains("Megaton Hammer"));
}

<* Each of the five bottle slots the save holds is a bottle, for both ages. *>
fn void each_bottle_the_save_holds_shows() @test => @pool()
{
	assert(shown_labels(ITEMS, CHILD, { "PlayerStatus.AssignableItem.BottleInfo.BottleA.IsValid",
		"PlayerStatus.AssignableItem.BottleInfo.BottleC.IsValid" }) == "Bottle 1, Bottle 3");
	assert(shown_labels(ITEMS, ADULT, { "PlayerStatus.AssignableItem.BottleInfo.BottleE.IsValid" }) == "Bottle 5");
	assert(item_labelled("Bottle 2").actor_name == "BottleB");
}

<* What each bottle holds comes from the save's Enum flags; unread: UNKNOWN, which shows the plain bottle. *>
fn void each_bottles_contents_come_from_the_save() @test => @pool()
{
	char[] data = gamesave::test_save_bytes_with_flags(tmem, { "PlayerStatus.AssignableItem.BottleInfo.BottleA.IsValid",
		"PlayerStatus.AssignableItem.BottleInfo.BottleB.IsValid" }, {
		{ "PlayerStatus.AssignableItem.BottleInfo.BottleA.BottleItem", "Fairy" },
		{ "PlayerStatus.AssignableItem.BottleInfo.BottleB.BottleItem", "MaxMilk" },
	});
	GameSave save = gamesave::parse(tmem, data)!!;
	RadialOwnedItems owned = radial_equipment::owned_items_of_save(&save);
	assert(owned.bottle_contents[0] == FAIRY && owned.bottle_contents[0].icon_name == "Item_Bottle_Fairy");
	assert(owned.bottle_contents[1] == MILK && owned.bottle_contents[1].icon_name == "Item_Bottle_Milk");
	assert(owned.bottle_contents[2] == UNKNOWN && owned.bottle_contents[2].icon_name == "Item_Bottle");
	assert(item_labelled("Bottle 3").bottle_slot()!! == 2);
	assert(@catch(item_labelled("Bombs").bottle_slot()));
	// the testbed names contents as "<flag>=<value>"
	RadialOwnedItems from_flags = radial_equipment::owned_items_of_flag_names({
		"PlayerStatus.AssignableItem.BottleInfo.BottleE.BottleItem=Letter" });
	assert(from_flags.bottle_contents[4] == RUTOS_LETTER && from_flags.bottle_contents[0] == UNKNOWN);
}

<*
 Opening a section with the controller highlights its new ring's wedge facing it, never the other side's: the root
 ring has Equipment on the left (PI) and Items on the right (0), and an outer ring is centred on its section.
*>
fn void an_opened_rings_highlight_faces_its_section() @test
{
	float pi = 3.14159265f;
	float step = 0.5f;
	// Equipment's ring of one wedge, centred on the left
	assert(radial_equipment::wedge_nearest_angle(1, pi, step, pi) == 0);
	// Items' ring of five, centred on the right: its middle wedge (first middle at -2 steps)
	assert(radial_equipment::wedge_nearest_angle(5, -2.0f * step, step, 0.0f) == 2);
	// Equipment's ring of four, centred on the left: the two middle wedges are as near; the first of them
	assert(radial_equipment::wedge_nearest_angle(4, pi - 1.5f * step, step, pi) == 1);
	// a ring that goes all the way round, past the half turn: the angle is compared around the circle
	assert(radial_equipment::wedge_nearest_angle(12, -pi + 0.1f, pi / 6.0f, pi - 0.05f) == 0);
	assert(radial_equipment::wedge_nearest_angle(0, 0.0f, step, 0.0f) == 0);
}

fn void the_hookshot_becomes_the_longshot_and_arrows_need_the_bow() @test => @pool()
{
	assert(shown_labels(ITEMS, ADULT, { "IsGet.Item_Hookshot", "IsGet.Item_Arrow_Fire" }) == "Hookshot");
	assert(shown_labels(ITEMS, ADULT, { "IsGet.Item_Hookshot", "IsGet.Item_Arrow_Fire", "IsGet.Weapon_Range_Bow" })
		== "Hookshot, Fairy Bow, Fire Arrows");
	assert(shown_labels(ITEMS, ADULT, { "IsGet.Item_Hookshot", "IsGet.Item_Longshot", "IsGet.Item_Arrow_Fire", "IsGet.Weapon_Range_Bow" })
		== "Longshot, Fairy Bow, Fire Arrows");
}

<* Swords and shields go into their own equipment slots. *>
fn void swords_and_shields_name_their_slots() @test => @pool()
{
	assert(equip_bridge::modapi_call_text(tmem, item_labelled("Master Sword")) == "items.setEquipment(\"weapon\", \"Weapon_Sword_Master\")");
	assert(equip_bridge::modapi_call_text(tmem, item_labelled("Mirror Shield")) == "items.setEquipment(\"shield\", \"Weapon_Shield_Mirror\")");
	assert(equip_bridge::modapi_call_text(tmem, item_labelled("Bottle 1")) == "items.selectNativeItem(\"BottleA\")");
}

fn void the_menu_state_tells_the_mod_open_or_closed_and_what_opened_it() @test => @pool()
{
	assert(longshot_radial_mod::menu_state_text(tmem, 7, true, true) == "{\"beat\":7,\"open\":true,\"by\":\"keyboard\"}\n");
	assert(longshot_radial_mod::menu_state_text(tmem, 8, false, false) == "{\"beat\":8,\"open\":false,\"by\":\"controller\"}\n");
}

fn void the_stub_bridge_never_equips_and_keeps_the_request() @test => @pool()
{
	StubEquipBridge stub;
	EquipBridge bridge = &stub;
	assert(!bridge.is_connected());
	RadialEquipmentItem* hover_boots = item_labelled("Hover Boots");
	assert(bridge.request_equip(hover_boots) == NOT_CONNECTED);
	assert(stub.request_count == 1 && stub.has_last_request && stub.last_request.actor_name == "Armor_Adult_HoverBoot");
	assert(equip_bridge::modapi_call_text(tmem, hover_boots) == "items.setEquipment(\"boots\", \"Armor_Adult_HoverBoot\")");
	foreach (&item : radial_equipment::RADIAL_EQUIPMENT_ITEMS)
	{
		if (item.label != "Din's Fire") continue;
		assert(equip_bridge::modapi_call_text(tmem, item) == "items.selectNativeItem(\"Item_DinFire\")");
	}
}

<* A fake Longshot Nightly profile (profile.json with another mod in its list) in a new temporary folder. *>
fn String make_fake_profile(String test_name) @local
{
	Path temporary_root = path::temp_directory(tmem)!!;
	String profile = fs::join(tmem, (String)temporary_root,
		string::tformat("goggles_radial_mod_test_%s_%d", test_name, (long)time::now()));
	fs::delete_tree(profile)!!;
	fs::make_path(fs::join(tmem, profile, "mods"))!!;
	fs::write_all(fs::join(tmem, profile, "profile.json"),
		"{\"name\":\"Randomizer\",\"mods\":[{\"id\":\"local/got_abc\",\"on\":true,\"path\":\"mods/GoT_ABC\"}]}")!!;
	return fs::absolute(tmem, profile)!!;
}

fn void a_request_names_its_kind_slot_and_item() @test => @pool()
{
	assert(longshot_radial_mod::request_text(tmem, 42, EQUIP, "boots", "Armor_Adult_HoverBoot")
		== "{\"seq\":42,\"kind\":\"equip\",\"slot\":\"boots\",\"item\":\"Armor_Adult_HoverBoot\"}\n");
	assert(longshot_radial_mod::request_text(tmem, 43, QUICK_SELECT_ITEM, "", "Item_DinFire")
		== "{\"seq\":43,\"kind\":\"item\",\"item\":\"Item_DinFire\"}\n");
	// the Debug overlay's Reset area: no slot, no item
	assert(longshot_radial_mod::request_text(tmem, 44, RESET_AREA, "", "")
		== "{\"seq\":44,\"kind\":\"reset_area\",\"item\":\"\"}\n");
}

fn void install_to_game_puts_the_companion_mod_in_the_profile_and_switches_it_on() @test => @pool()
{
	String profile = make_fake_profile("install");
	defer (void)fs::delete_tree(profile);
	String mods_folder = fs::join(tmem, profile, "mods");
	assert(!longshot_radial_mod::is_installed(mods_folder));
	longshot_radial_mod::install_into_profile(profile)!!;
	assert(longshot_radial_mod::is_installed(mods_folder));
	String mod_folder = longshot_radial_mod::mod_folder_in(tmem, mods_folder);
	String manifest = (String)fs::read_all(tmem, fs::join(tmem, mod_folder, "mod.toml"))!!;
	assert(manifest.contains("id = \"local/goggles-of-truth-radial\""));
	assert(manifest.contains("entry = \"dist/main.js\""));
	String script = (String)fs::read_all(tmem, fs::join(tmem, mod_folder, "dist", "main.js"))!!;
	assert(script.contains("\"src/request.json\""));
	// the profile lists it, switched on, and keeps the seed's entry
	String profile_json = (String)fs::read_all(tmem, fs::join(tmem, profile, "profile.json"))!!;
	assert(profile_json.contains("local/goggles-of-truth-radial") && profile_json.contains("mods/Goggles-Radial-Menu"));
	assert(profile_json.contains("mods/GoT_ABC") && profile_json.contains("\"name\""));
	// installing again changes nothing (an unchanged script isn't rewritten: a running game would reload the mod)
	longshot_radial_mod::install_into_profile(profile)!!;
}

fn void the_mod_folder_bridge_writes_numbered_requests_once_the_mod_is_installed() @test => @pool()
{
	String profile = make_fake_profile("bridge");
	defer (void)fs::delete_tree(profile);
	String mods_folder = fs::join(tmem, profile, "mods");
	ModFolderEquipBridge mod_bridge = equip_bridge::new_mod_folder_bridge(mods_folder);
	EquipBridge bridge = &mod_bridge;
	RadialEquipmentItem* hover_boots = item_labelled("Hover Boots");
	assert(!bridge.is_connected());
	assert(bridge.request_equip(hover_boots) == NOT_CONNECTED);

	longshot_radial_mod::install_into_profile(profile)!!;
	assert(bridge.is_connected());
	ulong first_seq = mod_bridge.last_request_seq + 1;
	assert(bridge.request_equip(hover_boots) == SENT_TO_GAME);
	String request_path = fs::join(tmem, longshot_radial_mod::mod_folder_in(tmem, mods_folder), "src", "request.json");
	String request = (String)fs::read_all(tmem, request_path)!!;
	assert(request == longshot_radial_mod::request_text(tmem, first_seq, EQUIP, "boots", "Armor_Adult_HoverBoot"));
	foreach (&item : radial_equipment::RADIAL_EQUIPMENT_ITEMS)
	{
		if (item.label != "Din's Fire") continue;
		assert(bridge.request_equip(item) == SENT_TO_GAME);
	}
	request = (String)fs::read_all(tmem, request_path)!!;
	assert(request == longshot_radial_mod::request_text(tmem, first_seq + 1, QUICK_SELECT_ITEM, "", "Item_DinFire"));
	// the Debug overlay's Reset area goes the same way, numbered after the last request
	assert(mod_bridge.request_area_reset() == SENT_TO_GAME);
	request = (String)fs::read_all(tmem, request_path)!!;
	assert(request == longshot_radial_mod::request_text(tmem, first_seq + 2, RESET_AREA, "", ""));
	// the bridge made from no mods folder is never connected
	ModFolderEquipBridge unknown = equip_bridge::new_mod_folder_bridge("");
	assert(!unknown.is_connected());
}
