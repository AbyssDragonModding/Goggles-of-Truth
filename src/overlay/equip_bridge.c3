<*
 How the equipment radial menu (radial_equipment.c3) asks the game to equip an item: through Longshot's ModAPI.

 Why a bridge: Longshot's ModAPI is for its JavaScript script mods (QuickJS) only. Its longshot/items module can equip
 (`items.setEquipment(slot, actor)` for the accessory, boots and tunic slots, `items.selectNativeItem(actor)` for the
 Quick Select item), but nothing outside a script mod can call it: there is no C interface, and its local IPC is for
 Longshot's own system mods. So equipping needs a small companion script mod that the overlay talks to. Which way
 they talk (a WebSocket the mod opens with `net.lan`, or a mailbox in the game's memory the mod reads with
 `memory.read`) is still to be decided; both need a permission the player grants in Longshot.

 Until then the only bridge is `StubEquipBridge`: it remembers and logs what would have been sent, and says it isn't
 connected, so the menu tells the player that choosing an item doesn't equip it yet.
*>
module goggles::overlay::equip_bridge;
import goggles::overlay::radial_equipment;
import std::core::dstring;

<* What became of a request to equip. *>
enum EquipRequestOutcome : char
{
	<* handed to the companion mod (which may still refuse it in game: not eligible now) *>
	SENT_TO_GAME,
	<* no companion mod to hand it to: nothing happened in game *>
	NOT_CONNECTED,
}

<* The overlay's way to Longshot's ModAPI. *>
interface EquipBridge
{
	<* Can requests reach the game now? *>
	fn bool is_connected();
	<* Asks the game to equip `item` (its actor in its slot, or as the Quick Select item). *>
	fn EquipRequestOutcome request_equip(RadialEquipmentItem* item);
}

<* The bridge until the companion mod exists: never connected; keeps the last request (for the log and the tests). *>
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
