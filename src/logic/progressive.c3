// Progressive items: one item key for every copy of an upgrade line ("Progressive Hookshot"), that hands out the
// next tier the player doesn't own yet, whatever order the copies are found in.
//
// Translated from the Zig reference's src/logic/progressive.zig (release 0.8.9). The line keys, display names, tiers
// and their order feed the item pool, the placement and the spoiler log: keep them exactly as in Zig.
//
// How each kind of location does it (generator/patches, generator/progressive_flows):
// - Character gifts, minigames and Business Scrubs (event flows): before each hand-over the flow asks the game's
//   own pouch query (PouchSystemActor.EventQueryIsExistInPouch, the one the Bombchu Bowling and Mask Shop flows use)
//   from the highest tier down, and hands over the next tier. Any number of tiers works.
// - Chests: since 0.8.5 the line's stand-in item, as on the ground (below; generator/patches), exact for every tier.
//   Before, the game's conditional chest (Drop__CheckActor -> Drop__DropActor_Substitute, else Drop__DropActor)
//   made one check, "own tier 2 -> tier 3, else tier 2" for three tiers, so the fill put a three-tier copy only in
//   a chest the logic can't reach without one copy of the line; seeds before logic version 0.9.2 keep that rule
//   (generator/fill Plan.chests_give_every_tier).
// - Items lying in the world (freestanding spots, rupee spots, boss Heart Container spots, Gold Skulltula drops):
//   the pickup is a new item of its own per line, "Progressive <line>" (Chain.ground_pickup_item, with the first
//   tier's model; generator/progressive_pickups). Every item get ends in ActionGuide:ActionGuide, which then
//   checks each such item got: it clears its saved IsGet flag and hands over the next tier, asking the same pouch
//   query as the event flows. Any number of tiers works.
// - Shop shelves: the same, with a stand-in item of each shelf's own, applied once when bought
//   (generator/progressive_pickups).
//
// The logic counts copies: owning any n copies of a line (or n of its tiers) means owning its first n tiers.
module goggles::logic::progressive;

// One tier of a progressive line.
struct Tier
{
	// the tier's canonical item key ("Longshot"); world.actor_for gives its actors
	String key;
	// the actor name the game's pouch query asks for (EventQueryIsExistInPouch {Actor=...}). Why it isn't always
	// the Item_ actor: the gauntlets are kept in the pouch as their Armor_ actors, and the game's own flows ask for
	// those (dump: Npc_Goron_012_Child, Npc_Gerudo_004: Armor_Adult_Gauntlet_Silver).
	String pouch_actor;
	// for an item the generator makes (the Bronze Scale): the saved flag that says Link owns it, asked instead of the
	// pouch. Why: the game's pouch query doesn't find such an item (a key item copy); in-game, the second Progressive
	// Scale gave the Bronze Scale again (0.9.0 test report). Its IsGet flag is set when it reaches the pouch, and the
	// swim check reads the same flag. Empty for the game's own items.
	String owned_flag;
}

// One progressive line (Zig: Chain).
struct Chain
{
	// the progressive item's key in the item pool ("Progressive_Hookshot")
	String key;
	// its name in the spoiler log, the hints and the scrubs' lines
	String display_name;
	// lowest tier first
	Tier[] tiers;
	// The item a copy lying in the world is (generator/progressive_pickups builds it): "Item_Prog_<line>". Short
	// on purpose: a generated item over 25 characters crashed its item get (pickups.max_key_item_name).
	String ground_pickup_item;
	// The actor whose model that pickup shows: the first tier's item. The Fairy Ocarina's is its Pouch_ actor, the
	// same model with the item-get animations (its Item_ actor is the equipment Link wears, world.actor_for).
	String ground_pickup_model;
}

// The Bronze Scale's item key and actor (Swimming Requires Bronze Scale; generator/bronze_scale makes the actor).
const String BRONZE_SCALE_KEY = "Scale_Bronze";
const String BRONZE_SCALE_ACTOR = "Item_Scale_Bronze";
// The saved flag set when Link gets it (generator/bronze_scale adds it to the IsGet structure).
const String BRONZE_SCALE_OWNED_FLAG = "IsGet.Item_Scale_Bronze";

<*
 The tier a chest shows when it has no check to make: the tier below the last one (chests make one check, see the
 module comment).
 @require self.tiers.len >= 2 : "every line has two or more tiers"
*>
fn Tier* Chain.chest_fallback_tier(&self)
{
	return &self.tiers[self.tiers.len - 2];
}

// True when the game's one-check conditional chest could only give the right tier to a player who owns the first one
// already (the fill's rule for seeds before logic version 0.9.2).
fn bool Chain.chest_needs_one_copy(&self)
{
	return self.tiers.len >= 3;
}

