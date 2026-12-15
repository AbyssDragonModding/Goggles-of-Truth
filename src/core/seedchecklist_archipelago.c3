// The Checklist's part for Archipelago (AP) slot seeds (docs/ARCHIPELAGO.md): which checks hold another player's item,
// and what the room has done for this slot. Plain files and data, no network: the window's Archipelago tab (Debug
// builds) writes them, the Checklist tab and the in-game overlay (every build) read them.
//
// Two things come from the room:
//   - when the seed is made, `archipelago_items.tsv` in the seed's folder (ARCHIPELAGO_ITEMS_FILE_NAME): for each of
//     this slot's locations that holds another player's item, that player's name and the item's name (the seed itself
//     holds only a stand-in there, the Archipelago item); and every item of this slot that other players hold, by its
//     mailbox record key (archipelago/mailbox), with its name in this game. `load_from_seed_folder` reads it.
//   - while the window is joined, `apply_archipelago_room` with what the room says now: this slot's locations it has
//     as checked (found here, or given by /collect) and the records other players have sent. Checks are marked done
//     (never unmarked); each record sent steps its item's tracker entry up once, as a double-clicked check does. The
//     records already counted are kept in checklist.toml (`[archipelago] received`), so each counts once, whoever
//     (the window or the overlay) writes the file next.
//
// A check holding another player's item keeps the stand-in as `item_name` (so the tracker never counts it as this
// player's) and shows `owner_item_name (for owner_name)`.
module goggles::core::seedchecklist;
import goggles::core::fs;
import std::collections::list, std::collections::set, std::collections::map;

const String ARCHIPELAGO_ITEMS_FILE_NAME = "archipelago_items.tsv";

<* A row kind of archipelago_items.tsv: a location holding another player's item. *>
const String ITEMS_ROW_OTHER_PLAYER @local = "other_player";
<* A row kind of archipelago_items.tsv: an item of this slot other players hold (a mailbox record). *>
const String ITEMS_ROW_INCOMING @local = "incoming";

<* A location of this slot that holds another player's item. *>
struct ArchipelagoOtherPlayerItem
{
	String location_name;
	String player_name;
	String item_name;
}

<* An item of this slot another player holds: its mailbox record key and its name in this game (as spoiler.json). *>
struct ArchipelagoIncomingItem
{
	String record_key;
	String item_name;
}

<* What the room says now: this slot's locations it has as checked (by name) and the records sent to this slot. *>
struct ArchipelagoRoomState
{
	String[] checked_location_names;
	String[] received_record_keys;
}

<* Tabs and line breaks in a name would break a row: spaces instead, in `allocator`. *>
fn String tsv_field(Allocator allocator, String name) @local
{
	String field = name.copy(allocator);
	foreach (&c : field)
	{
		if (*c == '\t' || *c == '\n' || *c == '\r') *c = ' ';
	}
	return field;
}

<* archipelago_items.tsv's text for these rows, in `allocator`. *>
fn String archipelago_items_text(Allocator allocator, ArchipelagoOtherPlayerItem[] other_player_items,
	ArchipelagoIncomingItem[] incoming) => @pool()
{
	DString text;
	text.tinit();
	text.append("# Goggles of Truth: this Archipelago seed's items, written when the seed was made from the room.\n");
	text.append("# other_player <TAB> location <TAB> player <TAB> item: another player's item at one of your checks\n");
	text.append("# incoming <TAB> record <TAB> item: one of your items another player holds\n");
	foreach (row : other_player_items)
	{
		text.appendf("%s\t%s\t%s\t%s\n", ITEMS_ROW_OTHER_PLAYER, tsv_field(tmem, row.location_name),
			tsv_field(tmem, row.player_name), tsv_field(tmem, row.item_name));
	}
	foreach (row : incoming)
	{
		text.appendf("%s\t%s\t%s\n", ITEMS_ROW_INCOMING, tsv_field(tmem, row.record_key), tsv_field(tmem, row.item_name));
	}
	return text.copy_str(allocator);
}

