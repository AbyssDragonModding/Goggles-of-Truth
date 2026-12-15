// The in-game overlay's model, as the ImGui view (overlay_view.cpp) sees it. The model is Zig
// (src/overlay/OverlayModel.zig, exported by src/overlay/overlay_library.zig): the same checklist as the window's
// Checklist tab (core/seedchecklist.zig), read from and saved to checklist.toml in the seed's folder.
//
// ELM (AGENTS.md): the view reads the model and sends messages; only the model's update changes it.
// Every call below except goggles_overlay_model_start must happen between goggles_overlay_view_begin and
// goggles_overlay_view_end, which hold the model's lock (its background thread reads files and the game's save).
// Texts are pointer + length (not zero-terminated) and stay valid until goggles_overlay_view_end.

#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct GogglesOverlayText {
    const char* bytes;
    size_t length;
} GogglesOverlayText;

typedef struct GogglesOverlayArea {
    GogglesOverlayText name;
    size_t check_start;
    size_t check_count;
    size_t done_count;
    // its checks are hidden (only the heading shows)
    bool collapsed;
} GogglesOverlayArea;

typedef struct GogglesOverlayCheck {
    GogglesOverlayText location_name;
    // in an Archipelago seed, another player's item by its name
    GogglesOverlayText item_name;
    bool done;
    // in an Archipelago seed, the player whose item the check holds ("" for this player's own)
    GogglesOverlayText owner_name;
} GogglesOverlayCheck;

// What an Archipelago log line is (core/archipelago_log.c3's LogKind, in its order), for its colour.
enum GogglesOverlayLogKind {
    GOGGLES_LOG_INFO = 0,          // the randomizer window's own lines
    GOGGLES_LOG_ERROR = 1,         // something went wrong
    GOGGLES_LOG_CLIENT = 2,        // connecting, the connection's state
    GOGGLES_LOG_SERVER = 3,        // players joining and leaving, releases, goals
    GOGGLES_LOG_CHAT = 4,          // chat
    GOGGLES_LOG_ITEM_SENT = 5,     // you found another player's item
    GOGGLES_LOG_ITEM_RECEIVED = 6, // another player found your item
    GOGGLES_LOG_ITEM_OWN = 7,      // you found your own item
    GOGGLES_LOG_ITEM_OTHER = 8,    // an item between two other players
    GOGGLES_LOG_HINT = 9,          // a hint
};

// core/seedchecklist.zig's TrackerGroup, in its order
enum GogglesOverlayTrackerGroup {
    GOGGLES_TRACKER_EQUIPMENT = 0,
    GOGGLES_TRACKER_TRADE = 1,
    GOGGLES_TRACKER_SONGS = 2,
    GOGGLES_TRACKER_STONES_AND_MEDALLIONS = 3,
    GOGGLES_TRACKER_DUNGEON_ITEMS = 4,
};

typedef struct GogglesOverlayTrackerEntry {
    GogglesOverlayText label;
    // what it shows now ("Longshot", "Keys 2/5")
    GogglesOverlayText state_text;
    // its icon's file name without ".png" ("" when it has none) and whether the gray copy is shown
    GogglesOverlayText icon_name;
    bool icon_gray;
    int group;
    uint8_t level;
    uint8_t max;
    // the number in the icon's corner (tokens, bottles, keys); -1 for none
    int corner_count;
    // maps, compasses and keys: their dungeon's name ("" for the others) and its place in the game's dungeon order
    GogglesOverlayText dungeon_name;
    int dungeon_rank;
} GogglesOverlayTrackerEntry;

typedef struct GogglesOverlaySettings {
    bool show_checks_window;
    bool show_items_window;
    // the Checks and Items windows show when the game starts
    bool visible_at_start;
    // a window dragged past the game window's edge becomes a window of its own on the desktop (Windows only)
    bool windows_leave_game;
    // the Notes window (0.9.0; in the padding before hotkey_index, so the size and the other offsets stay)
    bool show_notes_window;
    // shows and hides the Checks, Items and Notes windows (index of goggles_overlay_hotkey_name)
    size_t hotkey_index;
    // shows and hides the Goggles of Truth bar and the Settings window
    size_t menu_hotkey_index;
    float icon_size;
    // the windows' backgrounds: 0.2 (see-through) to 1 (solid)
    float window_opacity;
} GogglesOverlaySettings;

// What the view can send (goggles_overlay_send). `index` is a check, area or tracker entry; `value` an on/off.
enum GogglesOverlayMessage {
    GOGGLES_MESSAGE_TOGGLE_CHECK = 0,
    GOGGLES_MESSAGE_TOGGLE_AREA = 1,
    GOGGLES_MESSAGE_TRACKER_STEP_UP = 2,
    GOGGLES_MESSAGE_TRACKER_STEP_BACK = 3,
    GOGGLES_MESSAGE_COLLAPSE_ALL = 4,
    GOGGLES_MESSAGE_EXPAND_ALL = 5,
    GOGGLES_MESSAGE_SET_TRACK_SAVE = 6,
    GOGGLES_MESSAGE_RELOAD = 7,
};

