// Goggles of Truth radial menu: the Longshot script mod that equips what the overlay's equipment radial menu chose.
//
// Why a mod: only Longshot's script mods can call its ModAPI (longshot/items), and the overlay is not one. So the
// overlay writes each choice into src/request.json in this folder (src/platform/longshot_radial_mod.c3), and this
// script reads it with longshot/files, which needs no permission and always reads the file as it is on disk now.
//
// Why the request file is in src/ and this script in dist/: Longshot reloads a script mod when its folder's files
// change, and a reload undoes the gear the mod changed but the game hasn't saved yet. With the entry in dist/, the
// watch skips src/, so a new request never reloads the mod.
//
// A request: {"seq": <number, bigger each time>, "kind": "equip" | "item" | "reset_area", "slot": "<EquipmentSlot>",
// "item": "<actor>"}
//   equip: items.setEquipment(slot, item), and boots or a mask put on (assigning alone may leave them off). Chosen
//          again while Link wears it, it comes off: boots and the accessory (a mask, the Lens) are taken off and stay
//          assigned, a tunic goes back to his own Kokiri Tunic; a sword or shield stays on. The Kokiri Tunic
//          (Armor_Adult_Normal) is put on by clearing the tunic slot, as the game names no tunic for it there.
//   item:  items.selectNativeItem(item), the item on the Quick Select button. A bottle comes by its slot ("BottleA"):
//          Quick Select names a bottle by what it holds (the game's UI/Pouch/BottleTable: Item_Bottle_Fairy,
//          Item_Bottle_RedPotion..., Item_Bottle when empty), so its contents are read now (game.flags.enumValue of
//          PlayerStatus.AssignableItem.BottleInfo.BottleA.BottleItem) and that name selected. Two bottles holding the
//          same thing share a name: the game then picks one of them itself.
//   reset_area: world.travel(the map Link is on), so the area loads again as through its first entrance (the overlay's
//          Developer button, in its Debug builds only: for testing what a reload brings back, such as a pot whose item
//          wasn't taken). The game takes one travel every 8 s.
// What became of each one is written to Longshot's log: "request <seq>: ...".
//
// The camera while the menu shows: the overlay writes src/menu.json ({"beat": n, "open": bool, "by": "keyboard" |
// "controller"}) when the menu opens or closes, and every half second while it shows. While it shows, the game reads no
// controller at all (input.pad.intercept, draft.cancel(): no button, the sticks at rest), so the stick that points in
// the ring and the buttons that choose (A) and go back (B) don't move Link or the camera; and when the keyboard opened
// it (the mouse picks), the camera is held where it is (camera.override) and the mouse's movement is taken from the
// game's mouse look (input.pointer.capture).
// A beat that stops for 1.5 s (the overlay or its window gone) gives the camera back too.
import { has } from "longshot";
import camera from "longshot/camera";
// (a namespace import: a name this Longshot build lacks is undefined here, not a module that fails to load)
import * as input from "longshot/input";
import game, { update, flags } from "longshot/game";
import * as items from "longshot/items";
import * as world from "longshot/world";
import files from "longshot/files";
import log from "longshot/log";
import { every } from "longshot/time";

const REQUEST_FILE = "src/request.json";
const MENU_STATE_FILE = "src/menu.json";
const POLL_SECONDS = 0.05;
// a menu state whose beat hasn't changed for this long is the overlay gone: the camera is given back
const MENU_BEAT_TIMEOUT_SECONDS = 1.5;

// null until the first read: a request already in the file when the game starts is an old one, never carried out
let last_request_seq = null;
let read_in_flight = false;
let waiting_request = null;

function take_request_text(text) {
  let request;
  try {
    request = JSON.parse(text);
  } catch {
    return; // a write caught half-way (the overlay renames a whole file into place, so rare): read again next time
  }
  if (request === null || typeof request.seq !== "number") return;
  if (last_request_seq === null) {
    last_request_seq = request.seq;
    return;
  }
  if (request.seq <= last_request_seq) return;
  last_request_seq = request.seq;
  waiting_request = request;
}

