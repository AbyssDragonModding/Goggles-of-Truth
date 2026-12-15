// The in-game overlay as an Archipelago client: the player joins the room from inside the game, without keeping the
// randomizer window open. It does what the window's Archipelago tab does while joined (ui/archipelago_tab.c3, steps 6
// and 7 of docs/ARCHIPELAGO.md), with what the overlay has:
//   - the room and slot: the last room joined (`archipelago/last_room.toml` in the randomizer's folder), written by
//     the window and by the overlay. The server address can be changed in the overlay (a room on archipelago.gg gets
//     a new port when it is opened again): Connect saves it there, for the window too. The slot name stays the
//     window's: the seed is made for that slot. The password is never stored anywhere: the player types it into the
//     overlay's Settings window (F9) each time.
//   - the slot's locations: `archipelago_locations.tsv` in the seed's folder (core/seedchecklist_archipelago), which
//     the window writes when it makes the slot's seed. The overlay has no scan of the game to work them out.
//   - checks: the seed's saves, read as the window reads them (archipelago/save_checks), sent to the room.
//   - items: other players' finds handed to the running game through the seed's mailbox (archipelago/delivery's
//     courier), the game's flags read and written from inside the game (platform/game_memory_in_process_windows.c3).
//   - the log: the room's lines written into the seed's archipelago_log.txt, which the overlay's Archipelago window
//     already shows (overlay_model.follow_archipelago_log); the tracker: what the room says marked in the checklist.
//
// The window and the overlay never join as the same slot at once: platform/archipelago_slot_lock.
//
// Threads: the Archipelago library's queues are read from one thread only: the overlay's background thread runs
// `step`. The view asks to connect or leave through `want_connect` / `want_disconnect` and reads `state` and
// `status_text`, all under the overlay model's mutex (the view holds it for the whole frame).
//
// Only in the overlay library with the GOGGLES_ARCHIPELAGO feature (and in the tests).
module goggles::overlay::overlay_archipelago @feat(GOGGLES_ARCHIPELAGO);
import goggles::overlay::overlay_model;
import goggles::platform::archipelago, goggles::platform::archipelago_slot_lock, goggles::platform::archipelago_preload;
import goggles::platform::game_memory, goggles::platform::gamesave, goggles::platform::saves;
import goggles::platform::overlayinstall, goggles::platform::wall_clock;
import goggles::archipelago::delivery, goggles::archipelago::save_checks;
import goggles::core::fs, goggles::core::seedchecklist, goggles::core::archipelago_log, goggles::formats::toml;
import std::collections::list, std::encoding::json, std::collections::object;

<* The slot data kept from the room: the window's keys (ui/archipelago_tab.c3), so the library doesn't log the others as
   unmapped. The overlay reads the seed's name and the items other players hold for this slot. *>
const String[] SLOT_DATA_KEYS = { "seed", "settings_string", "locations_hash", "incoming", "own_items", "room" };
<* The room the window joined last (ui/archipelago_tab.c3 writes it). *>
const String REMEMBERED_ROOM_FILE = "last_room.toml";
<* The log lines kept, and written into the seed's archipelago_log.txt (as many as the window writes). *>
const usz LOG_LINE_LIMIT = 100;
<* Looks of the background thread (a quarter second each) between two looks at the saves and at the room file. *>
const usz LOOKS_PER_SAVE_LOOK = 4;
const usz LOOKS_PER_ROOM_FILE_LOOK = 8;
<* Looks between two hand-overs to the game (as the window's half second). *>
const usz LOOKS_PER_DELIVERY = 2;
<* The most lines taken from the library at a look. *>
const usz LOG_LINES_PER_LOOK = 200;

<* What the overlay's Settings window offers (overlay_model_api.h's GogglesOverlayArchipelagoState, in this order). *>
enum ClientState : char
{
	<* no Archipelago library next to the overlay (installed from a build without it): nothing to offer *>
	UNAVAILABLE,
	<* the seed switched on isn't an Archipelago slot seed (no archipelago_locations.tsv) *>
	NOT_A_SLOT_SEED,
	<* the window never joined a room (no last_room.toml with a slot name) *>
	NO_ROOM,
	<* ready to join: the player types the password (if the room has one) and presses Connect *>
	IDLE,
	CONNECTING,
	JOINED,
	<* the room refused the slot (wrong password, slot name or game) *>
	REFUSED,
	<* the window's Archipelago tab is joined as this slot: leave it there first *>
	WINDOW_HAS_SLOT,
}