// Starts the model once: reads goggles_overlay/overlay_config.toml next to `overlay_library_folder` (UTF-8) and starts
// its background thread. Safe to call more than once. False when it couldn't be made (out of memory): draw nothing.
bool goggles_overlay_model_start(const char* overlay_library_folder, size_t folder_length);

void goggles_overlay_view_begin(void);
void goggles_overlay_view_end(void);

// The seed line: the seed's name and how many checks are done, or why there is no checklist.
GogglesOverlayText goggles_overlay_status_text(void);
// The seed's folder name ("GogglesOfTruth_ABC123"), "" without a checklist.
GogglesOverlayText goggles_overlay_seed_name(void);
// How many of the seed's checks are marked done (goggles_overlay_check_count is how many there are).
size_t goggles_overlay_done_count(void);
// The Track save line ("Track save: following slot_00"), empty when it is off.
GogglesOverlayText goggles_overlay_save_status_text(void);
// A short message shown over the game for a few seconds (Hardcore's Death Erases the Save), empty when there is none.
GogglesOverlayText goggles_overlay_notice_text(void);
bool goggles_overlay_has_checklist(void);
bool goggles_overlay_track_save(void);

// The seed's Archipelago server log (archipelago_log.txt in its folder, written by the window's Archipelago tab while
// it is joined to the room), oldest line first; no lines when the seed has none.
size_t goggles_overlay_archipelago_line_count(void);
GogglesOverlayText goggles_overlay_archipelago_line(size_t line_index);
// A log line's GogglesOverlayLogKind.
int goggles_overlay_archipelago_line_kind(size_t line_index);

// The overlay's own Archipelago connection (overlay_archipelago.c3): the player joins the room from the game, with
// the room and slot the window joined last and a password typed here (never stored).
enum GogglesOverlayArchipelagoState {
    GOGGLES_AP_UNAVAILABLE = 0,      // no Archipelago library next to the overlay: show nothing
    GOGGLES_AP_NOT_A_SLOT_SEED = 1,  // the seed switched on isn't an Archipelago slot seed: show nothing
    GOGGLES_AP_NO_ROOM = 2,          // the window never joined a room
    GOGGLES_AP_IDLE = 3,
    GOGGLES_AP_CONNECTING = 4,
    GOGGLES_AP_JOINED = 5,
    GOGGLES_AP_REFUSED = 6,
    GOGGLES_AP_WINDOW_HAS_SLOT = 7,  // the window is joined as this slot
};

typedef struct {
    GogglesOverlayText server;
    GogglesOverlayText slot_name;
    GogglesOverlayText status_text;
    int state;  // GogglesOverlayArchipelagoState
    bool can_connect;
    bool can_disconnect;
} GogglesOverlayArchipelago;

void goggles_overlay_archipelago_client(GogglesOverlayArchipelago* out);
// Connect pressed, with the server address typed (empty: the remembered one; saved in last_room.toml when changed)
// and the password typed (may be empty; the overlay forgets it once handed to the library).
void goggles_overlay_archipelago_connect(const char* server, size_t server_length, const char* password, size_t length);
void goggles_overlay_archipelago_disconnect(void);

size_t goggles_overlay_area_count(void);
void goggles_overlay_area(size_t area_index, GogglesOverlayArea* out);
size_t goggles_overlay_check_count(void);
void goggles_overlay_check(size_t check_index, GogglesOverlayCheck* out);
size_t goggles_overlay_tracker_entry_count(void);
void goggles_overlay_tracker_entry(size_t entry_index, GogglesOverlayTrackerEntry* out);

void goggles_overlay_send(int message, size_t index, bool value);

// The player's notes (the Notes box, shared with the window), and the Notes box edited (its whole text).
GogglesOverlayText goggles_overlay_notes(void);
void goggles_overlay_set_notes(const char* text, size_t length);

void goggles_overlay_settings(GogglesOverlaySettings* out);
void goggles_overlay_set_settings(const GogglesOverlaySettings* settings);
size_t goggles_overlay_hotkey_count(void);
GogglesOverlayText goggles_overlay_hotkey_name(size_t hotkey_index);

// An item icon's pixels (RGBA, width x height), read from the randomizer's icon cache the first time; false when there
// is no such file (the game wasn't scanned). The pixels stay valid while the overlay runs.
bool goggles_overlay_icon_pixels(const char* icon_name, size_t name_length, bool gray, const uint8_t** pixels, uint32_t* width, uint32_t* height);

// Writes a line to goggles_overlay/overlay_log.txt (what went wrong, for the player and for bug reports).
void goggles_overlay_log(const char* line, size_t length);

#ifdef __cplusplus
}
#endif
