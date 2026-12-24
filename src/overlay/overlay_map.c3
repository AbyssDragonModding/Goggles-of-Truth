// The overlay's Map window (in development, off by default: OverlaySettings.show_map_window): the game's area and
// dungeon maps with an icon on each check's spot for its original item, and a checkmark beside it once the check is
// done. Part of the overlay's model (AGENTS.md's ELM: the view, overlay_view_map.c3, reads it and sends messages; only
// `update_map` changes it).
//
// - The maps and spots are game/map_check_positions' table (generated from the game, see game/map_layout); the
//   pictures are the randomizer's map cache (game/mapimages, written by its game scan), read here when shown.
// - "Done" is the checklist's own (seedchecklist's Check.done): what the Checks window and the tracker show, marked by
//   hand, by Track save, or by the Archipelago room. A spot finds its check by the check's location name.
// - Follow: Link (the default: a minimap), the map Link is on, with an arrow where he is and which way he faces, read
//   from the game's memory as its own map screen keeps it (platform/game_memory's PlayerPlace; Windows and Linux,
//   where the overlay reads the game from inside it); the last check (when a check becomes done, its map); or nothing (the
//   map picked stays). The player can pick any map: with Follow on Link the window goes back to Link's map when he
//   moves to another.
module goggles::overlay::overlay_model;

import std::collections::list, std::collections::map, std::math;
import goggles::core::fs;
import goggles::core::seedchecklist;
import goggles::formats::png;
import goggles::game::map_layout;
import goggles::game::map_check_positions;
import goggles::game::mapimages;
import goggles::platform::game_memory, goggles::platform::wall_clock;

<* What the Map window shows by itself (MapTracker.follow; the view's Follow choice, SET_MAP_FOLLOW's index). *>
enum MapFollow : char
{
	<* the map Link is on (a minimap) *>
	LINK,
	<* the map of the check marked done last *>
	LAST_CHECK,
	<* the map picked, until another is picked *>
	NOTHING,
}

<* How long after a failed look the game's memory is looked at again (the title screen, loading). *>
const long PLAYER_LOOK_AGAIN_NS = 1_000_000_000;
<* Link is on no map (MapTracker.player_map). *>
const usz NO_MAP = usz::max;

<* A map spot whose check the checklist doesn't have (another version's table, or a check the seed left out). *>
const usz NO_CHECK = usz::max;

