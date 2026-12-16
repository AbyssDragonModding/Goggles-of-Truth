// The window's Archipelago tab (src/ui/pages/archipelago.xml): play a slot of an Archipelago (AP) multiworld room.
// Debug builds only: the module exists only with the GOGGLES_ARCHIPELAGO feature (project.json's `debug` target), as
// does the page (layout::ARCHIPELAGO_TAB) and App's `archipelago_tab`.
//
// The page is three numbered steps, in the order a player does them:
// 1. Your player file. Make Player File writes <slot name>.yaml (the slot name and the window's current settings as the
//    slot plan, archipelago/slot_plan.c3, with a new random seed name) and goggles_of_truth.apworld (the game's world,
//    archipelago/apworld_package.c3) into the archipelago folder next to the program, for the room's host. Install Into
//    Archipelago puts both into the Archipelago on this computer (platform/archipelago_install.c3), for a player who
//    hosts the room.
// 2. Join the room. Join Room connects as the slot; once the room has taken the slot, the tab gets the slot's seed
//    ready by itself (the seed light): the seed folder already there is used again (and switched on), otherwise the tab
//    asks the server what is at each of the slot's locations (scouting) and the window's worker makes the seed with
//    exactly those items (archipelago/slot_seed.c3, generator.Request.given_placements), as GoT_AP_<seed>.
//    The seed goes into the game chosen on the main tab (its output folder: Longshot, Triforce, Fritchii, Lichii),
//    where it is switched on, the others off (as Play This Seed does). Install Seed to Game copies it into another
//    game chosen there after joining. The server and the slot name are remembered (archipelago/last_room.toml next to
//    the program); the password is not. The log's last lines go into the seed's folder for the in-game overlay's
//    Archipelago window (overlayinstall::ARCHIPELAGO_LOG_FILE_NAME).
// 3. Play. While joined, the tab watches by itself:
//    - checks: once a second it looks at the seed's saves (gamesave.SaveWatcher, as the Checklist tab's Track save)
//      and sends the room every location of the slot a save shows done that the room doesn't have yet
//      (archipelago/save_checks.c3);
//    - items and the goal: every 0.5 s it hands the running game the next item other players sent
//      (archipelago/delivery.c3, through the seed's mailbox) and tells the room once the game's goal flag is set. The
//      game light says what it found (platform/game_memory: no game, loading, this seed, another seed).
//    - the tracker: once a second it tells the Checklist (checklist_tab's ARCHIPELAGO_ROOM_CHANGED) which of the slot's
//      locations the room has as checked and which of the slot's items other players have sent, so the Checklist tab
//      and the in-game overlay (through checklist.toml) mark them. When the seed is made, archipelago_items.tsv goes
//      into its folder: whose item lies at each check, and the slot's items other players hold
//      (core/seedchecklist_archipelago.c3).
// The window and the in-game overlay (which can join the room itself: overlay/overlay_archipelago.c3) are never joined
// as the same slot at once: Join Room claims the slot (platform/archipelago_slot_lock), refreshes the claim while
// joined and gives it up on leaving. For the overlay, the seed's folder also gets archipelago_locations.tsv (the slot's
// locations, which the overlay can't work out without a scan of the game).
// The log's lines keep their kind (core/archipelago_log: chat, items sent and received, the server, errors), which the
// in-game overlay's Archipelago window colours.
//
// Model, update, view (AGENTS.md's ELM pattern):
// - Model: ArchipelagoModel: where the connection stands, the log lines, the items received (in the server's order),
//   the locations the server says are checked, and where the seed and the game stand. `apply` changes it by a
//   message and is pure (no Raven, no network), so the tests run it without a window
//   (test/ui/archipelago_tab_test.c3); so are the texts and colours of the three lights.
// - Update: `update` takes an ArchipelagoMessage. The buttons act on the connection (platform/archipelago.c3) and the
//   files, and log what they did; the window's timer (every 0.1 s) takes what the server sent (status, log lines,
//   items, checks, scouts) and applies each as a message, then takes the seed, the saves and the game one step on.
// - View: `show` writes the model into the widgets: the three lights, the counts, the buttons that apply now, and the
//   log (new lines are added; the whole list again only after old lines were dropped).
//
// Developer (Debug builds only: pages/archipelago_developer.xml, layout::ARCHIPELAGO_DEVELOPER_CARD): Export World Data writes the scanned game's items, locations and rules (archipelago/world_data.c3) into
// the program's archipelago folder, for scripts/build_apworld.c3.
module goggles::ui::archipelago_tab @feat(GOGGLES_ARCHIPELAGO);
import raven, goggles::ui::app, goggles::platform::archipelago;
import goggles::archipelago::world_data, goggles::archipelago::slot_plan, goggles::archipelago::slot_seed;
import goggles::ui::mod_manager_tab, goggles::ui::checklist_tab, goggles::generator::fill, goggles::game::world;
import goggles::archipelago::save_checks, goggles::platform::gamesave, goggles::platform::saves;
import goggles::archipelago::delivery, goggles::generator::patches;
import goggles::platform::wall_clock, goggles::core::seedchecklist, goggles::platform::game_memory;
import std::encoding::json, std::collections::object;
import goggles::core::fs, goggles::generator::generator, goggles::settings::settings;
import goggles::archipelago::apworld_package, goggles::platform::archipelago_install;
import goggles::platform::longshot, goggles::platform::modsfolders, goggles::formats::toml;
import goggles::ui::themes, goggles::platform::overlayinstall, goggles::core::archipelago_log;
import goggles::platform::archipelago_slot_lock;
import std::collections::list, std::collections::map;

// ------------------------------------------------------------------------------------------------- the model

<* The most log lines kept: the oldest go first. *>
const usz LOG_LINE_LIMIT = 1000;
<* The most queued lines one timer tick takes, so a burst (a full item list on connect) can't stall the window. *>
const usz LOG_LINES_PER_TICK = 200;

<* What can happen on the tab. The payload fields follow `kind`. *>
enum ArchipelagoMessageKind : char
{
	<* the window's timer: take what the server sent *>
	TIMER_TICKED,
	<* the Join Room button (reads the fields) *>
	CONNECT_REQUESTED,
	DISCONNECT_REQUESTED,
	<* the Send button: say the chat field's text in the room *>
	SAY_REQUESTED,
	<* the Export World Data button: write the apworld's world data from the scanned game *>
	EXPORT_REQUESTED,
	<* the Export Player Settings button: write the player's settings file (slot name and slot plan) *>
	EXPORT_PLAYER_REQUESTED,
	<* the connection's status is now `status` *>
	STATUS_CHANGED,
	<* a line for the log: `text` (borrowed; the model copies it) of kind `log_kind` *>
	LOG_LINE_ARRIVED,
	<* the server gave `item` *>
	ITEM_RECEIVED,
	<* the server said to forget every received item (the whole list follows again) *>
	ITEMS_CLEARED,
	<* the server says `location_id` is checked *>
	LOCATION_CHECKED,
	<* the server answered a scout: `scout`, whose item's owner and name are `scout_player_name` and
	   `scout_item_name` (borrowed; the model copies them) *>
	SCOUT_ARRIVED,
	<* the Install Into Archipelago button *>
	INSTALL_REQUESTED,
	<* the Install Seed to Game button *>
	INSTALL_SEED_REQUESTED,
	<* the slot's seed is now `seed_state` (the timer's seed step) *>
	SEED_STATE_CHANGED,
	<* the running game is now `game_state` (the timer's look at the game) *>
	GAME_STATE_CHANGED,
}

<* Where the slot's seed stands (the seed light). *>
enum SeedState : char
{
	<* not joined to a room yet *>
	NO_ROOM,
	<* joined: about to look for the seed or make it *>
	CHECKING,
	<* the game is being scanned first (the seed needs the scanned game) *>
	WAITING_FOR_SCAN,
	<* asking the room what is at the slot's locations, then making the seed *>
	MAKING,
	<* the seed folder is there *>
	READY,
	<* it can't be made: the log says why *>
	PROBLEM,
}

<* What the tab finds of the running game (the game light). *>
enum GameState : char
{
	<* not joined, so not looked at *>
	NOT_WATCHED,
	<* no game running in Longshot *>
	NOT_RUNNING,
	<* the game runs but its data isn't there yet (the title screen, or loading) *>
	LOADING,
	<* the game runs this slot's seed: items can be handed over *>
	THIS_SEED,
	<* the game runs another seed (or one made before items could be sent) *>
	OTHER_SEED,
	<* reading the running game is Windows only for now *>
	CANT_WATCH,
}

<* A light's colour: what the theme's code colours show it as. *>
enum LightColor : char
{
	OFF,
	BUSY,
	GOOD,
	BAD,
}

<* A status light: its text (a constant) and colour. *>
struct Light
{
	String text;
	LightColor color;
}

struct ArchipelagoMessage
{
	ArchipelagoMessageKind kind;
	ConnectionStatus status;
	String text;
	ReceivedItem item;
	long location_id;
	Scout scout;
	String scout_player_name;
	String scout_item_name;
	LogKind log_kind;
	SeedState seed_state;
	GameState game_state;
}

