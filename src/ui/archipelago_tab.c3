// The window's Archipelago tab (src/ui/pages/archipelago.xml): connect a slot to an Archipelago (AP) multiworld
// server and follow what it says. Debug builds only: the module exists only with the GOGGLES_ARCHIPELAGO feature
// (project.json's `debug` target), as does the page (layout::ARCHIPELAGO_TAB) and App's `archipelago_tab`.
//
// Model, update, view (AGENTS.md's ELM pattern):
// - Model: ArchipelagoModel: where the connection stands, the log lines, the items received (in the server's order)
//   and the locations the server says are checked. `apply` changes it by a message and is pure (no Raven, no
//   network), so the tests run it without a window (test/ui/archipelago_tab_test.c3).
// - Update: `update` takes an ArchipelagoMessage. Connect, Disconnect and Send act on the connection
//   (platform/archipelago.c3) and log what they did; the window's timer (every 0.1 s) takes what the server sent
//   (status, log lines, items, checks) and applies each as a message.
// - View: `show` writes the model into the widgets: the status line, the counts, the buttons that apply now, and
//   the log (new lines are added; the whole list again only after old lines were dropped).
//
// Export World Data writes the scanned game's items, locations and rules (archipelago/world_data.c3) into the
// program's folder, for the apworld (step 2 of docs/ARCHIPELAGO.md). Export Player Settings writes the player's
// settings file for Archipelago (step 4): the slot name, and the window's current settings as the slot plan
// (archipelago/slot_plan.c3) with a new random seed name. Both need the scanned game: without one they start the
// scan, and the button is pressed again once the scan is done.
//
// Make Seed From Room (step 5): once connected, the slot's seed and settings come from the room's slot data; the tab
// makes that plan (archipelago/slot_plan.c3), asks the server what is at each of the slot's locations (scouting), and
// when every answer is in, the window's worker makes the seed with exactly those items (archipelago/slot_seed.c3,
// generator.Request.given_placements) into the main tab's output folder, as GogglesOfTruth_AP_<seed>.
//
// Checks (step 6): while connected, once a second the tab looks at that seed folder's saves (gamesave.SaveWatcher,
// as the Checklist tab's Track save does) and sends the room every location of the slot a save shows done that the
// room doesn't have yet (archipelago/save_checks.c3).
//
// Items and the goal (step 7): every 0.5 s the tab hands the running game the next item other players sent
// (archipelago/delivery.c3, through the seed's mailbox) and tells the room once the game's goal flag is set.
//
// Check Running Game (step 7, its first piece): finds the game running in Longshot and reads one GameData flag from its
// memory (platform/game_memory), reading only, so the layout can be confirmed on the player's own game before items
// are ever written there.
//
// Not yet: sending checks from the game's save, items into the running game, the player settings export and
// making a seed from the slot's placements (later steps; see docs/ARCHIPELAGO.md).
module goggles::ui::archipelago_tab @feat(GOGGLES_ARCHIPELAGO);
import raven, goggles::ui::app, goggles::platform::archipelago;
import goggles::archipelago::world_data, goggles::archipelago::slot_plan, goggles::archipelago::slot_seed;
import goggles::ui::mod_manager_tab, goggles::ui::checklist_tab, goggles::generator::fill, goggles::game::world;
import goggles::archipelago::save_checks, goggles::platform::gamesave, goggles::platform::saves;
import goggles::archipelago::delivery, goggles::generator::patches;
import goggles::platform::wall_clock, goggles::core::seedchecklist, goggles::platform::game_memory;
import std::encoding::json, std::collections::object;
import goggles::core::fs, goggles::generator::generator, goggles::settings::settings;
import std::collections::list;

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
	<* the Connect button (reads the fields) *>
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
	<* a line for the log: `text` (borrowed; the model copies it) *>
	LOG_LINE_ARRIVED,
	<* the server gave `item` *>
	ITEM_RECEIVED,
	<* the server said to forget every received item (the whole list follows again) *>
	ITEMS_CLEARED,
	<* the server says `location_id` is checked *>
	LOCATION_CHECKED,
	<* the Make Seed From Room button *>
	MAKE_SEED_REQUESTED,
	<* the server answered a scout: `scout` *>
	SCOUT_ARRIVED,
	<* the Check Running Game button *>
	CHECK_GAME_REQUESTED,
}

