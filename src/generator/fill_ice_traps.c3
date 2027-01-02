// Ice Traps (settings ICE_TRAPS): how many junk items of the pool become traps, where a trap may go, and what each
// placed trap looks like. New in 0.9.2, written in C3; after OotrR's fake item traps (src/oot_rando/catalog/traps.py,
// randomizer/full_randomizer.py add_fake_traps): junk for the logic, a trap takes the place of a filler item, it looks
// like a major item of the seed, and only goes where its own item get runs (chests and items picked up, never
// character gifts, whose hand-over may skip the get event that sets the trap's IsGet flag). Clawshot has no traps
// ("needs engine code"). Here shop shelves take traps too: every purchase ends in ActionGuideForShop, which the
// trap's check is hooked into (generator/ice_traps), as the progressive shelf items already are.
//
// Off draws nothing: every step returns before it opens a random stream, and the streams it opens are its own
// ("ice_traps|", "ice_trap_looks|"), so the seed's other placements don't move when the setting is on either, apart
// from the junk items that became traps.
module goggles::generator::fill;
import goggles::game::world;
import goggles::logic::logic, goggles::logic::progressive;
import goggles::settings::settings, goggles::settings::table;
import goggles::core::rng;
import goggles::archipelago::archipelago_item;

<*
 What share of the seed's checks each Ice Traps option makes traps, in tenths of a percent (OotrR's options give
 about 24 or 48 traps in a seed of a few hundred checks). A trap only ever takes a junk item's place, and no route
 needs junk, so every share leaves the seed beatable; the shares keep traps a surprise rather than every other check.
*>
struct IceTrapShare @private
{
	String option;
	usz tenths_of_percent;
}

const IceTrapShare[*] ICE_TRAP_SHARES @private = {
	{ .option = "scarce", .tenths_of_percent = 20 },
	{ .option = "normal", .tenths_of_percent = 40 },
	{ .option = "abundant", .tenths_of_percent = 80 },
};

<* Random: any share from Scarce's to Abundant's, in steps of a tenth of a percent, each as likely. *>
const usz RANDOM_ICE_TRAP_SHARE_FEWEST = 20;
const usz RANDOM_ICE_TRAP_SHARE_MOST = 80;

<* The most traps a seed can have, whatever its size: each trap is an item of its own in the game files and a check
   in every item get's end (generator/ice_traps), so a seed with every check shuffled stays reasonable. *>
const usz MAX_ICE_TRAPS = 100;

<* Junk that never becomes a trap: a shield is worn, so it is the one junk item a player may want. *>
const String[*] JUNK_KEPT_FROM_ICE_TRAPS @private = { "Shield_Deku", "Shield_Hylian" };

<* Does the setting ask for a random share of traps (Random, or a Custom Range)? *>
fn bool ice_trap_share_is_random(Settings* st) => st.choice(ICE_TRAPS) == "random" || st.choice(ICE_TRAPS) == "custom";

<*
 The shares a random Ice Traps option draws from, in tenths of a percent: Random's 2% to 8%, or Custom Range's two
 percentages (ICE_TRAPS_PERCENT_FEWEST and _MOST, either way round). Only for an option ice_trap_share_is_random says
 is random.
*>
fn usz[2] random_ice_trap_share_range(Settings* st)
{
	if (st.choice(ICE_TRAPS) != "custom") return { RANDOM_ICE_TRAP_SHARE_FEWEST, RANDOM_ICE_TRAP_SHARE_MOST };
	usz fewest = (usz)max(st.integer(ICE_TRAPS_PERCENT_FEWEST), 0) * 10;
	usz most = (usz)max(st.integer(ICE_TRAPS_PERCENT_MOST), 0) * 10;
	return fewest <= most ? (usz[2]){ fewest, most } : (usz[2]){ most, fewest };
}

<* The share of checks a fixed option makes traps, in tenths of a percent (0 for Off, Random or an unknown option). *>
fn usz ice_trap_share(Settings* st)
{
	String option = st.choice(ICE_TRAPS);
	foreach (share : ICE_TRAP_SHARES)
	{
		if (share.option == option) return share.tenths_of_percent;
	}
	return 0;
}

<* How many traps `tenths_of_percent` of `check_count` checks is: rounded, at least one, at most MAX_ICE_TRAPS. *>
fn usz ice_traps_for_share(usz tenths_of_percent, usz check_count)
{
	if (tenths_of_percent == 0 || check_count == 0) return 0;
	usz count = (tenths_of_percent * check_count + 500) / 1000;
	if (count < 1) count = 1;
	return count < MAX_ICE_TRAPS ? count : MAX_ICE_TRAPS;
}

<*
 Ice Traps: the setting's share of the checks the pool fills become Ice Traps, each a random junk item of the pool,
 so the pool still fills every check exactly. Fewer when the pool has less junk (shields are kept). Nothing with the
 setting Off.