// The tier lists, lowest tier first. They are globals (not constants) so `chains` can slice them and callers can
// take pointers into them, as Zig's `&chains[i]` / `&tiers[i]`. Nothing writes to them.
Tier[2] ocarina_tiers @local = {
	{ .key = "Ocarina_Fairy", .pouch_actor = "Item_Ocarina_Fairy" },
	{ .key = "Ocarina_Time", .pouch_actor = "Item_Ocarina_Time" },
};
Tier[2] hookshot_tiers @local = {
	{ .key = "Hookshot", .pouch_actor = "Item_Hookshot" },
	{ .key = "Longshot", .pouch_actor = "Item_Longshot" },
};
Tier[3] strength_tiers @local = {
	{ .key = "Gauntlet_Goron", .pouch_actor = "Armor_Child_Gauntlet_Goron" },
	{ .key = "Gauntlet_Silver", .pouch_actor = "Armor_Adult_Gauntlet_Silver" },
	{ .key = "Gauntlet_Gold", .pouch_actor = "Armor_Adult_Gauntlet_Gold" },
};
Tier[2] scale_tiers @local = {
	{ .key = "Scale_Silver", .pouch_actor = "Item_Scale_Silver" },
	{ .key = "Scale_Gold", .pouch_actor = "Item_Scale_Gold" },
};
// Swimming Requires Bronze Scale (settings HARDCORE_SWIMMING_REQUIRES_BRONZE_SCALE): the scale line gets a first tier, the Bronze
// Scale, an item the generator makes (generator/bronze_scale). It lets Link swim and dives no deeper than none.
Tier[3] scale_tiers_with_bronze @local = {
	{ .key = BRONZE_SCALE_KEY, .pouch_actor = BRONZE_SCALE_ACTOR, .owned_flag = BRONZE_SCALE_OWNED_FLAG },
	{ .key = "Scale_Silver", .pouch_actor = "Item_Scale_Silver" },
	{ .key = "Scale_Gold", .pouch_actor = "Item_Scale_Gold" },
};
// the game has no Tycoon's Wallet (dump: Item_Wallet_Small / _Medium / _Large only); the Kokiri Wallet is owned
// from the start
Tier[2] wallet_tiers @local = {
	{ .key = "Wallet_Medium", .pouch_actor = "Item_Wallet_Medium" },
	{ .key = "Wallet_Large", .pouch_actor = "Item_Wallet_Large" },
};
Tier[3] bomb_bag_tiers @local = {
	{ .key = "BombBag_Small", .pouch_actor = "Item_BombBag_Small" },
	{ .key = "BombBag_Medium", .pouch_actor = "Item_BombBag_Medium" },
	{ .key = "BombBag_Large", .pouch_actor = "Item_BombBag_Large" },
};
// the base seed bag and quiver come with the Slingshot and the Bow (generator/basebags): these lines are their
// upgrades
Tier[2] bullet_bag_tiers @local = {
	{ .key = "BulletBag_Medium", .pouch_actor = "Item_BulletBag_Medium" },
	{ .key = "BulletBag_Large", .pouch_actor = "Item_BulletBag_Large" },
};
Tier[2] quiver_tiers @local = {
	{ .key = "Quiver_Medium", .pouch_actor = "Item_Quiver_Medium" },
	{ .key = "Quiver_Large", .pouch_actor = "Item_Quiver_Large" },
};

// Every progressive line, in the Zig order (the item pool and the spoiler log walk them in this order).
Chain[8] chains = {
	{ .key = "Progressive_Ocarina", .display_name = "Progressive Ocarina", .tiers = &ocarina_tiers,
	  .ground_pickup_item = "Item_Prog_Ocarina", .ground_pickup_model = "Pouch_Ocarina_Fairy" },
	{ .key = "Progressive_Hookshot", .display_name = "Progressive Hookshot", .tiers = &hookshot_tiers,
	  .ground_pickup_item = "Item_Prog_Hookshot", .ground_pickup_model = "Item_Hookshot" },
	{ .key = "Progressive_Strength", .display_name = "Progressive Strength Upgrade", .tiers = &strength_tiers,
	  .ground_pickup_item = "Item_Prog_Strength", .ground_pickup_model = "Item_Gauntlet_Goron" },
	{ .key = "Progressive_Scale", .display_name = "Progressive Scale", .tiers = &scale_tiers,
	  .ground_pickup_item = "Item_Prog_Scale", .ground_pickup_model = "Item_Scale_Silver" },
	{ .key = "Progressive_Wallet", .display_name = "Progressive Wallet", .tiers = &wallet_tiers,
	  .ground_pickup_item = "Item_Prog_Wallet", .ground_pickup_model = "Item_Wallet_Medium" },
	{ .key = "Progressive_BombBag", .display_name = "Progressive Bomb Bag", .tiers = &bomb_bag_tiers,
	  .ground_pickup_item = "Item_Prog_BombBag", .ground_pickup_model = "Item_BombBag_Small" },
	{ .key = "Progressive_BulletBag", .display_name = "Progressive Deku Seed Bag", .tiers = &bullet_bag_tiers,
	  .ground_pickup_item = "Item_Prog_BulletBag", .ground_pickup_model = "Item_BulletBag_Medium" },
	{ .key = "Progressive_Quiver", .display_name = "Progressive Quiver", .tiers = &quiver_tiers,
	  .ground_pickup_item = "Item_Prog_Quiver", .ground_pickup_model = "Item_Quiver_Medium" },
};