struct ArchipelagoMessage
{
	ArchipelagoMessageKind kind;
	ConnectionStatus status;
	String text;
	ReceivedItem item;
	long location_id;
	Scout scout;
}

<* The slot data the tab keeps (the apworld's fill_slot_data). *>
const String[] SLOT_DATA_KEYS = { "seed", "settings_string", "locations_hash", "incoming", "own_items" };

struct ArchipelagoModel
{
	alloc::Allocator allocator;
	ConnectionStatus status;
	<* the log, oldest first (owned; at most LOG_LINE_LIMIT) *>
	List{String} log_lines;
	<* how many of the oldest lines were dropped since the view last drew the whole list *>
	usz dropped_log_line_count;
	<* the items the server gave, in its order (its item index is the position) *>
	List{ReceivedItem} received_items;
	<* the locations the server says are checked, each once *>
	List{long} checked_locations;
	<* Make Seed From Room: how many scout answers it waits for (0: not making a seed), and those in so far *>
	usz scouts_expected;
	List{Scout} scouts;
	<* the checks found in the slot's saves and sent to the room since connecting *>
	List{long} sent_checks;
}

fn void ArchipelagoModel.init(&self, alloc::Allocator allocator)
{
	*self = { .allocator = allocator, .status = IDLE };
	self.log_lines.init(allocator);
	self.received_items.init(allocator);
	self.checked_locations.init(allocator);
	self.scouts.init(allocator);
	self.sent_checks.init(allocator);
}

fn void ArchipelagoModel.free(&self)
{
	foreach (line : self.log_lines) line.free(self.allocator);
	self.log_lines.free();
	self.received_items.free();
	self.checked_locations.free();
	self.scouts.free();
	self.sent_checks.free();
}

<* Adds a line to the log (copied), dropping the oldest past LOG_LINE_LIMIT. *>
fn void ArchipelagoModel.add_log_line(&self, String line)
{
	if ((usz)self.log_lines.len() >= LOG_LINE_LIMIT)
	{
		String oldest = self.log_lines.pop_first()!!;
		oldest.free(self.allocator);
		self.dropped_log_line_count++;
	}
	self.log_lines.push(line.copy(self.allocator));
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
			self.add_log_line(status_text(message.status));
		case LOG_LINE_ARRIVED:
			self.add_log_line(message.text);
		case ITEM_RECEIVED:
			self.received_items.push(message.item);
		case ITEMS_CLEARED:
			self.received_items.clear();
		case LOCATION_CHECKED:
			if (!self.checked_locations.contains(message.location_id)) self.checked_locations.push(message.location_id);
		case SCOUT_ARRIVED:
			// only while a seed is being made (a late answer to a cancelled one is dropped)
			if (self.scouts_expected > 0) self.scouts.push(message.scout);
		case TIMER_TICKED:
		case MAKE_SEED_REQUESTED:
		case CHECK_GAME_REQUESTED:
		case CONNECT_REQUESTED:
		case DISCONNECT_REQUESTED:
		case SAY_REQUESTED:
		case EXPORT_REQUESTED:
		case EXPORT_PLAYER_REQUESTED:
			break;
	}
}

<* The status line's text. *>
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

<* Why Connect can't start with this slot name, or "" when it can. *>
fn String connect_problem(String slot_name)
{
	if (slot_name.trim().len == 0) return "Type your slot name first (your player name in the room).";
	return "";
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
	Widget make_seed_button;
	Label status_label;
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
	<* how many of the model's log lines the list shows *>
	usz shown_log_line_count;
	bool model_made;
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
	self.make_seed_button = app::find_widget(root, "ap_make_seed")!;
	self.status_label = (Label)app::find(root, "ap_status", LABEL)!;
	self.counts_label = (Label)app::find(root, "ap_counts", LABEL)!;
	self.log_list = (ListView)app::find(root, "ap_log", LIST_VIEW)!;
	self.password_input.set_password(true);
	self.model.init(allocator);
	self.save_watcher.init(allocator);
	self.tracked_arena.init(allocator, 64 * 1024);
	self.courier.init(allocator);
	self.model_made = true;
	self.model.status = archipelago::status();
}

