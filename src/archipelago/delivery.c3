// Items from other players into the running game (docs/ARCHIPELAGO.md, step 7): which of the seed's mailbox records
// (archipelago/mailbox) the room has sent, and the courier that hands them to the game one at a time through its
// flags (platform/game_memory).
//
// Which records were sent. The room's slot data lists, when the room is made (the apworld's fill_slot_data):
//   - "incoming": every item of this slot found in other worlds, as [finder's player, finder's location, item id];
//     each is one record of the seed (mailbox::record_key of the player and location);
//   - "own_items": every item of this slot in its own world, as [location, item id].
// APCpp tells only the id of each item the room gives (not who found it or where), and the room also gives the items
// found in this slot's own world (the client asks for them all). So, for each item id: the copies given that weren't
// found in this world (the checked own locations holding it) came from other players, and that many of its records
// are due. Records of one item are alike, so which of them is handed over doesn't matter: each has its Got flag, and
// a due record whose Got is false is handed over. An item the room gives with no record left (the server's !getitem,
// or a start item given later) is not handed over.
//
// The courier (OotrR's client loop): for the first due record whose Got is false, set its Recv flag, then Pending;
// the game's watcher starts the hand-over event, which sets Got at the end. A record whose Got doesn't come within
// RETRY_AFTER is signalled again (the game may have been busy: a cutscene, a menu); after MAX_TRIES it is set aside
// until the window reconnects. One record at a time: the game runs one event at a time.
//
// Only in builds with the GOGGLES_ARCHIPELAGO feature (the window's Debug and Release builds), as everything Archipelago.
module goggles::archipelago::delivery @feat(GOGGLES_ARCHIPELAGO);
import goggles::archipelago::mailbox, goggles::archipelago::world_data;
import goggles::platform::game_memory, goggles::game::world, goggles::logic::logic, goggles::generator::patches;
import goggles::generator::fill, std::collections::map;
import std::collections::list, std::encoding::json, std::collections::object;

<* An item of this slot found in another world: who found it, where, and the item's id. *>
struct Incoming
{
	int player;
	long location_id;
	long item_id;
}

<* An item of this slot in its own world: where, and the item's id. *>
struct OwnItem
{
	long location_id;
	long item_id;
}

excuse NOT_A_LIST;

<* Slot data `json` as rows of integers, each `width` long, allocated with `allocator`. Faults: NOT_A_LIST. *>
fn long[][]? integer_rows(Allocator allocator, String json, usz width) @local
{
	Object* parsed = json::tparse(json) ?? NOT_A_LIST~!;
	if (!parsed.is_array()) return NOT_A_LIST~;
	long[][] rows = alloc::alloc_array(allocator, long[], parsed.get_len());
	foreach (usz index, &row : rows)
	{
		Object* entry = parsed.get_at((sz)index);
		if (!entry.is_array() || entry.get_len() != (sz)width) return NOT_A_LIST~;
		*row = alloc::alloc_array(allocator, long, (sz)width);
		for (usz column = 0; column < width; column++)
		{
			Object* value = entry.get_at((sz)column);
			if (!value.is_int()) return NOT_A_LIST~;
			(*row)[column] = (long)value.i;
		}
	}
	return rows;
}

<* Slot data "incoming" (module comment), in `allocator`. Faults: NOT_A_LIST. *>
fn Incoming[]? parse_incoming(Allocator allocator, String json)
{
	long[][] rows = integer_rows(tmem, json, 3)!;
	Incoming[] incoming = alloc::alloc_array(allocator, Incoming, rows.len);
	foreach (usz index, row : rows) incoming[index] = { .player = (int)row[0], .location_id = row[1], .item_id = row[2] };
	return incoming;
}

<* Slot data "own_items" (module comment), in `allocator`. Faults: NOT_A_LIST. *>
fn OwnItem[]? parse_own_items(Allocator allocator, String json)
{
	long[][] rows = integer_rows(tmem, json, 2)!;
	OwnItem[] own = alloc::alloc_array(allocator, OwnItem, rows.len);
	foreach (usz index, row : rows) own[index] = { .location_id = row[0], .item_id = row[1] };
	return own;
}

<* `incoming`'s record keys, in its order, allocated with `allocator`. *>
fn String[] record_keys(Allocator allocator, Incoming[] incoming)
{
	String[] keys = alloc::alloc_array(allocator, String, incoming.len);
	foreach (usz index, item : incoming) keys[index] = mailbox::record_key(allocator, item.player, item.location_id);
	return keys;
}

excuse UNKNOWN_ITEM;