<* Can the player press Connect in this state? *>
fn bool can_connect(ClientState state) => state == IDLE || state == REFUSED || state == WINDOW_HAS_SLOT;
<* Can the player press Disconnect in this state? *>
fn bool can_disconnect(ClientState state) => state == CONNECTING || state == JOINED;

<* The state the window shows for the library's connection `status`, before anything else is known. *>
fn ClientState state_of_connection(ConnectionStatus status)
{
	switch (status)
	{
		case CONNECTING:
		case CONNECTED: return CONNECTING;
		case AUTHENTICATED: return JOINED;
		case REFUSED: return REFUSED;
		case UNAVAILABLE: return UNAVAILABLE;
		default: return IDLE;
	}
}

<* The room remembered by the window: its server and slot name (texts in the allocator given). *>
struct RememberedRoom
{
	String server;
	String slot_name;
}

<* last_room.toml's `text` read back (the window writes it: ui/archipelago_tab.c3 remembered_room_text). *>
fn RememberedRoom remembered_room_from(Allocator allocator, String text)
{
	RememberedRoom room;
	toml::Document? document = toml::parse(allocator, text);
	if (catch document) return room;
	toml::Table*? table = document.table("");
	if (catch table) return room;
	if (try server = table.get("server")) if (server.kind == STRING) room.server = server.string.copy(allocator);
	if (try slot_name = table.get("slot_name")) if (slot_name.kind == STRING) room.slot_name = slot_name.string.copy(allocator);
	return room;
}

<* last_room.toml's text for `room`, in `allocator`: the format the window writes (ui/archipelago_tab.c3
   remembered_room_text), so either can read what the other saved. Never the password. *>
fn String remembered_room_text(Allocator allocator, RememberedRoom room) => @pool()
{
	DString out;
	out.tinit();
	out.append("# The last Archipelago room joined, from the window's Archipelago tab or the overlay (its password is never kept).\n");
	out.append("server = ");
	append_toml_text(&out, room.server.trim());
	out.append("\nslot_name = ");
	append_toml_text(&out, room.slot_name.trim());
	out.append("\n");
	return out.copy_str(allocator);
}

<* `text` as a TOML basic string (quotes and backslashes escaped, control characters left out). *>
fn void append_toml_text(DString* out, String text) @local
{
	out.append_char('"');
	foreach (c : text)
	{
		if (c == '"' || c == '\\') out.append_char('\\');
		if (c >= 0x20) out.append_char(c);
	}
	out.append_char('"');
}

<* The server address to join for the remembered `server` (empty: the library's default), in `allocator`. *>
fn String server_address_of(Allocator allocator, String server)
{
	String trimmed = server.trim();
	if (trimmed.len == 0) return archipelago::DEFAULT_SERVER_ADDRESS.copy(allocator);
	if (trimmed.contains(":")) return trimmed.copy(allocator);
	return string::format(allocator, "%s:38281", trimmed);
}

<* The slot's locations of `file` as save_checks wants them (texts borrowed from `file`), in `allocator`. *>
fn TrackedLocation[] tracked_of(Allocator allocator, ArchipelagoSlotLocations file)
{
	TrackedLocation[] tracked = alloc::new_array(allocator, TrackedLocation, file.locations.len);
	foreach (usz index, location : file.locations) tracked[index] = { .name = location.name, .id = location.id };
	return tracked;
}

<* The names of the slot's locations among `location_ids` (ids not the slot's are left out), in tmem. *>
fn String[] location_names_of(ArchipelagoSlotLocations* file, long[] location_ids)
{
	List{String} names;
	names.tinit();
	foreach (id : location_ids)
	{
		foreach (location : file.locations)
		{
			if (location.id != id) continue;
			names.push(location.name);
			break;
		}
	}
	return names.array_view();
}