<* Closes the connection and frees the model (the window is closing). *>
fn void ArchipelagoTab.free(&self)
{
	archipelago::disconnect();
	if (self.model_made)
	{
		self.model.free();
		self.save_watcher.free();
		self.tracked_arena.free();
		self.courier.free();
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
	app.bind_action("ap.make_seed", &on_make_seed);
	app.bind_action("ap.check_game", &on_check_game);
	app.archipelago_tab.show();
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
			}
			if (++self.delivery_ticks >= DELIVERY_INTERVAL_TICKS)
			{
				self.delivery_ticks = 0;
				if (self.deliver_to_game(app)) looked = true;
			}
			if (!self.take_server_news() && !looked) return;
			if (model.scouts_expected > 0 && (usz)model.scouts.len() >= model.scouts_expected) finish_slot_seed(app, model);
		case CONNECT_REQUESTED:
			String slot_name = self.slot_input.get_text().str_view();
			String problem = connect_problem(slot_name);
			if (problem.len > 0)
			{
				model.add_log_line(problem);
			}
			else
			{
				String server_address = self.server_input.get_text().str_view().trim();
				if (server_address.len == 0) server_address = archipelago::DEFAULT_SERVER_ADDRESS;
				@pool()
				{
					model.add_log_line(string::tformat("Connecting to %s as %s...", server_address, slot_name.trim()));
				};
				archipelago::connect(server_address, slot_name, self.password_input.get_text().str_view(), SLOT_DATA_KEYS);
				// the server will resend everything this slot has: start the counts from nothing
				model.received_items.clear();
				model.checked_locations.clear();
				model.scouts_expected = 0;
				model.scouts.clear();
				model.sent_checks.clear();
				self.forget_tracked_slot();
				self.take_server_news();
			}
		case DISCONNECT_REQUESTED:
			archipelago::disconnect();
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
		case EXPORT_PLAYER_REQUESTED:
			export_player_settings(app, model, self.slot_input.get_text().str_view());
		case MAKE_SEED_REQUESTED:
			start_slot_seed(app, model);
		case CHECK_GAME_REQUESTED:
			model.add_log_line(check_running_game());
		default:
			model.apply(message);
	}
	self.show();
}

<*
 Export World Data: writes the world data when the game is scanned and the window has no job running (the worker owns
 the scanned game while it runs); otherwise says what to do, starting the scan when it can.
*>
fn void export_world_data(App* app, ArchipelagoModel* model) @local
{
	if (!scanned_game_ready(app, model)) return;
	@pool()
	{
		String problem;
		String? path = world_data::export_world_data(tmem, app.world, export_folder(tmem, app.environment.app_dir), &problem);
		if (catch failure = path)
		{
			if (failure == world_data::ID_CLASH || failure == world_data::PLAN_FAILED)
			{
				model.add_log_line(string::tformat("Export failed: %s.", problem));
			}
			else
			{
				model.add_log_line("Export failed: the world data file couldn't be written.");
			}
			return;
		}
		model.add_log_line(string::tformat("Exported %d items and %d locations to %s", app.world.items.count(),
			app.world.locations.len(), path));
	};
}

<*
 True when the scanned game can be read now: no job running (the worker owns the scanned game while it runs) and a
 game scanned. Otherwise says what to do in the log, starting the scan when it can.
*>
fn bool scanned_game_ready(App* app, ArchipelagoModel* model) @local
{
	if (app.busy)
	{
		model.add_log_line("Export: wait for the window's current job to finish, then press Export again.");
		return false;
	}
	if (app.world) return true;
	if (app.start_quiet_scan())
	{
		model.add_log_line("Export: scanning the game first. Press Export again when the scan is done.");
	}
	else
	{
		model.add_log_line("Export: choose the game's folder on the main tab first (the export reads the scanned game).");
	}
	return false;
}

<*
 Export Player Settings: the window's current settings as this slot's plan, with a new random seed name, written to
 the export folder as <slot name>.yaml for the room's host (Archipelago's Players folder).
