/*
 The small C API the randomizer window (C3) uses to talk to an Archipelago server, over APCpp (vendor/apcpp, LGPL-2.1).
 APCpp's own header is C++ (std::string, std::function, std::set), which C3 can't call; this wrapper turns it into
 plain C: strings in are NUL-terminated UTF-8, strings out are copied into the caller's buffer, and everything APCpp
 reports from its network thread waits in queues here until the window asks for it (once per frame).

 Built into goggles_archipelago.dll by scripts/build_archipelago.c3, next to APCpp.dll; the C3 side is
 vendor/archipelago.c3l (extern fn) and src/platform/archipelago.c3. Debug builds of the window only, for now.

 Not thread-safe across callers: the window calls it from its UI thread only (APCpp's own thread only fills the
 queues, under a lock).
*/
#ifndef GOGGLES_ARCHIPELAGO_H
#define GOGGLES_ARCHIPELAGO_H

#include <stddef.h>
#include <stdint.h>

#ifdef _WIN32
#define GOGGLES_AP_API __declspec(dllexport)
#else
#define GOGGLES_AP_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* Where the connection stands (APCpp's AP_ConnectionStatus, with "not started" first). */
enum goggles_ap_status {
    GOGGLES_AP_STATUS_IDLE = 0,          /* nothing started, or disconnected by goggles_ap_disconnect */
    GOGGLES_AP_STATUS_CONNECTING = 1,    /* started, no answer from the server yet (or reconnecting) */
    GOGGLES_AP_STATUS_CONNECTED = 2,     /* the socket is open, the slot not accepted yet */
    GOGGLES_AP_STATUS_AUTHENTICATED = 3, /* the server accepted the slot: items and checks flow */
    GOGGLES_AP_STATUS_REFUSED = 4,       /* the server refused the slot (wrong name, password or game) */
};

/* What a log line is (goggles_ap_next_log_line), so the window and the in-game overlay can colour them. */
enum goggles_ap_log_kind {
    GOGGLES_AP_LOG_CLIENT = 0,        /* APCpp's own log: connecting, connection errors */
    GOGGLES_AP_LOG_SERVER = 1,        /* the server's plain messages: joins, leaves, releases, goals, countdowns */
    GOGGLES_AP_LOG_CHAT = 2,          /* a player's or the server's chat */
    GOGGLES_AP_LOG_ITEM_SENT = 3,     /* we found another player's item */
    GOGGLES_AP_LOG_ITEM_RECEIVED = 4, /* another player found one of our items */
    GOGGLES_AP_LOG_ITEM_OWN = 5,      /* we found one of our own items */
    GOGGLES_AP_LOG_ITEM_OTHER = 6,    /* an item between two other players */
    GOGGLES_AP_LOG_HINT = 7,          /* a hint */
};

/* The wrapper's version, so the C3 side can tell an old DLL apart (bumped when this API changes). */
GOGGLES_AP_API int goggles_ap_api_version(void);

/*
 Starts connecting to `address` ("archipelago.gg:38281", "localhost:38281"; tries wss:// first, then ws://) as
 `slot_name` of `game` with `password` (may be empty). Drops any earlier connection and its queues first.
 Slot data keys to keep must be named before this with goggles_ap_watch_slot_data.
*/
GOGGLES_AP_API void goggles_ap_connect(const char *address, const char *game, const char *slot_name, const char *password);

/* Closes the connection and forgets everything (APCpp's AP_Shutdown). Safe when nothing is connected. */
GOGGLES_AP_API void goggles_ap_disconnect(void);

/* A goggles_ap_status value. */
GOGGLES_AP_API int goggles_ap_status(void);

/* The slot number the server gave us (0 before authentication). */
GOGGLES_AP_API int goggles_ap_player_id(void);

/*
 Asks to keep slot data `key` (raw JSON text) when the slot connects. Call before goggles_ap_connect; the list is
 kept across connections until goggles_ap_forget_slot_data_keys.
*/
GOGGLES_AP_API void goggles_ap_watch_slot_data(const char *key);
GOGGLES_AP_API void goggles_ap_forget_slot_data_keys(void);

/*
 Copies slot data `key`'s JSON text into `buffer` (NUL-terminated, cut at `capacity` - 1 bytes) and returns its full
 length, or -1 while the server hasn't sent it (not connected yet, or a key nobody asked for).
*/
GOGGLES_AP_API long long goggles_ap_slot_data(const char *key, char *buffer, size_t capacity);

/*
 The next item the server gave us, oldest first. Returns 1 and fills `item_id` (the game's item id) and `notify`
 (1: new to the player, show it; 0: an item already had, sent again on (re)connect), or 0 when none is waiting.
*/
GOGGLES_AP_API int goggles_ap_next_received_item(int64_t *item_id, int *notify);

/*
 1 once after the server said to forget every received item (a (re)connect resends the whole list after it), else 0.
 Items queued before the clear are dropped with it.
*/
GOGGLES_AP_API int goggles_ap_take_items_cleared(void);

/* The next location the server says is checked (by us, now or before), oldest first: 1 and `location_id`, or 0. */
GOGGLES_AP_API int goggles_ap_next_checked_location(int64_t *location_id);

/*
 The next line for the window's log (APCpp's own log, and the server's messages: items sent and received, hints,
 chat), oldest first. Copies it into `buffer` (NUL-terminated, cut at `capacity` - 1 bytes), sets `kind` (a
 goggles_ap_log_kind; may be null) and returns 1, or 0 when none is waiting.
*/
GOGGLES_AP_API int goggles_ap_next_log_line(char *buffer, size_t capacity, int *kind);

/* Tells the server these locations are checked (LocationChecks; a location sent twice is harmless). */
GOGGLES_AP_API void goggles_ap_send_checks(const int64_t *location_ids, size_t count);

/* Tells the server our goal is done (StatusUpdate CLIENT_GOAL). */
GOGGLES_AP_API void goggles_ap_send_goal_done(void);

/* Says `text` in the room's chat (also server commands such as "!hint"). */
GOGGLES_AP_API void goggles_ap_say(const char *text);

/*
 Asks the server what is at these locations of ours (LocationScouts, not as hints: nobody is told). The answers come
 back one per location through goggles_ap_next_scouted_item; a location the slot doesn't have gets none.
*/
GOGGLES_AP_API void goggles_ap_scout_locations(const int64_t *location_ids, size_t count);
/*
 The next scouted location, oldest first: returns 1 and fills `location_id`, `item_id` (in the item owner's game),
 `player` (the owner's slot number), `flags` (AP's item flags: 1 progression, 2 useful, 4 trap), the item's name
 (`item_name`, NUL-terminated, cut at `name_capacity` - 1 bytes) and its owner's name (`player_name`, the same way),
 or returns 0 when none is waiting.
*/
GOGGLES_AP_API int goggles_ap_next_scouted_item(int64_t *location_id, int64_t *item_id, int *player, int *flags,
    char *item_name, size_t name_capacity, char *player_name, size_t player_name_capacity);

#ifdef __cplusplus
}
#endif

#endif
