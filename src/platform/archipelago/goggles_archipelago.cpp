// The C API of goggles_archipelago.h over APCpp (vendor/apcpp). See the header for what each call does.
//
// APCpp calls its callbacks on its WebSocket thread (IXWebSocket's), so every callback here only pushes into a queue
// under `queue_lock`; the window takes from the queues on its UI thread. APCpp's message list (AP_GetLatestMessage)
// is read on the UI thread, as APCpp's own README does from a game's main loop.
#include "goggles_archipelago.h"

#include "Archipelago.h"

#include <cstring>
#include <deque>
#include <map>
#include <mutex>
#include <string>
#include <vector>

namespace {

// Bumped when the C API changes (goggles_ap_api_version); src/platform/archipelago.c3 checks it.
constexpr int API_VERSION = 3;

// The longest the log queue grows before the oldest lines go: a window that never reads it can't fill memory.
constexpr size_t LOG_QUEUE_LIMIT = 2000;

struct LogLine {
    std::string text;
    int kind;
};

struct ReceivedItem {
    int64_t item_id;
    bool notify;
};

std::mutex queue_lock;
std::deque<ReceivedItem> received_items;
std::deque<int64_t> checked_locations;
std::deque<LogLine> log_lines;
// the slot name we joined as: the server's messages name players by their alias, which is the slot name unless the
// player changed it (/alias), so ours tells which items we sent and which we were sent
std::string own_slot_name;
std::deque<AP_NetworkItem> scouted_items;
bool items_cleared = false;
std::vector<std::string> watched_slot_data_keys;
std::map<std::string, std::string> slot_data_by_key;
// true between goggles_ap_connect and goggles_ap_disconnect: APCpp's own AP_IsInit is also true then
bool started = false;

void push_log_line(std::string line, int kind) {
    std::lock_guard<std::mutex> guard(queue_lock);
    if (log_lines.size() >= LOG_QUEUE_LIMIT) log_lines.pop_front();
    log_lines.push_back({std::move(line), kind});
}

// A server message as a log line: its kind, and for items a text that says who found what for whom.
LogLine log_line_of(AP_Message *message) {
    switch (message->type) {
    case AP_MessageType::ItemSend: {
        // APCpp leaves out the ones sent to us (the ItemRecv below says them)
        auto *sent = static_cast<AP_ItemSendMessage *>(message);
        if (sent->sendPlayer == own_slot_name) {
            return {"You found " + sent->recvPlayer + "'s " + sent->item, GOGGLES_AP_LOG_ITEM_SENT};
        }
        return {sent->sendPlayer + " found " + sent->recvPlayer + "'s " + sent->item, GOGGLES_AP_LOG_ITEM_OTHER};
    }
    case AP_MessageType::ItemRecv: {
        auto *received = static_cast<AP_ItemRecvMessage *>(message);
        if (received->sendPlayer == own_slot_name) return {"You found your " + received->item, GOGGLES_AP_LOG_ITEM_OWN};
        return {received->sendPlayer + " found your " + received->item, GOGGLES_AP_LOG_ITEM_RECEIVED};
    }
    case AP_MessageType::Hint: return {"Hint: " + message->text, GOGGLES_AP_LOG_HINT};
    case AP_MessageType::Chat:
    case AP_MessageType::ServerChat: return {message->text, GOGGLES_AP_LOG_CHAT};
    case AP_MessageType::Plaintext:
    case AP_MessageType::Countdown: return {message->text, GOGGLES_AP_LOG_SERVER};
    }
    return {message->text, GOGGLES_AP_LOG_SERVER};
}

// Copies `text` into `buffer` (NUL-terminated, cut to fit). Nothing is written when there is no room at all.
void copy_out(const std::string &text, char *buffer, size_t capacity) {
    if (buffer == nullptr || capacity == 0) return;
    size_t copied = text.size() < capacity - 1 ? text.size() : capacity - 1;
    std::memcpy(buffer, text.data(), copied);
    buffer[copied] = '\0';
}

// Moves APCpp's pending server messages (items sent and received, hints, chat) into the log queue. UI thread only.
void drain_server_messages() {
    if (!AP_IsInit()) return;
    while (AP_IsMessagePending()) {
        AP_Message *message = AP_GetLatestMessage();
        if (message != nullptr && !message->text.empty()) {
            LogLine line = log_line_of(message);
            push_log_line(std::move(line.text), line.kind);
        }
        AP_ClearLatestMessage();
    }
}

void forget_queues() {
    std::lock_guard<std::mutex> guard(queue_lock);
    received_items.clear();
    checked_locations.clear();
    log_lines.clear();
    scouted_items.clear();
    items_cleared = false;
    slot_data_by_key.clear();
}

} // namespace