*>
fn void export_player_settings(App* app, ArchipelagoModel* model, String slot_name) @local
{
	String problem = player_name_problem(slot_name);
	if (problem.len > 0)
	{
		model.add_log_line(problem);
		return;
	}
	if (!scanned_game_ready(app, model)) return;
	@pool()
	{
		Settings current = app.current_settings(tmem);
		char[10] seed_buffer;
		String seed = generator::random_seed(&seed_buffer);
		String? plan_json = slot_plan::slot_plan_json(tmem, app.world, &current, seed);
		if (catch plan_json)
		{
			model.add_log_line("Export failed: these settings make no seed (try Generate on the main tab to see why).");
			return;
		}
		String folder = export_folder(tmem, app.environment.app_dir);
		String path = fs::join(tmem, folder, player_file_name(tmem, slot_name));
		bool written = @ok(fs::make_path(folder)) && @ok(fs::write_all(path, player_settings_yaml(tmem, slot_name, plan_json)));
		if (!written)
		{
			model.add_log_line("Export failed: the player settings file couldn't be written.");
			return;
		}
		model.add_log_line(string::tformat("Exported the player settings of %s (seed %s) to %s. Put it in the "
			"Players folder of the Archipelago that generates the room, with this program's .apworld.", slot_name.trim(),
			seed, path));
	};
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
		model.add_log_line("Make Seed: the room sent no seed for this slot (is it a Goggles of Truth slot?).");
		return null;
	}
	if (room_hash != string::tformat("%016x", slot_plan::locations_hash(app.world)))
	{
		model.add_log_line("Make Seed: the room was made from another scan of the game (or another release's locations): make the room again with this program's .apworld.");
		return null;
	}
	Settings? parsed = settings::from_string(arena, settings_string);
	if (catch parsed)
	{
		model.add_log_line("Make Seed: this release can't read the slot's settings string.");
		return null;
	}
	*chosen = parsed;
	*seed = slot_seed_name;
	Plan*? plan = slot_plan::make_plan(arena, app.world, chosen, slot_seed_name);
	if (catch plan)
	{
		model.add_log_line("Make Seed: the slot's settings make no seed (try them with Generate on the main tab).");
		return null;
	}
	return plan;
}

<*
 Make Seed From Room: checks the room's slot against the scanned game and asks the server what is at each of the
 slot's locations; finish_slot_seed makes the seed once every answer is in.
*>
fn void start_slot_seed(App* app, ArchipelagoModel* model) @local
{
	if (model.status != AUTHENTICATED)
	{
		model.add_log_line("Make Seed: connect to the room first.");
		return;
	}
	if (!scanned_game_ready(app, model)) return;
	@pool()
	{
		DynamicArenaAllocator arena;
		arena.init(mem, 256 * 1024);
		defer arena.free();
		String seed;
		Settings chosen;
		Plan* plan = slot_plan_from_room(app, model, &arena, &seed, &chosen);
		if (!plan) return;
		bool[] unreachable = slot_plan::never_reachable_spots(tmem, plan);
		List{long} location_ids;
		location_ids.tinit();
		foreach (index : plan.shuffled)
		{
			if (unreachable[index]) continue;
			location_ids.push(world_data::stable_id(world_data::LOCATION_ID_BASE, plan.location(index).id));
		}
		model.scouts.clear();
		model.scouts_expected = (usz)location_ids.len();
		archipelago::scout_locations(location_ids.array_view());
		model.add_log_line(string::tformat("Make Seed: asking the room what is at your %d locations (seed %s)...",
			location_ids.len(), seed));
	};
}

<*
 The room answered every scout: the seed with the room's items, made by the window's worker like Generate's (the main
 tab's game and output folder), or the log says why not.