<* The slot data the tab keeps (the apworld's fill_slot_data). *>
const String[] SLOT_DATA_KEYS = { "seed", "settings_string", "locations_hash", "incoming", "own_items", "room" };

<* A scout's answer for one of this slot's locations that holds another player's item: who and what (owned). *>
struct ScoutOwner
{
	long location_id;
	String player_name;
	String item_name;
}

struct ArchipelagoModel
{
	alloc::Allocator allocator;
	ConnectionStatus status;
	<* the log, oldest first (owned; at most LOG_LINE_LIMIT), and each line's kind (the in-game overlay colours them) *>
	List{String} log_lines;
	List{LogKind} log_kinds;
	<* how many of the oldest lines were dropped since the view last drew the whole list *>
	usz dropped_log_line_count;
	<* the items the server gave, in its order (its item index is the position) *>
	List{ReceivedItem} received_items;
	<* the locations the server says are checked, each once *>
	List{long} checked_locations;
	<* the seed step: how many scout answers it waits for (0: not scouting), and those in so far *>
	usz scouts_expected;
	List{Scout} scouts;
	<* the scouted locations holding other players' items: whose and what, for the tracker (archipelago_items.tsv) *>
	List{ScoutOwner} scout_owners;
	<* the checks found in the slot's saves and sent to the room since connecting *>
	List{long} sent_checks;
	<* every log line added so far (the list keeps only the last LOG_LINE_LIMIT): a change means new lines *>
	usz log_line_total;
	<* the seed light and the game light *>
	SeedState seed_state;
	GameState game_state;
}

fn void ArchipelagoModel.init(&self, alloc::Allocator allocator)
{
	*self = { .allocator = allocator, .status = IDLE, .seed_state = NO_ROOM, .game_state = NOT_WATCHED };
	self.log_lines.init(allocator);
	self.log_kinds.init(allocator);
	self.received_items.init(allocator);
	self.checked_locations.init(allocator);
	self.scouts.init(allocator);
	self.scout_owners.init(allocator);
	self.sent_checks.init(allocator);
}

fn void ArchipelagoModel.free(&self)
{
	foreach (line : self.log_lines) line.free(self.allocator);
	self.log_lines.free();
	self.log_kinds.free();
	self.received_items.free();
	self.checked_locations.free();
	self.clear_scouts();
	self.scouts.free();
	self.scout_owners.free();
	self.sent_checks.free();
}

<* Forgets the scouts' answers (a seed made, a join, a connection closed). *>
fn void ArchipelagoModel.clear_scouts(&self)
{
	self.scouts.clear();
	foreach (owner : self.scout_owners)
	{
		owner.player_name.free(self.allocator);
		owner.item_name.free(self.allocator);
	}
	self.scout_owners.clear();
}

<* Adds a line of kind `kind` to the log (copied), dropping the oldest past LOG_LINE_LIMIT. *>
fn void ArchipelagoModel.add_log_line(&self, String line, LogKind kind = INFO)
{
	if ((usz)self.log_lines.len() >= LOG_LINE_LIMIT)
	{
		// why !!: the list is full here, so it has a first line
		String oldest = self.log_lines.pop_first()!!;
		oldest.free(self.allocator);
		(void)self.log_kinds.pop_first();
		self.dropped_log_line_count++;
	}
	self.log_lines.push(line.copy(self.allocator));
	self.log_kinds.push(kind);
	self.log_line_total++;
}

<*
 Changes the model by `message`. Pure: only the messages that carry what happened (STATUS_CHANGED, LOG_LINE_ARRIVED,
 ITEM_RECEIVED, ITEMS_CLEARED, LOCATION_CHECKED) change it; the requests and the timer are `update`'s.
*>
fn void ArchipelagoModel.apply(&self, ArchipelagoMessage message)
{
	switch (message.kind)
	{
		case STATUS_CHANGED:
			if (message.status == self.status) return;
			self.status = message.status;
			// a line too, so the log shows when the connection came and went among the server's messages
			self.add_log_line(status_text(message.status), status_log_kind(message.status));
			switch (message.status)
			{
				case AUTHENTICATED:
					// joined (again, after the connection dropped): the seed step looks for the slot's seed
					if (self.seed_state == NO_ROOM) self.seed_state = CHECKING;
				case CONNECTING:
				case CONNECTED:
					// on the way to joining: the seed step Join Room started waits for the slot
					break;
				case IDLE:
				case REFUSED:
				case UNAVAILABLE:
					// not joined: the game isn't watched, and a seed not made yet waits for the next join (one
					// already made stays ready: it is in its folder)
					self.game_state = NOT_WATCHED;
					if (self.seed_state != READY) self.seed_state = NO_ROOM;
			}
		case LOG_LINE_ARRIVED:
			self.add_log_line(message.text, message.log_kind);
		case ITEM_RECEIVED:
			self.received_items.push(message.item);
		case ITEMS_CLEARED:
			self.received_items.clear();
		case LOCATION_CHECKED:
			if (!self.checked_locations.contains(message.location_id)) self.checked_locations.push(message.location_id);
		case SCOUT_ARRIVED:
			// only while a seed is being made (a late answer to a cancelled one is dropped)
			if (self.scouts_expected == 0) return;
			self.scouts.push(message.scout);
			if (!message.scout.own)
			{
				self.scout_owners.push({ .location_id = message.scout.location_id,
					.player_name = message.scout_player_name.copy(self.allocator),
					.item_name = message.scout_item_name.copy(self.allocator) });
			}
		case SEED_STATE_CHANGED:
			self.seed_state = message.seed_state;
		case GAME_STATE_CHANGED:
			self.game_state = message.game_state;
		case TIMER_TICKED:
		case INSTALL_SEED_REQUESTED:
		case INSTALL_REQUESTED:
		case CONNECT_REQUESTED:
		case DISCONNECT_REQUESTED:
		case SAY_REQUESTED:
		case EXPORT_REQUESTED:
		case EXPORT_PLAYER_REQUESTED:
			break;
	}
}

<* The connection's text (the log's line when it changes). *>
fn String status_text(ConnectionStatus status)
{
	switch (status)
	{
		case IDLE: return "Not connected";
		case CONNECTING: return "Connecting...";
		case CONNECTED: return "Connected: sending the slot...";
		case AUTHENTICATED: return "Connected as your slot";
		case REFUSED: return "The server refused the slot (check the slot name and password)";
		case UNAVAILABLE: return "Archipelago isn't available in this build on this platform";
	}
}

<* The log kind of a connection status's line: a refused slot or a missing library is an error. *>
fn LogKind status_log_kind(ConnectionStatus status)
{
	switch (status)
	{
		case REFUSED:
		case UNAVAILABLE: return ERROR;
		default: return CLIENT;
	}
}

<* The server light. *>
fn Light server_light(ConnectionStatus status)
{
	switch (status)
	{
		case IDLE: return { "● Server: not joined", OFF };
		case CONNECTING: return { "● Server: joining...", BUSY };
		case CONNECTED: return { "● Server: sending your slot...", BUSY };
		case AUTHENTICATED: return { "● Server: joined", GOOD };
		case REFUSED: return { "● Server: refused (slot name or password?)", BAD };
		case UNAVAILABLE: return { "● Server: not in this build", BAD };
	}
}

<* The seed light. *>
fn Light seed_light(SeedState state)
{
	switch (state)
	{
		case NO_ROOM: return { "● Seed: join the room first", OFF };
		case CHECKING: return { "● Seed: looking for it...", BUSY };
		case WAITING_FOR_SCAN: return { "● Seed: scanning the game first...", BUSY };
		case MAKING: return { "● Seed: making it...", BUSY };
		case READY: return { "● Seed: ready", GOOD };
		case PROBLEM: return { "● Seed: can't be made (see the log)", BAD };
	}
}

<* The game light. *>
fn Light game_light(GameState state)
{
	switch (state)
	{
		case NOT_WATCHED: return { "● Game: join the room first", OFF };
		case NOT_RUNNING: return { "● Game: not running", OFF };
		case LOADING: return { "● Game: starting...", BUSY };
		case THIS_SEED: return { "● Game: running your seed", GOOD };
		case OTHER_SEED: return { "● Game: running another seed", BAD };
		case CANT_WATCH: return { "● Game: can't be watched here (Windows only)", BAD };
	}
}

<*
 The server address to join from what was typed or pasted, in `allocator`: the room page's "/connect host:port" line,
 a ws:// or wss:// address and spaces around it are all taken; empty means DEFAULT_SERVER_ADDRESS.
*>
fn String server_address_from(alloc::Allocator allocator, String typed)
{
	String address = typed.trim();
	if (address.starts_with("/connect ")) address = address["/connect ".len..].trim();
	foreach (scheme : (String[]){ "wss://", "ws://" })
	{
		if (address.starts_with(scheme)) address = address[scheme.len..];
	}
	// a pasted address may end in "/" or a line's end
	address = address.trim("/ \t\r\n");
	if (address.len == 0) return archipelago::DEFAULT_SERVER_ADDRESS.copy(allocator);
	return address.copy(allocator);
}

<* The counts line, in `allocator`. *>
fn String counts_text(alloc::Allocator allocator, ArchipelagoModel* model)
{
	return string::format(allocator, "Items received: %d   ·   Locations checked: %d", model.received_items.len(),
		model.checked_locations.len());
}

<* Connect applies when nothing is connected or trying (a refused slot can try again). *>
fn bool can_connect(ConnectionStatus status) => status == IDLE || status == REFUSED;
<* Disconnect applies while connected or trying. *>
fn bool can_disconnect(ConnectionStatus status) => status == CONNECTING || status == CONNECTED || status == AUTHENTICATED;

<* The folder Export World Data writes to: "archipelago" in the program's own folder, in `allocator`. *>
fn String export_folder(alloc::Allocator allocator, String app_dir) => fs::join(allocator, app_dir, "archipelago");

<* The longest slot name Archipelago takes. *>
const usz SLOT_NAME_LIMIT = 16;

<* Why a player settings file can't be written for this slot name, or "" when it can. *>
fn String player_name_problem(String slot_name)
{
	String name = slot_name.trim();
	if (name.len == 0) return "Type your slot name first: it is your player name in the room.";
	if (name.len > SLOT_NAME_LIMIT) return "Archipelago slot names are at most 16 characters.";
	return "";
}

<* The player settings file's name for `slot_name`: letters, digits, '-' and '_' kept, the rest '_', and ".yaml". *>
fn String player_file_name(alloc::Allocator allocator, String slot_name)
{
	String name = slot_name.trim().copy(allocator);
	foreach (&c : name)
	{
		if (!(c.is_alnum() || *c == '-' || *c == '_')) *c = '_';
	}
	String file_name = string::format(allocator, "%s.yaml", name);
	name.free(allocator);
	return file_name;
}