every(POLL_SECONDS, () => {
  if (read_in_flight) return;
  read_in_flight = true;
  files.text(REQUEST_FILE).then(take_request_text, (error) => {
    // no request file yet: every request from now on is new
    if (last_request_seq === null) last_request_seq = -1;
    if (error?.name !== "NotFoundError") log.warn("the request file can't be read:", String(error));
  }).finally(() => {
    read_in_flight = false;
  });
});

// ---------------------------------------------------------------------------- the camera while the menu shows

let menu_read_in_flight = false;
let menu_beat = null;
let menu_beat_changed_at = 0;
let menu_open = false;
let menu_by_keyboard = false;
// what the mod holds while the menu shows (null: nothing)
let controller_filter = null;
let camera_hold = null;
let mouse_capture = null;

function hold_camera(by_keyboard) {
  if (controller_filter === null) {
    try {
      controller_filter = input.pad.intercept((draft) => {
        if (typeof draft.cancel === "function") {
          draft.cancel();
          return;
        }
        // (a build without cancel: at least the sticks stay at rest)
        draft.left.x = 0;
        draft.left.y = 0;
        draft.right.x = 0;
        draft.right.y = 0;
      });
    } catch (error) {
      log.warn("the controller can't be kept from the game:", String(error));
    }
  }
  if (by_keyboard && camera_hold === null) {
    try {
      camera_hold = camera.override();
      if (input.pointer !== undefined) mouse_capture = input.pointer.capture();
    } catch (error) {
      // another mod holds the camera (a first-person view, a photo mode): the mouse still turns it
      log.warn("the camera can't be held still for the mouse:", String(error));
      release_camera_hold();
    }
  }
}

function release_camera_hold() {
  if (mouse_capture !== null) mouse_capture.release();
  if (camera_hold !== null) camera_hold.release();
  mouse_capture = null;
  camera_hold = null;
}

function release_camera() {
  if (controller_filter !== null) controller_filter.off();
  controller_filter = null;
  release_camera_hold();
}

function take_menu_state_text(text) {
  let state;
  try {
    state = JSON.parse(text);
  } catch {
    return;
  }
  if (state === null || typeof state.beat !== "number") return;
  if (state.beat !== menu_beat) {
    menu_beat = state.beat;
    menu_beat_changed_at = Date.now() / 1000;
  }
  menu_open = state.open === true;
  menu_by_keyboard = state.by === "keyboard";
}

every(POLL_SECONDS, () => {
  if (menu_read_in_flight) return;
  menu_read_in_flight = true;
  files.text(MENU_STATE_FILE).then(take_menu_state_text, () => {
    menu_open = false;
  }).finally(() => {
    menu_read_in_flight = false;
    const beat_alive = Date.now() / 1000 - menu_beat_changed_at < MENU_BEAT_TIMEOUT_SECONDS;
    if (menu_open && beat_alive) {
      // switched from the controller to the keyboard (or back) while it shows: the mouse hold follows
      if (!menu_by_keyboard) release_camera_hold();
      hold_camera(menu_by_keyboard);
    } else {
      release_camera();
    }
  });
});

// ---------------------------------------------------------------------------------------------- equipping

// what Link wears in each slot, by actor name (null: nothing, or his own tunic), as items.equipmentChanged told it;
// a slot it hasn't told about yet is missing (what he wore when the mod started isn't told)
const worn = {};
items.equipmentChanged.on((change) => {
  worn[change.slot] = change.item ?? null;
});
// what this mod last assigned to each slot (for a slot equipmentChanged hasn't told about yet)
const assigned = {};

// the Kokiri Tunic's actor: the tunic slot names no item for it (equipmentChanged: null)
const KOKIRI_TUNIC = "Armor_Adult_Normal";

// Is Link wearing `item` in `slot` now?
function is_wearing(slot, item) {
  if (slot === "tunic" && item === KOKIRI_TUNIC) return slot in worn && worn[slot] === null;
  if (slot in worn) return worn[slot] === item;
  if (slot === "boots" || slot === "accessory") return assigned[slot] === item && items.equipmentWorn(slot) === true;
  return false;
}

// Takes `slot`'s item off: boots and the accessory stay assigned, the tunic goes back to the Kokiri Tunic.
function take_off(slot) {
  const taken_off = slot === "tunic" ? items.clearEquipment("tunic") : items.setEquipmentWorn(slot, false);
  return taken_off ? "taken off" : "refused (can't take it off now)";
}

