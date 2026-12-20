// The Archipelago client's C API (src/platform/archipelago/goggles_archipelago.h) as `extern fn`, each bound to the
// C function by @cname. Strings in are ZStrings (NUL-terminated UTF-8); strings out are copied into a buffer the
// caller owns. The randomizer's own code uses it through goggles::platform::archipelago, never directly.
//
// Windows x64 and Linux x64 for now (linked-libs/<platform>): on other platforms nothing links these, so nothing may
// call them.
module archipelago::c;

<*
 True where linked-libs has the libraries (the manifest links them): Windows x64 and Linux x64 for now. False in a
 build with the GOGGLES_ARCHIPELAGO_UNLINKED feature, which compiles these sources without the libraries (the Linux
 in-game overlay: the game program can't find them, and a missing library would stop the overlay from loading).
*>
const bool LIBRARY_LINKED = (env::WIN32 || env::LINUX) && env::ARCH_TYPE == ArchType.X86_64
	&& !$feat(GOGGLES_ARCHIPELAGO_UNLINKED);

<* The wrapper's API version this binding matches (goggles_ap_api_version). *>
const CInt API_VERSION = 3;

<* goggles_ap_status's values. *>
const CInt STATUS_IDLE = 0;
const CInt STATUS_CONNECTING = 1;
const CInt STATUS_CONNECTED = 2;
const CInt STATUS_AUTHENTICATED = 3;
const CInt STATUS_REFUSED = 4;

extern fn CInt api_version() @cname("goggles_ap_api_version");
extern fn void connect(ZString address, ZString game, ZString slot_name, ZString password) @cname("goggles_ap_connect");
extern fn void disconnect() @cname("goggles_ap_disconnect");
extern fn CInt status() @cname("goggles_ap_status");
extern fn CInt player_id() @cname("goggles_ap_player_id");
extern fn void watch_slot_data(ZString key) @cname("goggles_ap_watch_slot_data");
extern fn void forget_slot_data_keys() @cname("goggles_ap_forget_slot_data_keys");
extern fn CLongLong slot_data(ZString key, char* buffer, usz capacity) @cname("goggles_ap_slot_data");
extern fn CInt next_received_item(long* item_id, CInt* notify) @cname("goggles_ap_next_received_item");
extern fn CInt take_items_cleared() @cname("goggles_ap_take_items_cleared");
extern fn CInt next_checked_location(long* location_id) @cname("goggles_ap_next_checked_location");
extern fn CInt next_log_line(char* buffer, usz capacity, CInt* kind) @cname("goggles_ap_next_log_line");
extern fn void send_checks(long* location_ids, usz count) @cname("goggles_ap_send_checks");
extern fn void send_goal_done() @cname("goggles_ap_send_goal_done");
extern fn void say(ZString text) @cname("goggles_ap_say");
extern fn void scout_locations(long* location_ids, usz count) @cname("goggles_ap_scout_locations");
extern fn CInt next_scouted_item(long* location_id, long* item_id, CInt* player, CInt* flags, char* item_name,
	usz name_capacity, char* player_name, usz player_name_capacity) @cname("goggles_ap_next_scouted_item");
