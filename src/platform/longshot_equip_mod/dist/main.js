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
// A request: {"seq": <number, bigger each time>, "kind": "equip" | "item", "slot": "<EquipmentSlot>", "item": "<actor>"}
//   equip: items.setEquipment(slot, item), and boots or a mask put on (assigning alone may leave them off). Chosen
//          again while Link wears it, it comes off: boots and the accessory (a mask, the Lens) are taken off and stay
//          assigned, a tunic goes back to his own Kokiri Tunic.
//   item:  items.selectNativeItem(item), the item on the Quick Select button.
// What became of each one is written to Longshot's log: "request <seq>: ...".
//
// The camera while the menu shows: the overlay writes src/menu.json ({"beat": n, "open": bool, "by": "keyboard" |
// "controller"}) when the menu opens or closes, and every half second while it shows. While it shows, the right stick
// reaches the game at rest (input.pad.intercept), and when the keyboard opened it (the mouse picks), the camera is held
// where it is (camera.override) and the mouse's movement is taken from the game's mouse look (input.pointer.capture).
// A beat that stops for 1.5 s (the overlay or its window gone) gives the camera back too.
import { has } from "longshot";
import camera from "longshot/camera";
// (a namespace import: a name this Longshot build lacks is undefined here, not a module that fails to load)
import * as input from "longshot/input";
import game, { update } from "longshot/game";
import * as items from "longshot/items";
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
let right_stick_filter = null;
let camera_hold = null;
let mouse_capture = null;

function hold_camera(by_keyboard) {
  if (right_stick_filter === null) {
    try {
      right_stick_filter = input.pad.intercept((draft) => {
        draft.right.x = 0;
        draft.right.y = 0;
      });
    } catch (error) {
      log.warn("the right stick can't be held from the camera:", String(error));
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
  if (right_stick_filter !== null) right_stick_filter.off();
  right_stick_filter = null;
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

// Is Link wearing `item` in `slot` now?
function is_wearing(slot, item) {
  if (slot in worn) return worn[slot] === item;
  if (slot === "boots" || slot === "accessory") return assigned[slot] === item && items.equipmentWorn(slot) === true;
  return false;
}

// Takes `slot`'s item off: boots and the accessory stay assigned, the tunic goes back to the Kokiri Tunic.
function take_off(slot) {
  const taken_off = slot === "tunic" ? items.clearEquipment("tunic") : items.setEquipmentWorn(slot, false);
  return taken_off ? "taken off" : "refused (can't take it off now)";
}

function carry_out(request) {
  if (request.kind === "item") {
    if (!has("items.selectNativeItem")) return "this Longshot build can't choose the Quick Select item";
    return items.selectNativeItem(request.item) ? "ok" : "refused (not carried, or not now)";
  }
  if (request.kind === "equip") {
    if (is_wearing(request.slot, request.item)) return take_off(request.slot);
    if (!items.setEquipment(request.slot, request.item)) return "refused (not carried, wrong age, or not now)";
    assigned[request.slot] = request.item;
    if (request.slot === "boots" || request.slot === "accessory") items.setEquipmentWorn(request.slot, true);
    return "ok";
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