// ---------------------------------------------------------------------------------------------- bottles

// a bottle's contents (the Enum ...BottleInfo.Bottle<A-E>.BottleItem's value) -> its Quick Select name (UI/Pouch/BottleTable)
const BOTTLE_NAME_OF_CONTENTS = {
  Empty: "Item_Bottle",
  RedPotion: "Item_Bottle_RedPotion",
  GreenPotion: "Item_Bottle_GreenPotion",
  BluePotion: "Item_Bottle_BluePotion",
  BlueFire: "Item_Bottle_BlueFire",
  Fish: "Item_Bottle_Fish",
  Letter: "Item_Bottle_Letter",
  BigPoe: "Item_Bottle_BigPoe",
  Poe: "Item_Bottle_Poe",
  Bug: "Item_Bottle_Bug",
  Fairy: "Item_Bottle_Fairy",
  MaxMilk: "Item_Bottle_Milk",
  HalfMilk: "Item_Bottle_HalfMilk",
};
const BOTTLE_SLOT = /^Bottle[A-E]$/;

// The Quick Select name of the bottle in `slot` ("BottleA"), from what it holds now; null when that can't be read.
function bottle_quick_select_name(slot) {
  if (!flags || typeof flags.enumValue !== "function") return null;
  let contents = null;
  try {
    contents = flags.enumValue(`PlayerStatus.AssignableItem.BottleInfo.${slot}.BottleItem`);
  } catch (error) {
    log.warn(`${slot}'s contents can't be read:`, String(error));
  }
  return BOTTLE_NAME_OF_CONTENTS[contents] ?? null;
}

function carry_out(request) {
  if (request.kind === "item") {
    if (!has("items.selectNativeItem")) return "this Longshot build can't choose the Quick Select item";
    let name = request.item;
    if (BOTTLE_SLOT.test(name)) {
      name = bottle_quick_select_name(request.item);
      if (name === null) return "refused (what the bottle holds can't be read now)";
    }
    return items.selectNativeItem(name) ? `ok (${name})` : `refused (${name}: not carried, or not now)`;
  }
  if (request.kind === "equip") {
    if (is_wearing(request.slot, request.item)) {
      // a sword, a shield or the Kokiri Tunic chosen again stays on: there is nothing to take it off for
      if (request.slot === "weapon" || request.slot === "shield" || request.item === KOKIRI_TUNIC) return "already on";
      return take_off(request.slot);
    }
    if (request.slot === "tunic" && request.item === KOKIRI_TUNIC) {
      return items.clearEquipment("tunic") ? "ok" : "refused (not now)";
    }
    if (!items.setEquipment(request.slot, request.item)) return "refused (not carried, wrong age, or not now)";
    assigned[request.slot] = request.item;
    if (request.slot === "boots" || request.slot === "accessory") items.setEquipmentWorn(request.slot, true);
    return "ok";
  }
  if (request.kind === "reset_area") {
    if (!has("world.travel")) return "this Longshot build can't reload the area";
    const map = game.state().map;
    if (map === null) return "refused (no map)";
    // (the travel settles later: its outcome gets its own log line)
    world.travel(map, { whileHere: true }).then(
      (result) => log.info(`request ${request.seq}: reload of ${map}: ${result.done ? "taken" : `not taken (${result.why})`}`),
      (error) => log.warn(`request ${request.seq}: reload of ${map} failed: ${String(error)}`));
    return `asked to reload ${map}`;
  }
  return `unknown kind "${request.kind}"`;
}

// changes are made in update (once a frame, while the game plays): a request waits there through menus and loading
update.on(() => {
  if (waiting_request === null) return;
  const state = game.state();
  if (state.mode !== "play") return;
  const request = waiting_request;
  waiting_request = null;
  let outcome;
  try {
    outcome = carry_out(request);
  } catch (error) {
    outcome = `failed: ${String(error)}`;
  }
  log.info(`request ${request.seq}: ${request.kind} ${request.slot ?? ""} ${request.item} (${state.age}): ${outcome}`);
});

log.info("started; the Quick Select item can be chosen:", has("items.selectNativeItem"));