extern "C" {

int goggles_ap_api_version(void) { return API_VERSION; }

void goggles_ap_connect(const char *address, const char *game, const char *slot_name, const char *password) {
    goggles_ap_disconnect();
    forget_queues();
    // before AP_Init, which already logs the address it uses (APCpp prints to stdout otherwise)
    own_slot_name = slot_name != nullptr ? slot_name : "";
    AP_SetLoggingCallback([](std::string line) { push_log_line(std::move(line), GOGGLES_AP_LOG_CLIENT); });
    AP_Init(address != nullptr ? address : "", game, slot_name, password != nullptr ? password : "");
    AP_SetItemClearCallback([]() {
        std::lock_guard<std::mutex> guard(queue_lock);
        received_items.clear();
        items_cleared = true;
    });
    AP_SetItemRecvCallback([](int64_t item_id, bool notify) {
        std::lock_guard<std::mutex> guard(queue_lock);
        received_items.push_back({item_id, notify});
    });
    AP_SetLocationCheckedCallback([](int64_t location_id) {
        std::lock_guard<std::mutex> guard(queue_lock);
        checked_locations.push_back(location_id);
    });
    AP_SetLocationInfoCallback([](std::vector<AP_NetworkItem> items) {
        std::lock_guard<std::mutex> guard(queue_lock);
        for (AP_NetworkItem &item : items) scouted_items.push_back(std::move(item));
    });
    for (const std::string &key : watched_slot_data_keys) {
        AP_RegisterSlotDataRawCallback(key, [key](std::string json_text) {
            std::lock_guard<std::mutex> guard(queue_lock);
            slot_data_by_key[key] = std::move(json_text);
        });
    }
    AP_Start();
    started = true;
}

void goggles_ap_disconnect(void) {
    if (!started) return;
    AP_Shutdown();
    started = false;
}

int goggles_ap_status(void) {
    if (!started || !AP_IsInit()) return GOGGLES_AP_STATUS_IDLE;
    switch (AP_GetConnectionStatus()) {
    case AP_ConnectionStatus::Disconnected: return GOGGLES_AP_STATUS_CONNECTING;
    case AP_ConnectionStatus::Connected: return GOGGLES_AP_STATUS_CONNECTED;
    case AP_ConnectionStatus::Authenticated: return GOGGLES_AP_STATUS_AUTHENTICATED;
    case AP_ConnectionStatus::ConnectionRefused: return GOGGLES_AP_STATUS_REFUSED;
    }
    return GOGGLES_AP_STATUS_CONNECTING;
}

int goggles_ap_player_id(void) {
    return goggles_ap_status() == GOGGLES_AP_STATUS_AUTHENTICATED ? AP_GetPlayerID() : 0;
}

void goggles_ap_watch_slot_data(const char *key) {
    if (key == nullptr) return;
    for (const std::string &known : watched_slot_data_keys) {
        if (known == key) return;
    }
    watched_slot_data_keys.emplace_back(key);
}

void goggles_ap_forget_slot_data_keys(void) { watched_slot_data_keys.clear(); }

long long goggles_ap_slot_data(const char *key, char *buffer, size_t capacity) {
    if (key == nullptr) return -1;
    std::lock_guard<std::mutex> guard(queue_lock);
    auto found = slot_data_by_key.find(key);
    if (found == slot_data_by_key.end()) return -1;
    copy_out(found->second, buffer, capacity);
    return (long long)found->second.size();
}

int goggles_ap_next_received_item(int64_t *item_id, int *notify) {
    std::lock_guard<std::mutex> guard(queue_lock);
    if (received_items.empty()) return 0;
    ReceivedItem next = received_items.front();
    received_items.pop_front();
    if (item_id != nullptr) *item_id = next.item_id;
    if (notify != nullptr) *notify = next.notify ? 1 : 0;
    return 1;
}

int goggles_ap_take_items_cleared(void) {
    std::lock_guard<std::mutex> guard(queue_lock);
    bool was_cleared = items_cleared;
    items_cleared = false;
    return was_cleared ? 1 : 0;
}

int goggles_ap_next_checked_location(int64_t *location_id) {
    std::lock_guard<std::mutex> guard(queue_lock);
    if (checked_locations.empty()) return 0;
    if (location_id != nullptr) *location_id = checked_locations.front();
    checked_locations.pop_front();
    return 1;
}

int goggles_ap_next_log_line(char *buffer, size_t capacity, int *kind) {
    drain_server_messages();
    std::lock_guard<std::mutex> guard(queue_lock);
    if (log_lines.empty()) return 0;
    copy_out(log_lines.front().text, buffer, capacity);
    if (kind != nullptr) *kind = log_lines.front().kind;
    log_lines.pop_front();
    return 1;
}

void goggles_ap_send_checks(const int64_t *location_ids, size_t count) {
    if (goggles_ap_status() != GOGGLES_AP_STATUS_AUTHENTICATED || location_ids == nullptr || count == 0) return;
    std::set<int64_t> locations(location_ids, location_ids + count);
    AP_SendItem(locations);
}

void goggles_ap_send_goal_done(void) {
    if (goggles_ap_status() != GOGGLES_AP_STATUS_AUTHENTICATED) return;
    AP_StoryComplete();
}

void goggles_ap_say(const char *text) {
    if (goggles_ap_status() != GOGGLES_AP_STATUS_AUTHENTICATED || text == nullptr) return;
    AP_Say(text);
}

void goggles_ap_scout_locations(const int64_t *location_ids, size_t count) {
    if (goggles_ap_status() != GOGGLES_AP_STATUS_AUTHENTICATED || location_ids == nullptr || count == 0) return;
    std::set<int64_t> locations(location_ids, location_ids + count);
    AP_SendLocationScouts(locations, 0);
}

int goggles_ap_next_scouted_item(int64_t *location_id, int64_t *item_id, int *player, int *flags, char *item_name,
    size_t name_capacity, char *player_name, size_t player_name_capacity) {
    std::lock_guard<std::mutex> guard(queue_lock);
    if (scouted_items.empty()) return 0;
    AP_NetworkItem next = std::move(scouted_items.front());
    scouted_items.pop_front();
    if (location_id != nullptr) *location_id = next.location;
    if (item_id != nullptr) *item_id = next.item;
    if (player != nullptr) *player = next.player;
    if (flags != nullptr) *flags = next.flags;
    copy_out(next.itemName, item_name, name_capacity);
    copy_out(next.playerName, player_name, player_name_capacity);
    return 1;
}

} // extern "C"