// The same lines with the three-tier scale line of Swimming Requires Bronze Scale. Same keys, names and order as
// `chains`: only the scale line's tiers and its ground pickup's model differ. A seed with the setting off never sees it.
Chain[8] chains_with_bronze_scale = {
	{ .key = "Progressive_Ocarina", .display_name = "Progressive Ocarina", .tiers = &ocarina_tiers,
	  .ground_pickup_item = "Item_Prog_Ocarina", .ground_pickup_model = "Pouch_Ocarina_Fairy" },
	{ .key = "Progressive_Hookshot", .display_name = "Progressive Hookshot", .tiers = &hookshot_tiers,
	  .ground_pickup_item = "Item_Prog_Hookshot", .ground_pickup_model = "Item_Hookshot" },
	{ .key = "Progressive_Strength", .display_name = "Progressive Strength Upgrade", .tiers = &strength_tiers,
	  .ground_pickup_item = "Item_Prog_Strength", .ground_pickup_model = "Item_Gauntlet_Goron" },
	{ .key = "Progressive_Scale", .display_name = "Progressive Scale", .tiers = &scale_tiers_with_bronze,
	  .ground_pickup_item = "Item_Prog_Scale", .ground_pickup_model = BRONZE_SCALE_ACTOR },
	{ .key = "Progressive_Wallet", .display_name = "Progressive Wallet", .tiers = &wallet_tiers,
	  .ground_pickup_item = "Item_Prog_Wallet", .ground_pickup_model = "Item_Wallet_Medium" },
	{ .key = "Progressive_BombBag", .display_name = "Progressive Bomb Bag", .tiers = &bomb_bag_tiers,
	  .ground_pickup_item = "Item_Prog_BombBag", .ground_pickup_model = "Item_BombBag_Small" },
	{ .key = "Progressive_BulletBag", .display_name = "Progressive Deku Seed Bag", .tiers = &bullet_bag_tiers,
	  .ground_pickup_item = "Item_Prog_BulletBag", .ground_pickup_model = "Item_BulletBag_Medium" },
	{ .key = "Progressive_Quiver", .display_name = "Progressive Quiver", .tiers = &quiver_tiers,
	  .ground_pickup_item = "Item_Prog_Quiver", .ground_pickup_model = "Item_Quiver_Medium" },
};

<*
 A seed's progressive lines: `chains`, or with Swimming Requires Bronze Scale `chains_with_bronze_scale`. The
 generator asks through its World (World.progressive_lines), which knows the seed's setting; the functions below
 without `_in` read the usual lines (the window's lists, which only show names, and the tests).
*>
fn Chain[] lines(bool bronze_scale_line) => bronze_scale_line ? &chains_with_bronze_scale : &chains;

// The line of `lines` whose ground pickup item (Chain.ground_pickup_item) is actor `actor`, or null.
fn Chain* chain_of_ground_pickup_item_in(Chain[] lines, String actor)
{
	foreach (&chain : lines)
	{
		if (chain.ground_pickup_item == actor) return chain;
	}
	return null;
}

// The line of `lines` whose progressive item is `key`, or null.
fn Chain* chain_of_progressive_item_in(Chain[] lines, String key)
{
	foreach (&chain : lines)
	{
		if (chain.key == key) return chain;
	}
	return null;
}

// The line of `lines` that `key` is a tier of, or null.
fn Chain* chain_of_tier_item_in(Chain[] lines, String key)
{
	foreach (&chain : lines)
	{
		foreach (tier : chain.tiers)
		{
			if (tier.key == key) return chain;
		}
	}
	return null;
}

fn Chain* chain_of_ground_pickup_item(String actor) => chain_of_ground_pickup_item_in(&chains, actor);
fn Chain* chain_of_progressive_item(String key) => chain_of_progressive_item_in(&chains, key);
fn Chain* chain_of_tier_item(String key) => chain_of_tier_item_in(&chains, key);