<*
 The player settings file (Archipelago's player YAML) of `slot_name` playing the slot plan `plan_json`, in `allocator`.
 The plan is one single-quoted YAML scalar: JSON has no line breaks here, and a quote in it is doubled.
*>
fn String player_settings_yaml(alloc::Allocator allocator, String slot_name, String plan_json) => @pool()
{
	DString out;
	out.tinit();
	out.append("# Archipelago player settings, written by the Goggles of Truth randomizer (Archipelago tab).\n");
	out.append("# The slot plan is the randomizer's settings worked out for this player: make a new file to change them.\n");
	out.appendf("name: '%s'\n", slot_name.trim().treplace("'", "''"));
	out.appendf("game: %s\n", world_data::GAME_NAME);
	out.appendf("%s:\n", world_data::GAME_NAME);
	out.appendf("  slot_plan: '%s'\n", plan_json.treplace("'", "''"));
	return out.copy_str(allocator);
}

<* Why Join Room can't start with this slot name, or "" when it can. *>
fn String connect_problem(String slot_name)
{
	if (slot_name.trim().len == 0) return "Type your slot name first (step 1: your player name in the room).";
	return "";
}

<* The file the last room joined is remembered in, in the export folder. *>
const String REMEMBERED_ROOM_FILE = "last_room.toml";

<* What the tab remembers of the last room joined (never its password). *>
struct RememberedRoom
{
	String server;
	String slot_name;
}

<* `text` as a TOML basic string (quotes and backslashes escaped, control characters dropped). *>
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

<* The remembered room file's text, in `allocator`. *>
fn String remembered_room_text(alloc::Allocator allocator, RememberedRoom room) => @pool()
{
	DString out;
	out.tinit();
	out.append("# The last Archipelago room the window's Archipelago tab joined (its password is never kept).\n");
	out.append("server = ");
	append_toml_text(&out, room.server.trim());
	out.append("\nslot_name = ");
	append_toml_text(&out, room.slot_name.trim());
	out.append("\n");
	return out.copy_str(allocator);
}

<* The room remembered in `text`, its texts in `allocator`; a field missing or unreadable keeps its default. *>
fn RememberedRoom remembered_room_from(alloc::Allocator allocator, String text)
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

// ------------------------------------------------------------------------------------------------- the tab

struct ArchipelagoTab
{
	// widgets (archipelago.xml)
	TextInput server_input;
	TextInput slot_input;
	TextInput password_input;
	TextInput say_input;
	Widget connect_button;
	Widget disconnect_button;
	Widget say_button;
	Label install_status_label;
	Label server_light_label;
	Label seed_light_label;
	Label game_light_label;
	Label counts_label;
	ListView log_list;

	ArchipelagoModel model;
	<* step 6: the slot seed's saves read so far, the ticks since the last look, and the slot's locations (in
	   `tracked_arena`; made at the first look after connecting, for `tracked_seed`) *>
	SaveWatcher save_watcher;
	uint save_ticks;
	DynamicArenaAllocator tracked_arena;
	TrackedLocation[] tracked;
	String tracked_seed;
	<* `tracked` was worked out for `tracked_seed` (it isn't when only the items below were read for it: the item
	   step runs while the seed is still being made, and the save step looks after) *>
	bool has_tracked_locations;
	bool told_no_seed_folder;
	<* step 7: the items other players found for this slot (the room's slot data; in `tracked_arena`, for
	   `tracked_seed`), their record keys and item names, and the courier handing them to the running game *>
	Incoming[] incoming;
	OwnItem[] own_items;
	String[] record_keys;
	String[] record_item_names;
	Courier courier;
	uint delivery_ticks;
	bool told_not_a_slot_seed;
	bool told_no_game;
	<* the seed step: the generator job making the slot's seed was started (its end is when the window isn't busy) *>
	bool seed_job_started;
	<* the seed light's job was the scan the tab started *>
	bool scan_started;
	<* a button pressed before the game was scanned (Make Player File, Install, Export World Data): it started the
	   scan, and is pressed again by itself when the scan ends, so the player presses it once *>
	bool has_button_after_scan;
	ArchipelagoMessageKind button_after_scan;
	<* the slot's seed folder the seed step last found or made (Install Seed to Game copies it), "" before *>
	DString ready_seed_folder;
	<* the overlay's copy of the log: the model's log_line_total when it was last written *>
	usz overlay_log_line_total;
	<* the tracker: how big the room's news was when last shared with the Checklist, and the looks since *>
	usz shared_room_size;
	uint looks_since_room_shared;
	<* how many of the model's log lines the list shows *>
	usz shown_log_line_count;
	bool model_made;
	<* the app's folder, for the remembered room (borrowed from the app) *>
	String app_dir;
	<* this window holds the claim on the slot it joins (platform/archipelago_slot_lock), and when it last wrote it *>
	bool holds_slot_claim;
	long slot_claim_written_ms;
}

<* Finds the page's widgets. A fault is app::WINDOW_FAILED (made with app::fail). *>
fn void? ArchipelagoTab.init(&self, alloc::Allocator allocator, Widget root)
{
	*self = {};
	self.server_input = (TextInput)app::find(root, "ap_server", TEXT_INPUT)!;
	self.slot_input = (TextInput)app::find(root, "ap_slot", TEXT_INPUT)!;
	self.password_input = (TextInput)app::find(root, "ap_password", TEXT_INPUT)!;
	self.say_input = (TextInput)app::find(root, "ap_say", TEXT_INPUT)!;
	self.connect_button = app::find_widget(root, "ap_connect")!;
	self.disconnect_button = app::find_widget(root, "ap_disconnect")!;
	self.say_button = app::find_widget(root, "ap_say_send")!;
	self.install_status_label = (Label)app::find(root, "ap_install_status", LABEL)!;
	self.server_light_label = (Label)app::find(root, "ap_light_server", LABEL)!;
	self.seed_light_label = (Label)app::find(root, "ap_light_seed", LABEL)!;
	self.game_light_label = (Label)app::find(root, "ap_light_game", LABEL)!;
	self.counts_label = (Label)app::find(root, "ap_counts", LABEL)!;
	self.log_list = (ListView)app::find(root, "ap_log", LIST_VIEW)!;
	self.password_input.set_password(true);
	self.model.init(allocator);
	self.save_watcher.init(allocator);
	self.tracked_arena.init(allocator, 64 * 1024);
	self.courier.init(allocator);
	self.ready_seed_folder.init(allocator);
	self.model_made = true;
	self.model.status = archipelago::status();
}

<* Closes the connection and frees the model (the window is closing). *>
fn void ArchipelagoTab.free(&self)
{
	archipelago::disconnect();
	self.give_up_slot_claim();
	if (self.model_made)
	{
		self.model.free();
		self.save_watcher.free();
		self.tracked_arena.free();
		self.courier.free();
		self.ready_seed_folder.free();
	}
	self.model_made = false;
}

<* The actions of archipelago.xml. *>
fn void bind_actions(App* app)
{
	app.bind_action("ap.connect", &on_connect);
	app.bind_action("ap.disconnect", &on_disconnect);
	app.bind_action("ap.say", &on_say);
	app.bind_action("ap.export", &on_export);
	app.bind_action("ap.export_player", &on_export_player);
	app.bind_action("ap.install", &on_install);
	app.bind_action("ap.install_seed", &on_install_seed);
	app.archipelago_tab.recall_room(app);
	app.archipelago_tab.show();
}

<*
 Claims the slot before joining it (platform/archipelago_slot_lock, step 1 and 2): false, with the log saying why,
 when the in-game overlay is joined as it now.
*>
fn bool ArchipelagoTab.claim_slot(&self, String server_address, String slot_name) => @pool()
{
	if (!self.app_dir.ptr) return true;
	SlotHolder me = archipelago_slot_lock::this_program(WINDOW);
	long now = archipelago_slot_lock::now_ms(wall_clock::now_nanoseconds());
	if (try found = archipelago_slot_lock::read_claim(tmem, self.app_dir))
	{
		if (archipelago_slot_lock::blocks(found, me, server_address, slot_name, now))
		{
			self.model.add_log_line(string::tformat("%s is joined as %s: disconnect it there first (its Archipelago window), then join here.",
				found.holder.kind.display_name, slot_name.trim()), ERROR);
			return false;
		}
	}
	SlotClaim claim = { .holder = me, .server = server_address, .slot_name = slot_name.trim(), .heartbeat_ms = now };
	// a folder that can't be written only loses the guard: the window still joins
	(void)archipelago_slot_lock::write_claim(self.app_dir, claim);
	self.holds_slot_claim = true;
	self.slot_claim_written_ms = now;
	return true;
}

<*
 While joined: refreshes the claim on the slot every few seconds, and leaves the room when the overlay claimed it at
 the same moment (step 3); gives the claim up once the room refused the slot. True when the log changed.
*>
fn bool ArchipelagoTab.keep_slot_claim(&self) => @pool()
{
	if (!self.holds_slot_claim) return false;
	long now = archipelago_slot_lock::now_ms(wall_clock::now_nanoseconds());
	bool heartbeat_due = now - self.slot_claim_written_ms >= archipelago_slot_lock::HEARTBEAT_INTERVAL_MS;
	// IDLE only once a heartbeat is due: right after Join Room the library may not say CONNECTING yet
	if (self.model.status == REFUSED || (self.model.status == IDLE && heartbeat_due))
	{
		self.give_up_slot_claim();
		return false;
	}
	if (!heartbeat_due) return false;
	self.slot_claim_written_ms = now;
	SlotHolder me = archipelago_slot_lock::this_program(WINDOW);
	SlotClaim? found = archipelago_slot_lock::read_claim(tmem, self.app_dir);
	SlotClaim found_claim = found ?? (SlotClaim){};
	if (archipelago_slot_lock::lost_to_other(@ok(found), found_claim, me, now))
	{
		archipelago::disconnect();
		self.holds_slot_claim = false;
		self.model.add_log_line(string::tformat("%s joined as this slot at the same moment: the window left the room.",
			found_claim.holder.kind.display_name), ERROR);
		return true;
	}
	(void)archipelago_slot_lock::write_claim(self.app_dir, { .holder = me,
		.server = server_address_from(tmem, self.server_input.get_text().str_view()),
		.slot_name = self.slot_input.get_text().str_view().trim(), .heartbeat_ms = now });
	return false;
}

