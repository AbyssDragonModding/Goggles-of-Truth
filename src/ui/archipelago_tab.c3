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
// Not yet: sending checks from the game's save, items into the running game, the player settings export and
// making a seed from the slot's placements (later steps; see docs/ARCHIPELAGO.md).
module goggles::ui::archipelago_tab @feat(GOGGLES_ARCHIPELAGO);
import raven, goggles::ui::app, goggles::platform::archipelago;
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
}

struct ArchipelagoMessage
{
	ArchipelagoMessageKind kind;
	ConnectionStatus status;
	String text;
	ReceivedItem item;
	long location_id;
}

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
}

fn void ArchipelagoModel.init(&self, alloc::Allocator allocator)
{
	*self = { .allocator = allocator, .status = IDLE };
	self.log_lines.init(allocator);
	self.received_items.init(allocator);
	self.checked_locations.init(allocator);
}

fn void ArchipelagoModel.free(&self)
{
	foreach (line : self.log_lines) line.free(self.allocator);
	self.log_lines.free();
	self.received_items.free();
	self.checked_locations.free();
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
		case TIMER_TICKED:
		case CONNECT_REQUESTED:
		case DISCONNECT_REQUESTED:
		case SAY_REQUESTED:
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
	Label status_label;
	Label counts_label;
	ListView log_list;

	ArchipelagoModel model;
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
	self.status_label = (Label)app::find(root, "ap_status", LABEL)!;
	self.counts_label = (Label)app::find(root, "ap_counts", LABEL)!;
	self.log_list = (ListView)app::find(root, "ap_log", LIST_VIEW)!;
	self.password_input.set_password(true);
	self.model.init(allocator);
	self.model_made = true;
	self.model.status = archipelago::status();
}

<* Closes the connection and frees the model (the window is closing). *>
fn void ArchipelagoTab.free(&self)
{
	archipelago::disconnect();
	if (self.model_made) self.model.free();
	self.model_made = false;
}

<* The actions of archipelago.xml. *>
fn void bind_actions(App* app)
{
	app.bind_action("ap.connect", &on_connect);
	app.bind_action("ap.disconnect", &on_disconnect);
	app.bind_action("ap.say", &on_say);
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
			if (!self.take_server_news()) return;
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
				archipelago::connect(server_address, slot_name, self.password_input.get_text().str_view());
				// the server will resend everything this slot has: start the counts from nothing
				model.received_items.clear();
				model.checked_locations.clear();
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
		default:
			model.apply(message);
	}
	self.show();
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
