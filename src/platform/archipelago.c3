// The Archipelago (AP) multiworld client, as the window uses it: connect a slot to an AP server, take what the server
// sends (items, checked locations, log lines, slot data) and send checks and the goal back.
//
// The network part is APCpp (vendor/apcpp, C++), behind a small C wrapper (platform/archipelago/goggles_archipelago.h,
// built into goggles_archipelago.dll); vendor/archipelago.c3l binds that wrapper as `extern fn` (module
// archipelago::c). This module is the only C3 code that calls it, and turns its C types into C3 ones.
//
// The window's Debug and Release builds (experimental): the module exists only with the GOGGLES_ARCHIPELAGO feature,
// which project.json's `debug` and `release` targets turn on (with the archipelago library), so the launchers and the
// command line have none of it. Windows x64 and Linux x64 for now (archipelago::c::LIBRARY_LINKED): elsewhere
// `is_available` is false and nothing reaches the library.
//
// The window calls everything here from its UI thread (the wrapper's queues are filled by APCpp's own thread).
module goggles::platform::archipelago @feat(GOGGLES_ARCHIPELAGO);
import archipelago::c;
import goggles::core::archipelago_log;
import std::collections::list;

<*
 The game's name on the AP server: the name the apworld registers. Not "OoT Remake" (OotrR's apworld uses that), so
 both worlds can be installed in one Archipelago.
*>
const String GAME_NAME = "OoT Remake Goggles of Truth";

<* The server address when the field is left empty (APCpp's own default). *>
const String DEFAULT_SERVER_ADDRESS = "archipelago.gg:38281";

<* The longest log line kept (a longer one is cut): server messages are one line each. *>
const usz LOG_LINE_CAPACITY = 2048;

<* Where the connection stands. *>
enum ConnectionStatus : char
{
	<* not connected, and not trying *>
	IDLE,
	<* trying to reach the server (also while APCpp retries after a drop) *>
	CONNECTING,
	<* the server answered; the slot isn't accepted yet *>
	CONNECTED,
	<* the server accepted the slot: items and checks flow *>
	AUTHENTICATED,
	<* the server refused the slot (wrong slot name, password or game) *>
	REFUSED,
	<* this build has no Archipelago library for this platform (or an older one) *>
	UNAVAILABLE,
}

<* An item the server gave this slot. *>
struct ReceivedItem
{
	<* the item's AP id (the apworld's item table) *>
	long item_id;
	<* true: new to the player (show it); false: one already had, sent again on (re)connect *>
	bool is_new;
}

<* What the server says is at one of our locations (a scout's answer). *>
struct ScoutedItem
{
	long location_id;
	<* the item's id in its owner's game *>
	long item_id;
	<* the item owner's slot number (ours: player_id()) *>
	int player;
	<* AP's item flags: 1 progression, 2 useful, 4 trap *>
	int flags;
	<* the item's name in its owner's game, and the owner's name in the room (in the allocator given to
	   next_scouted_item) *>
	String item_name;
	String player_name;
}

<* True when this build can talk to an AP server here (the library is linked and its API version matches). *>
fn bool is_available()
{
	$if c::LIBRARY_LINKED:
		return c::api_version() == c::API_VERSION;
	$else
		return false;
	$endif
}

<*
 Starts connecting as `slot_name` (with `password`, may be empty) to `server_address` (host:port; empty:
 DEFAULT_SERVER_ADDRESS). Drops an earlier connection first. `slot_data_keys`: the slot data entries to keep (read
 them with `slot_data`). Does nothing when the library isn't available.
*>
fn void connect(String server_address, String slot_name, String password, String[] slot_data_keys = {})
{
	if (!is_available()) return;
	$if c::LIBRARY_LINKED:
		@pool()
		{
			c::forget_slot_data_keys();
			foreach (key : slot_data_keys) c::watch_slot_data(key.zstr_tcopy());
			String address = server_address.trim();
			if (address.len == 0) address = DEFAULT_SERVER_ADDRESS;
			c::connect(address.zstr_tcopy(), GAME_NAME.zstr_tcopy(), slot_name.trim().zstr_tcopy(), password.zstr_tcopy());
		};
	$endif
}

<* Closes the connection (safe when there is none). *>
fn void disconnect()
{
	if (!is_available()) return;
	$if c::LIBRARY_LINKED:
		c::disconnect();
	$endif
}

fn ConnectionStatus status()
{
	if (!is_available()) return UNAVAILABLE;
	$if c::LIBRARY_LINKED:
		switch (c::status())
		{
			case c::STATUS_CONNECTING: return CONNECTING;
			case c::STATUS_CONNECTED: return CONNECTED;
			case c::STATUS_AUTHENTICATED: return AUTHENTICATED;
			case c::STATUS_REFUSED: return REFUSED;
			default: return IDLE;
		}
	$else
		return UNAVAILABLE;
	$endif
}