<* Gives up the claim on the slot (leaving the room, or the window closing). *>
fn void ArchipelagoTab.give_up_slot_claim(&self)
{
	if (!self.holds_slot_claim) return;
	self.holds_slot_claim = false;
	if (self.app_dir.ptr) archipelago_slot_lock::release(self.app_dir, archipelago_slot_lock::this_program(WINDOW));
}

<* Fills the fields with the room remembered last time, and says where Install Into Archipelago would put the files. *>
fn void ArchipelagoTab.recall_room(&self, App* app) => @pool()
{
	self.app_dir = app.environment.app_dir;
	String path = fs::join(tmem, export_folder(tmem, self.app_dir), REMEMBERED_ROOM_FILE);
	if (try text = fs::read_all(tmem, path))
	{
		RememberedRoom room = remembered_room_from(tmem, (String)text);
		if (room.server.len > 0) self.server_input.set_text(room.server.zstr_tcopy());
		if (room.slot_name.len > 0) self.slot_input.set_text(room.slot_name.zstr_tcopy());
	}
	if (try folder = archipelago_install::find_folder(tmem, app.environment))
	{
		self.install_status_label.set_text(string::tformat("Archipelago found: %s", folder).zstr_tcopy());
	}
	else
	{
		self.install_status_label.set_text("No Archipelago found on this computer (only needed to host the room yourself).");
	}
}

<* Remembers the room in the fields (server, slot name, the Longshot switch) for next time; never the password. *>
fn void ArchipelagoTab.remember_room(&self) => @pool()
{
	if (!self.app_dir.ptr) return;
	RememberedRoom room = {
		.server = self.server_input.get_text().str_view(),
		.slot_name = self.slot_input.get_text().str_view(),
	};
	String folder = export_folder(tmem, self.app_dir);
	// a file that can't be written only means the fields start empty next time
	if (catch fs::make_path(folder)) return;
	(void)fs::write_all(fs::join(tmem, folder, REMEMBERED_ROOM_FILE), remembered_room_text(tmem, room));
}

<* Changes the model by `message` (acting on the connection for the requests) and shows it. *>
fn void update(App* app, ArchipelagoMessage message)
{
	ArchipelagoTab* self = &app.archipelago_tab;
	ArchipelagoModel* model = &self.model;
	switch (message.kind)
	{
		case TIMER_TICKED:
			bool looked = false;
			if (++self.save_ticks >= SAVE_LOOK_INTERVAL_TICKS)
			{
				self.save_ticks = 0;
				looked = self.send_checks_in_saves(app);
				self.share_room_with_checklist(app);
			}
			if (++self.delivery_ticks >= DELIVERY_INTERVAL_TICKS)
			{
				self.delivery_ticks = 0;
				if (self.deliver_to_game(app)) looked = true;
			}
			if (self.take_server_news()) looked = true;
			if (self.keep_slot_claim()) looked = true;
			if (model.scouts_expected > 0 && (usz)model.scouts.len() >= model.scouts_expected)
			{
				if (!finish_slot_seed(app, self)) model.apply({ .kind = SEED_STATE_CHANGED, .seed_state = PROBLEM });
			}
			if (self.take_seed_step(app)) looked = true;
			if (self.has_button_after_scan && !app.busy)
			{
				self.has_button_after_scan = false;
				if (app.world)
				{
					update(app, { .kind = self.button_after_scan });
					return;
				}
			}
			if (!looked) return;
		case CONNECT_REQUESTED:
			String slot_name = self.slot_input.get_text().str_view();
			String problem = connect_problem(slot_name);
			bool claimed;
			if (problem.len == 0)
			{
				@pool()
				{
					claimed = self.claim_slot(server_address_from(tmem, self.server_input.get_text().str_view()), slot_name);
				};
			}
			if (problem.len > 0)
			{
				model.add_log_line(problem);
			}
			else if (claimed)
			{
				@pool()
				{
					String server_address = server_address_from(tmem, self.server_input.get_text().str_view());
					model.add_log_line(string::tformat("Joining %s as %s...", server_address, slot_name.trim()));
					archipelago::connect(server_address, slot_name, self.password_input.get_text().str_view(), SLOT_DATA_KEYS);
				};
				self.remember_room();
				// the server will resend everything this slot has: start the counts from nothing
				model.received_items.clear();
				model.checked_locations.clear();
				model.scouts_expected = 0;
				model.clear_scouts();
				model.sent_checks.clear();
				self.forget_tracked_slot();
				self.seed_job_started = false;
				self.scan_started = false;
				model.apply({ .kind = SEED_STATE_CHANGED, .seed_state = CHECKING });
				self.take_server_news();
			}
		case DISCONNECT_REQUESTED:
			archipelago::disconnect();
			self.give_up_slot_claim();
			self.take_server_news();
		case SAY_REQUESTED:
			String text = self.say_input.get_text().str_view();
			if (text.trim().len == 0) return;
			if (model.status != AUTHENTICATED)
			{
				model.add_log_line("Connect first: chat and commands go to the room.");
			}
			else
			{
				archipelago::say(text);
				self.say_input.set_text("");
			}
		case EXPORT_REQUESTED:
			export_world_data(app, model);
			self.press_again_after_scan(app, message.kind);
		case EXPORT_PLAYER_REQUESTED:
			@pool()
			{
				(void)make_player_files(app, model, self.slot_input.get_text().str_view(), tmem);
			};
			self.remember_room();
			self.press_again_after_scan(app, message.kind);
		case INSTALL_REQUESTED:
			install_into_archipelago(app, model, self.slot_input.get_text().str_view());
			self.remember_room();
			self.press_again_after_scan(app, message.kind);
		case INSTALL_SEED_REQUESTED:
			self.install_seed_to_game(app);
		default:
			model.apply(message);
	}
	self.write_overlay_log(app);
	self.show();
}

<*
 Export World Data: writes the world data when the game is scanned and the window has no job running (the worker owns
 the scanned game while it runs); otherwise says what to do, starting the scan when it can.
*>
fn void export_world_data(App* app, ArchipelagoModel* model) @local
{
	if (!scanned_game_ready(app, model, "Export World Data")) return;
	@pool()
	{
		String problem;
		String? path = world_data::export_world_data(tmem, app.world, export_folder(tmem, app.environment.app_dir), &problem);
		if (catch failure = path)
		{
			if (failure == world_data::ID_CLASH || failure == world_data::PLAN_FAILED)
			{
				model.add_log_line(string::tformat("Export failed: %s.", problem), ERROR);
			}
			else
			{
				model.add_log_line("Export failed: the world data file couldn't be written.", ERROR);
			}
			return;
		}
		model.add_log_line(string::tformat("Exported %d items and %d locations to %s", app.world.items.count(),
			app.world.locations.len(), path));
	};
}

<* After a button that needs the scanned game: when that started the scan, the button is pressed again by itself
   once it ends (TIMER_TICKED). *>
fn void ArchipelagoTab.press_again_after_scan(&self, App* app, ArchipelagoMessageKind button)
{
	if (app.world || !app.busy) return;
	self.has_button_after_scan = true;
	self.button_after_scan = button;
}

<* The room's seed name from the slot data (the apworld sends it since 0.9.0), "" for an older room. *>
fn String slot_room(alloc::Allocator allocator) @local
{
	String room = slot_data_string(allocator, "room");
	return room.ptr ? room : "";
}

<*
 True when the scanned game can be read now: no job running (the worker owns the scanned game while it runs) and a
 game scanned. Otherwise says what to do in the log, starting the scan when it can.
*>
fn bool scanned_game_ready(App* app, ArchipelagoModel* model, String button) @local => @pool()
{
	if (app.busy)
	{
		model.add_log_line(string::tformat("%s: wait for the window's current job to finish, then press it again.", button));
		return false;
	}
	if (app.world) return true;
	if (app.start_quiet_scan())
	{
		model.add_log_line(string::tformat("%s: scanning the game first; it goes on by itself when the scan is done.", button));
	}
	else
	{
		model.add_log_line(string::tformat("%s: choose the game on the main tab first (this reads the scanned game).", button));
	}
	return false;
}

<*
 The .apworld of the scanned game (its world data packed with the package built into the program), in `allocator`;
 also written to the export folder, next to the player file. Faults: the log says why (the world data or the file).
*>
fn char[]? write_apworld(App* app, ArchipelagoModel* model, alloc::Allocator allocator) @local => @pool()
{
	String problem;
	String? world_data_text = world_data::world_data_json(tmem, app.world, tmem, &problem);
	if (catch failure = world_data_text)
	{
		if (failure == world_data::ID_CLASH || failure == world_data::PLAN_FAILED)
		{
			model.add_log_line(string::tformat("The game's world couldn't be written: %s.", problem), ERROR);
		}
		else
		{
			model.add_log_line("The game's world couldn't be written.", ERROR);
		}
		return failure~;
	}
	char[] apworld = apworld_package::pack(allocator, apworld_package::PACKAGE_FILES, world_data_text);
	String folder = export_folder(tmem, app.environment.app_dir);
	if (catch failure = fs::make_path(folder)) return failure~;
	if (catch failure = fs::write_atomic(fs::join(tmem, folder, apworld_package::FILE_NAME), apworld))
	{
		model.add_log_line(string::tformat("%s couldn't be written to %s.", apworld_package::FILE_NAME, folder), ERROR);
		return failure~;
	}
	return apworld;
}