*>
fn void finish_slot_seed(App* app, ArchipelagoModel* model) @local
{
	model.scouts_expected = 0;
	@pool()
	{
		defer model.scouts.clear();
		if (!scanned_game_ready(app, model)) return;
		DynamicArenaAllocator arena;
		arena.init(mem, 256 * 1024);
		defer arena.free();
		String seed;
		Settings chosen;
		Plan* plan = slot_plan_from_room(app, model, &arena, &seed, &chosen);
		if (!plan) return;
		String problem;
		SlotPlacements? placements = slot_seed::placements_for_scouts(tmem, plan, model.scouts.array_view(), tmem, &problem);
		if (catch placements)
		{
			model.add_log_line(string::tformat("Make Seed: the room doesn't fit these settings: %s.", problem));
			return;
		}
		String? incoming_json = archipelago::slot_data(tmem, "incoming");
		Incoming[]? incoming = delivery::parse_incoming(tmem, incoming_json ?? "");
		if (catch incoming)
		{
			model.add_log_line("Make Seed: the room sent no list of the items other players hold for you: make the room again with this program's .apworld.");
			return;
		}
		RemoteItem[]? remote_items = delivery::remote_items_for(tmem, app.world, incoming, &problem);
		if (catch remote_items)
		{
			model.add_log_line(string::tformat("Make Seed: the room holds an item this release doesn't know (%s): make the room again with this program's .apworld.", problem));
			return;
		}
		CheckedPaths? paths = app.check_paths(true);
		if (catch paths) return;
		if (!app.require_game()) return;
		if (!mod_manager_tab::allows_generation(app)) return;
		String mod_name = slot_seed::slot_mod_name(tmem, seed);
		if (fs::exists(fs::join(tmem, paths.out, mod_name)))
		{
			model.add_log_line(string::tformat("Make Seed: %s is already in the output folder: this slot's seed is made. Delete that folder to make it again.", mod_name));
			return;
		}
		Request request = {
			.game_path = paths.game,
			.out_dir = paths.out,
			.settings = chosen,
			.seed = seed,
			.mod_name = mod_name,
			.exefs = "",
			.cosmetics = app.cosmetics_tab.cosmetics,
			.has_cosmetics = true,
			.given_placements = placements.items_at,
			.given_placements_note = string::tformat("Archipelago slot (seed %s; the room placed the items)", seed),
			.remote_items = remote_items,
		};
		model.add_log_line(string::tformat("Make Seed: %d of your items and %d of other players' are at your locations; %d of your items are in other worlds. Making the seed (see the main tab's log)...",
			placements.own_items, placements.stand_ins, remote_items.len));
		app.start_job(GENERATE, paths.game, &request);
	};
}

<* Timer ticks (0.1 s each) between two looks at the slot seed's saves, as the Checklist tab's Track save. *>
const uint SAVE_LOOK_INTERVAL_TICKS = 10;

<* Forgets the slot's locations and the saves read (another connection: maybe another slot). *>
fn void ArchipelagoTab.forget_tracked_slot(&self)
{
	self.tracked_arena.reset();
	self.tracked = {};
	self.tracked_seed = {};
	self.told_no_seed_folder = false;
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
 seed; says once when the seed folder isn't there (Make Seed first).
*>
fn bool ArchipelagoTab.send_checks_in_saves(&self, App* app) => @pool()
{
	ArchipelagoModel* model = &self.model;
	if (model.status != AUTHENTICATED || !app.world || app.busy) return false;
	String seed = slot_data_string(tmem, "seed");
	if (!seed.ptr) return false;
	String out = app.out_path.trim(" \t");
	String seed_folder_name = slot_seed::slot_mod_name(tmem, seed);
	if (!fs::is_dir(fs::join(tmem, out, seed_folder_name)))
	{
		if (self.told_no_seed_folder) return false;
		self.told_no_seed_folder = true;
		model.add_log_line(string::tformat("Checks: no %s in the output folder yet: press Make Seed From Room, then play that seed. Its saves are read once a second.", seed_folder_name));
		return true;
	}
	if (self.tracked_seed != seed)
	{
		self.forget_tracked_slot();
		alloc::Allocator arena = &self.tracked_arena;
		String plan_seed;
		Settings chosen;
		DynamicArenaAllocator plan_arena;
		plan_arena.init(mem, 256 * 1024);
		defer plan_arena.free();
		// the seed is remembered either way: a slot the window can't make is said once, not every second
		self.tracked_seed = seed.copy(arena);
		Plan* plan = slot_plan_from_room(app, model, &plan_arena, &plan_seed, &chosen);
		if (!plan) return true;
		self.tracked = save_checks::tracked_locations(arena, plan);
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

<*
 Check Running Game: what reading the running game's memory finds, as a log line (a constant or a temporary). Reads
 only.
*>
fn String check_running_game() @local
{
	$if env::WIN32:
		PortProcess? process = game_memory::attach();
		if (catch process) return "Game check: no game running in Longshot (start the game itself, not only the launcher).";
		defer process.close();
		GameData? data = game_memory::locate(&process);
		if (catch failure = data)
		{
			if (failure == game_memory::GAME_DATA_NOT_READY)
			{
				return "Game check: Longshot runs, but its game data isn't there (still at the title screen, or a game update this layout doesn't know).";
			}
			return "Game check: Longshot runs, but its memory can't be read.";
		}
		bool? child = data.flag(game_memory::PROBE_FLAG);
		if (catch child) return "Game check: the game's flags couldn't be read.";
		return string::tformat("Game check: found the game (process %d): its flags read fine (Link is %s now).",
			process.process_id, child ? "a child" : "an adult");
	$else
		return "Game check: reading the running game is Windows only for now.";
	$endif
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
				model.apply({ .kind = LOG_LINE_ARRIVED, .text = line });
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
					.location_id = scouted.location_id, .item_id = scouted.item_id, .own = scouted.player == own_player } });
				got_scout = true;
			}
		};
		if (!got_scout) break;
		changed = true;
	}
	if (model.scouts_expected > 0 && model.status != AUTHENTICATED)
	{
		model.add_log_line("Make Seed stopped: the connection closed before the room answered. Connect and press it again.");
		model.scouts_expected = 0;
		model.scouts.clear();
		changed = true;
	}
	return changed;
}

