// The Checklist's shop shelves (Items Shuffled Per Shop): which shelves the player has seen, and how the game's save
// shows one bought.
//
// Seen: the game keeps no record of a shelf looked at. The in-game overlay reads where Link is while the game runs
// (platform/game_memory's PlayerPlace) and marks every shelf of a shop seen once Link walks into it (from inside, all
// its shelves are in sight): `mark_shop_seen`. A seen shelf that isn't bought yet shows its item and its price, in
// orange (the overlay's Checks window and map, and the window's Checklist tab). Kept in checklist.toml
// (`[checks] seen`), so whoever writes the file next (the window or the overlay) keeps it.
//
// Bought: a shuffled shelf is hidden once its item's IsGet flag is set (generator patches: sold once), so that flag in
// the game's save means it was bought. The flag's name is the seed's own (a progressive item on a shelf sells a
// stand-in item numbered for the seed, progressive_pickups), so the generator writes it for each shuffled shelf into
// `shop_shelf_flags.tsv` in the seed's folder (SHOP_SHELF_FLAGS_FILE_NAME), and Track save marks a shelf done when the
// save shows its flag. A seed made before the file existed has none: its shelves are marked bought by hand, as before.
module goggles::core::seedchecklist;
import goggles::core::fs;
import std::collections::map;

const String SHOP_SHELF_FLAGS_FILE_NAME = "shop_shelf_flags.tsv";

<* What a shop shelf check's name says after its shop's name: "Kokiri Shop" + " Item " + "3" (game/world's shops). *>
const String SHOP_SHELF_NAME_JOIN @local = " Item ";

<* A shuffled shelf and the save flag that shows it bought (a row of shop_shelf_flags.tsv). *>
struct ShopShelfFlag
{
	String location_name;
	<* "IsGet.Item_FaroresWind", "IsGet.Item_PS1_BombBag" *>
	String bought_flag;
}

<* shop_shelf_flags.tsv's text for `rows` (location name, tab, flag, one row a line), in `allocator`. *>
fn String shop_shelf_flags_text(Allocator allocator, ShopShelfFlag[] rows) => @pool()
{
	DString text;
	text.tinit();
	text.append("# Goggles of Truth: each shuffled shop shelf and the game's save flag that shows it bought (the Checklist reads it).\n");
	foreach (row : rows) text.appendf("%s\t%s\n", row.location_name, row.bought_flag);
	return text.copy_str(allocator);
}

<* Takes shop_shelf_flags.tsv's `text`: each check it names gets its bought flag. Rows it can't read are skipped. *>
fn void SeedChecklist.apply_shop_shelf_flags(&self, String text) => @pool()
{
	HashMap{String, usz} check_by_location;
	check_by_location.tinit();
	foreach (usz index, check : self.checks) check_by_location.set(check.location_name, index);
	foreach (raw_line : text.tsplit("\n"))
	{
		String line = raw_line.trim_right("\r");
		if (line.len == 0 || line[0] == '#') continue;
		String[] fields = line.tsplit("\t");
		if (fields.len != 2 || fields[1].len == 0) continue;
		usz? index = check_by_location.get(fields[0]);
		if (catch index) continue;
		self.checks[index].bought_flag = fields[1].copy(self.arena);
	}
}

<* Reads `seed_folder`/shop_shelf_flags.tsv when the seed has one. *>
fn void SeedChecklist.load_shop_shelf_flags(&self) => @pool()
{
	char[]? text = fs::read_all(tmem, fs::join(tmem, self.seed_folder, SHOP_SHELF_FLAGS_FILE_NAME));
	// why no fault: a seed without shuffled shelves has no file, nor does one made before 0.9.2 (bought by hand there)
	if (catch text) return;
	self.apply_shop_shelf_flags((String)text);
}

<* Is `location_name` a shelf of shop `shop_name` ("Kokiri Shop Item 3" of "Kokiri Shop")? *>
fn bool is_shelf_of_shop(String location_name, String shop_name)
{
	if (location_name.len <= shop_name.len + SHOP_SHELF_NAME_JOIN.len) return false;
	if (!location_name.starts_with(shop_name)) return false;
	return location_name[shop_name.len..].starts_with(SHOP_SHELF_NAME_JOIN);
}

<*
 Link walked into shop `shop_name` ("Market Bazaar"): its shelves that weren't seen are seen now. Returns how many
 (0: nothing changed, so nothing needs saving).
*>
fn usz SeedChecklist.mark_shop_seen(&self, String shop_name)
{
	usz newly_seen = 0;
	foreach (&check : self.checks)
	{
		if (check.seen || !is_shelf_of_shop(check.location_name, shop_name)) continue;
		check.seen = true;
		newly_seen++;
	}
	return newly_seen;
}

<* Does the check show its item before it's done: a shop shelf seen and not bought yet? *>
fn bool Check.shows_seen_item(self) => self.seen && !self.done;

<*
 What a seen shelf shows: its item, or "normal shop goods" for junk (the shelf sells what it always does). An Ice
 Trap shows the item it looks like, as the shelf does (look_before_taken).
*>
fn String Check.seen_item_text(self) => self.normal_shop_goods ? NORMAL_SHOP_GOODS_TEXT : look_before_taken(self.shown_item_name());

<* How the spoiler log names an Ice Trap: "Ice Trap (looks like Hookshot)" (generator fill Plan.spoiler_item_text). *>
const String ICE_TRAP_LOOK_START = "Ice Trap (looks like ";

<*
 What an item looks like before it is taken: the item an Ice Trap looks like ("Hookshot" for "Ice Trap (looks like
 Hookshot)"), so nothing shown before the trap is sprung gives it away; any other item as it is. A view into
 `item_name`.
*>
fn String look_before_taken(String item_name)
{
	if (!item_name.starts_with(ICE_TRAP_LOOK_START) || !item_name.ends_with(")")) return item_name;
	if (item_name.len <= ICE_TRAP_LOOK_START.len + 1) return item_name;
	return item_name[ICE_TRAP_LOOK_START.len : item_name.len - ICE_TRAP_LOOK_START.len - 1];
}

const String NORMAL_SHOP_GOODS_TEXT = "normal shop goods";