<* The next line for the log and its kind, its text in `allocator`; none when nothing is waiting. *>
fn LogLine? next_log_line(Allocator allocator)
{
	if (!is_available()) return NOTHING_WAITING~;
	$if c::LIBRARY_LINKED:
		char[LOG_LINE_CAPACITY] buffer;
		CInt kind_number;
		if (c::next_log_line(&buffer, buffer.len, &kind_number) == 0) return NOTHING_WAITING~;
		return { .text = ((ZString)&buffer).str_view().copy(allocator),
			.kind = archipelago_log::kind_of_client_number(kind_number) };
	$else
		return NOTHING_WAITING~;
	$endif
}

<* The next item the server gave this slot, oldest first; none when nothing is waiting. *>
fn ReceivedItem? next_received_item()
{
	if (!is_available()) return NOTHING_WAITING~;
	$if c::LIBRARY_LINKED:
		long item_id;
		CInt notify;
		if (c::next_received_item(&item_id, &notify) == 0) return NOTHING_WAITING~;
		return { .item_id = item_id, .is_new = notify != 0 };
	$else
		return NOTHING_WAITING~;
	$endif
}

<* True once after the server said to forget every received item (the whole list follows it again). *>
fn bool take_items_cleared()
{
	if (!is_available()) return false;
	$if c::LIBRARY_LINKED:
		return c::take_items_cleared() != 0;
	$else
		return false;
	$endif
}

<* The next location the server says this slot has checked, oldest first; none when nothing is waiting. *>
fn long? next_checked_location()
{
	if (!is_available()) return NOTHING_WAITING~;
	$if c::LIBRARY_LINKED:
		long location_id;
		if (c::next_checked_location(&location_id) == 0) return NOTHING_WAITING~;
		return location_id;
	$else
		return NOTHING_WAITING~;
	$endif
}

<* Slot data entry `key` (JSON text) in `allocator`, once the server has sent it; none before. *>
fn String? slot_data(Allocator allocator, String key)
{
	if (!is_available()) return NOTHING_WAITING~;
	$if c::LIBRARY_LINKED:
		@pool()
		{
			ZString key_text = key.zstr_tcopy();
			CLongLong length = c::slot_data(key_text, null, 0);
			if (length < 0) return NOTHING_WAITING~;
			char[] text = alloc::new_array(allocator, char, (usz)length + 1);
			c::slot_data(key_text, text.ptr, text.len);
			return (String)text[:(usz)length];
		};
	$else
		return NOTHING_WAITING~;
	$endif
}

<* Tells the server these locations are checked (a location sent twice is harmless). Only while authenticated. *>
fn void send_checks(long[] location_ids)
{
	if (location_ids.len == 0 || status() != AUTHENTICATED) return;
	$if c::LIBRARY_LINKED:
		c::send_checks(location_ids.ptr, location_ids.len);
	$endif
}

<* Tells the server this slot's goal is done. Only while authenticated. *>
fn void send_goal_done()
{
	if (status() != AUTHENTICATED) return;
	$if c::LIBRARY_LINKED:
		c::send_goal_done();
	$endif
}

<* Says `text` in the room (also server commands such as "!hint"). Only while authenticated. *>
fn void say(String text)
{
	if (text.trim().len == 0 || status() != AUTHENTICATED) return;
	$if c::LIBRARY_LINKED:
		@pool()
		{
			c::say(text.zstr_tcopy());
		};
	$endif
}

<* Nothing is waiting in the queue asked (not an error: the window asks every frame). *>
excuse NOTHING_WAITING;

<* Asks the server what is at these locations of ours (answers: next_scouted_item). Only while authenticated. *>
fn void scout_locations(long[] location_ids)
{
	$if c::LIBRARY_LINKED:
		if (!is_available() || location_ids.len == 0) return;
		c::scout_locations(location_ids.ptr, location_ids.len);
	$endif
}

<* The next scout answer, oldest first (its name in `allocator`), or NOTHING_WAITING. *>
fn ScoutedItem? next_scouted_item(Allocator allocator)
{
	$if c::LIBRARY_LINKED:
		if (!is_available()) return NOTHING_WAITING~;
		char[LOG_LINE_CAPACITY] name_buffer;
		char[LOG_LINE_CAPACITY] player_name_buffer;
		ScoutedItem scouted;
		CInt player;
		CInt flags;
		if (!c::next_scouted_item(&scouted.location_id, &scouted.item_id, &player, &flags, &name_buffer, name_buffer.len,
			&player_name_buffer, player_name_buffer.len))
		{
			return NOTHING_WAITING~;
		}
		scouted.player = player;
		scouted.flags = flags;
		scouted.item_name = ((ZString)&name_buffer).str_view().copy(allocator);
		scouted.player_name = ((ZString)&player_name_buffer).str_view().copy(allocator);
		return scouted;
	$else
		return NOTHING_WAITING~;
	$endif
}

<* This slot's number in the room (0 before the server accepts the slot). *>
fn int player_id()
{
	$if c::LIBRARY_LINKED:
		if (!is_available()) return 0;
		return c::player_id();
	$else
		return 0;
	$endif
}