struct OverlayArchipelagoClient
{
	Allocator allocator;
	<* the library loaded next to the overlay: without it the client does nothing *>
	bool library_loaded;
	SlotHolder me;

	// ----- shared with the view (the overlay model's mutex)
	ClientState state;
	DString status_text;
	DString server;
	DString slot_name;
	<* Connect was pressed: the server address typed (empty: the remembered one) *>
	DString server_typed;
	<* Connect was pressed: the password typed, kept only until it is handed to the library *>
	bool connect_wanted;
	DString password;
	bool disconnect_wanted;

	// ----- the background thread's own
	<* the slot was claimed and joined (or being joined) by this overlay *>
	bool joined;
	ConnectionStatus status;
	long last_heartbeat_ms;
	<* the seed folder whose files are read (in `slot_arena`), and its archipelago_locations.tsv *>
	String seed_folder;
	bool has_slot_file;
	ArchipelagoSlotLocations slot_file;
	TrackedLocation[] tracked;
	<* the room's news since joining *>
	List{long} received_item_ids;
	List{long} checked_locations;
	List{long} sent_checks;
	<* the room's slot data, read once after joining (in `slot_arena`) *>
	bool has_records;
	bool slot_seed_matches;
	Incoming[] incoming;
	OwnItem[] own_items;
	String[] record_keys;
	DynamicArenaAllocator slot_arena;
	Courier courier;
	SaveWatcher save_watcher;
	<* the log (texts owned), and whether it changed since it was written into the seed's folder *>
	List{LogLine} log_lines;
	bool log_unwritten;
	<* the room's size when last marked in the checklist *>
	usz marked_room_size;
	bool told_other_seed;
	<* the last join was refused (shown until the next Connect) *>
	bool was_refused;
}