<* What make_player_files wrote: the player file's name, path and text, and the .apworld's bytes (in the caller's allocator). *>
struct PlayerFiles
{
	String player_file_name;
	String player_file_path;
	String player_file;
	char[] apworld;
}

<*
 Make Player File: the window's current settings as this slot's plan, with a new random seed name, written to the
 export folder as <slot name>.yaml, with goggles_of_truth.apworld next to it: the two files the room's host needs.
 In `allocator`. Faults (the log says why): no slot name, the game not scanned yet (the scan is started), settings
 that make no seed, a file that can't be written.
*>
fn PlayerFiles? make_player_files(App* app, ArchipelagoModel* model, String slot_name, alloc::Allocator allocator) @local
{
	String problem = player_name_problem(slot_name);
	if (problem.len > 0)
	{
		model.add_log_line(problem);
		return NOT_FOUND~;
	}
	if (!scanned_game_ready(app, model, "Make Player File")) return NOT_FOUND~;
	PlayerFiles files;
	@pool()
	{
		Settings current = app.current_settings(tmem);
		char[10] seed_buffer;
		String seed = generator::random_seed(&seed_buffer);
		String? plan_json = slot_plan::slot_plan_json(tmem, app.world, &current, seed);
		if (catch failure = plan_json)
		{
			model.add_log_line("The player file wasn't made: these settings make no seed (try Generate on the main tab to see why).");
			return failure~;
		}
		files.apworld = write_apworld(app, model, allocator)!;
		String folder = export_folder(tmem, app.environment.app_dir);
		files.player_file_name = player_file_name(allocator, slot_name);
		files.player_file_path = fs::join(allocator, folder, files.player_file_name);
		files.player_file = player_settings_yaml(allocator, slot_name, plan_json);
		if (catch failure = fs::write_all(files.player_file_path, files.player_file))
		{
			model.add_log_line("The player file couldn't be written.", ERROR);
			return failure~;
		}
		model.add_log_line(string::tformat("Made the player file of %s (seed %s): %s, with %s next to it. Send both to the room's host, or press Install Into Archipelago if you host the room on this computer.",
			slot_name.trim(), seed, files.player_file_path, apworld_package::FILE_NAME));
	};
	return files;
}

<*
 Install Into Archipelago: puts the game's world (goggles_of_truth.apworld) into the Archipelago on this computer and
 this slot's player file into its Players folder. The player file already made for the slot name is used; without
 one, Make Player File runs first.
*>
fn void install_into_archipelago(App* app, ArchipelagoModel* model, String slot_name) @local => @pool()
{
	String? archipelago_folder = archipelago_install::find_folder(tmem, app.environment);
	if (catch archipelago_folder)
	{
		model.add_log_line(string::tformat("Install: no Archipelago found on this computer. Install it from archipelago.gg, or set %s to its folder. (Joining someone else's room needs no Archipelago: send the host your player file.)",
			archipelago_install::FOLDER_VARIABLE));
		return;
	}
	String problem = player_name_problem(slot_name);
	if (problem.len > 0)
	{
		model.add_log_line(problem);
		return;
	}
	if (!scanned_game_ready(app, model, "Install")) return;
	String existing_path = fs::join(tmem, export_folder(tmem, app.environment.app_dir), player_file_name(tmem, slot_name));
	char[] apworld;
	String player_file;
	if (try existing = fs::read_all(tmem, existing_path))
	{
		apworld = write_apworld(app, model, tmem) ?? {};
		if (!apworld.len) return;
		player_file = (String)existing;
	}
	else
	{
		PlayerFiles? files = make_player_files(app, model, slot_name, tmem);
		if (catch files) return;
		apworld = files.apworld;
		player_file = files.player_file;
	}
	if (catch archipelago_install::install(archipelago_folder, apworld_package::FILE_NAME, apworld,
		player_file_name(tmem, slot_name), player_file))
	{
		model.add_log_line(string::tformat("Install: the files couldn't be written into %s (is Archipelago running with them open, or does the folder need administrator rights?).", archipelago_folder), ERROR);
		return;
	}
	model.add_log_line(string::tformat("Installed into %s: %s in custom_worlds, %s in Players. Now generate the room (Generate in the Archipelago Launcher) and host it (Host, or upload the output file at archipelago.gg/uploads), then join it in step 2.",
		archipelago_folder, apworld_package::FILE_NAME, player_file_name(tmem, slot_name)));
}

<* A slot data entry that is a JSON string, as text in `allocator`, or a null String when the room hasn't sent it. *>
fn String slot_data_string(alloc::Allocator allocator, String key) @local
{
	String? raw = archipelago::slot_data(tmem, key);
	if (catch raw) return {};
	Object*? parsed = json::tparse(raw);
	if (catch parsed) return {};
	if (!parsed.is_string()) return {};
	return parsed.s.copy(allocator);
}

<*
 The slot's settings and plan, from the room's slot data, in `arena`; null with the log saying why when the room isn't
 a slot this window can make (not this game's apworld, another scan of the game, settings this release can't read).
*>
fn Plan* slot_plan_from_room(App* app, ArchipelagoModel* model, alloc::Allocator arena, String* seed, Settings* chosen) @local
{
	String slot_seed_name = slot_data_string(arena, "seed");
	String settings_string = slot_data_string(arena, "settings_string");
	String room_hash = slot_data_string(arena, "locations_hash");
	if (!slot_seed_name.ptr || !settings_string.ptr || !room_hash.ptr)
	{
		model.add_log_line("Seed: the room sent no seed for this slot (is it a Goggles of Truth slot?).", ERROR);
		return null;
	}
	if (room_hash != string::tformat("%016x", slot_plan::locations_hash(app.world)))
	{
		model.add_log_line("Seed: the room was made from another scan of the game (or another release's locations): make the room again with this program's .apworld.");
		return null;
	}
	Settings? parsed = settings::from_string(arena, settings_string);
	if (catch parsed)
	{
		model.add_log_line("Seed: this release can't read the slot's settings string.", ERROR);
		return null;
	}
	*chosen = parsed;
	*seed = slot_seed_name;
	Plan*? plan = slot_plan::make_plan(arena, app.world, chosen, slot_seed_name);
	if (catch plan)
	{
		model.add_log_line("Seed: the slot's settings make no seed (try them with Generate on the main tab).");
		return null;
	}
	return plan;
}

<*
 The folder the slot's seed goes into, in `allocator`: the game chosen on the main tab (its output folder: a Longshot
 build's or Nightly profile's mods folder, Triforce's, or an emulator's such as Fritchii's).
*>
fn String ArchipelagoTab.seed_target_folder(&self, App* app, alloc::Allocator allocator)
	=> app.out_path.trim(" \t").copy(allocator);

<*
 Makes the slot's seed folder `name` in the game folder `mods_folder` the seed the game loads, when it is there (or
 there switched off): the others switched off and its own save slots put back, as the main tab's Play This Seed does
 (saves::play), and in a Longshot Nightly profile switched on in its mod list. True when the seed is there and on;
 false (the log says why when it is there but can't be switched on) otherwise.
*>
fn bool ArchipelagoTab.switch_seed_on(&self, App* app, String mods_folder, String name) => @pool()
{
	SaveTarget? target = saves::target_for(tmem, app.environment, mods_folder);
	if (catch target)
	{
		// not a game's mods folder (a plain output folder): the seed is there or not
		return fs::is_dir(fs::join(tmem, mods_folder, name));
	}
	if (catch saves::seed_folder(tmem, target, name)) return false;
	SaveMessages messages;
	messages.init(tmem);
	if (catch saves::play(tmem, app.environment, target, name, &messages))
	{
		self.model.add_log_line(string::tformat("Seed: %s is there but couldn't be switched on: %s", name, messages.failure), ERROR);
		return false;
	}
	if (try nightly_profile = modsfolders::longshot_nightly_profile_of(tmem, mods_folder))
	{
		String seed_folder = fs::join(tmem, mods_folder, name);
		bool switched_on = @ok(longshot::write_mod_manifest_if_missing(seed_folder, name))
			&& (longshot::switch_mod_on_in_profile(nightly_profile, name, longshot::mod_id_of(tmem, name)) ?? false);
		if (!switched_on) self.model.add_log_line(string::tformat("Seed: Longshot's mod list couldn't be changed: switch %s on in Longshot's Mods tab.", name), ERROR);
	}
	return true;
}

<*
 The seed light's step, each timer tick while joined: once the room has taken the slot, finds the slot's seed (used
 again, switched on) or starts making it, scanning the game first when needed; and once the seed job ends, looks for
 its folder. True when the model changed.
*>
fn bool ArchipelagoTab.take_seed_step(&self, App* app) => @pool()
{
	ArchipelagoModel* model = &self.model;
	if (model.status != AUTHENTICATED) return false;
	SeedState before = model.seed_state;
	switch (model.seed_state)
	{
		case CHECKING:
		case WAITING_FOR_SCAN:
			// the window's own job (a scan, a seed) owns the scanned game while it runs
			if (app.busy) return false;
			if (!app.world)
			{
				if (self.scan_started)
				{
					// the scan ended without a game
					model.add_log_line("Seed: the game couldn't be scanned (see the main tab's log). Join again once it is fixed.", ERROR);
					model.seed_state = PROBLEM;
				}
				else if (app.start_quiet_scan())
				{
					self.scan_started = true;
					model.seed_state = WAITING_FOR_SCAN;
				}
				else
				{
					model.add_log_line("Seed: choose your game on the main tab first (the seed is made from it), then join again.");
					model.seed_state = PROBLEM;
				}
				break;
			}
			String seed = slot_data_string(tmem, "seed");
			// the slot data comes with the room's welcome: a slot of another game has none
			if (!seed.ptr)
			{
				model.add_log_line("Seed: the room sent no seed for this slot (is it a Goggles of Truth slot?).", ERROR);
				model.seed_state = PROBLEM;
				break;
			}
			String folder = self.seed_target_folder(app, tmem);
			String name = slot_seed::slot_mod_name(tmem, folder, seed, slot_room(tmem));
			if (self.switch_seed_on(app, folder, name))
			{
				model.add_log_line(string::tformat("Seed: your seed %s is ready in %s (made before: used again). Start the game.", name, folder));
				self.remember_ready_seed(fs::join(tmem, folder, name));
				model.seed_state = READY;
				break;
			}
			model.seed_state = start_slot_seed(app, model) ? MAKING : PROBLEM;
		case MAKING:
			// still scouting, or the job still running
			if (model.scouts_expected > 0 || app.busy || !self.seed_job_started) return false;
			self.seed_job_started = false;
			String seed = slot_data_string(tmem, "seed");
			String folder = self.seed_target_folder(app, tmem);
			String name = slot_seed::slot_mod_name(tmem, folder, seed, slot_room(tmem));
			if (fs::is_dir(fs::join(tmem, folder, name)))
			{
				model.add_log_line(string::tformat("Seed: your seed %s is made, in %s. Start the game.", name, folder));
				self.remember_ready_seed(fs::join(tmem, folder, name));
				model.seed_state = READY;
			}
			else
			{
				model.add_log_line("Seed: making it failed (the main tab's log says why). Join again to try again.", ERROR);
				model.seed_state = PROBLEM;
			}
		case NO_ROOM:
		case READY:
		case PROBLEM:
			return false;
	}
	return model.seed_state != before;
}

<*
 Asks the server what is at each of the slot's locations, after checking the room's slot against the scanned game;
 finish_slot_seed makes the seed once every answer is in. False when it can't start (the log says why).
*>
fn bool start_slot_seed(App* app, ArchipelagoModel* model) @local => @pool()
{
	DynamicArenaAllocator arena;
	arena.init(mem, 256 * 1024);
	defer arena.free();
	String seed;
	Settings chosen;
	Plan* plan = slot_plan_from_room(app, model, &arena, &seed, &chosen);
	if (!plan) return false;
	bool[] unreachable = slot_plan::never_reachable_spots(tmem, plan);
	List{long} location_ids;
	location_ids.tinit();
	foreach (index : plan.shuffled)
	{
		if (unreachable[index]) continue;
		location_ids.push(world_data::stable_id(world_data::LOCATION_ID_BASE, plan.location(index).id));
	}
	model.clear_scouts();
	model.scouts_expected = (usz)location_ids.len();
	archipelago::scout_locations(location_ids.array_view());
	model.add_log_line(string::tformat("Seed: first time in this room: asking it what is at your %d locations (seed %s)...",
		location_ids.len(), seed));
	return true;
}

<*
 The room answered every scout: the seed with the room's items, made by the window's worker like Generate's (the main
 tab's game, into the seed's folder: seed_target_folder). False when it can't start (the log says why).