<*
 Takes archipelago_items.tsv's `text`: the checks it names get their owner and item, the incoming items are kept (and
 count toward the tracker's highest levels: a dungeon's keys held by other players are still its keys). Rows it can't
 read and locations the seed doesn't have are skipped.
*>
fn void SeedChecklist.apply_archipelago_items(&self, String text) => @pool()
{
	Allocator arena = self.arena;
	HashMap{String, usz} check_by_location;
	check_by_location.tinit();
	foreach (usz index, check : self.checks) check_by_location.set(check.location_name, index);
	List{ArchipelagoIncomingItem} incoming;
	incoming.tinit();
	foreach (raw_line : text.tsplit("\n"))
	{
		String line = raw_line.trim_right("\r");
		if (line.len == 0 || line[0] == '#') continue;
		String[] fields = line.tsplit("\t");
		if (fields[0] == ITEMS_ROW_OTHER_PLAYER && fields.len == 4)
		{
			usz? index = check_by_location.get(fields[1]);
			if (catch index) continue;
			self.checks[index].owner_name = fields[2].copy(arena);
			self.checks[index].owner_item_name = fields[3].copy(arena);
		}
		else if (fields[0] == ITEMS_ROW_INCOMING && fields.len == 3)
		{
			incoming.push({ .record_key = fields[1].copy(arena), .item_name = fields[2].copy(arena) });
		}
	}
	self.archipelago_incoming = alloc::new_array(arena, ArchipelagoIncomingItem, (usz)incoming.len());
	foreach (usz index, item : incoming) self.archipelago_incoming[index] = item;
	self.is_archipelago_seed = true;
	self.count_tracker_maximums();
}

<* Reads `seed_folder`/archipelago_items.tsv when the seed has one (an Archipelago slot seed). *>
fn void SeedChecklist.load_archipelago_items(&self) => @pool()
{
	char[]? text = fs::read_all(tmem, fs::join(tmem, self.seed_folder, ARCHIPELAGO_ITEMS_FILE_NAME));
	// why no fault: a seed without the file isn't an Archipelago seed (or was made before 0.9.0's tracker support);
	// its checks then show the stand-in item, as before
	if (catch text) return;
	self.apply_archipelago_items((String)text);
}

<* The item a check shows: another player's item by its name, else the seed's own item. *>
fn String Check.shown_item_name(self) => self.owner_name.len > 0 ? self.owner_item_name : self.item_name;

<* Does the check hold another player's item? *>
fn bool Check.holds_other_players_item(self) => self.owner_name.len > 0;

<* Has the tracker already counted incoming record `record_key`? *>
fn bool SeedChecklist.archipelago_record_counted(&self, String record_key)
{
	foreach (counted : self.archipelago_received) if (counted == record_key) return true;
	return false;
}

<* The incoming item of record `record_key`, or NOT_AN_INCOMING_RECORD. *>
fn String? SeedChecklist.archipelago_record_item_name(&self, String record_key)
{
	foreach (item : self.archipelago_incoming) if (item.record_key == record_key) return item.item_name;
	return NOT_AN_INCOMING_RECORD~;
}

<* A record key archipelago_items.tsv doesn't list (another slot's, or a room made again). *>
excuse NOT_AN_INCOMING_RECORD;