*>
fn void Plan.turn_junk_into_ice_traps(&self)
{
	usz share = ice_trap_share(self.st);
	// Random or a Custom Range: the share comes from a stream of its own, so the traps' places are drawn as for a
	// fixed share
	if (ice_trap_share_is_random(self.st))
	{
		usz[2] range = random_ice_trap_share_range(self.st);
		Rng share_stream = stream_for("ice_trap_count|", self.seed_key);
		share = range[0] + share_stream.below(range[1] - range[0] + 1);
	}
	self.ice_trap_share = share;
	self.ice_trap_checks = (usz)self.pool.len();
	usz wanted = ice_traps_for_share(share, self.ice_trap_checks);
	if (wanted == 0) return;
	ItemTable* items = &self.world.items;
	IndexList junk_at;
	junk_at.init(self.allocator);
	foreach (usz index, item : self.pool)
	{
		String name = items.name(item);
		if (world::is_junk_name(name) && !in_list(name, &JUNK_KEPT_FROM_ICE_TRAPS)) junk_at.push(index);
	}
	Rng stream = stream_for("ice_traps|", self.seed_key);
	ItemId trap = items.intern(world::ICE_TRAP_KEY);
	for (usz made = 0; made < wanted && junk_at.len() > 0; made++)
	{
		usz pick = stream.below((usz)junk_at.len());
		self.pool[(sz)junk_at[(sz)pick]] = trap;
		junk_at.remove_at((sz)pick);
		self.ice_traps_made++;
	}
}

<*
 Can location `index` hold an Ice Trap? Only where the item lies in a stage and its own item get runs at the end (the
 trap's check hangs off that get, generator/ice_traps): chests, items lying in the world, pots, Gold Skulltula drops
 and shop shelves. Never a character gift or a minigame (an event hand-over), a Business Scrub, Dampé's dig spots or a
 fountain fairy (their item is handed over by a flow, which may give it without the get event).
*>
fn bool Plan.takes_ice_trap(&self, usz index)
{
	Location* loc = self.location(index);
	if (loc.event_refs.len > 0 || loc.stage_refs.len == 0) return false;
	if (self.scrub_prices[index] != NO_PRICE || loc.category == DIG) return false;
	switch (loc.kind)
	{
		case CHEST:
		case FREESTANDING:
		case RUPEE:
		case HEART_CONTAINER:
		case GS:
		case POT:
		case ROCK:
		case GRASS:
		case TREE:
		case SHOP:
			return true;
		case EVENT:
		case FAIRY:
		case COW: // handed over by the cow's event (patches_cows)
			return false;
	}
}

<*
 Can `item` lend an Ice Trap its look? A real item worth having, with a model of its own in the game: not junk or
 another trap, not a dungeon's own item, a song or a Spiritual Stone or Medallion (their models are their get scenes'),
 not a Gold Skulltula token or a Great Fairy's gift,
 and not an item the generator makes itself (key rings, boss key items, maps and compasses of Map items, the Bronze
 Scale, the Ladder, the Archipelago item).
*>
fn bool Plan.can_lend_ice_trap_look(&self, ItemId item)
{
	String name = self.item_name(item);
	if (self.is_junk(item) || name.contains_char('@') || is_song(name) || is_reward(name)) return false;
	if (@ok(logic::key_item_of(name)) || @ok(logic::map_item_of(name))) return false;
	if (name == progressive::BRONZE_SCALE_KEY || name == logic::Item.LADDER.key()) return false;
	// a token or a Great Fairy's gift fools no one: a token is a basic item (no item-get scene, which a trap has),
	// a gift has no model of its own (a fairy hands it over)
	if (name == "Token_Gold" || name.starts_with("FairyBless_")) return false;
	$if $feat(GOGGLES_ARCHIPELAGO):
		if (name == archipelago_item::ITEM_KEY) return false;
	$endif
	return true;
}

<* Is `item` an Ice Trap? *>
fn bool Plan.is_ice_trap(&self, ItemId item) => item != NO_ITEM && world::is_ice_trap_key(self.item_name(item));

<*
 Each placed Ice Trap's look (`ice_trap_looks`): a random one of the seed's items that can lend one
 (can_lend_ice_trap_look), each different item as likely as the others. `placed`: per location, the item it holds
 (the filler's placement, or a forced item; NO_ITEM for none). Nothing is drawn without a trap.
*>
fn void Plan.choose_ice_trap_looks(&self, ItemId[] placed)
{
	self.ice_trap_looks[..] = NO_ITEM;
	bool any_trap = false;
	foreach (item : placed) if (self.is_ice_trap(item)) any_trap = true;
	if (!any_trap) return;
	ItemIdList candidates;
	candidates.init(self.allocator);
	foreach (item : self.pool)
	{
		if (self.can_lend_ice_trap_look(item) && !candidates.contains(item)) candidates.push(item);
	}
	// (every pool has items worth having; a trap with nothing to look like keeps NO_ITEM, which the generator
	// refuses with a message)
	if (candidates.len() == 0) return;
	Rng stream = stream_for("ice_trap_looks|", self.seed_key);
	foreach (usz index, item : placed)
	{
		if (!self.is_ice_trap(item)) continue;
		self.ice_trap_looks[index] = candidates[(sz)stream.below((usz)candidates.len())];
	}
}

<* What the spoiler log says a location holds: "Ice Trap (looks like Hookshot)" for a trap, else the item's name. *>
fn String Plan.spoiler_item_text(&self, Allocator allocator, usz index, ItemId item)
{
	String name = self.world.item_name_by_id(allocator, item);
	if (!self.is_ice_trap(item) || self.ice_trap_looks[index] == NO_ITEM) return name;
	return string::format(allocator, "%s (looks like %s)", name, self.world.item_name_by_id(allocator, self.ice_trap_looks[index]));
}