<* Writes the model into the widgets. *>
fn void ArchipelagoTab.show(&self)
{
	ArchipelagoModel* model = &self.model;
	@pool()
	{
		self.status_label.set_text(status_text(model.status).zstr_tcopy());
		self.counts_label.set_text(counts_text(tmem, model).zstr_tcopy());
		self.connect_button.set_enabled(can_connect(model.status));
		self.disconnect_button.set_enabled(can_disconnect(model.status));
		self.say_button.set_enabled(model.status == AUTHENTICATED);
		self.make_seed_button.set_enabled(model.status == AUTHENTICATED && model.scouts_expected == 0);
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

// ------------------------------------------------------------------------------------------------- the handlers

fn void on_connect(App* app, Widget sender, String action) @local => update(app, { .kind = CONNECT_REQUESTED });
fn void on_disconnect(App* app, Widget sender, String action) @local => update(app, { .kind = DISCONNECT_REQUESTED });
fn void on_say(App* app, Widget sender, String action) @local => update(app, { .kind = SAY_REQUESTED });
fn void on_export(App* app, Widget sender, String action) @local => update(app, { .kind = EXPORT_REQUESTED });
fn void on_export_player(App* app, Widget sender, String action) @local => update(app, { .kind = EXPORT_PLAYER_REQUESTED });
fn void on_make_seed(App* app, Widget sender, String action) @local => update(app, { .kind = MAKE_SEED_REQUESTED });
fn void on_check_game(App* app, Widget sender, String action) @local => update(app, { .kind = CHECK_GAME_REQUESTED });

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
			if (self.told_no_game) return false;
			self.told_no_game = true;
			model.add_log_line("Items: no game running in Longshot yet. Items other players send you go to the game once it runs this slot's seed.");
			return true;
		}
		defer process.close();
		self.told_no_game = false;
		GameData? data = game_memory::locate(&process);
		// the title screen, or loading: look again later
		if (catch data) return false;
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
		switch (step.news)
		{
			case NOTHING:
				return false;
			case NOT_A_SLOT_SEED:
				if (self.told_not_a_slot_seed) return false;
				self.told_not_a_slot_seed = true;
				model.add_log_line("Items: the running game isn't this slot's seed (or was made before items could be sent): play the seed Make Seed From Room made.");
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
				model.add_log_line(string::tformat("Items: %s didn't arrive after %d tries: set aside until you connect again.", self.record_item_name(step.key), delivery::MAX_TRIES));
		}
		return true;
	$else
		return false;
	$endif
}