<* The Map window's state. A zeroed MapTracker is a fresh one (the map arrays are made the first time). *>
struct MapTracker
{
	<* the map shown: an index of map_check_positions::MAP_VIEWS *>
	usz selected_map;
	<* what the window shows by itself *>
	MapFollow follow;
	<* each map's spots: map_spot_indexes[map_spot_starts[m] : map_spot_starts[m + 1]] are indexes of CHECK_MAP_SPOTS *>
	bool has_spot_order;
	ushort[] map_spot_indexes;
	usz[] map_spot_starts;
	<* CHECK_MAP_SPOTS -> the checklist's check index (NO_CHECK when it has none), for the checklist whose checks are
	   `checks_matched` (a new checklist is matched again) *>
	usz[] spot_checks;
	seedchecklist::Check[] checks_matched;
	<* the seed folder of the checklist matched (a new seed's checks may land where the old ones were); in the model's
	   allocator, "" before the first *>
	String seed_folder_matched;
	<* each check's done before the last change, to see which became done (Follow) *>
	List{bool} done_before;
	<* the picture of map `picture_map` (one at a time: 3 MB each), read from the map cache *>
	bool has_picture;
	usz picture_map;
	DecodedPicture picture;
	<* Link's place: where its values are in the game's memory (found once), and what was read last *>
	bool player_reader_found;
	PlayerPlaceReader player_reader;
	long player_look_again_at;
	bool player_known;
	PlayerPlace player;
	<* the map Link is on (NO_MAP while on none: a house, a grotto) *>
	usz player_map;
}

<* Where Link is on one map, for the view (overlay_library's MapPlayer). *>
struct MapPlayerView
{
	<* Link's place could be read, and he is on this map (somewhere on its picture) *>
	bool on_map;
	<* the game's memory can't be read (not running, loading, another game update): the view says so *>
	bool unknown;
	<* where on the picture: 0..1 from its left and top edges *>
	float x;
	float y;
	<* the way he faces on the picture, in radians: 0 down the picture (+Z), turning toward its right edge (+X) *>
	float facing;
}

<* What the view gets for one spot (overlay_library's MapSpot). *>
struct MapSpotView
{
	<* where it is on the picture: 0..1 from its left and top edges *>
	float x;
	float y;
	MapIconKind icon;
	bool done;
	<* Reachable only leaves its check out *>
	bool hidden;
	<* its check is a shop shelf seen and not bought yet (core/seedchecklist_shops.c3) *>
	bool seen;
	<* its check's index in the checklist, NO_CHECK when there is none *>
	usz check_index;
}

<* Frees what the tracker holds (in `allocator`, the model's). *>
fn void MapTracker.free(&self, Allocator allocator)
{
	if (self.has_spot_order)
	{
		alloc::free(allocator, self.map_spot_indexes.ptr);
		alloc::free(allocator, self.map_spot_starts.ptr);
	}
	if (self.spot_checks.len > 0) alloc::free(allocator, self.spot_checks.ptr);
	if (self.seed_folder_matched.len > 0) self.seed_folder_matched.free(allocator);
	self.done_before.free();
	if (self.has_picture) self.picture.free(allocator);
	*self = {};
}

<* Makes the spots' order by map the first time (the table never changes while the overlay runs). *>
fn void MapTracker.sort_spots_by_map(&self, Allocator allocator) => @pool()
{
	if (self.has_spot_order) return;
	usz map_count = map_check_positions::MAP_VIEWS.len;
	self.map_spot_starts = alloc::new_array(allocator, usz, (sz)map_count + 1);
	self.map_spot_indexes = alloc::new_array(allocator, ushort, map_check_positions::CHECK_MAP_SPOTS.len);
	// counting sort: each map's count, then where each map's spots start, then the spots in table order
	foreach (spot : map_check_positions::CHECK_MAP_SPOTS) self.map_spot_starts[spot.map_index + 1]++;
	for (usz map_index = 0; map_index < map_count; map_index++) self.map_spot_starts[map_index + 1] += self.map_spot_starts[map_index];
	usz[] filled = alloc::new_array(tmem, usz, (sz)map_count);
	foreach (spot_index, spot : map_check_positions::CHECK_MAP_SPOTS)
	{
		self.map_spot_indexes[self.map_spot_starts[spot.map_index] + filled[spot.map_index]] = (ushort)spot_index;
		filled[spot.map_index]++;
	}
	self.has_spot_order = true;
}

<* The CHECK_MAP_SPOTS indexes of map `map_index`'s spots (none past the last map). *>
fn ushort[] MapTracker.spots_of_map(&self, Allocator allocator, usz map_index)
{
	self.sort_spots_by_map(allocator);
	if (map_index >= map_check_positions::MAP_VIEWS.len) return {};
	return self.map_spot_indexes[self.map_spot_starts[map_index] : self.map_spot_starts[map_index + 1] - self.map_spot_starts[map_index]];
}

<*
 Matches the spots to checklist `checks` by location name (when the checklist is new), then, with Follow on, shows the
 map of a check that became done since the last call. Called after every change (OverlayModel.refresh_status).
*>
fn void MapTracker.follow_checklist(&self, Allocator allocator, seedchecklist::Check[] checks, String seed_folder) => @pool()
{
	bool new_checklist = self.checks_matched.ptr != checks.ptr || self.checks_matched.len != checks.len
		|| self.seed_folder_matched != seed_folder;
	if (new_checklist)
	{
		if (self.seed_folder_matched.len > 0) self.seed_folder_matched.free(allocator);
		self.seed_folder_matched = seed_folder.len > 0 ? seed_folder.copy(allocator) : "";
		if (self.spot_checks.len > 0) alloc::free(allocator, self.spot_checks.ptr);
		self.spot_checks = alloc::new_array(allocator, usz, map_check_positions::CHECK_MAP_SPOTS.len);
		HashMap{String, usz} check_by_name;
		check_by_name.tinit();
		foreach (usz check_index, check : checks) check_by_name.set(check.location_name, check_index);
		foreach (spot_index, spot : map_check_positions::CHECK_MAP_SPOTS)
		{
			self.spot_checks[spot_index] = check_by_name.get(spot.location_name) ?? NO_CHECK;
		}
		self.checks_matched = checks;
		self.done_before.free();
		self.done_before.init(allocator);
		foreach (check : checks) self.done_before.push(check.done);
		return;
	}
	usz newly_done = NO_CHECK;
	foreach (check_index, check : checks)
	{
		if (check.done && !self.done_before[check_index]) newly_done = (usz)check_index;
		self.done_before[check_index] = check.done;
	}
	if (newly_done == NO_CHECK || self.follow != LAST_CHECK) return;
	// the newly done check's map: the shown one if the check is on it (a child and an adult map share spots), else
	// its first
	usz first_map = NO_CHECK;
	foreach (spot_index, spot : map_check_positions::CHECK_MAP_SPOTS)
	{
		if (self.spot_checks[spot_index] != newly_done) continue;
		if (spot.map_index == self.selected_map) return;
		if (first_map == NO_CHECK) first_map = spot.map_index;
	}
	if (first_map != NO_CHECK) self.selected_map = first_map;
}

// ------------------------------------------------------------------------------------- the model's map parts

<* The Map window's maps (always the whole table: the window works without a checklist too). *>
fn usz OverlayModel.map_count(&self) => map_check_positions::MAP_VIEWS.len;

<* Map `map_index`'s name for the picker ("Kokiri Forest (child)", "Deku Tree 1F"), in `allocator`; "" past the end. *>
fn String OverlayModel.map_name(&self, Allocator allocator, usz map_index)
{
	if (map_index >= map_check_positions::MAP_VIEWS.len) return "";
	return map_check_positions::MAP_VIEWS[map_index].display_name(allocator);
}

<* How many spots map `map_index` has. *>
fn usz OverlayModel.map_spot_count(&self, usz map_index) => self.map.spots_of_map(self.allocator, map_index).len;

<* Spot `spot_number` of map `map_index` as the view draws it; NO_SUCH_SPOT past the end. *>
fn MapSpotView? OverlayModel.map_spot(&self, usz map_index, usz spot_number)
{
	ushort[] spot_indexes = self.map.spots_of_map(self.allocator, map_index);
	if (spot_number >= spot_indexes.len) return NO_SUCH_SPOT~;
	usz spot_index = spot_indexes[spot_number];
	CheckMapSpot spot = map_check_positions::CHECK_MAP_SPOTS[spot_index];
	PicturePoint point = map_check_positions::MAP_VIEWS[map_index].picture_point(spot.x, spot.z);
	usz check_index = NO_CHECK;
	if (self.has_checklist && self.map.checks_matched.ptr == self.checklist.checks.ptr && spot_index < self.map.spot_checks.len)
	{
		check_index = self.map.spot_checks[spot_index];
	}
	bool done = check_index != NO_CHECK && self.checklist.checks[check_index].done;
	bool seen = check_index != NO_CHECK && self.checklist.checks[check_index].shows_seen_item();
	return {
		.x = point.x,
		.y = point.y,
		.icon = spot.icon,
		.done = done,
		.hidden = check_index != NO_CHECK && !self.shows_check(check_index),
		.seen = seen,
		.check_index = check_index,
	};
}

<* No such spot on that map. *>
excuse NO_SUCH_SPOT;
<* The map cache has no picture of that map (the game wasn't scanned by this version), or it can't be read. *>
excuse NO_MAP_PICTURE;

<*
 The picture of map `map_index` from the map cache (read the first time it is asked for; the one before is freed, so
 the view copies the pixels). NO_MAP_PICTURE when the cache has none.
*>
fn DecodedPicture? OverlayModel.map_picture(&self, usz map_index) => @pool()
{
	if (map_index >= map_check_positions::MAP_VIEWS.len || self.app_folder.len == 0) return NO_MAP_PICTURE~;
	if (self.map.has_picture && self.map.picture_map == map_index) return self.map.picture;
	if (self.map.has_picture)
	{
		self.map.picture.free(self.allocator);
		self.map.has_picture = false;
	}
	// why read on the render thread: once per map shown (a 1024-pixel PNG, a few milliseconds), when it is picked
	String folder = mapimages::cache_folder(tmem, self.app_folder);
	String path = string::tformat("%s/%s.png", folder, map_check_positions::MAP_VIEWS[map_index].image_name);
	char[]? bytes = fs::read_all(tmem, path);
	if (catch bytes) return NO_MAP_PICTURE~;
	DecodedPicture? picture = png::decode_rgba(self.allocator, bytes);
	if (catch picture) return NO_MAP_PICTURE~;
	self.map.picture = picture;
	self.map.picture_map = map_index;
	self.map.has_picture = true;
	return picture;
}

<* The map messages (the view's lock is held): the picker, and Follow switched. *>
fn void OverlayModel.update_map(&self, Message message)
{
	switch (message.kind)
	{
		case SELECT_MAP:
			if (message.index < map_check_positions::MAP_VIEWS.len) self.map.selected_map = message.index;
		case SET_MAP_FOLLOW:
			if (message.index <= MapFollow.NOTHING.ordinal) self.map.follow = MapFollow::from_ordinal((int)message.index);
		default:
			return;
	}
}

// ------------------------------------------------------------------------------------------------- Link's place

<*
 Reads where Link is (once a frame, from the view, whether its windows show or not: a tick, not a choice of the
 player's), with Follow on Link shows his map, and sees the shop he is in (see_shop_link_is_in). The values' addresses are found the first time (and again after a failed read, at most once a
 second); each frame reads 81 bytes.
*>
fn void OverlayModel.track_player(&self)
{
	// the game's memory from inside it: platform/game_memory_in_process_windows.c3 and _linux.c3
	$if env::WIN32 || env::LINUX:
		MapTracker* map = &self.map;
		InProcessMemory memory = game_memory::own_game_memory();
		if (!map.player_reader_found)
		{
			long now = (long)wall_clock::now_nanoseconds();
			if (now < map.player_look_again_at) return;
			map.player_look_again_at = now + PLAYER_LOOK_AGAIN_NS;
			GameData? data = game_memory::locate(&memory);
			if (catch data) return;
			PlayerPlaceReader? reader = game_memory::find_player_place(&data);
			if (catch reader) return;
			map.player_reader = reader;
			map.player_reader_found = true;
		}
		PlayerPlace? place = map.player_reader.read(&memory);
		if (catch place)
		{
			map.player_known = false;
			map.player_reader_found = false;
			return;
		}
		self.map.show_player_place(place);
		self.see_shop_link_is_in(place);
	$endif
}

<*
 Items Shuffled Per Shop: when Link, at `place`, is in a shop's room (game/map_layout's ShopRoom), every shelf of that
 shop is seen (core/seedchecklist_shops.c3): from inside, all of them are in sight. Saved like any other change, the
 first time it changes anything.
*>
fn void OverlayModel.see_shop_link_is_in(&self, PlayerPlace place)
{
	if (!self.has_checklist) return;
	foreach (room : map_check_positions::SHOP_ROOMS)
	{
		if (!room.holds(place.stage(), place.x, place.y, place.z)) continue;
		if (self.checklist.mark_shop_seen(room.shop_name) == 0) return;
		self.progress_unsaved = true;
		self.refresh_status();
		return;
	}
}

<* Takes Link's place `place` as read: his map, which Follow on Link shows. *>
fn void MapTracker.show_player_place(&self, PlayerPlace place)
{
	self.player = place;
	self.player_known = true;
	self.player_map = map_layout::map_of_stage(&map_check_positions::MAP_VIEWS, place.stage(), place.childhood, place.y) ?? NO_MAP;
	if (self.follow == LINK && self.player_map != NO_MAP) self.selected_map = self.player_map;
}

<* Where Link is on map `map_index`, as the view draws him. *>
fn MapPlayerView OverlayModel.player_on_map(&self, usz map_index)
{
	MapTracker* map = &self.map;
	if (!map.player_known) return { .unknown = true };
	if (map_index != map.player_map || map_index >= map_check_positions::MAP_VIEWS.len) return {};
	PicturePoint point = map_check_positions::MAP_VIEWS[map_index].picture_point(map.player.x, map.player.z);
	if (!point.on_picture()) return {};
	return { .on_map = true, .x = point.x, .y = point.y, .facing = facing_radians(map.player.facing) };
}

<*
 Player_Rot_For_Map (degrees, -180..180) as the picture's angle in radians (MapPlayerView.facing: the arrow points
 (sin, cos) of it, 0 down the picture). As OotrR's tracker reads it, checked there by walking: Link faces (-sin, -cos)
 of the degrees in world (x, z), so 0 is up the picture; that is half a turn on from the picture's angle.
*>
fn float facing_radians(float facing_degrees)
{
	return facing_degrees * (float)math::PI / 180.0f + (float)math::PI;
}