<*
 The seed's mailbox records for `incoming` (the generator's Request.remote_items), allocated with `allocator`. Faults:
 UNKNOWN_ITEM when an item id isn't one of this game's items (the room was made from another release's apworld);
 `problem` then names it.
*>
fn RemoteItem[]? remote_items_for(Allocator allocator, World* game_world, Incoming[] incoming, String* problem)
{
	RemoteItem[] records = alloc::alloc_array(allocator, RemoteItem, incoming.len);
	foreach (usz index, item : incoming)
	{
		ItemId found = fill::NO_ITEM;
		for (sz candidate = 0; candidate < game_world.items.count(); candidate++)
		{
			if (world_data::stable_id(world_data::ITEM_ID_BASE, game_world.items.name((ItemId)candidate)) == item.item_id)
			{
				found = (ItemId)candidate;
				break;
			}
		}
		if (found == fill::NO_ITEM)
		{
			*problem = string::tformat("item id %d", item.item_id);
			return UNKNOWN_ITEM~;
		}
		records[index] = { .key = mailbox::record_key(allocator, item.player, item.location_id), .item = found };
	}
	return records;
}

<*
 The records of `incoming` (their places) the room has sent: per item id, as many as the copies given
 (`received_item_ids`) that weren't found in this world (the `checked_locations` that `own` lists with that item), the
 first of that item's records first (module comment).
*>
fn void sent_records(Incoming[] incoming, long[] received_item_ids, long[] checked_locations, OwnItem[] own,
	List{usz}* out) => @pool()
{
	HashMap{long, long} from_others;
	from_others.tinit();
	foreach (item_id : received_item_ids) from_others.set(item_id, (from_others.get(item_id) ?? 0) + 1);
	foreach (location_id : checked_locations)
	{
		foreach (placed : own)
		{
			if (placed.location_id != location_id) continue;
			from_others.set(placed.item_id, (from_others.get(placed.item_id) ?? 0) - 1);
		}
	}
	foreach (usz index, item : incoming)
	{
		long left = from_others.get(item.item_id) ?? 0;
		if (left <= 0) continue;
		out.push(index);
		from_others.set(item.item_id, left - 1);
	}
}

<* How long a record may take to arrive before it is signalled again, and how many signals before it is set aside. *>
const long RETRY_AFTER_NANOSECONDS = 8_000_000_000;
const usz MAX_TRIES = 5;

enum CourierNews : char
{
	<* nothing to do, or a hand-over still under way *>
	NOTHING,
	<* the game runs no slot seed (no mailbox flags): another seed, or one made before the mailbox *>
	NOT_A_SLOT_SEED,
	<* the goal flag is set (said once) *>
	GOAL_REACHED,
	<* `key` was signalled to the game *>
	SIGNALLED,
	<* `key` didn't arrive in time and was signalled again *>
	SIGNALLED_AGAIN,
	<* `key` arrived (its Got is set) *>
	ARRIVED,
	<* `key` didn't arrive after MAX_TRIES signals: set aside until the window reconnects *>
	SET_ASIDE,
}

struct CourierStep
{
	CourierNews news;
	String key;
}

<* The courier's state (module comment): the record on its way, and the records set aside. *>
struct Courier
{
	Allocator allocator;
	<* the record signalled and not arrived yet (owned), or a null String *>
	String on_the_way;
	long signalled_at;
	usz tries;
	List{String} set_aside;
	bool goal_said;
}

fn void Courier.init(&self, Allocator allocator)
{
	*self = { .allocator = allocator };
	self.set_aside.init(allocator);
}

<* Forgets everything (a new connection; another game). *>
fn void Courier.reset(&self)
{
	if (self.on_the_way.ptr) self.on_the_way.free(self.allocator);
	foreach (key : self.set_aside) key.free(self.allocator);
	self.set_aside.clear();
	self.on_the_way = {};
	self.tries = 0;
	self.goal_said = false;
}

fn void Courier.free(&self)
{
	self.reset();
	self.set_aside.free();
}

<* One step of the courier with the game's flags `data`, `due` the records sent (their keys), at `now`. *>
fn CourierStep? Courier.step(&self, GameData* data, String[] due, long now)
{
	bool? pending = data.flag(mailbox::SIGNAL_FLAG);
	if (catch failure = pending)
	{
		if (failure == game_memory::NO_SUCH_FLAG) return { .news = NOT_A_SLOT_SEED };
		return failure~;
	}
	if (!self.goal_said && data.flag(mailbox::GOAL_FLAG)!)
	{
		self.goal_said = true;
		return { .news = GOAL_REACHED };
	}
	if (self.on_the_way.ptr)
	{
		String key = self.on_the_way;
		if (data.flag(mailbox::got_flag(tmem, key))!)
		{
			self.on_the_way = {};
			String arrived = key.tcopy();
			key.free(self.allocator);
			return { .news = ARRIVED, .key = arrived };
		}
		if (now - self.signalled_at < RETRY_AFTER_NANOSECONDS) return { .news = NOTHING };
		if (self.tries >= MAX_TRIES)
		{
			self.set_aside.push(key);
			self.on_the_way = {};
			return { .news = SET_ASIDE, .key = key };
		}
		self.signal(data, key, now)!;
		return { .news = SIGNALLED_AGAIN, .key = key };
	}
	foreach (key : due)
	{
		if (self.is_set_aside(key)) continue;
		bool? got = data.flag(mailbox::got_flag(tmem, key));
		if (catch failure = got)
		{
			// a record the running seed doesn't have: another slot's seed
			if (failure == game_memory::NO_SUCH_FLAG) return { .news = NOT_A_SLOT_SEED };
			return failure~;
		}
		if (got) continue;
		self.on_the_way = key.copy(self.allocator);
		self.tries = 0;
		self.signal(data, self.on_the_way, now)!;
		return { .news = SIGNALLED, .key = self.on_the_way };
	}
	return { .news = NOTHING };
}

fn bool Courier.is_set_aside(&self, String key)
{
	foreach (aside : self.set_aside) if (aside == key) return true;
	return false;
}

<* Record `key`'s Recv, then Pending (the watcher reads Pending; the dispatcher, Recv). *>
fn void? Courier.signal(&self, GameData* data, String key, long now) @local
{
	data.set_flag(mailbox::received_flag(tmem, key), true)!;
	data.set_flag(mailbox::SIGNAL_FLAG, true)!;
	self.signalled_at = now;
	self.tries++;
}