<* Makes the client; loads the library from `overlay_folder` (the overlay's own folder). *>
fn void OverlayArchipelagoClient.init(&self, Allocator allocator, String overlay_folder)
{
	*self = { .allocator = allocator, .me = archipelago_slot_lock::this_program(OVERLAY) };
	self.status_text.init(allocator);
	self.server.init(allocator);
	self.slot_name.init(allocator);
	self.server_typed.init(allocator);
	self.password.init(allocator);
	self.received_item_ids.init(allocator);
	self.checked_locations.init(allocator);
	self.sent_checks.init(allocator);
	self.slot_arena.init(allocator, 64 * 1024);
	self.courier.init(allocator);
	self.save_watcher.init(allocator);
	self.log_lines.init(allocator);
	self.marked_room_size = usz::max;
	self.library_loaded = archipelago_preload::load_from_folder(overlay_folder) && archipelago::is_available();
	self.state = self.library_loaded ? NOT_A_SLOT_SEED : UNAVAILABLE;
}

<* Frees the client (tests; the overlay's lives as long as the game). Leaves the room first. *>
fn void OverlayArchipelagoClient.free(&self)
{
	self.status_text.free();
	self.server.free();
	self.slot_name.free();
	self.server_typed.free();
	self.forget_password();
	self.password.free();
	self.received_item_ids.free();
	self.checked_locations.free();
	self.sent_checks.free();
	self.slot_arena.free();
	self.courier.free();
	self.save_watcher.free();
	foreach (line : self.log_lines) line.text.free(self.allocator);
	self.log_lines.free();
}

<* Overwrites the typed password before letting it go: it is never kept longer than needed. *>
fn void OverlayArchipelagoClient.forget_password(&self)
{
	foreach (&c : self.password.str_view()) *c = 0;
	self.password.clear();
}

<* Connect was pressed with the server address `server` (empty: the remembered one) and `password` (the view's lock
   is held). *>
fn void OverlayArchipelagoClient.want_connect(&self, String server, String password)
{
	if (!can_connect(self.state)) return;
	self.server_typed.clear();
	self.server_typed.append(server.trim());
	self.forget_password();
	self.password.append(password);
	self.connect_wanted = true;
	self.disconnect_wanted = false;
}

<* Disconnect was pressed (the view's lock is held). *>
fn void OverlayArchipelagoClient.want_disconnect(&self)
{
	self.disconnect_wanted = true;
	self.connect_wanted = false;
	self.forget_password();
}

<* Adds a line to the log. *>
fn void OverlayArchipelagoClient.add_log_line(&self, String text, LogKind kind = INFO)
{
	if ((usz)self.log_lines.len() >= LOG_LINE_LIMIT)
	{
		self.log_lines[0].text.free(self.allocator);
		self.log_lines.remove_at(0);
	}
	self.log_lines.push({ .text = text.copy(self.allocator), .kind = kind });
	self.log_unwritten = true;
}

<* Forgets the room's news and the slot data (a new connection). *>
fn void OverlayArchipelagoClient.forget_room(&self)
{
	self.received_item_ids.clear();
	self.checked_locations.clear();
	self.sent_checks.clear();
	self.has_records = false;
	self.slot_seed_matches = false;
	self.incoming = {};
	self.own_items = {};
	self.record_keys = {};
	self.courier.reset();
	self.save_watcher.forget();
	self.marked_room_size = usz::max;
	self.told_other_seed = false;
}

<* The state and its line, for the view (the lock is held). *>
fn void OverlayArchipelagoClient.show(&self, ClientState state, String text)
{
	self.state = state;
	self.status_text.clear();
	self.status_text.append(text);
}

// ------------------------------------------------------------------------------------------ the background thread

<*
 One look (the overlay's background thread, `look` its number): reads what the room sent, joins or leaves as the
 player asked, sends new checks from the saves, hands the game its items, and writes the log for the window.
*>
fn void OverlayArchipelagoClient.step(&self, OverlayModel* model, usz look) => @pool()
{
	if (!self.library_loaded) return;
	if (look % LOOKS_PER_ROOM_FILE_LOOK == 0) self.read_seed_and_room(model);
	self.take_requests(model);
	self.take_server_news();
	// a refused slot isn't joined: its claim goes, so the window may join it
	if (self.joined && self.status == REFUSED)
	{
		self.leave_room(model, "");
		self.was_refused = true;
	}
	if (self.joined) self.keep_claim(model);
	if (self.status == AUTHENTICATED)
	{
		self.read_slot_data();
		if (self.slot_seed_matches)
		{
			if (look % LOOKS_PER_SAVE_LOOK == 0) self.send_checks_in_saves(model);
			if (look % LOOKS_PER_DELIVERY == 0) self.deliver_to_game(model);
			self.mark_room_in_checklist(model);
		}
	}
	self.publish_state(model);
	self.write_log(model);
}

<* The seed switched on, its archipelago_locations.tsv, and the remembered room. *>
fn void OverlayArchipelagoClient.read_seed_and_room(&self, OverlayModel* model)
{
	String seed_folder;
	String app_folder;
	{
		model.mutex.lock();
		defer model.mutex.unlock();
		if (model.has_checklist) seed_folder = model.checklist.seed_folder.copy(tmem);
		app_folder = model.app_folder.copy(tmem);
	}
	if (!seed_folder.len && model.mods_folder.len > 0)
	{
		seed_folder = overlay_model::active_seed_folder(tmem, &model.environment, model.mods_folder) ?? "";
	}
	// while joined the seed is kept: switching seeds mid-game isn't something to follow
	if (!self.joined && !(self.seed_folder.ptr && fs::same_path(self.seed_folder, seed_folder) && self.has_slot_file))
	{
		self.slot_arena.reset();
		self.seed_folder = seed_folder.copy(&self.slot_arena);
		self.has_slot_file = false;
		self.tracked = {};
		self.forget_room();
		if (seed_folder.len > 0)
		{
			char[]? text = fs::read_all(tmem, fs::join(tmem, seed_folder, seedchecklist::ARCHIPELAGO_LOCATIONS_FILE_NAME));
			if (try text)
			{
				if (try file = seedchecklist::parse_archipelago_locations(&self.slot_arena, (String)text))
				{
					self.slot_file = file;
					self.tracked = tracked_of(&self.slot_arena, file);
					self.has_slot_file = true;
				}
			}
		}
	}
	RememberedRoom room;
	if (app_folder.len > 0)
	{
		String path = fs::join(tmem, fs::join(tmem, app_folder, archipelago_slot_lock::ARCHIPELAGO_FOLDER_NAME), REMEMBERED_ROOM_FILE);
		if (try text = fs::read_all(tmem, path)) room = remembered_room_from(tmem, (String)text);
	}
	model.mutex.lock();
	defer model.mutex.unlock();
	if (self.joined) return;
	self.server.clear();
	self.server.append(server_address_of(tmem, room.server));
	self.slot_name.clear();
	self.slot_name.append(room.slot_name.trim());
}

<* Joins or leaves as the view asked. *>
fn void OverlayArchipelagoClient.take_requests(&self, OverlayModel* model)
{
	bool connect;
	bool disconnect;
	String password;
	String server;
	String server_typed;
	String slot_name;
	String app_folder;
	{
		model.mutex.lock();
		defer model.mutex.unlock();
		connect = self.connect_wanted;
		disconnect = self.disconnect_wanted;
		self.connect_wanted = false;
		self.disconnect_wanted = false;
		password = self.password.copy_str(tmem);
		self.forget_password();
		server = self.server.copy_str(tmem);
		server_typed = self.server_typed.copy_str(tmem);
		self.server_typed.clear();
		slot_name = self.slot_name.copy_str(tmem);
		app_folder = model.app_folder.copy(tmem);
	}
	defer foreach (&c : password) *c = 0;
	if (disconnect && self.joined) self.leave_room(model, "Left the room.");
	if (!connect || !self.has_slot_file || slot_name.len == 0) return;
	if (server_typed.len > 0 && server_address_of(tmem, server_typed) != server)
	{
		server = server_address_of(tmem, server_typed);
		self.remember_server(model, app_folder, server_typed, slot_name);
	}
	long now = archipelago_slot_lock::now_ms(wall_clock::now_nanoseconds());
	if (try found = archipelago_slot_lock::read_claim(tmem, app_folder))
	{
		if (archipelago_slot_lock::blocks(found, self.me, server, slot_name, now))
		{
			self.add_log_line(string::tformat("%s is joined as %s: disconnect there first, then connect here.",
				found.holder.kind.display_name, slot_name), ERROR);
			self.status = IDLE;
			self.show_blocked(model);
			return;
		}
	}
	SlotClaim claim = { .holder = self.me, .server = server, .slot_name = slot_name, .heartbeat_ms = now };
	if (catch archipelago_slot_lock::write_claim(app_folder, claim))
	{
		self.add_log_line("The randomizer's folder can't be written: joining from the overlay needs it (to keep the window from joining as the same slot).", ERROR);
		return;
	}
	self.last_heartbeat_ms = now;
	self.was_refused = false;
	self.forget_room();
	self.add_log_line(string::tformat("Joining %s as %s from the overlay...", server, slot_name));
	archipelago::connect(server, slot_name, password, SLOT_DATA_KEYS);
	self.joined = true;
}

<* Saves `server_typed` as the room's server in last_room.toml (the slot name kept), and shows its address now. *>
fn void OverlayArchipelagoClient.remember_server(&self, OverlayModel* model, String app_folder, String server_typed,
	String slot_name)
{
	{
		model.mutex.lock();
		defer model.mutex.unlock();
		self.server.clear();
		self.server.append(server_address_of(tmem, server_typed));
	}
	if (app_folder.len == 0) return;
	String folder = fs::join(tmem, app_folder, archipelago_slot_lock::ARCHIPELAGO_FOLDER_NAME);
	String text = remembered_room_text(tmem, { .server = server_typed, .slot_name = slot_name });
	bool saved = @ok(fs::make_path(folder)) && @ok(fs::write_all(fs::join(tmem, folder, REMEMBERED_ROOM_FILE), text));
	if (!saved)
	{
		// joining still works: only the next start (and the window) keep the old address
		self.add_log_line("The new server address couldn't be saved in the randomizer's folder.", ERROR);
	}
}

<* Leaves the room and gives up the claim on the slot; `line` (if any) goes into the log. *>
fn void OverlayArchipelagoClient.leave_room(&self, OverlayModel* model, String line)
{
	String app_folder;
	{
		model.mutex.lock();
		defer model.mutex.unlock();
		app_folder = model.app_folder.copy(tmem);
	}
	archipelago::disconnect();
	archipelago_slot_lock::release(app_folder, self.me);
	self.joined = false;
	if (line.len > 0) self.add_log_line(line);
}

fn void OverlayArchipelagoClient.show_blocked(&self, OverlayModel* model)
{
	model.mutex.lock();
	defer model.mutex.unlock();
	self.show(WINDOW_HAS_SLOT, "The randomizer window is joined as this slot: disconnect it there first.");
}

<* Refreshes the claim on the slot, and leaves when another holder took it at the same moment (slot lock, step 3). *>
fn void OverlayArchipelagoClient.keep_claim(&self, OverlayModel* model)
{
	long now = archipelago_slot_lock::now_ms(wall_clock::now_nanoseconds());
	if (now - self.last_heartbeat_ms < archipelago_slot_lock::HEARTBEAT_INTERVAL_MS) return;
	self.last_heartbeat_ms = now;
	String app_folder;
	String server;
	String slot_name;
	{
		model.mutex.lock();
		defer model.mutex.unlock();
		app_folder = model.app_folder.copy(tmem);
		server = self.server.copy_str(tmem);
		slot_name = self.slot_name.copy_str(tmem);
	}
	SlotClaim? found = archipelago_slot_lock::read_claim(tmem, app_folder);
	bool has_found = @ok(found);
	SlotClaim found_claim = found ?? (SlotClaim){};
	if (archipelago_slot_lock::lost_to_other(has_found, found_claim, self.me, now))
	{
		archipelago::disconnect();
		self.joined = false;
		self.add_log_line(string::tformat("%s joined as this slot at the same moment: the overlay left the room.",
			found_claim.holder.kind.display_name), ERROR);
		return;
	}
	(void)archipelago_slot_lock::write_claim(app_folder, { .holder = self.me, .server = server, .slot_name = slot_name, .heartbeat_ms = now });
}

<* Takes what the library received since the last look. *>
fn void OverlayArchipelagoClient.take_server_news(&self)
{
	ConnectionStatus status = archipelago::status();
	if (status != self.status)
	{
		self.status = status;
		if (status == REFUSED) self.add_log_line("The room refused the slot: check the password (and the slot name in the window's Archipelago tab).", ERROR);
		if (status == AUTHENTICATED) self.add_log_line("Joined the room from the overlay.");
	}
	for (usz taken = 0; taken < LOG_LINES_PER_LOOK; taken++)
	{
		LogLine? line = archipelago::next_log_line(tmem);
		if (catch line) break;
		self.add_log_line(line.text, line.kind);
	}
	if (archipelago::take_items_cleared()) self.received_item_ids.clear();
	while (try item = archipelago::next_received_item()) self.received_item_ids.push(item.item_id);
	while (try location_id = archipelago::next_checked_location())
	{
		if (!self.checked_locations.contains(location_id)) self.checked_locations.push(location_id);
	}
	// scouts aren't asked for here: drain any, so the queue never grows
	while (try scouted = archipelago::next_scouted_item(tmem)) {}
}

<* The room's slot data, once per connection: is the seed switched on this slot's? and its records. *>
fn void OverlayArchipelagoClient.read_slot_data(&self)
{
	if (self.has_records) return;
	String? seed_json = archipelago::slot_data(tmem, "seed");
	if (catch seed_json) return;
	self.has_records = true;
	String seed;
	if (try parsed = json::tparse(seed_json)) if (parsed.is_string()) seed = parsed.s;
	self.slot_seed_matches = seed.len > 0 && seed == self.slot_file.seed;
	if (!self.slot_seed_matches)
	{
		self.add_log_line("The seed switched on isn't this slot's seed: switch your slot's seed on (the window's Install Seed to Game) and connect again.", ERROR);
		return;
	}
	Allocator arena = &self.slot_arena;
	Incoming[]? incoming = delivery::parse_incoming(arena, archipelago::slot_data(tmem, "incoming") ?? "");
	OwnItem[]? own_items = delivery::parse_own_items(arena, archipelago::slot_data(tmem, "own_items") ?? "");
	if (catch incoming)
	{
		self.add_log_line("The room sent no list of the items other players hold for you: items can't be handed to the game.", ERROR);
		return;
	}
	self.incoming = incoming;
	self.own_items = own_items ?? (OwnItem[]){};
	self.record_keys = delivery::record_keys(arena, incoming);
}

<* The records the room has sent this slot (their keys), in tmem. *>
fn String[] OverlayArchipelagoClient.sent_record_keys(&self)
{
	List{usz} places;
	places.tinit();
	delivery::sent_records(self.incoming, self.received_item_ids.array_view(), self.checked_locations.array_view(),
		self.own_items, &places);
	String[] keys = mem::temp_array(String, places.len());
	foreach (usz index, place : places) keys[index] = self.record_keys[place];
	return keys;
}

<* Step 6 of the window: one look at the seed's saves; sends the room the checks they show that it doesn't have. *>
fn void OverlayArchipelagoClient.send_checks_in_saves(&self, OverlayModel* model)
{
	SaveTarget? target = saves::target_for(tmem, &model.environment, model.mods_folder);
	if (catch target) return;
	SaveLook found = self.save_watcher.look(tmem, target, fs::basename(self.seed_folder), wall_clock::now_nanoseconds());
	if (found.written_saves.len == 0) return;
	List{long} known;
	known.tinit();
	known.push_all(self.checked_locations.array_view());
	known.push_all(self.sent_checks.array_view());
	usz before = (usz)known.len();
	// the scan's placed objects: read and replaced by this same thread (follow_locations), so no lock is needed
	CheckObjectKeys* object_keys = model.has_locations ? &model.check_object_keys : null;
	foreach (&written : found.written_saves) save_checks::add_checks_in_save(&written.save, self.tracked, object_keys, &known);
	if ((usz)known.len() == before) return;
	long[] new_checks = known.array_view()[before..];
	archipelago::send_checks(new_checks);
	self.sent_checks.push_all(new_checks);
	self.add_log_line(string::tformat("Checks: sent %d new check(s) from the save (%s).", new_checks.len, found.newest_slot_name));
}

<* The item a record holds, for the log (the checklist's archipelago_items.tsv), else its key; in tmem. *>
fn String record_item_name(OverlayModel* model, String key) @local
{
	model.mutex.lock();
	defer model.mutex.unlock();
	if (model.has_checklist)
	{
		if (try name = model.checklist.archipelago_record_item_name(key)) return name.tcopy();
	}
	return key.tcopy();
}

<* Step 7 of the window: hands the running game (this one) the next item other players sent, and sees the goal. *>
fn void OverlayArchipelagoClient.deliver_to_game(&self, OverlayModel* model)
{
	$if env::WIN32:
		if (!self.record_keys.ptr) return;
		InProcessMemory memory = game_memory::own_game_memory();
		GameData? data = game_memory::locate(&memory);
		// the title screen, or loading: look again later
		if (catch data) return;
		CourierStep? step = self.courier.step(&data, self.sent_record_keys(), (long)wall_clock::now_nanoseconds());
		if (catch step) return;
		switch (step.news)
		{
			case NOTHING:
				return;
			case NOT_A_SLOT_SEED:
				if (self.told_other_seed) return;
				self.told_other_seed = true;
				self.add_log_line("Items: the game isn't playing this slot's seed (or one made before items could be sent).", ERROR);
			case GOAL_REACHED:
				archipelago::send_goal_done();
				self.add_log_line("Goal: Ganon is defeated! The room is told your goal is done.");
			case SIGNALLED:
				self.add_log_line(string::tformat("Items: sending %s to the game...", record_item_name(model, step.key)));
			case SIGNALLED_AGAIN:
				self.add_log_line(string::tformat("Items: %s hasn't arrived yet (the game may be busy): sending it again.", record_item_name(model, step.key)));
			case ARRIVED:
				self.add_log_line(string::tformat("Items: %s arrived in the game.", record_item_name(model, step.key)));
			case SET_ASIDE:
				self.add_log_line(string::tformat("Items: %s didn't arrive after %d tries: set aside until you connect again.", record_item_name(model, step.key), delivery::MAX_TRIES), ERROR);
		}
	$endif
}

<* The tracker: marks in the checklist what the room says (as the window's share_room_with_checklist), when it changed. *>
fn void OverlayArchipelagoClient.mark_room_in_checklist(&self, OverlayModel* model)
{
	usz room_size = (usz)(self.checked_locations.len() + self.sent_checks.len() + self.received_item_ids.len());
	if (room_size == self.marked_room_size) return;
	List{long} checked;
	checked.tinit();
	checked.push_all(self.checked_locations.array_view());
	checked.push_all(self.sent_checks.array_view());
	ArchipelagoRoomState room = {
		.checked_location_names = location_names_of(&self.slot_file, checked.array_view()),
		.received_record_keys = self.record_keys.ptr ? self.sent_record_keys() : (String[]){},
	};
	model.mutex.lock();
	defer model.mutex.unlock();
	// the checklist of another seed (or none yet): marked once it is this seed's
	if (!model.has_checklist || !fs::same_path(model.checklist.seed_folder, self.seed_folder)) return;
	self.marked_room_size = room_size;
	if (!model.checklist.apply_archipelago_room(room)) return;
	model.progress_unsaved = true;
	model.refresh_status();
}

<* The state the view shows, from what the thread knows now. *>
fn void OverlayArchipelagoClient.publish_state(&self, OverlayModel* model)
{
	model.mutex.lock();
	defer model.mutex.unlock();
	if (self.state == WINDOW_HAS_SLOT && !self.joined) return;
	if (self.joined)
	{
		switch (self.status)
		{
			case AUTHENTICATED:
				self.show(JOINED, string::tformat("Joined as %s.", self.slot_name));
			default:
				self.show(CONNECTING, string::tformat("Joining %s...", self.server));
		}
		return;
	}
	if (!self.has_slot_file)
	{
		self.show(NOT_A_SLOT_SEED, "The seed switched on isn't an Archipelago slot seed.");
		return;
	}
	if (self.slot_name.len() == 0)
	{
		self.show(NO_ROOM, "Join the room once in the randomizer window's Archipelago tab: the overlay joins the room it remembers.");
		return;
	}
	if (self.was_refused)
	{
		self.show(REFUSED, "The room refused the slot: check the password and connect again.");
		return;
	}
	self.show(IDLE, string::tformat("Room %s, slot %s.", self.server, self.slot_name));
}

<* Writes the log's lines into the seed's archipelago_log.txt when they changed (the overlay's window shows it). *>
fn void OverlayArchipelagoClient.write_log(&self, OverlayModel* model)
{
	if (!self.log_unwritten || !self.seed_folder.len) return;
	if (!fs::is_dir(self.seed_folder)) return;
	String text = archipelago_log::file_text(tmem, self.log_lines.array_view(), LOG_LINE_LIMIT);
	if (@ok(fs::write_atomic(fs::join(tmem, self.seed_folder, overlayinstall::ARCHIPELAGO_LOG_FILE_NAME), text)))
	{
		self.log_unwritten = false;
	}
}
