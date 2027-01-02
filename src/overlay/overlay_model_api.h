// The in-game overlay's model, as its view sees it (written for the C++ ImGui view, which the C3 egui view replaced). The model is C3
// (src/overlay/overlay_model.c3, exported by src/overlay/overlay_library.c3): the same checklist as the window's
// Checklist tab (core/seedchecklist.c3), read from and saved to checklist.toml in the seed's folder.
//
// ELM (AGENTS.md): the view reads the model and sends messages; only the model's update changes it.
// Every call below except goggles_overlay_model_start must happen between goggles_overlay_view_begin and
// goggles_overlay_view_end, which hold the model's lock (its background thread reads files and the game's save).
// Texts are zero-terminated UTF-8 (const char*, never null) both ways. The model's texts stay valid until the next
// goggles_overlay_view_begin (the hotkey names always).

#pragma once
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct GogglesOverlayArea {
    const char* name;
    size_t check_start;
    size_t check_count;
    size_t done_count;
    // its checks are hidden (only the heading shows)
    bool collapsed;
    // Reachable only shows none of its checks: leave the area out, heading and all
    bool hidden;
} GogglesOverlayArea;

typedef struct GogglesOverlayCheck {
    const char* location_name;
    // in an Archipelago seed, another player's item by its name
    const char* item_name;
    bool done;
    // Reachable only leaves it out (the items on the tracker don't reach it yet)
    bool hidden;
    // a shop shelf seen and not bought yet: shown with its item and price
    bool seen;
    // what it costs in rupees (a shop shelf or a Business Scrub holding a shuffled item; 0: free or unknown)
    uint32_t price;
    // in an Archipelago seed, the player whose item the check holds ("" for this player's own)
    const char* owner_name;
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
    const char* label;
    // what it shows now ("Longshot", "Keys 2/5")
    const char* state_text;
    // its icon's file name without ".png" ("" when it has none) and whether the gray copy is shown
    const char* icon_name;
    bool icon_gray;
    int group;
    uint8_t level;
    uint8_t max;
    // the number in the icon's corner (tokens, bottles, keys); -1 for none
    int corner_count;
    // maps, compasses and keys: their dungeon's name ("" for the others) and its place in the game's dungeon order
    const char* dungeon_name;
    int dungeon_rank;
} GogglesOverlayTrackerEntry;

typedef struct GogglesOverlaySettings {
    bool show_checks_window;
    bool show_items_window;
    // the Checks and Items windows show when the game starts
    bool visible_at_start;
    // a window dragged past the game window's edge becomes a window of its own on the desktop
    bool windows_leave_game;
    // the Notes window (0.9.0; in the padding before hotkey_index, so the size and the other offsets stay)
    bool show_notes_window;
    // the Map window (in development, off by default; also in the padding)
    bool show_map_window;
    // the Checks, Items, Notes and Map windows without their tab bar (also in the padding, offset 6)
    bool hide_window_headers;
    // the Checks, Items, Notes and Map windows can't be moved, docked or undocked (the last of the padding, offset 7)
    bool lock_windows;
    // shows and hides the Checks, Items and Notes windows (index of goggles_overlay_hotkey_name)
    size_t hotkey_index;
    // shows and hides the Goggles of Truth bar and the Settings window
    size_t menu_hotkey_index;
    float icon_size;
    // the windows' backgrounds: 0.2 (see-through) to 1 (solid)
    float window_opacity;
    // the Map window's icons: 1 (the size that fits the map frame) to 6 times that (0.9.0; at the end, offset 32)
    float map_icon_scale;
    // the overlay's look: an index into overlay_settings::OVERLAY_THEMES (offset 36, in the padding)
    uint32_t theme_index;
    // 0.9.2: the equipment radial menu (experimental, off by default) and its key and buttons (offset 40; size 48):
    // indexes into goggles_overlay_hotkey_name's keys and overlay_settings::PAD_BUTTON_NAMES
    bool radial_menu_enabled;
    uint8_t radial_key_index;
    uint8_t radial_pad_hold_index;
    uint8_t radial_pad_open_index;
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
    GOGGLES_MESSAGE_SET_REACHABLE_ONLY = 8,
    GOGGLES_MESSAGE_SELECT_MAP = 9,      // the Map window's picker: `index` is the map
    GOGGLES_MESSAGE_SET_MAP_FOLLOW = 10, // the Map window's Follow: `index` is a GogglesOverlayMapFollow
};

// Starts the model once: reads goggles_overlay/overlay_config.toml next to `overlay_library_folder` (UTF-8) and starts
// its background thread. Safe to call more than once. False when it couldn't be made (out of memory): draw nothing.
bool goggles_overlay_model_start(const char* overlay_library_folder);

void goggles_overlay_view_begin(void);
void goggles_overlay_view_end(void);

// The seed line: the seed's name and how many checks are done, or why there is no checklist.
const char* goggles_overlay_status_text(void);
// The seed's folder name ("GogglesOfTruth_ABC123"), "" without a checklist.
const char* goggles_overlay_seed_name(void);
// How many of the seed's checks are marked done (goggles_overlay_check_count is how many there are).
size_t goggles_overlay_done_count(void);
// The Track save line ("Track save: following slot_00"), empty when it is off.
const char* goggles_overlay_save_status_text(void);
// A short message shown over the game for a few seconds (Hardcore's Death Erases the Save), empty when there is none.
const char* goggles_overlay_notice_text(void);
bool goggles_overlay_has_checklist(void);
bool goggles_overlay_track_save(void);
// Reachable only: the Checks window shows only the checks the items on the tracker reach (see `hidden`).
bool goggles_overlay_reachable_only(void);

