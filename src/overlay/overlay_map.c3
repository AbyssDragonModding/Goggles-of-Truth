// The overlay's Map window (in development, off by default: OverlaySettings.show_map_window): the game's area and
// dungeon maps with an icon on each check's spot for its original item, and a checkmark beside it once the check is
// done. Part of the overlay's model (AGENTS.md's ELM: the view, overlay_view.cpp, reads it and sends messages; only
// `update_map` changes it).
//
// - The maps and spots are game/map_check_positions' table (generated from the game, see game/map_layout); the
//   pictures are the randomizer's map cache (game/mapimages, written by its game scan), read here when shown.
// - "Done" is the checklist's own (seedchecklist's Check.done): what the Checks window and the tracker show, marked by
//   hand, by Track save, or by the Archipelago room. A spot finds its check by the check's location name.
// - Follow: when a check becomes done, the window shows that check's map (the overlay can't see where the player is;
//   the player can pick any map).
module goggles::overlay::overlay_model;

import std::collections::list, std::collections::map;
import goggles::core::fs;
import goggles::core::seedchecklist;
import goggles::formats::png;
import goggles::game::map_layout;
import goggles::game::map_check_positions;
import goggles::game::mapimages;

<* A map spot whose check the checklist doesn't have (another version's table, or a check the seed left out). *>
const usz NO_CHECK = usz::max;

<* The Map window's state. A zeroed MapTracker is a fresh one (the map arrays are made the first time). *>
struct MapTracker
{
	<* the map shown: an index of map_check_positions::MAP_VIEWS *>
	usz selected_map;
	<* the map follows the check marked done last *>
	bool stays_on_chosen_map;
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
	if (newly_done == NO_CHECK || self.stays_on_chosen_map) return;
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
	return {
		.x = point.x,
		.y = point.y,
		.icon = spot.icon,
		.done = done,
		.hidden = check_index != NO_CHECK && !self.shows_check(check_index),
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
			self.map.stays_on_chosen_map = !message.on;
		default:
			return;
	}
}