*>
fn bool finish_slot_seed(App* app, ArchipelagoTab* self) @local
{
	ArchipelagoModel* model = &self.model;
	model.scouts_expected = 0;
	@pool()
	{
		defer model.clear_scouts();
		if (app.busy || !app.world)
		{
			model.add_log_line("Seed: the window is busy with another job: join again when it is done.");
			return false;
		}
		DynamicArenaAllocator arena;
		arena.init(mem, 256 * 1024);
		defer arena.free();
		String seed;
		Settings chosen;
		Plan* plan = slot_plan_from_room(app, model, &arena, &seed, &chosen);
		if (!plan) return false;
		String problem;
		SlotPlacements? placements = slot_seed::placements_for_scouts(tmem, plan, model.scouts.array_view(), tmem, &problem);
		if (catch placements)
		{
			model.add_log_line(string::tformat("Seed: the room doesn't fit these settings: %s.", problem), ERROR);
			return false;
		}
		String? incoming_json = archipelago::slot_data(tmem, "incoming");
		Incoming[]? incoming = delivery::parse_incoming(tmem, incoming_json ?? "");
		if (catch incoming)
		{
			model.add_log_line("Seed: the room sent no list of the items other players hold for you: make the room again with this program's .apworld.", ERROR);
			return false;
		}
		RemoteItem[]? remote_items = delivery::remote_items_for(tmem, app.world, incoming, &problem);
		if (catch remote_items)
		{
			model.add_log_line(string::tformat("Seed: the room holds an item this release doesn't know (%s): make the room again with this program's .apworld.", problem), ERROR);
			return false;
		}
		// the game is checked as for Generate; the output folder is the seed's own
		CheckedPaths? paths = app.check_paths(false);
		if (catch paths) return false;
		if (!app.require_game()) return false;
		if (!mod_manager_tab::allows_generation(app)) return false;
		String folder = self.seed_target_folder(app, tmem);
		if (folder.len == 0)
		{
			model.add_log_line("Seed: choose your game on the main tab first (its output folder: Auto Detect finds Longshot, Triforce and Fritchii).");
			return false;
		}
		if (catch fs::make_path(folder))
		{
			model.add_log_line(string::tformat("Seed: the folder %s couldn't be made.", folder), ERROR);
			return false;
		}
		String mod_name = slot_seed::slot_mod_name(tmem, folder, seed, slot_room(tmem));
		// the tracker's part of the room (whose item lies at each check, and this slot's items other players hold):
		// written before the seed, so the Checklist finds it as soon as the seed is there. The generator's rebuild
		// leaves it (generator::GENERATED_ENTRIES), so it stays with the seed.
		String mod_root = fs::join(tmem, folder, mod_name);
		String items_text = archipelago_items_text(tmem, app.world, model.scout_owners.array_view(), remote_items);
		if (catch fs::make_path(mod_root)) {}
		if (catch fs::write_atomic(fs::join(tmem, mod_root, seedchecklist::ARCHIPELAGO_ITEMS_FILE_NAME), items_text))
		{
			// the seed still plays; only the tracker can't say whose items are at the checks
			model.add_log_line(string::tformat("Seed: %s couldn't be written into %s: the Checklist won't know whose items are at your checks.",
				seedchecklist::ARCHIPELAGO_ITEMS_FILE_NAME, mod_root), ERROR);
		}
		write_slot_locations(mod_root, seed, save_checks::tracked_locations(tmem, plan));
		Request request = {
			.game_path = paths.game,
			.out_dir = folder,
			.settings = chosen,
			.seed = seed,
			.mod_name = mod_name,
			.exefs = "",
			.cosmetics = app.cosmetics_tab.cosmetics,
			.has_cosmetics = true,
			.given_placements = placements.items_at,
			.given_placements_note = string::tformat("Archipelago slot (seed %s; the room placed the items)", seed),
			.remote_items = remote_items,
			.is_archipelago_slot = true,
		};
		model.add_log_line(string::tformat("Seed: %d of your items and %d of other players' are at your locations; %d of your items are in other worlds. Making %s (the main tab's log follows it)...",
			placements.own_items, placements.stand_ins, remote_items.len, mod_name));
		app.next_seed_without_box = true;
		app.start_job(GENERATE, paths.game, &request);
		self.seed_job_started = true;
	};
	return true;
}

<*
 archipelago_items.tsv's text (core/seedchecklist_archipelago) for a seed made from the room, in `allocator`: each scouted
 location holding another player's item (`owners`), by the game's location name, and each record of this slot's items
 other players hold (`remote_items`), by the item's name as spoiler.json writes it. A location the game doesn't have
 is left out.
*>
fn String archipelago_items_text(alloc::Allocator allocator, World* game_world, ScoutOwner[] owners,
	RemoteItem[] remote_items) => @pool()
{
	HashMap{long, String} location_name_by_id;
	location_name_by_id.tinit();
	foreach (&location : game_world.locations)
	{
		location_name_by_id.set(world_data::stable_id(world_data::LOCATION_ID_BASE, location.id), location.name);
	}
	List{ArchipelagoOtherPlayerItem} other_player_items;
	other_player_items.tinit();
	foreach (owner : owners)
	{
		String? location_name = location_name_by_id.get(owner.location_id);
		if (catch location_name) continue;
		other_player_items.push({ .location_name = location_name, .player_name = owner.player_name,
			.item_name = owner.item_name });
	}
	ArchipelagoIncomingItem[] incoming = mem::temp_array(ArchipelagoIncomingItem, remote_items.len);
	foreach (usz index, record : remote_items)
	{
		incoming[index] = { .record_key = record.key, .item_name = game_world.item_name_by_id(tmem, record.item) };
	}
	return seedchecklist::archipelago_items_text(allocator, other_player_items.array_view(), incoming);
}

<*
 Writes archipelago_locations.tsv (core/seedchecklist_archipelago) into the seed's folder `mod_root`: the room's
 `seed` and the slot's locations, so the in-game overlay can join the room and send checks without a scan of the
 game. A file that can't be written only keeps the overlay from joining (its Archipelago window says the seed isn't
 a slot seed); the window plays on.
*>
fn void write_slot_locations(String mod_root, String seed, TrackedLocation[] tracked) @local => @pool()
{
	ArchipelagoSlotLocation[] locations = mem::temp_array(ArchipelagoSlotLocation, tracked.len);
	foreach (usz index, location : tracked) locations[index] = { .name = location.name, .id = location.id };
	(void)fs::write_atomic(fs::join(tmem, mod_root, seedchecklist::ARCHIPELAGO_LOCATIONS_FILE_NAME),
		seedchecklist::archipelago_locations_text(tmem, seed, locations));
}

<* Timer ticks (0.1 s each) between two looks at the slot seed's saves, as the Checklist tab's Track save. *>
const uint SAVE_LOOK_INTERVAL_TICKS = 10;

<* Forgets the slot's locations and the saves read (another connection: maybe another slot). *>
fn void ArchipelagoTab.forget_tracked_slot(&self)
{
	self.tracked_arena.reset();
	self.tracked = {};
	self.tracked_seed = {};
	self.has_tracked_locations = false;
	self.told_no_seed_folder = false;
	// the next look shares the room with the Checklist again
	self.shared_room_size = usz::max;
	self.save_watcher.forget();
	self.incoming = {};
	self.own_items = {};
	self.record_keys = {};
	self.record_item_names = {};
	self.courier.reset();
	self.told_not_a_slot_seed = false;
	self.told_no_game = false;
}