// The seed's Archipelago server log (archipelago_log.txt in its folder, written by the window's Archipelago tab while
// it is joined to the room), oldest line first; no lines when the seed has none.
size_t goggles_overlay_archipelago_line_count(void);
const char* goggles_overlay_archipelago_line(size_t line_index);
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
    const char* server;
    const char* slot_name;
    const char* status_text;
    int state;  // GogglesOverlayArchipelagoState
    bool can_connect;
    bool can_disconnect;
} GogglesOverlayArchipelago;

void goggles_overlay_archipelago_client(GogglesOverlayArchipelago* out);
// Connect pressed, with the server address typed (empty: the remembered one; saved in last_room.toml when changed)
// and the password typed (may be empty; the overlay forgets it once handed to the library).
void goggles_overlay_archipelago_connect(const char* server, const char* password);
void goggles_overlay_archipelago_disconnect(void);

size_t goggles_overlay_area_count(void);
void goggles_overlay_area(size_t area_index, GogglesOverlayArea* out);
size_t goggles_overlay_check_count(void);
void goggles_overlay_check(size_t check_index, GogglesOverlayCheck* out);
size_t goggles_overlay_tracker_entry_count(void);
void goggles_overlay_tracker_entry(size_t entry_index, GogglesOverlayTrackerEntry* out);

void goggles_overlay_send(int message, size_t index, bool value);

// The player's notes (the Notes box, shared with the window), and the Notes box edited (its whole text).
const char* goggles_overlay_notes(void);
void goggles_overlay_set_notes(const char* text);

void goggles_overlay_settings(GogglesOverlaySettings* out);
void goggles_overlay_set_settings(const GogglesOverlaySettings* settings);
size_t goggles_overlay_hotkey_count(void);
const char* goggles_overlay_hotkey_name(size_t hotkey_index);

// An item icon's pixels (RGBA, width x height), read from the randomizer's icon cache the first time; false when there
// is no such file (the game wasn't scanned). The pixels stay valid while the overlay runs.
bool goggles_overlay_icon_pixels(const char* icon_name, bool gray, const uint8_t** pixels, uint32_t* width, uint32_t* height);

// The Map window (in development; overlay_map.c3): the game's area and dungeon maps, from the randomizer's map cache
// (its game scan writes it), with each check's spot. The maps are the same whatever the seed.
typedef struct GogglesOverlayMapSpot {
    // where it is on the map's picture: 0..1 from its left and top edges
    float x;
    float y;
    // its original item's kind (an index of goggles_overlay_map_icon_name)
    int icon;
    bool done;
    // Reachable only leaves its check out
    bool hidden;
    // its check is a shop shelf seen and not bought yet
    bool seen;
    // its check (goggles_overlay_check), SIZE_MAX when the checklist has no check of that name
    size_t check_index;
} GogglesOverlayMapSpot;

size_t goggles_overlay_map_count(void);
// "Kokiri Forest (child)", "Deku Tree 1F"; "" past the last map
const char* goggles_overlay_map_name(size_t map_index);
// the map shown (changed by GOGGLES_MESSAGE_SELECT_MAP, and by Follow)
size_t goggles_overlay_map_selected(void);
// what the window shows by itself (overlay_map.c3's MapFollow)
typedef enum GogglesOverlayMapFollow {
    GOGGLES_MAP_FOLLOW_LINK = 0,       // the map Link is on: a minimap
    GOGGLES_MAP_FOLLOW_LAST_CHECK = 1, // the map of the check marked done last
    GOGGLES_MAP_FOLLOW_NOTHING = 2,    // the map picked
} GogglesOverlayMapFollow;
int goggles_overlay_map_follow(void);
// Reads where Link is in the game's memory (once a frame, before drawing the window; Windows only) and, with Follow on
// Link, shows his map.
void goggles_overlay_map_track_player(void);
// Where Link is on map `map_index`.
typedef struct GogglesOverlayMapPlayer {
    // Link is on this map's picture
    bool on_map;
    // where Link is can't be read (the game is loading, another game update, or not Windows)
    bool unknown;
    // where on the picture: 0..1 from its left and top edges
    float x;
    float y;
    // the way he faces on the picture, in radians: 0 down the picture, turning toward its right edge
    float facing;
} GogglesOverlayMapPlayer;
void goggles_overlay_map_player(size_t map_index, GogglesOverlayMapPlayer* out);
size_t goggles_overlay_map_spot_count(size_t map_index);
void goggles_overlay_map_spot(size_t map_index, size_t spot_index, GogglesOverlayMapSpot* out);
// the icon kinds (Chest, Small key...), for the legend
int goggles_overlay_map_icon_count(void);
const char* goggles_overlay_map_icon_name(int icon);
// A map's picture (RGBA, width x height) from the map cache; false when there is none (the game wasn't scanned by a
// version with maps). Valid until another map's picture is asked for: copy it.
bool goggles_overlay_map_pixels(size_t map_index, const uint8_t** pixels, uint32_t* width, uint32_t* height);

// Writes a line to goggles_overlay/overlay_log.txt (what went wrong, for the player and for bug reports).
void goggles_overlay_log(const char* line);

#ifdef __cplusplus
}
#endif
