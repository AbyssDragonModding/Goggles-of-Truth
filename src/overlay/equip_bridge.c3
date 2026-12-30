<*
 How the equipment radial menu (radial_equipment.c3) asks the game to equip an item: through Longshot's ModAPI.

 Why a bridge: Longshot's ModAPI is for its JavaScript script mods (QuickJS) only. Its longshot/items module can equip
 (`items.setEquipment(slot, actor)` for the accessory, boots and tunic slots, `items.selectNativeItem(actor)` for the
 Quick Select item), but nothing outside a script mod can call it: there is no C interface. So equipping goes through
 a small companion script mod (src/platform/longshot_radial_mod.c3, installed by Install to game): the overlay writes
 each request into the mod's folder, and the mod reads it and equips.

 `ModFolderEquipBridge` is that way. `StubEquipBridge` (never connected, only remembers) is for the tests.
*>
module goggles::overlay::equip_bridge;
import goggles::overlay::radial_equipment;
import std::core::dstring, std::time;
import goggles::platform::longshot_radial_mod;

<* What became of a request to equip. *>
enum EquipRequestOutcome : char
{
	<* handed to the companion mod (which may still refuse it in game: not eligible now) *>
	SENT_TO_GAME,
	<* no companion mod to hand it to: nothing happened in game *>
	NOT_CONNECTED,
	<* the companion mod is there, but the request couldn't be written into its folder *>
	NOT_WRITTEN,
}

<* The overlay's way to Longshot's ModAPI. *>
interface EquipBridge
{
	<* Can requests reach the game now? *>
	fn bool is_connected();
	<* Asks the game to equip `item` (its actor in its slot, or as the Quick Select item). *>
	fn EquipRequestOutcome request_equip(RadialEquipmentItem* item);
}

<*
 The companion mod in the mods folder the game plays (a Longshot Nightly profile's): each request is written into its
 folder (longshot_radial_mod::write_request), numbered one up from the last, so the mod carries out each one once.
*>
struct ModFolderEquipBridge (EquipBridge)
{
	<* the mods folder the game plays ("" when unknown: never connected); not owned *>
	String mods_folder;
	<* the last request's number: starts at the time the bridge was made (ms since 1970), so a request after the
	   overlay restarts in the same game is still newer than the one before *>
	ulong last_request_seq;
	<* the menu state last handed to the mod (report_menu_shown), and when (ms since 1970) *>
	bool reported_open;
	bool reported_by_keyboard;
	ulong last_menu_state_ms;
	ulong menu_state_beat;
}

<* A bridge to the companion mod in `mods_folder` (kept as a view: it must outlive the bridge). *>
fn ModFolderEquipBridge new_mod_folder_bridge(String mods_folder)
{
	return { .mods_folder = mods_folder, .last_request_seq = (ulong)((long)time::now() / (long)time::MS) };
}

fn bool ModFolderEquipBridge.is_connected(&self) @dynamic
{
	return self.mods_folder.len > 0 && longshot_radial_mod::is_installed(self.mods_folder);
}

fn EquipRequestOutcome ModFolderEquipBridge.request_equip(&self, RadialEquipmentItem* item) @dynamic => @pool()
{
	if (!self.is_connected()) return NOT_CONNECTED;
	self.last_request_seq++;
	RadialRequestKind kind = item.target == QUICK_SELECT ? QUICK_SELECT_ITEM : EQUIP;
	String text = longshot_radial_mod::request_text(tmem, self.last_request_seq, kind, item.target.slot_name(),
		item.actor_name);
	if (catch longshot_radial_mod::write_request(self.mods_folder, text)) return NOT_WRITTEN;
	return SENT_TO_GAME;
}

<*
 Asks the game to load the area Link is in again (the companion mod's world.travel to his map, as through its first
 entrance): the overlay's Developer button, in its Debug builds only, for testing what a reload brings back (a pot
 whose item wasn't taken). Not part of EquipBridge: nothing in the radial menu asks it.
*>
fn EquipRequestOutcome ModFolderEquipBridge.request_area_reset(&self) => @pool()
{
	if (!self.is_connected()) return NOT_CONNECTED;
	self.last_request_seq++;
	String text = longshot_radial_mod::request_text(tmem, self.last_request_seq, RESET_AREA, "", "");
	if (catch longshot_radial_mod::write_request(self.mods_folder, text)) return NOT_WRITTEN;
	return SENT_TO_GAME;
}

<* How often the menu state is written again while the menu shows (the mod's camera hold lets go after 1.5 s of none). *>
const ulong MENU_STATE_BEAT_MS = 500;

<*
 Tells the mod whether the radial menu shows (`open`) and what opened it, so it holds the camera still while it does.
 Called every frame: the file is written when that changes, and every MENU_STATE_BEAT_MS while it shows. Nothing
 without the mod (a failed write is tried again the next frame).
*>
fn void ModFolderEquipBridge.report_menu_shown(&self, bool open, bool opened_by_keyboard) => @pool()
{
	ulong now_ms = (ulong)((long)time::now() / (long)time::MS);
	bool changed = open != self.reported_open || (open && opened_by_keyboard != self.reported_by_keyboard);
	if (!changed && !(open && now_ms - self.last_menu_state_ms >= MENU_STATE_BEAT_MS)) return;
	if (!self.is_connected()) return;
	self.menu_state_beat++;
	String text = longshot_radial_mod::menu_state_text(tmem, self.menu_state_beat, open, opened_by_keyboard);
	if (catch longshot_radial_mod::write_menu_state(self.mods_folder, text)) return;
	self.reported_open = open;
	self.reported_by_keyboard = opened_by_keyboard;
	self.last_menu_state_ms = now_ms;
}

<* A bridge that is never connected; keeps the last request (for the tests). *>
struct StubEquipBridge (EquipBridge)
{
	usz request_count;
	bool has_last_request;
	RadialEquipmentItem last_request;
}

fn bool StubEquipBridge.is_connected(&self) @dynamic => false;

fn EquipRequestOutcome StubEquipBridge.request_equip(&self, RadialEquipmentItem* item) @dynamic
{
	self.request_count++;
	self.has_last_request = true;
	self.last_request = *item;
	return NOT_CONNECTED;
}

<*
 The ModAPI call that equips `item`, as a script mod would write it (for the overlay's log):
 `items.setEquipment("boots", "Armor_Adult_HoverBoot")` or `items.selectNativeItem("Item_DinFire")`. In `allocator`.
*>
fn String modapi_call_text(Allocator allocator, RadialEquipmentItem* item)
{
	if (item.target == QUICK_SELECT) return string::format(allocator, "items.selectNativeItem(\"%s\")", item.actor_name);
	return string::format(allocator, "items.setEquipment(\"%s\", \"%s\")", item.target.slot_name(), item.actor_name);
}
