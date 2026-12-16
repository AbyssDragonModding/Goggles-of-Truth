// An Archipelago slot's checks, from the game's save (docs/ARCHIPELAGO.md, step 6): which of the slot's locations the
// save shows done, by the same test as the Checklist tab's Track save (seedchecklist.save_shows_check_done: the
// placed object gone for good, a chest's opened flag, an event's done flag). The Archipelago tab looks at the slot
// seed's saves (platform/gamesave SaveWatcher) and sends what is new to the room.
//
// Known gap: a Potsanity pot that comes back when its area is entered again shows as done only through its item
// (SeedChecklist.save_owns_pot_item_there_is_one_of), which this doesn't read yet.
//
// Only in builds with the GOGGLES_ARCHIPELAGO feature (the window's Debug and Release builds), as everything Archipelago.
module goggles::archipelago::save_checks @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::slot_plan, goggles::archipelago::world_data;
import goggles::generator::fill, goggles::core::seedchecklist, goggles::platform::gamesave;
import std::collections::list;

<* One of the slot's locations in Archipelago: its name (the Checklist's) and its AP id. *>
struct TrackedLocation
{
	String name;
	long id;
}

<* The slot's locations in Archipelago (the reachable shuffled ones of `plan`), their names copied into `allocator`. *>
fn TrackedLocation[] tracked_locations(Allocator allocator, Plan* plan)
{
	List{TrackedLocation} tracked;
	tracked.init(allocator);
	@pool()
	{
		bool[] unreachable = slot_plan::never_reachable_spots(tmem, plan);
		foreach (index : plan.shuffled)
		{
			if (unreachable[index]) continue;
			tracked.push({
				.name = plan.location(index).name.copy(allocator),
				.id = world_data::stable_id(world_data::LOCATION_ID_BASE, plan.location(index).id),
			});
		}
	};
	return tracked.array_view();
}

<*
 Adds to `checked` the id of every location of `locations` that `save` shows done and `checked` doesn't hold yet;
 returns how many it added. `object_keys`: each check's placed objects from the scan (null before one: then only the
 checks with a done flag show).
*>
fn usz add_checks_in_save(GameSave* save, TrackedLocation[] locations, CheckObjectKeys* object_keys, List{long}* checked)
{
	usz added = 0;
	foreach (location : locations)
	{
		if (checked.contains(location.id)) continue;
		ulong[] keys;
		if (object_keys)
		{
			if (try known = object_keys.get(location.name)) keys = known;
		}
		if (!seedchecklist::save_shows_check_done(save, location.name, keys)) continue;
		checked.push(location.id);
		added++;
	}
	return added;
}