<*
 Marks what the room says (`room`): its checked locations done (with their own item's tracker entry stepped as Track
 save does: only where that can't count wrong), and each record sent and not counted yet steps its item's entry up
 once. Never unmarks or lowers. Returns true when anything changed (then checklist.toml must be written).
*>
fn bool SeedChecklist.apply_archipelago_room(&self, ArchipelagoRoomState room) => @pool()
{
	bool changed = false;
	if (room.checked_location_names.len > 0)
	{
		HashSet{String} checked;
		checked.tinit();
		foreach (name : room.checked_location_names) checked.add(name);
		foreach (usz check_index, check : self.checks)
		{
			if (check.done || !checked.contains(check.location_name)) continue;
			self.toggle_check(check_index);
			if (!check.holds_other_players_item()) self.step_tracker_for_check_marked_by_save(check.item_name);
			changed = true;
		}
	}
	foreach (record_key : room.received_record_keys)
	{
		if (self.archipelago_record_counted(record_key)) continue;
		String? item_name = self.archipelago_record_item_name(record_key);
		if (catch item_name) continue;
		self.archipelago_received.push(record_key.copy(self.arena));
		changed = true;
		usz? entry_index = tracker_entry_for_item(item_name);
		if (catch entry_index) continue;
		char* level = &self.tracker_levels[entry_index];
		if (*level < self.tracker_max[entry_index]) (*level)++;
	}
	return changed;
}

<* How many of the seed's checks hold another player's item. *>
fn usz SeedChecklist.other_player_check_count(&self)
{
	usz count = 0;
	foreach (check : self.checks) if (check.holds_other_players_item()) count++;
	return count;
}

// ------------------------------------------------------------------------------- the slot's locations (overlay)

<*
 `archipelago_locations.tsv` in a slot seed's folder: the room's seed and this slot's locations in Archipelago (each
 location's AP id and its Checklist name: the reachable shuffled ones, save_checks.tracked_locations). The window's
 Archipelago tab writes it when it makes the seed (and when it first reads the seed's saves, for a seed made before),
 so the in-game overlay, which has no scan of the game, can join the room itself and send the checks the saves show.
*>
const String ARCHIPELAGO_LOCATIONS_FILE_NAME = "archipelago_locations.tsv";

const String LOCATIONS_ROW_SEED @local = "seed";
const String LOCATIONS_ROW_LOCATION @local = "location";

<* One of the slot's locations in Archipelago: its Checklist name and its AP id. *>
struct ArchipelagoSlotLocation
{
	String name;
	long id;
}

<* What archipelago_locations.tsv holds: the room's seed name (its slot data's "seed") and the slot's locations. *>
struct ArchipelagoSlotLocations
{
	String seed;
	ArchipelagoSlotLocation[] locations;
}

<* archipelago_locations.tsv's text, in `allocator`. *>
fn String archipelago_locations_text(Allocator allocator, String seed, ArchipelagoSlotLocation[] locations) => @pool()
{
	DString text;
	text.tinit();
	text.append("# Goggles of Truth: this Archipelago seed's locations in the room, written when the seed was made from it.\n");
	text.append("# seed <TAB> the room's seed; location <TAB> AP id <TAB> location: the in-game overlay sends these checks.\n");
	text.appendf("%s\t%s\n", LOCATIONS_ROW_SEED, tsv_field(tmem, seed));
	foreach (location : locations)
	{
		text.appendf("%s\t%d\t%s\n", LOCATIONS_ROW_LOCATION, location.id, tsv_field(tmem, location.name));
	}
	return text.copy_str(allocator);
}

<* The file has no seed row (not archipelago_locations.tsv, or cut short). *>
excuse NOT_A_LOCATIONS_FILE;

<* archipelago_locations.tsv's `text` read back, in `allocator`; rows it can't read are skipped. Faults: NOT_A_LOCATIONS_FILE. *>
fn ArchipelagoSlotLocations? parse_archipelago_locations(Allocator allocator, String text) => @pool()
{
	ArchipelagoSlotLocations read;
	List{ArchipelagoSlotLocation} locations;
	locations.tinit();
	foreach (raw_line : text.tsplit("\n"))
	{
		String line = raw_line.trim_right("\r");
		if (line.len == 0 || line[0] == '#') continue;
		String[] fields = line.tsplit("\t");
		if (fields[0] == LOCATIONS_ROW_SEED && fields.len == 2)
		{
			read.seed = fields[1].copy(allocator);
		}
		else if (fields[0] == LOCATIONS_ROW_LOCATION && fields.len == 3)
		{
			long? id = fields[1].to_long();
			if (catch id) continue;
			locations.push({ .name = fields[2].copy(allocator), .id = id });
		}
	}
	if (!read.seed.ptr) return NOT_A_LOCATIONS_FILE~;
	read.locations = alloc::new_array(allocator, ArchipelagoSlotLocation, (usz)locations.len());
	foreach (usz index, location : locations) read.locations[index] = location;
	return read;
}