<*
 Step 6: one look at the slot seed's saves; sends the room the checks they show that it doesn't have yet. True when
 the log changed. Quiet (nothing to do) when not connected, the game isn't scanned, a job runs, or the room sent no
 seed; says once when the seed folder isn't there (the seed light is still on its way).
*>
fn bool ArchipelagoTab.send_checks_in_saves(&self, App* app) => @pool()
{
	ArchipelagoModel* model = &self.model;
	if (model.status != AUTHENTICATED || !app.world || app.busy) return false;
	String seed = slot_data_string(tmem, "seed");
	if (!seed.ptr) return false;
	// the seed is made by the seed step first: nothing to read before
	if (model.seed_state != READY) return false;
	String out = self.seed_target_folder(app, tmem);
	String seed_folder_name = slot_seed::slot_mod_name(tmem, out, seed, slot_room(tmem));
	if (!fs::is_dir(fs::join(tmem, out, seed_folder_name)))
	{
		if (self.told_no_seed_folder) return false;
		self.told_no_seed_folder = true;
		model.add_log_line(string::tformat("Checks: %s isn't in %s any more: join again to make it again.", seed_folder_name, out), ERROR);
		return true;
	}
	if (self.tracked_seed != seed)
	{
		self.forget_tracked_slot();
		self.tracked_seed = seed.copy(&self.tracked_arena);
	}
	// the item step (read_incoming) may have taken the seed first: the locations are their own step
	if (!self.has_tracked_locations)
	{
		alloc::Allocator arena = &self.tracked_arena;
		String plan_seed;
		Settings chosen;
		DynamicArenaAllocator plan_arena;
		plan_arena.init(mem, 256 * 1024);
		defer plan_arena.free();
		// worked out once either way: a slot the window can't make is said once, not every second
		self.has_tracked_locations = true;
		Plan* plan = slot_plan_from_room(app, model, &plan_arena, &plan_seed, &chosen);
		if (!plan) return true;
		self.tracked = save_checks::tracked_locations(arena, plan);
		// a seed made before the overlay could join the room gets the overlay's file now
		String seed_root = fs::join(tmem, out, seed_folder_name);
		if (!fs::is_file(fs::join(tmem, seed_root, seedchecklist::ARCHIPELAGO_LOCATIONS_FILE_NAME)))
		{
			write_slot_locations(seed_root, seed, self.tracked);
		}
	}
	SaveTarget? target = saves::target_for(tmem, app.environment, out);
	if (catch target) return false;
	SaveLook found = self.save_watcher.look(tmem, target, seed_folder_name, wall_clock::now_nanoseconds());
	// what the room already has (and what was sent) is never sent again
	List{long} known;
	known.tinit();
	known.push_all(model.checked_locations.array_view());
	known.push_all(model.sent_checks.array_view());
	usz before = (usz)known.len();
	CheckObjectKeys* object_keys = app.checklist_tab.object_keys_or_null();
	foreach (&written : found.written_saves)
	{
		save_checks::add_checks_in_save(&written.save, self.tracked, object_keys, &known);
	}
	if ((usz)known.len() == before) return false;
	long[] new_checks = known.array_view()[before..];
	archipelago::send_checks(new_checks);
	model.sent_checks.push_all(new_checks);
	model.add_log_line(string::tformat("Checks: sent %d new check(s) from the save (%s).", new_checks.len,
		found.newest_slot_name));
	return true;
}

<* Applies what the server sent since the last tick. True when anything changed. *>
fn bool ArchipelagoTab.take_server_news(&self)
{
	ArchipelagoModel* model = &self.model;
	bool changed = false;
	ConnectionStatus status = archipelago::status();
	if (status != model.status)
	{
		model.apply({ .kind = STATUS_CHANGED, .status = status });
		changed = true;
	}
	for (usz taken = 0; taken < LOG_LINES_PER_TICK; taken++)
	{
		bool got_line = false;
		@pool()
		{
			if (try line = archipelago::next_log_line(tmem))
			{
				model.apply({ .kind = LOG_LINE_ARRIVED, .text = line.text, .log_kind = line.kind });
				got_line = true;
			}
		};
		if (!got_line) break;
		changed = true;
	}
	if (archipelago::take_items_cleared())
	{
		model.apply({ .kind = ITEMS_CLEARED });
		changed = true;
	}
	while (try item = archipelago::next_received_item())
	{
		model.apply({ .kind = ITEM_RECEIVED, .item = item });
		changed = true;
	}
	while (try location_id = archipelago::next_checked_location())
	{
		model.apply({ .kind = LOCATION_CHECKED, .location_id = location_id });
		changed = true;
	}
	int own_player = archipelago::player_id();
	while (true)
	{
		bool got_scout = false;
		@pool()
		{
			if (try scouted = archipelago::next_scouted_item(tmem))
			{
				model.apply({ .kind = SCOUT_ARRIVED, .scout = {
					.location_id = scouted.location_id, .item_id = scouted.item_id, .own = scouted.player == own_player },
					.scout_player_name = scouted.player_name, .scout_item_name = scouted.item_name });
				got_scout = true;
			}
		};
		if (!got_scout) break;
		changed = true;
	}
	if (model.scouts_expected > 0 && model.status != AUTHENTICATED)
	{
		model.add_log_line("Seed: the connection closed before the room answered. Join again to make your seed.", ERROR);
		model.scouts_expected = 0;
		model.clear_scouts();
		changed = true;
	}
	return changed;
}

<* Writes a light into its label: the text, in the theme's colour for it. *>
fn void show_light(Label label, Light light) @local => @pool()
{
	label.set_text(light.text.zstr_tcopy());
	themes::CodeColors colors = themes::code_colors();
	themes::Color color;
	switch (light.color)
	{
		case OFF: color = colors.muted;
		case BUSY: color = colors.heading;
		case GOOD: color = colors.success;
		case BAD: color = colors.danger;
	}
	label.set_color(color.r, color.g, color.b, color.a);
}

<* Writes the model into the widgets. *>
fn void ArchipelagoTab.show(&self)
{
	ArchipelagoModel* model = &self.model;
	@pool()
	{
		show_light(self.server_light_label, server_light(model.status));
		show_light(self.seed_light_label, seed_light(model.seed_state));
		show_light(self.game_light_label, game_light(model.game_state));
		self.counts_label.set_text(counts_text(tmem, model).zstr_tcopy());
		self.connect_button.set_enabled(can_connect(model.status));
		self.disconnect_button.set_enabled(can_disconnect(model.status));
		self.say_button.set_enabled(model.status == AUTHENTICATED);
		if (model.dropped_log_line_count > 0)
		{
			// old lines went: draw the whole list again
			self.log_list.clear_items();
			self.shown_log_line_count = 0;
			model.dropped_log_line_count = 0;
		}
		usz line_count = (usz)model.log_lines.len();
		if (self.shown_log_line_count == line_count) return;
		for (usz index = self.shown_log_line_count; index < line_count; index++)
		{
			self.log_list.add_item(model.log_lines[(sz)index].zstr_tcopy());
		}
		self.shown_log_line_count = line_count;
		self.log_list.scroll_to_item((CInt)line_count - 1);
	};
}

// ------------------------------------------------------------------------------------------ other launchers

<* Remembers `seed_folder` as where the slot's seed is (Install Seed to Game copies it from there). *>
fn void ArchipelagoTab.remember_ready_seed(&self, String seed_folder)
{
	self.ready_seed_folder.clear();
	self.ready_seed_folder.append(seed_folder);
}

<*
 Install Seed to Game: copies the slot's seed (where Join Room last found or made it) into the game chosen on the
 main tab (its output folder: Longshot, Triforce, Fritchii, Lichii) and makes it the seed played there (switch_seed_on).
 For a player who chose another game after joining; the seed already there is only switched on.
*>
fn void ArchipelagoTab.install_seed_to_game(&self, App* app) => @pool()
{
	ArchipelagoModel* model = &self.model;
	if (model.seed_state != READY || self.ready_seed_folder.len() == 0)
	{
		model.add_log_line("Install Seed to Game: join the room first (your seed is made then).");
		return;
	}
	if (app.busy)
	{
		model.add_log_line("Install Seed to Game: wait for the window's current job to finish.");
		return;
	}
	String source = self.ready_seed_folder.tcopy_str();
	String name = fs::basename(source);
	String mods_folder = self.seed_target_folder(app, tmem);
	if (!mods_folder.len)
	{
		model.add_log_line("Install Seed to Game: choose your game on the main tab first (its output folder: Auto Detect finds Longshot, Triforce and Fritchii).");
		return;
	}
	String destination = fs::join(tmem, mods_folder, name);
	if (!fs::same_path(source, destination))
	{
		if (!fs::is_dir(source))
		{
			model.add_log_line(string::tformat("Install Seed to Game: %s isn't there any more: join the room again to make your seed.", source), ERROR);
			return;
		}
		// an older copy (a seed made again) is replaced
		if (fs::exists(destination) && @catch(fs::delete_tree(destination)))
		{
			model.add_log_line(string::tformat("Install Seed to Game: the older copy in %s couldn't be replaced (close the game first).", mods_folder), ERROR);
			return;
		}
		if (@catch(fs::make_path(mods_folder)) || @catch(fs::copy_tree(source, destination)))
		{
			model.add_log_line(string::tformat("Install Seed to Game: your seed couldn't be copied into %s.", mods_folder), ERROR);
			return;
		}
	}
	if (!self.switch_seed_on(app, mods_folder, name)) return;
	self.remember_ready_seed(destination);
	// the overlay of that game reads its own copy of the log
	self.overlay_log_line_total = 0;
	model.add_log_line(string::tformat("Install Seed to Game: %s is in %s and switched on there. Start the game.", name, mods_folder));
}

<* The most log lines the overlay's copy keeps. *>
const usz OVERLAY_LOG_LINE_LIMIT = 100;

<*
 Writes the log's last lines into the seed's folder (overlayinstall::ARCHIPELAGO_LOG_FILE_NAME) when lines came since
 the last write, for the in-game overlay's Archipelago window: into the seed played in Longshot, and into the copy
 Install Seed to Triforce made. Only once the seed is ready (before, it has no folder). A failed write is tried again
 with the next line.
*>
fn void ArchipelagoTab.write_overlay_log(&self, App* app) => @pool()
{
	ArchipelagoModel* model = &self.model;
	if (model.seed_state != READY || model.log_line_total == self.overlay_log_line_total) return;
	usz line_count = (usz)model.log_lines.len();
	LogLine[] lines = mem::temp_array(LogLine, (sz)line_count);
	foreach (usz index, &line : lines) *line = { .text = model.log_lines[(sz)index], .kind = model.log_kinds[(sz)index] };
	String text = archipelago_log::file_text(tmem, lines, OVERLAY_LOG_LINE_LIMIT);
	String seed_folder = self.ready_seed_folder.tcopy_str();
	if (!fs::is_dir(seed_folder)) return;
	bool written = @ok(fs::write_atomic(fs::join(tmem, seed_folder, overlayinstall::ARCHIPELAGO_LOG_FILE_NAME), text));
	if (written) self.overlay_log_line_total = model.log_line_total;
}

// ------------------------------------------------------------------------------------------------- the handlers

fn void on_connect(App* app, Widget sender, String action) @local => update(app, { .kind = CONNECT_REQUESTED });
fn void on_disconnect(App* app, Widget sender, String action) @local => update(app, { .kind = DISCONNECT_REQUESTED });
fn void on_say(App* app, Widget sender, String action) @local => update(app, { .kind = SAY_REQUESTED });
fn void on_export(App* app, Widget sender, String action) @local => update(app, { .kind = EXPORT_REQUESTED });
fn void on_export_player(App* app, Widget sender, String action) @local => update(app, { .kind = EXPORT_PLAYER_REQUESTED });
fn void on_install(App* app, Widget sender, String action) @local => update(app, { .kind = INSTALL_REQUESTED });
fn void on_install_seed(App* app, Widget sender, String action) @local => update(app, { .kind = INSTALL_SEED_REQUESTED });
// ------------------------------------------------------------------------------------------- step 7: delivery

<* Timer ticks (0.1 s each) between two looks at the running game's flags. *>
const uint DELIVERY_INTERVAL_TICKS = 5;

<*
 The slot's incoming items and their record keys and names, read once per slot seed into `tracked_arena` (empty when
 the room sent none). False when the room's slot data can't be read.
*>
fn bool ArchipelagoTab.read_incoming(&self, App* app, String seed) @local
{
	if (self.tracked_seed == seed && self.record_keys.ptr) return true;
	if (self.tracked_seed != seed) self.forget_tracked_slot();
	alloc::Allocator arena = &self.tracked_arena;
	if (!self.tracked_seed.ptr) self.tracked_seed = seed.copy(arena);
	Incoming[]? incoming = delivery::parse_incoming(arena, archipelago::slot_data(tmem, "incoming") ?? "");
	OwnItem[]? own_items = delivery::parse_own_items(arena, archipelago::slot_data(tmem, "own_items") ?? "");
	if (catch incoming) return false;
	if (catch own_items) return false;
	String problem;
	RemoteItem[]? records = delivery::remote_items_for(arena, app.world, incoming, &problem);
	if (catch records) return false;
	self.incoming = incoming;
	self.own_items = own_items;
	self.record_keys = delivery::record_keys(arena, incoming);
	self.record_item_names = alloc::alloc_array(arena, String, records.len);
	foreach (usz index, record : records)
	{
		self.record_item_names[index] = app.world.items.name(record.item).copy(arena);
	}
	return true;
}

<* Record `key`'s item name, for the log. *>
fn String ArchipelagoTab.record_item_name(&self, String key) @local
{
	foreach (usz index, record_key : self.record_keys)
	{
		if (record_key == key) return self.record_item_names[index];
	}
	return key;
}

<*
 Step 7: one look at the running game. Hands it the next item other players sent (delivery's courier) and tells the
 room when the goal flag is set. True when the log changed. Quiet when not connected, the game isn't scanned or a job
 runs; says once when no game runs, or when it runs another seed.
*>
fn bool ArchipelagoTab.deliver_to_game(&self, App* app) => @pool()
{
	ArchipelagoModel* model = &self.model;
	if (model.status != AUTHENTICATED || !app.world || app.busy) return false;
	String seed = slot_data_string(tmem, "seed");
	if (!seed.ptr) return false;
	if (!self.read_incoming(app, seed)) return false;
	$if env::WIN32:
		PortProcess? process = game_memory::attach();
		if (catch process)
		{
			bool changed = self.set_game_state(NOT_RUNNING);
			if (self.told_no_game) return changed;
			self.told_no_game = true;
			model.add_log_line("Items: no game running in Longshot yet. Items other players send you go to the game once it runs this slot's seed.");
			return true;
		}
		defer process.close();
		self.told_no_game = false;
		GameData? data = game_memory::locate(&process);
		// the title screen, or loading: look again later
		if (catch data) return self.set_game_state(LOADING);
		List{long} received_ids;
		received_ids.tinit();
		foreach (received : model.received_items) received_ids.push(received.item_id);
		List{usz} due_places;
		due_places.tinit();
		delivery::sent_records(self.incoming, received_ids.array_view(), model.checked_locations.array_view(),
			self.own_items, &due_places);
		String[] due = mem::temp_array(String, due_places.len());
		foreach (usz index, place : due_places) due[index] = self.record_keys[place];
		CourierStep? step = self.courier.step(&data, due, (long)wall_clock::now_nanoseconds());
		// the game closed or the memory moved mid-look: look again later
		if (catch step) return false;
		bool light_changed = self.set_game_state(step.news == NOT_A_SLOT_SEED ? OTHER_SEED : THIS_SEED);
		switch (step.news)
		{
			case NOTHING:
				return light_changed;
			case NOT_A_SLOT_SEED:
				if (self.told_not_a_slot_seed) return light_changed;
				self.told_not_a_slot_seed = true;
				model.add_log_line("Items: the running game isn't this slot's seed (or was made before items could be sent): switch the other seed off in Longshot and play yours.");
			case GOAL_REACHED:
				archipelago::send_goal_done();
				model.add_log_line("Goal: Ganon is defeated! The room is told your goal is done.");
			case SIGNALLED:
				model.add_log_line(string::tformat("Items: sending %s to the game...", self.record_item_name(step.key)));
			case SIGNALLED_AGAIN:
				model.add_log_line(string::tformat("Items: %s hasn't arrived yet (the game may be busy): sending it again.", self.record_item_name(step.key)));
			case ARRIVED:
				model.add_log_line(string::tformat("Items: %s arrived in the game.", self.record_item_name(step.key)));
			case SET_ASIDE:
				model.add_log_line(string::tformat("Items: %s didn't arrive after %d tries: set aside until you connect again.", self.record_item_name(step.key), delivery::MAX_TRIES), ERROR);
		}
		return true;
	$else
		return self.set_game_state(CANT_WATCH);
	$endif
}

<* Looks (of SAVE_LOOK_INTERVAL_TICKS) between two shares of an unchanged room with the Checklist: a share the
   checklist couldn't take (its file open for a moment) is tried again. *>
const uint LOOKS_PER_ROOM_SHARE = 10;

<*
 The tracker (Checklist tab and in-game overlay): tells the Checklist what the room says about the slot seed, when it
 changed or every LOOKS_PER_ROOM_SHARE looks: this slot's locations the room has as checked (the server's list and the
 checks sent from the saves) and the records of this slot's items other players have sent (delivery::sent_records).
 Quiet when not joined, the seed isn't ready, the game isn't scanned or a job runs.
*>
fn void ArchipelagoTab.share_room_with_checklist(&self, App* app) => @pool()
{
	ArchipelagoModel* model = &self.model;
	if (model.status != AUTHENTICATED || model.seed_state != READY || !app.world || app.busy) return;
	if (self.ready_seed_folder.len() == 0) return;
	String seed = slot_data_string(tmem, "seed");
	if (!seed.ptr || !self.read_incoming(app, seed)) return;
	usz room_size = (usz)(model.checked_locations.len() + model.sent_checks.len() + model.received_items.len());
	bool room_changed = room_size != self.shared_room_size;
	if (!room_changed && ++self.looks_since_room_shared < LOOKS_PER_ROOM_SHARE) return;
	self.shared_room_size = room_size;
	self.looks_since_room_shared = 0;

	HashMap{long, String} location_name_by_id;
	location_name_by_id.tinit();
	foreach (&location : app.world.locations)
	{
		location_name_by_id.set(world_data::stable_id(world_data::LOCATION_ID_BASE, location.id), location.name);
	}
	List{String} checked_names;
	checked_names.tinit();
	foreach (location_id : model.checked_locations)
	{
		if (try name = location_name_by_id.get(location_id)) checked_names.push(name);
	}
	foreach (location_id : model.sent_checks)
	{
		if (try name = location_name_by_id.get(location_id)) checked_names.push(name);
	}
	List{long} received_ids;
	received_ids.tinit();
	foreach (received : model.received_items) received_ids.push(received.item_id);
	List{usz} sent_places;
	sent_places.tinit();
	delivery::sent_records(self.incoming, received_ids.array_view(), model.checked_locations.array_view(),
		self.own_items, &sent_places);
	String[] received_keys = mem::temp_array(String, sent_places.len());
	foreach (usz index, place : sent_places) received_keys[index] = self.record_keys[place];
	checklist_tab::update(app, { .kind = ARCHIPELAGO_ROOM_CHANGED, .text = self.ready_seed_folder.str_view(),
		.room = { .checked_location_names = checked_names.array_view(), .received_record_keys = received_keys } });
}

<* Sets the game light. True when it changed. *>
fn bool ArchipelagoTab.set_game_state(&self, GameState state)
{
	if (self.model.game_state == state) return false;
	self.model.apply({ .kind = GAME_STATE_CHANGED, .game_state = state });
	return true;
}
