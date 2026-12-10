//! The setting table, presets and the list of classic options the remake can't do.
//! Generated once from rando/settings.py; edit it here. The order of `Key` is the order of `specs` (checked by
//! settings.zig) and the order the window and settings.txt show them in.

const settings = @import("settings.zig");
const Spec = settings.Spec;
const Preset = settings.Preset;


pub const Key = enum {
    logic_rules,
    reachable_locations,
    open_forest,
    open_door,
    open_zora,
    open_dmt,
    starting_age,
    rainbow_bridge,
    bridge_medallions,
    bridge_medallions_random,
    bridge_tokens,
    bridge_tokens_random,
    skip_child_zelda,
    skip_epona_race,
    skip_mask_quest,
    randomize_enemies,
    randomize_enemy_size,
    shuffle_songs,
    shuffle_rewards,
    shuffle_ocarinas,
    shuffle_kokiri_sword,
    shuffle_weird_egg,
    shuffle_freestanding,
    shuffle_rupees,
    shuffle_heart_containers,
    shuffle_pots,
    shuffle_dampe_dig_spots,
    shuffle_fountain_fairies,
    shuffle_npc,
    shuffle_quest,
    shuffle_scrubs,
    scrub_prices,
    shuffle_fairies,
    shuffle_house,
    tokensanity,
    shopsanity,
    shop_prices,
    item_pool,
    refill_needs_item,
    chest_size_matches,
    maps_compasses,
    small_keys,
    key_rings,
    key_ring_forest,
    key_ring_fire,
    key_ring_water,
    key_ring_shadow,
    key_ring_spirit,
    key_ring_well,
    key_ring_gtg,
    key_ring_ganon,
    boss_keys,
    barren_dungeons,
    starting_inventory,
    random_start_items,
    hint_distribution,
    gossip_stones,
    skip_cutscenes,
    skip_story_scenes,
    skip_npc_dialogs,
    skip_kaepora,
    skip_opening,
    skip_deku_talk,
    quick_chests,
    bag_bombs_no_bracelet,
    dodongo_bag_bombs,
    gs_any_time,
    skip_ganon_trials,
    saria_song_ocarina,
    bunny_hood_speed_boost,
    anju_one_cucco,
    big_poe_one,
    hardcore_one_heart_start,
    hardcore_scarce_heart_drops,
    hardcore_lose_container_per_hit,
    hardcore_shield_blocks_half_damage,
    hardcore_delete_save_on_death,
    excluded_locations,
    item_restrictions,
    title_subtitle,
};

pub const specs = [_]Spec{
    .{
        .key = .logic_rules,
        .tab = "World",
        .group = "Logic",
        .label = "Logic Rules",
        .kind = .choice,
        .options = &.{
            .{ .value = "glitchless", .label = "Glitchless" },
            .{ .value = "none", .label = "No Logic (experimental)" },
        },
        .default = .{ .choice = "glitchless" },
        .tip =
            \\Glitchless: the seed can always be beaten without glitches. The logic is cautious, so it may expect
            \\an item a little earlier than you strictly need it.
            \\No Logic: items are placed completely at random; the seed may be unbeatable.
        ,
    },
    .{
        .key = .reachable_locations,
        .tab = "World",
        .group = "Logic",
        .label = "Guarantee Reachable Locations",
        .kind = .choice,
        .options = &.{
            .{ .value = "all", .label = "All" },
            .{ .value = "beatable", .label = "Required Only (experimental)" },
        },
        .default = .{ .choice = "all" },
        .tip =
            \\All: every check in the seed can be reached, so you can collect everything.
            \\Required Only: only beating the game is guaranteed; some checks may be out of reach.
        ,
    },
    .{
        .key = .open_forest,
        .tab = "World",
        .group = "Open Areas",
        .label = "Kokiri Forest",
        .kind = .choice,
        .options = &.{
            .{ .value = "closed", .label = "Closed" },
            .{ .value = "closed_deku", .label = "Closed Deku" },
            .{ .value = "open", .label = "Open" },
            .{ .value = "random", .label = "Random" },
        },
        .default = .{ .choice = "closed" },
        .tip =
            \\Closed: as in the original. Mido blocks the Deku Tree until you have a sword and shield, and the
            \\Kokiri boy blocks the forest exit until the Deku Tree is beaten.
            \\Closed Deku: the forest exit is open from the start; Mido still wants a sword and shield.
            \\Open: both are out of the way; you can go to the Deku Tree or leave the forest right away.
            \\Random: the seed picks one (the spoiler log says which).
            \\A seed that starts as adult always has an Open forest.
        ,
    },
    .{
        .key = .open_door,
        .tab = "World",
        .group = "Open Areas",
        .label = "Door of Time",
        .kind = .choice,
        .options = &.{
            .{ .value = "closed", .label = "Closed" },
            .{ .value = "open", .label = "Open" },
            .{ .value = "random", .label = "Random" },
        },
        .default = .{ .choice = "closed" },
        .tip =
            \\Open: the Door of Time in the Temple of Time is already open, so you can walk in and pull the
            \\Master Sword without the three Spiritual Stones, an ocarina or the Song of Time.
            \\Random: the seed picks one (the spoiler log says which).
        ,
    },
    .{
        .key = .open_zora,
        .tab = "World",
        .group = "Open Areas",
        .label = "Zora's Fountain",
        .kind = .choice,
        .options = &.{
            .{ .value = "closed", .label = "Closed" },
            .{ .value = "open", .label = "Open" },
            .{ .value = "random", .label = "Random" },
        },
        .default = .{ .choice = "closed" },
        .tip =
            \\Open: King Zora has already moved aside and stays aside, so Zora's Fountain and Jabu-Jabu can be
            \\reached without Ruto's Letter. Ruto still gives her reward in Jabu-Jabu. The quest log's Zora entry
            \\stays empty. Ruto's Letter would be useless, so it is replaced by an empty Bottle (wherever it
            \\lands, or at Lake Hylia if freestanding items aren't shuffled).
            \\Random: the seed picks one (the spoiler log says which).
        ,
    },
    .{
        .key = .open_dmt,
        .tab = "World",
        .group = "Open Areas",
        .label = "Death Mountain",
        .kind = .choice,
        .options = &.{
            .{ .value = "closed", .label = "Closed" },
            .{ .value = "open", .label = "Open" },
            .{ .value = "random", .label = "Random" },
        },
        .default = .{ .choice = "closed" },
        .from_boolean = .{ "closed", "open" },
        .tip =
            \\Open: the gate from Kakariko to Death Mountain is open for child Link from the start, so you don't
            \\need to show Zelda's Letter to the soldier. The Happy Mask Shop opens too, and the soldier's mask
            \\trade is ready. Zelda's Letter has no use then, so it isn't in the seed: a Red Rupee takes its
            \\place in the item pool, and Zelda gives a random item, also when quest rewards aren't shuffled.
            \\Random: the seed picks Closed or Open (the spoiler log says which).
        ,
    },
    .{
        .key = .starting_age,
        .tab = "World",
        .group = "Starting Age",
        .label = "Starting Age",
        .kind = .choice,
        .options = &.{
            .{ .value = "child", .label = "Child" },
            .{ .value = "adult", .label = "Adult" },
            .{ .value = "random", .label = "Random" },
        },
        .default = .{ .choice = "child" },
        .tip =
            \\Child: a new game starts as child Link outside the Kokiri Shop, as always.
            \\Adult: a new game starts as adult Link on the pedestal platform in the Temple of Time, with the
            \\Master Sword, as if he had just pulled it. Rauru's check (the Light Medallion spot) is given at
            \\once, the Door of Time is open, and Kokiri Forest is Open (whatever its setting says), so child
            \\Link can get back into the forest and to the Deku Tree. Put the Master Sword back to become a child.
            \\Random: child or adult, chosen by the seed (the spoiler log says which).
        ,
    },
    .{
        .key = .rainbow_bridge,
        .tab = "World",
        .group = "Rainbow Bridge",
        .label = "Rainbow Bridge Requirement",
        .kind = .choice,
        .options = &.{
            .{ .value = "vanilla", .label = "Vanilla" },
            .{ .value = "medallions", .label = "Medallions" },
            .{ .value = "stones", .label = "Spiritual Stones" },
            .{ .value = "tokens", .label = "Gold Skulltula Tokens" },
            .{ .value = "all_tokens", .label = "All Gold Skulltula Tokens (needs further testing)" },
            .{ .value = "rewards", .label = "All Medallions & Spiritual Stones (needs further testing)" },
            .{ .value = "everything", .label = "All Tokens, Medallions & Stones (needs further testing)" },
            .{ .value = "random", .label = "Random" },
        },
        .default = .{ .choice = "vanilla" },
        .tip =
            \\What makes the rainbow bridge to Ganon's Castle appear when you walk up to the castle as adult.
            \\Every option also needs the Bow and the Light Arrows, since Ganon can't be beaten without them.
            \\Vanilla: as in the original. Beat the Shadow and Spirit Temples, get the Light Arrows from Zelda
            \\in the Temple of Time, then the sages build the bridge.
            \\Medallions: own the number of medallions set in Medallions Needed (any of the six), plus the Bow
            \\and the Light Arrows. Zelda's scene isn't needed.
            \\Spiritual Stones: own all three Spiritual Stones (Kokiri Emerald, Goron Ruby, Zora Sapphire),
            \\plus the Bow and the Light Arrows. Zelda's scene isn't needed.
            \\Gold Skulltula Tokens: own the number of tokens set in Gold Skulltula Tokens Needed, plus the Bow
            \\and the Light Arrows. Zelda's scene isn't needed.
            \\Once the bridge has appeared it stays. The altar in the Temple of Time tells the requirement and
            \\what you have of it (e.g. Medallions: 2/4).
            \\All Gold Skulltula Tokens: all 100. All Medallions & Spiritual Stones: all six Medallions and all
            \\three Stones. All Tokens, Medallions & Stones: both at once.
            \\Random: the seed picks Vanilla, Medallions, Spiritual Stones, Gold Skulltula Tokens or All
            \\Medallions & Spiritual Stones (never one that needs all 100 tokens); the spoiler log says which.
        ,
    },
    .{
        .key = .bridge_medallions,
        .tab = "World",
        .group = "Rainbow Bridge",
        .label = "Medallions Needed",
        .kind = .int,
        .min = 1,
        .max = 6,
        .default = .{ .int = 6 },
        .tip =
            \\For Rainbow Bridge Requirement: Medallions. How many medallions you need for the bridge, out of
            \\the six; any of them count.
        ,
    },
    .{
        .key = .bridge_medallions_random,
        .tab = "World",
        .group = "Rainbow Bridge",
        .label = "Random Medallion Count (needs further testing)",
        .kind = .boolean,
        // a part of its count's row in the World tab, which shows that row's badge only
        .has_own_status_badge = false,
        .default = .{ .boolean = false },
        .tip =
            \\The seed picks how many Medallions the bridge needs: from 1 up to Medallions Needed (the spoiler log
            \\says how many).
        ,
    },
    .{
        .key = .bridge_tokens,
        .tab = "World",
        .group = "Rainbow Bridge",
        .label = "Gold Skulltula Tokens Needed",
        .kind = .int,
        .min = 1,
        .max = 100,
        .default = .{ .int = 100 },
        .tip =
            \\For Rainbow Bridge Requirement: Gold Skulltula Tokens. How many Gold Skulltula Tokens you need
            \\for the bridge (1 to 100).
        ,
    },
    .{
        .key = .bridge_tokens_random,
        .tab = "World",
        .group = "Rainbow Bridge",
        .label = "Random Token Count (needs further testing)",
        .kind = .boolean,
        // a part of its count's row in the World tab, which shows that row's badge only
        .has_own_status_badge = false,
        .default = .{ .boolean = false },
        .tip =
            \\The seed picks how many Gold Skulltula Tokens the bridge needs: from 1 up to Gold Skulltula Tokens
            \\Needed (the spoiler log says how many).
        ,
    },
    .{
        .key = .skip_child_zelda,
        .tab = "World",
        .group = "Story Skips",
        .label = "Skip Child Zelda",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\A new save starts as if you had already been through Hyrule Castle as a child. You already own
            \\the items from Zelda (HC Zeldas Letter), Malon (HC Malon Egg) and Impa (Song from Impa), Malon and
            \\Talon are at Lon Lon Ranch, and Hyrule Field has day and night from the start. Those three checks
            \\can hold any item. Most come with the new save; bags, ammo, rupees, hearts, medallions and the
            \\like are handed over, with their item window, the moment a new game starts. The Weird Egg is
            \\left out (Talon is already awake), and a Red Rupee takes its place.
        ,
    },
    .{
        .key = .skip_epona_race,
        .tab = "World",
        .group = "Story Skips",
        .label = "Skip Epona Race",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Epona comes to you with just Epona's Song: play it as adult anywhere you can ride (Hyrule Field,
            \\Lon Lon Ranch, Gerudo Valley...). You don't need to race Ingo, or to have Malon's check at the
            \\ranch as a child first. Lon Lon Ranch and its race are left as they are. Needs a new save.
        ,
    },
    .{
        .key = .skip_mask_quest,
        .tab = "World",
        .group = "Story Skips",
        .label = "Skip Mask Shop Quest",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\A new save starts with the Happy Mask Shop's quest already done: the Keaton Mask, Skull Mask,
            \\Spooky Mask and Bunny Hood count as sold and paid for. Child Link can borrow any mask from the
            \\shop right away, the Mask of Truth and the Goron, Zora and Gerudo Masks included. The Keaton Mask
            \\still waits for the Kakariko gate to open (Zelda's Letter shown, or Open Death Mountain), as in
            \\the game. Needs a new save.
        ,
    },
    .{
        .key = .randomize_enemies,
        .tab = "World",
        .group = "Enemies",
        .label = "Randomize Enemies (experimental)",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Enemies standing around in the world and the dungeons become other enemies of the same kind: walkers
            \\stay walkers, flyers stay flyers, ceiling Skulltulas may become flyers. Every new enemy can be beaten
            \\with a sword. Bosses, mini-bosses, Gold Skulltulas, Deku Scrubs, Deku Babas, and any enemy you must
            \\beat to open a door or a chest, or that takes part in a cutscene, are left as they are. Doesn't
            \\change where items are.
        ,
    },
    .{
        .key = .randomize_enemy_size,
        .tab = "World",
        .group = "Enemies",
        .label = "Randomize Enemy Size (experimental)",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\With Randomize Enemies: each of those enemies also gets a random size, from half to twice as big.
            \\Enemies in dungeons, on walls and ceilings, and in water stay closer to their normal size, so they
            \\still fit through doorways and where they live.
        ,
    },
    .{
        .key = .shuffle_songs,
        .tab = "Items",
        .group = "Quest Items",
        .label = "Shuffle Songs",
        .kind = .choice,
        .options = &.{
            .{ .value = "vanilla", .label = "Vanilla" },
            .{ .value = "song", .label = "Song Locations" },
            .{ .value = "anywhere", .label = "Anywhere" },
        },
        .default = .{ .choice = "song" },
        .tip =
            \\Song Locations: every place that teaches a song (Impa, Malon, Saria, Sheik, the Royal Tomb, the
            \\windmill and the Ocarina of Time scene) teaches a random song instead.
            \\Anywhere: songs can be in any check: lying on the ground, in chests, dropped by Gold
            \\Skulltulas, on shop shelves or given by people. A song shows as a harp.
        ,
    },
    .{
        .key = .shuffle_rewards,
        .tab = "Items",
        .group = "Quest Items",
        .label = "Shuffle Spiritual Stones/Medallions",
        .kind = .choice,
        .options = &.{
            .{ .value = "vanilla", .label = "Vanilla" },
            .{ .value = "reward", .label = "Dungeon Reward Locations" },
            .{ .value = "anywhere", .label = "Anywhere" },
        },
        .default = .{ .choice = "vanilla" },
        .tip =
            \\Dungeon Reward Locations: the Spiritual Stones and Medallions are swapped between the bosses.
            \\Anywhere: beating a boss gives a random item, and the stones and medallions can be in any check.
            \\The story still follows the dungeons you've beaten: the Door of Time opens after the three child
            \\dungeons, and the Light Arrows and Ganon's bridge come after the Shadow and Spirit Temples. With a
            \\closed Door of Time, all three Spiritual Stones can be found as child. The sage cutscenes play for
            \\the dungeon you beat.
        ,
    },
    .{
        .key = .shuffle_ocarinas,
        .tab = "Items",
        .group = "Quest Items",
        .label = "Shuffle Ocarinas",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\The Fairy Ocarina and the Ocarina of Time are found in random checks. Saria doesn't hand you the
            \\Fairy Ocarina on the forest bridge, and Zelda's Ocarina of Time at the castle moat becomes a check.
            \\They are two Progressive Ocarinas: the first one you find is the Fairy
            \\Ocarina, the second the Ocarina of Time. Either ocarina plays every song and opens the Door of Time.
        ,
    },
    .{
        .key = .shuffle_kokiri_sword,
        .tab = "Items",
        .group = "Quest Items",
        .label = "Shuffle Kokiri Sword",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\The Kokiri Sword chest gives a random item, and the sword is found in another check.
            \\Off: the sword stays in its chest. It plays the sword's own scene, unless Skip Cutscenes is
            \\on: then the chest opens like any other and Link holds the sword up.
        ,
    },
    .{
        .key = .shuffle_weird_egg,
        .tab = "Items",
        .group = "Quest Items",
        .label = "Shuffle Weird Egg",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Off: Malon at Hyrule Castle gives the Weird Egg as usual.
            \\On: her reward is random and the Weird Egg is in another check. It hatches into the Cucco on the
            \\game's usual timer once you have it. Needs NPC & Minigame Rewards shuffled.
        ,
    },
    .{
        .key = .shuffle_freestanding,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Shuffle Freestanding Items",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\Items lying in the world become checks: the freestanding Pieces of Heart, the Fire Arrows at
            \\Lake Hylia and Ruto's Letter. Walk into a shuffled item to collect it (Pieces of Heart and Ruto's
            \\Letter still need A).
        ,
    },
    .{
        .key = .shuffle_rupees,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Shuffle Freestanding Rupees",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\The 109 green, blue, red and purple rupees lying around the world (Kokiri Forest, Hyrule Field,
            \\Zora's River/Domain/Fountain, Death Mountain, Graveyard) become checks. Walk into one to collect it,
            \\and each can only be collected once. Silver rupee puzzles are not changed.
        ,
    },
    .{
        .key = .shuffle_heart_containers,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Shuffle Boss Heart Containers",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip = "The Heart Container each boss leaves behind becomes a random item.",
    },
    .{
        .key = .shuffle_pots,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Potsanity",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\The breakable pots in the world and in the dungeons become checks. A pot that holds a random item is a
            \\little bigger than the others; break it and its item falls to the ground. It stays broken for good, so
            \\each item is found once: don't throw it off a ledge, into water or into lava. The pots of adult Kakariko
            \\and adult Zora's Domain are left out.
        ,
    },
    .{
        .key = .shuffle_dampe_dig_spots,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Shuffle Dampe's Dig Spots",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\The ten other spots Dampe digs on his gravedigging tour become checks: the first dig at each spot gives
            \\its item, later digs give rupees as usual. The Piece of Heart spot in front of the Hylian Shield grave is
            \\shuffled too (with this off, it is shuffled with Shuffle NPC Rewards).
        ,
    },
    .{
        .key = .shuffle_fountain_fairies,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Shuffle Fountain Fairies (experimental)",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\The small fairies of the fairy fountains become checks, each one an item that flies about like a
            \\fairy; touch it to take it. The grottos in Hyrule Field, Sacred Forest Meadow and Zora's River, the
            \\fountain in the Graveyard's Shield grave, the Desert Colossus oasis (play the Song of Storms there)
            \\and the one in Ganon's Castle. An item stays gone once taken. The Great Fairies' gifts are Shuffle
            \\Great Fairy Rewards.
        ,
    },
    .{
        .key = .shuffle_npc,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Character Gifts and Minigames (needs further testing)",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\The rewards people and minigames give are random, as OotrR picks them: Darunia, the rolling Goron,
            \\the Lost Woods targets and Skull Kid, the Deku Theater (Skull Mask and Mask of Truth), both shooting
            \\galleries, Bombchu Bowling, horseback archery, the diving game, Anju, Talon, the Big Poe buyer,
            \\fishing, the lab dive, the frogs, Dampe, the man on the roof and the lost dog. Every branch of one
            \\reward (e.g. the Bigger or the Biggest bag) gives the same item; with Progressive Items, an upgrade
            \\gives the next one you don't have yet.
            \\Never shuffled: the Gerudo Membership Card (the guards check the carpenter rescue, not the card) and
            \\the adult trade items (they share the Cucco's slot and would hide it).
        ,
    },
    .{
        .key = .shuffle_quest,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Shuffle Quest Rewards",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\Zelda's Letter, the Light Arrows (Temple of Time) and Biggoron's reward give random items.
            \\The ocarinas are Shuffle Ocarinas, Malon's egg is Shuffle Weird Egg.
        ,
    },
    .{
        .key = .shuffle_scrubs,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Business Scrubs",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\The Business Scrubs that sell one thing once sell a random item instead: the Deku Stick
            \\upgrade (Lost Woods bridge), the Deku Nut upgrade (Lost Woods), and the Pieces of Heart in Hyrule
            \\Field and Death Mountain Crater. The scrub names the item it sells. Refill scrubs are unchanged.
            \\Their price is set by Business Scrub Prices.
        ,
    },
    .{
        .key = .scrub_prices,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Business Scrub Prices",
        .kind = .choice,
        .options = &.{
            .{ .value = "random", .label = "Child Wallet (classic) (0-99 Rupees)" },
            .{ .value = "random_wallet", .label = "Adult Wallet (classic) (0-200 Rupees)" },
            .{ .value = "random_giant", .label = "Giant Wallet (classic) (0-500 Rupees)" },
            .{ .value = "remake_child", .label = "Child Wallet (remake) (0-200 Rupees)" },
            .{ .value = "remake_adult", .label = "Adult Wallet (remake) (0-500 Rupees)" },
            .{ .value = "remake_giant", .label = "Giant Wallet (remake) (0-1000 Rupees)" },
        },
        .default = .{ .choice = "random" },
        .tip =
            \\What the shuffled Business Scrubs charge.
            \\Each one picks a random price from 0 up to what that wallet holds: the classic game's wallets (99, 200
            \\and 500 rupees) or the remake's (200, 500 and 1,000). A price above 200 needs the Adult's Wallet in the
            \\logic, and one above 500 the Giant's Wallet.
        ,
    },
    .{
        .key = .shuffle_fairies,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Shuffle Great Fairy Rewards",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\The six Great Fairies give random items instead of Din's Fire, Farore's Wind, Nayru's Love and
            \\their three blessings (magic, double magic, halved damage).
        ,
    },
    .{
        .key = .shuffle_house,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Shuffle Skulltula House Rewards",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\The Skulltula House rewards for 10, 20, 30, 40 and 50 Gold Skulltula Tokens are random. With
            \\Progressive Items its two wallets are found as Progressive Wallets: the first one gives the
            \\Adult's Wallet, the second the Giant's Wallet.
        ,
    },
    .{
        .key = .tokensanity,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Tokensanity",
        .kind = .choice,
        .options = &.{
            .{ .value = "off", .label = "Off" },
            .{ .value = "dungeons", .label = "Dungeons Only" },
            .{ .value = "overworld", .label = "Overworld Only" },
            .{ .value = "all", .label = "All Tokens" },
        },
        .default = .{ .choice = "off" },
        .tip =
            \\Gold Skulltulas drop a random item instead of a token. It floats where the Skulltula died, like a
            \\token, and you collect it by touching it, even while climbing a wall. A Skulltula only stays dead
            \\once you've collected its item; if you leave without it, the Skulltula comes back.
            \\Rupees, Deku Seeds, magic jars and other refills float and count the same way.
        ,
    },
    .{
        .key = .shopsanity,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Items Shuffled Per Shop",
        .kind = .choice,
        .options = &.{
            .{ .value = "off", .label = "Off" },
            .{ .value = "1", .label = "1 Item" },
            .{ .value = "2", .label = "2 Items" },
            .{ .value = "3", .label = "3 Items" },
            .{ .value = "4", .label = "4 Items" },
            .{ .value = "random", .label = "1 to 4 Items (Random)" },
        },
        .default = .{ .choice = "off" },
        .tip =
            \\Shelves in every shop sell random items: Kokiri, Goron and Zora shops, the Market's
            \\bazaar, potion shop and Bombchu shop, and Kakariko's bazaar and potion shop. Each can be bought
            \\once: a bought shelf is gone for good, also after reloading. One shelf of every purchase you
            \\need (Deku and Hylian Shields, tunics, Blue Fire, bugs, fish, fairies) stays on sale. Masks
            \\aren't shuffled. Each chosen shelf sells a real item (songs, equipment, spells, key items); it
            \\only keeps its normal goods if the seed has no item left that a shelf can sell once.
            \\Their price is set by Shop Prices.
        ,
    },
    .{
        .key = .shop_prices,
        .tab = "Items",
        .group = "Shuffled Locations",
        .label = "Shop Prices",
        .kind = .choice,
        .options = &.{
            .{ .value = "random", .label = "Child Wallet (classic) (0-99 Rupees)" },
            .{ .value = "random_wallet", .label = "Adult Wallet (classic) (0-200 Rupees)" },
            .{ .value = "random_giant", .label = "Giant Wallet (classic) (0-500 Rupees)" },
            .{ .value = "remake_child", .label = "Child Wallet (remake) (0-200 Rupees)" },
            .{ .value = "remake_adult", .label = "Adult Wallet (remake) (0-500 Rupees)" },
            .{ .value = "remake_giant", .label = "Giant Wallet (remake) (0-1000 Rupees)" },
        },
        .default = .{ .choice = "random" },
        .tip =
            \\What the shuffled shop shelves charge, rounded to 5 rupees.
            \\Each one picks a random price from 0 up to what that wallet holds: the classic game's wallets (99, 200
            \\and 500 rupees) or the remake's (200, 500 and 1,000). A price above 200 needs the Adult's Wallet in the
            \\logic, and one above 500 the Giant's Wallet.
        ,
    },
    .{
        .key = .item_pool,
        .tab = "Items",
        .group = "Item Pool",
        .label = "Item Pool",
        .kind = .choice,
        .options = &.{
            .{ .value = "balanced", .label = "Balanced" },
            .{ .value = "scarce", .label = "Scarce (experimental)" },
            .{ .value = "minimal", .label = "Minimal (experimental)" },
        },
        .default = .{ .choice = "balanced" },
        .tip =
            \\Balanced: the same items as the original game.
            \\Scarce: half of the Pieces of Heart and Heart Containers become rupees.
            \\Minimal: all Pieces of Heart and Heart Containers become rupees.
        ,
    },
    .{
        .key = .refill_needs_item,
        .tab = "Items",
        .group = "Item Pool",
        .label = "Refills Need Their Item",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\A chest with arrows, bombs, Bombchus or Deku seeds gives a blue rupee instead until you own the
            \\Bow, a Bomb Bag (Bombchus go in the Bomb Bag in the remake) or the Slingshot. Deku Nuts and Deku
            \\Sticks work the same way: a bundle only counts once you have picked up a single nut or stick
            \\(that gives you their bag), so until then their chests give a blue rupee too. Refills placed
            \\anywhere other than a chest are always blue rupees.
        ,
    },
    .{
        .key = .chest_size_matches,
        .tab = "Items",
        .group = "Item Pool",
        .label = "Chest Size Matches Contents (needs further testing)",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Chests show what they hold, as in the classic randomizer: key items are in big chests, everything else
            \\in small ones. Key items are what the logic can need (weapons, tools, songs, the Spiritual Stones and
            \\Medallions, bottles, progressive upgrades...) and every Small Key, Key Ring and Boss Key; Gold
            \\Skulltula Tokens, hearts, maps, compasses, rupees and refills are small. A big chest that gives the
            \\next tier of a progressive item is one the randomizer makes for this. Invisible chests keep their look.
        ,
    },
    .{
        .key = .maps_compasses,
        .tab = "Dungeon Items",
        .group = "Dungeon Items",
        .label = "Maps & Compasses",
        .kind = .choice,
        .options = &.{
            .{ .value = "vanilla", .label = "Vanilla" },
            .{ .value = "own", .label = "Own Dungeon" },
            .{ .value = "remove", .label = "Remove (replaced by junk)" },
            .{ .value = "start_with", .label = "Start With" },
            .{ .value = "anywhere", .label = "Anywhere, Not in Barren Dungeons (needs further testing)" },
            .{ .value = "anywhere_barren", .label = "Anywhere, Barren Dungeons Too (needs further testing)" },
        },
        .default = .{ .choice = "own" },
        .tip =
            \\Vanilla: maps and compasses stay in their usual chests.
            \\Own Dungeon: maps and compasses are shuffled among the chests of their own dungeon.
            \\Remove: their chests hold a Blue Rupee and you never get them.
            \\Start With: a new save already has every dungeon's map and compass, and the chests that held them
            \\are randomized like any other check (a bonus item joins the pool for each: rupees up to Gold,
            \\Bombchus, ammo, sometimes a Piece of Heart).
            \\Anywhere: each dungeon's map and compass can be in any check of the seed, and still count for their
            \\own dungeon wherever you find them. Not in Barren Dungeons keeps them out of barren dungeons (those
            \\stay rupees only); Barren Dungeons Too lets them be there as well.
        ,
    },
    .{
        .key = .small_keys,
        .tab = "Dungeon Items",
        .group = "Dungeon Items",
        .label = "Small Keys",
        .kind = .choice,
        .options = &.{
            .{ .value = "vanilla", .label = "Vanilla" },
            .{ .value = "own", .label = "Own Dungeon (experimental)" },
            .{ .value = "remove", .label = "Removed: All Keys From the Start (experimental)" },
            .{ .value = "any_dungeon", .label = "Any Dungeon, as Key Rings (experimental)" },
            .{ .value = "overworld", .label = "Overworld, as Key Rings (experimental)" },
            .{ .value = "anywhere", .label = "Anywhere, as Key Rings (experimental)" },
        },
        .default = .{ .choice = "vanilla" },
        .tip =
            \\Own Dungeon keeps the small keys where they are in the original game for now: the logic doesn't
            \\know which locked door each key opens yet, so a shuffled key could end up behind its own door.
            \\Removed: every dungeon starts with all its small keys, so every locked door opens; the small key
            \\chests hold other items.
            \\Key rings: the remake's small keys count for whichever dungeon you pick them up in, so a key can't
            \\be placed in another dungeon. Instead each dungeon with a key ring (see Key Ring Dungeons) gets one
            \\Key Ring item that gives all of its small keys at once, wherever it is found: in any dungeon, only
            \\outside dungeons (Overworld), or anywhere. The small key chests of those dungeons hold other items.
            \\The logic expects the key ring before anything in its dungeon. (From OotrR.)
        ,
    },
    .{
        .key = .key_rings,
        .tab = "Dungeon Items",
        .group = "Dungeon Items",
        .label = "Key Ring Dungeons",
        .kind = .choice,
        .options = &.{
            .{ .value = "all", .label = "All Dungeons" },
            .{ .value = "choose", .label = "Chosen Dungeons" },
            .{ .value = "random", .label = "Random Dungeons" },
        },
        .default = .{ .choice = "all" },
        .tip =
            \\For Small Keys as key rings: which dungeons get a key ring (Forest, Fire, Water, Shadow and Spirit
            \\Temples, Bottom of the Well, Gerudo Training Ground, Ganon's Castle). Chosen Dungeons: the ones
            \\ticked below. Random Dungeons: each one by chance, from the seed. A dungeon without a key ring keeps
            \\its small keys where they are in the original.
        ,
    },
    .{
        .key = .key_ring_forest,
        .tab = "Dungeon Items",
        .group = "Key Ring Dungeons",
        .label = "Forest Temple",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\With Key Ring Dungeons: Chosen Dungeons, whether the Forest Temple gets a key ring. Without one its small
            \\keys stay where they are in the original.
        ,
    },
    .{
        .key = .key_ring_fire,
        .tab = "Dungeon Items",
        .group = "Key Ring Dungeons",
        .label = "Fire Temple",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\With Key Ring Dungeons: Chosen Dungeons, whether the Fire Temple gets a key ring. Without one its small
            \\keys stay where they are in the original.
        ,
    },
    .{
        .key = .key_ring_water,
        .tab = "Dungeon Items",
        .group = "Key Ring Dungeons",
        .label = "Water Temple",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\With Key Ring Dungeons: Chosen Dungeons, whether the Water Temple gets a key ring. Without one its small
            \\keys stay where they are in the original.
        ,
    },
    .{
        .key = .key_ring_shadow,
        .tab = "Dungeon Items",
        .group = "Key Ring Dungeons",
        .label = "Shadow Temple",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\With Key Ring Dungeons: Chosen Dungeons, whether the Shadow Temple gets a key ring. Without one its small
            \\keys stay where they are in the original.
        ,
    },
    .{
        .key = .key_ring_spirit,
        .tab = "Dungeon Items",
        .group = "Key Ring Dungeons",
        .label = "Spirit Temple",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\With Key Ring Dungeons: Chosen Dungeons, whether the Spirit Temple gets a key ring. Without one its small
            \\keys stay where they are in the original.
        ,
    },
    .{
        .key = .key_ring_well,
        .tab = "Dungeon Items",
        .group = "Key Ring Dungeons",
        .label = "Bottom of the Well",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\With Key Ring Dungeons: Chosen Dungeons, whether the Bottom of the Well gets a key ring. Without one its small
            \\keys stay where they are in the original.
        ,
    },
    .{
        .key = .key_ring_gtg,
        .tab = "Dungeon Items",
        .group = "Key Ring Dungeons",
        .label = "Gerudo Training Ground",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\With Key Ring Dungeons: Chosen Dungeons, whether the Gerudo Training Ground gets a key ring. Without one its small
            \\keys stay where they are in the original.
        ,
    },
    .{
        .key = .key_ring_ganon,
        .tab = "Dungeon Items",
        .group = "Key Ring Dungeons",
        .label = "Ganon's Castle",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\With Key Ring Dungeons: Chosen Dungeons, whether the Ganon's Castle gets a key ring. Without one its small
            \\keys stay where they are in the original.
        ,
    },
    .{
        .key = .boss_keys,
        .tab = "Dungeon Items",
        .group = "Dungeon Items",
        .label = "Boss Keys",
        .kind = .choice,
        .options = &.{
            .{ .value = "vanilla", .label = "Vanilla" },
            .{ .value = "own", .label = "Own Dungeon (experimental)" },
            .{ .value = "remove", .label = "Removed: Boss Keys From the Start (experimental)" },
            .{ .value = "any_dungeon", .label = "Any Dungeon (experimental)" },
            .{ .value = "anywhere", .label = "Anywhere (experimental)" },
        },
        .default = .{ .choice = "vanilla" },
        .tip =
            \\Own Dungeon puts the boss key in a chest of its own dungeon.
            \\Removed: the five temples (Forest, Fire, Water, Shadow, Spirit) start with their boss key; the boss
            \\key chests hold other items.
            \\Any Dungeon / Anywhere: each temple's boss key becomes an item of its own ("Boss Key (Forest
            \\Temple)") that opens that temple's boss door wherever it is found: in any dungeon, or anywhere.
            \\The logic expects it before anything in its temple. Ganon's Castle's boss key stays where it is.
            \\(From OotrR.)
        ,
    },
    .{
        .key = .barren_dungeons,
        .tab = "Dungeon Items",
        .group = "Barren Dungeons",
        .label = "Barren Dungeons",
        .kind = .choice,
        .options = &.{
            .{ .value = "off", .label = "Off" },
            .{ .value = "1", .label = "1" },
            .{ .value = "2", .label = "2" },
            .{ .value = "3", .label = "3" },
            .{ .value = "4", .label = "4" },
            .{ .value = "5", .label = "5" },
            .{ .value = "random", .label = "Random (1 to 5)" },
        },
        .default = .{ .choice = "off" },
        .tip =
            \\This many dungeons, chosen by the seed, are barren: nothing in them is needed to finish the game.
            \\Their shuffled checks hold rupees only: no key items, songs, boss rewards, key rings or other
            \\junk. A barren dungeon's own keys stay in it when keys stay in their own dungeons. The dungeon's
            \\boss reward, boss Heart Container and song (Sheik in the Ice Cavern) are put somewhere else in the
            \\seed, whatever the reward, song and heart settings; their checks hold rupees too.
            \\Dungeons that can be barren: the Deku Tree, Dodongo's Cavern, Jabu-Jabu's Belly, the Forest, Fire,
            \\Water, Shadow and Spirit Temples, the Bottom of the Well, the Ice Cavern and the Gerudo Training
            \\Ground (never Ganon's Castle).
            \\The altar in the Temple of Time names the barren dungeons.
        ,
    },
    .{
        .key = .starting_inventory,
        .tab = "Starting Inventory",
        .group = "Starting Inventory",
        .label = "Starting Inventory",
        .kind = .list,
        .default = .{ .list = &.{} },
        .tip =
            \\Items a new game starts with (the Starting Inventory tab; settings/startinventory.zig lists them). The
            \\logic counts them from the start. One copy of each leaves the item pool and a Blue Rupee takes its
            \\place (a song stays in the pool with Song Locations, since every song spot needs a song).
            \\A tiered item counts up: Hookshot twice is the Longshot.
        ,
    },
    .{
        .key = .random_start_items,
        .tab = "Starting Inventory",
        .group = "Random Items",
        .label = "Random Starting Items",
        .kind = .choice,
        .options = &.{
            .{ .value = "off", .label = "Off" },
            .{ .value = "1", .label = "1 Item" },
            .{ .value = "2", .label = "2 Items" },
            .{ .value = "3", .label = "3 Items" },
            .{ .value = "4", .label = "4 Items" },
            .{ .value = "5", .label = "5 Items" },
            .{ .value = "random", .label = "Random (1-5 Items)" },
        },
        .default = .{ .choice = "off" },
        .tip =
            \\A new game also starts with this many random items, on top of the ones chosen above: equipment, items,
            \\upgrades, songs or hearts (an upgrade you already start with gives its next tier). The seed picks them;
            \\the spoiler log lists them.
        ,
    },
    .{
        .key = .hint_distribution,
        .tab = "World",
        .group = "Hints",
        .label = "Hint Distribution",
        .kind = .choice,
        .options = &.{
            .{ .value = "none", .label = "No Hints" },
            .{ .value = "balanced", .label = "Balanced" },
            .{ .value = "strong", .label = "Strong" },
            .{ .value = "useless", .label = "Useless" },
        },
        .default = .{ .choice = "none" },
        .tip =
            \\What the Gossip Stones say. No Hints: their normal rumors.
            \\Balanced: a mix of clues: areas on the Way of the Hero (holding something you can't finish without),
            \\areas that are a waste of time, where some major items are, and what some locations hold.
            \\Strong: more Way of the Hero and waste-of-time clues, fewer item clues, no joke lines.
            \\Useless: every stone tells a joke.
            \\A clue that names a location is only put on a stone you can read without that location's item.
            \\Hints are listed in the spoiler log.
        ,
    },
    .{
        .key = .gossip_stones,
        .tab = "World",
        .group = "Hints",
        .label = "Gossip Stones",
        .kind = .choice,
        .options = &.{
            .{ .value = "mask", .label = "Mask of Truth Required" },
            .{ .value = "no_mask", .label = "No Mask of Truth" },
        },
        .default = .{ .choice = "mask" },
        .tip =
            \\Mask of Truth Required: as in the original game, a stone only speaks to child Link wearing the
            \\Mask of Truth; otherwise Navi comments on it. Hints then never name something you need to get the mask.
            \\No Mask of Truth: every stone speaks to anyone, at any age, with or without the mask.
        ,
    },
    .{
        .key = .skip_cutscenes,
        .tab = "Quality of Life",
        .group = "Cutscenes",
        .label = "Make All Cutscenes Skippable",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\Every cutscene can be skipped with the skip button, including the opening, the staff credits and
            \\the title-screen demos that normally can't be. Cutscenes still start: items and story progress
            \\are given inside them.
        ,
    },
    .{
        .key = .skip_story_scenes,
        .tab = "Quality of Life",
        .group = "Cutscenes",
        .label = "Skip Cutscenes (needs more testing)",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Since 0.8.0 this also skips the area intros (it was a setting of its own before).
            \\
            \\The cutscenes that come with quest progress don't play; you get their item straight away:
            \\- Temple of Time: the door opening, Ganondorf, pulling the Master Sword, and Rauru's talk in the
            \\  Chamber of Sages (his Light Medallion check is given at once);
            \\- adult Temple of Time: Sheik's first talk, the sages' talks, Zelda's reveal and the Light Arrows;
            \\- after a boss: each sage's awakening and medallion, and the Deku Tree / Darunia / Ruto handing over
            \\  the Spiritual Stones;
            \\- leaving Kokiri Forest: Saria's goodbye on the bridge (the Fairy Ocarina is given at once);
            \\- the Kokiri Sword chest: Link's sword swing and Navi's tip after it (the chest opens like any other);
            \\- the rest of each post-boss chain (the Deku Tree's death, Darunia, Ruto, the Deku Sprout, the
            \\  lake refilling...), Sheik/Mido/Ruto/Nabooru before the adult temples, and Ganon's Castle's
            \\  first visit, trial barriers and tower barrier (not yet tested in-game);
            \\- Kakariko Graveyard: the Royal Family's Tomb opening to Zelda's Lullaby, and the Sun's Song stone
            \\  inside (its lesson and scene; its check is given at once; not yet tested in-game).
            \\Other song lessons, boss intros and the ending still play (Make All Cutscenes Skippable covers those).
            \\Tested in-game so far: Rauru's Light Medallion after the Master Sword, the Great Deku Tree after
            \\Gohma (his check is given) and Saria's Fairy Ocarina on the bridge. Known to still play: leaving
            \\the Temple of Time as adult.
            \\
            \\Area intros: first-arrival camera pans don't play: Kakariko, Graveyard, Hyrule Castle, Lake Hylia,
            \\Gerudo Valley/Fortress, Zora's River/Fountain, Ganon's Castle, and the Fire Temple / Bottom of the
            \\Well / Spirit Temple entrances (tested). Those areas count as visited, so their maps work without
            \\the intro's area-name banner, and Kaepora still waits at Lake Hylia for his ride.
            \\Also skipped, keeping the quest step they start (not yet tested): inside the Deku Tree, Dodongo's
            \\Cavern, Death Mountain Trail from Kakariko, Goron City, Death Mountain Crater, Zora's Domain,
            \\Lon Lon Ranch, Castle Town, Sacred Forest Meadow, Desert Colossus, Ice Cavern, Shadow Temple,
            \\Gerudo Training Ground, the Water Temple, inside Ganon's Castle and the Temple of Time
            \\(first entry, and first step out as adult).
        ,
    },
    .{
        .key = .skip_npc_dialogs,
        .tab = "Quality of Life",
        .group = "Cutscenes",
        .label = "Skip NPC Dialogs (needs more testing)",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Characters' story talks that only tell the story don't play again and again: once a quest has moved
            \\on, they skip to their short line (Saria after the Deku Tree, for example). Talks that give an item,
            \\teach a song or move a quest on still play.
            \\A temporary setting while it is being tested; it will become part of Skip Cutscenes.
        ,
    },
    .{
        .key = .skip_kaepora,
        .tab = "Quality of Life",
        .group = "Cutscenes",
        .label = "Skip Kaepora Gaebora",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\Kaepora Gaebora doesn't stop you to talk when you leave Kokiri Forest, in the Lost Woods after
            \\Saria's Song, in Hyrule Field (also on the way to Lake Hylia), in front of Hyrule Castle or at
            \\Zora's River. The quest menu and the amiibo menu item he unlocks are available anyway, the field
            \\music plays, and Castle Town works as if he had talked to you. His optional rides at Lake Hylia
            \\and Death Mountain are unchanged.
        ,
    },
    .{
        .key = .skip_opening,
        .tab = "Quality of Life",
        .group = "Cutscenes",
        .label = "Skip Opening Movie",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\A new game doesn't play the opening movie (the narrated prologue and the Great Deku Tree's dream).
            \\The game still waits for Kokiri Forest to load.
            \\Whatever this is set to, every seed starts outside in front of the Kokiri Shop, without Navi's
            \\flight, Navi waking Link or Saria at the door.
        ,
    },
    .{
        .key = .skip_deku_talk,
        .tab = "Quality of Life",
        .group = "Cutscenes",
        .label = "Skip the Great Deku Tree's Talk",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\The Great Deku Tree's speech when you first reach him doesn't play: his mouth is open and you can
            \\walk straight in. With Mido still blocking (Kokiri Forest not Open), this happens when Mido steps
            \\aside after seeing your sword and shield.
        ,
    },
    .{
        .key = .quick_chests,
        .tab = "Quality of Life",
        .group = "Cutscenes",
        .label = "Chests Without Cutscene",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\Big chests open without the camera move and Link's opening animation: the lid opens, Link holds
            \\the item up and its message shows. The fanfare starts at once. Small chests keep
            \\their own short opening. The Kokiri Sword chest's sword scene is Skip Cutscenes.
        ,
    },
    .{
        .key = .bag_bombs_no_bracelet,
        .tab = "Quality of Life",
        .group = "Gameplay",
        .label = "Bag Bombs without Goron Bracelet",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\Bombs from the bag can be pulled out and thrown as soon as you have a Bomb Bag. In the remake they
            \\normally need the Goron Bracelet, which the original always gave you first. Bomb Flowers still
            \\need the bracelet. Off: the logic expects the Goron Bracelet before bombs.
        ,
    },
    .{
        .key = .dodongo_bag_bombs,
        .tab = "Quality of Life",
        .group = "Gameplay",
        .label = "Bag Bombs Open Dodongo's Cavern",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\A bomb from your Bomb Bag breaks the boulder in front of Dodongo's Cavern when it explodes, like any
            \\bombable rock (no cutscene), so you don't need the Goron Bracelet to open it. The bomb flower still
            \\plays its cutscene.
            \\Off: only the bomb flower next to it works, which needs the bracelet.
        ,
    },
    .{
        .key = .gs_any_time,
        .tab = "Quality of Life",
        .group = "Gameplay",
        .label = "Gold Skulltulas Day and Night, Any Age",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Night-only Gold Skulltulas are there in the daytime too, and the overworld Gold Skulltulas that
            \\only appear for adult Link (Kakariko, Death Mountain Trail, Zora's River and others) are there for
            \\child Link too, at the same spot; it's the same Skulltula, so it counts once. Not copied: the ones
            \\tied to another object (Lake Hylia, Zora's Domain) and Gerudo's Fortress (child can't go there).
            \\The logic doesn't count on this: it still expects night or adult Link for them.
        ,
    },
    .{
        .key = .skip_ganon_trials,
        .tab = "Quality of Life",
        .group = "Gameplay",
        .label = "Skip Ganon's Trials",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\The six trials inside Ganon's Castle count as done from the start: the barriers are gone and the
            \\way up the tower is open. The trial rooms and their chests are still there. The logic then only
            \\needs the rainbow bridge, the Bow and the Light Arrows to beat Ganon (the trial rooms' own
            \\checks still expect what the trials need).
        ,
    },
    .{
        .key = .saria_song_ocarina,
        .tab = "Quality of Life",
        .group = "Gameplay",
        .label = "Saria's Song With Just an Ocarina",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\Saria teaches her song in Sacred Forest Meadow as soon as you own an ocarina (either one);
            \\you don't need to meet Zelda first. Works with any Kokiri Forest setting.
        ,
    },
    .{
        .key = .bunny_hood_speed_boost,
        .tab = "Quality of Life",
        .group = "Gameplay",
        .label = "Bunny Hood Speed Mult.",
        .kind = .choice,
        .options = &.{
            .{ .value = "off", .label = "Off" },
            .{ .value = "1.5", .label = "1.5x" },
            .{ .value = "2.0", .label = "2.0x" },
            .{ .value = "2.5", .label = "2.5x" },
            .{ .value = "3.0", .label = "3.0x" },
        },
        .default = .{ .choice = "off" },
        // it was an on/off switch (1.5x) before: an older settings string with it on still reads
        .from_boolean = .{ "off", "1.5" },
        // a patch to the game's code (exefs/main): the window shows the "exeFS change" badge beside its status badge
        .changes_game_code = true,
        .tip =
            \\Child Link runs faster while he wears the Bunny Hood: the speed it gives is multiplied by the
            \\chosen amount (1.5x to 3.0x). This changes the game's code, so Longshot adds it only when it
            \\builds the game: after making a seed with this on (or with another speed), build the game again
            \\in the Longshot launcher before you play (Longshot Nightly). Emulators use it at once. It stays
            \\in a Longshot game until the game is built again.
        ,
    },
    .{
        .key = .anju_one_cucco,
        .tab = "Quality of Life",
        .group = "Minigames & NPCs",
        .label = "Anju Needs Only 1 Cucco",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\Return a single cucco to Anju's pen in Kakariko to finish her minigame and get the reward.
        ,
    },
    .{
        .key = .big_poe_one,
        .tab = "Quality of Life",
        .group = "Minigames & NPCs",
        .label = "Poe shop requires only 1 Big Poe",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Sell a single Big Poe to the ghost shop in the adult Market to get his reward (normally five,
            \\500 points).
        ,
    },
    .{
        .key = .hardcore_one_heart_start,
        .tab = "Quality of Life",
        .group = "Hardcore",
        .label = "Start With One Heart",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\A new game starts with a single heart container instead of three, even when the Starting Inventory
            \\has Heart Containers or Pieces of Heart: those are left in the world to be found instead. Hearts
            \\found add as usual. The logic doesn't count hearts, so the seed is still beatable.
        ,
    },
    .{
        .key = .hardcore_scarce_heart_drops,
        .tab = "Quality of Life",
        .group = "Hardcore",
        .label = "Scarce Heart Drops",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Recovery hearts from enemies, grass, pots, crates, rocks and trees drop about one tenth as often,
            \\also while Link's life is low (when the game normally drops more of them).
            \\Fairies, potions, fairy fountains and the hearts placed in the world still heal as usual.
        ,
    },
    .{
        .key = .hardcore_lose_container_per_hit,
        .tab = "Quality of Life",
        .group = "Hardcore",
        .label = "Every Hit Costs a Heart Container",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Every hit that hurts Link also takes away one heart container for good. A hit with only one
            \\heart container left is the end: Link dies.
        ,
        .changes_game_code = true,
    },
    .{
        .key = .hardcore_shield_blocks_half_damage,
        .tab = "Quality of Life",
        .group = "Hardcore",
        .label = "Shield Blocks Take Half Damage",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\Blocking an attack with the shield no longer keeps Link safe: each blocked hit costs half a heart.
            \\With Every Hit Costs a Heart Container on too, a heart that blocks empty is a heart container lost.
        ,
        .changes_game_code = true,
    },
    .{
        .key = .hardcore_delete_save_on_death,
        .tab = "Quality of Life",
        .group = "Hardcore",
        .label = "Death Erases the Save",
        .kind = .boolean,
        .default = .{ .boolean = false },
        .tip =
            \\When Link dies the run is over: the game goes back to the title screen and every save of the seed,
            \\autosaves and your own, is put back to the start of the run (its first save, with the starting items).
            \\A fairy in a bottle does NOT revive Link with this on.
            \\Longshot and Triforce: the in-game overlay handles the saves, so install it (Install to game) before you start.
            \\An emulator (like Fritchii): this window handles them, so keep it open while you play.
        ,
    },
    .{
        .key = .excluded_locations,
        .tab = "Exclusions",
        .group = "Excluded",
        .label = "Excluded Locations",
        .kind = .list,
        .default = .{ .list = &.{} },
        .tip =
            \\Checks you exclude never hold anything you need: no progression items, keys or boss rewards,
            \\only rupees, ammo, hearts and the like (a map or compass may land there).
            \\A song or boss reward spot that can only hold a song or reward with your settings stays included
            \\(the log says which). Excluding a great many checks can leave too little room for the required
            \\items; generation then fails and says to exclude fewer.
        ,
    },
    .{
        .key = .item_restrictions,
        .tab = "Exclusions",
        .group = "Item Restrictions",
        .label = "Item Restrictions",
        .kind = .list,
        .default = .{ .list = &.{} },
        .tip =
            \\Items that may never be placed at a chosen check, as "Location | Item" with the names the spoiler log
            \\shows (for example "LW Deku Scrub Nut Upgrade | Bomb Bag"). The item still goes somewhere else.
            \\A Progressive item's name ("Progressive Bomb Bag") covers every tier of it, with Progressive Items on
            \\or off; a single tier's name also covers its Progressive item.
            \\A name this game doesn't have is ignored (the log says which).
        ,
    },
    .{
        .key = .title_subtitle,
        .tab = "General Settings",
        .group = "Output",
        .label = "Title Screen Subtitle",
        .kind = .boolean,
        .default = .{ .boolean = true },
        .tip =
            \\Adds "Goggles of Truth Randomizer" in purple under the title screen's logo (English title screen only),
            \\so you can tell a seed is loaded. Off: the title screen stays as in the game, and each seed is about
            \\67 MB smaller.
        ,
    },
};

pub const presets = [_]Preset{
    .{
        .name = "Beginner",
        .tip =
            \\A first randomizer: the world is open from the start (Kokiri Forest, Door of Time, Zora's Fountain,
            \\Death Mountain), child Zelda is skipped, songs stay at song spots and the stones and medallions where they
            \\normally are, the Kokiri Sword stays in its chest, no Gold Skulltula, shop or Business Scrub shuffle, every map
            \\and compass from the start, Strong hints that speak without the Mask of Truth, and every time saver on
            \\(Ganon's trials skipped, Gold Skulltulas day and night, one Big Poe for the Poe shop).
        ,
        .values = &.{
            .{ .key = .logic_rules, .value = .{ .choice = "glitchless" } },
            .{ .key = .reachable_locations, .value = .{ .choice = "all" } },
            .{ .key = .open_forest, .value = .{ .choice = "open" } },
            .{ .key = .open_door, .value = .{ .choice = "open" } },
            .{ .key = .open_zora, .value = .{ .choice = "open" } },
            .{ .key = .open_dmt, .value = .{ .choice = "open" } },
            .{ .key = .starting_age, .value = .{ .choice = "child" } },
            .{ .key = .rainbow_bridge, .value = .{ .choice = "vanilla" } },
            .{ .key = .bridge_medallions, .value = .{ .int = 6 } },
            .{ .key = .bridge_medallions_random, .value = .{ .boolean = false } },
            .{ .key = .bridge_tokens, .value = .{ .int = 100 } },
            .{ .key = .bridge_tokens_random, .value = .{ .boolean = false } },
            .{ .key = .skip_child_zelda, .value = .{ .boolean = true } },
            .{ .key = .skip_epona_race, .value = .{ .boolean = false } },
            .{ .key = .skip_mask_quest, .value = .{ .boolean = false } },
            .{ .key = .randomize_enemies, .value = .{ .boolean = false } },
            .{ .key = .randomize_enemy_size, .value = .{ .boolean = false } },
            .{ .key = .shuffle_songs, .value = .{ .choice = "song" } },
            .{ .key = .shuffle_rewards, .value = .{ .choice = "vanilla" } },
            .{ .key = .shuffle_ocarinas, .value = .{ .boolean = false } },
            .{ .key = .shuffle_kokiri_sword, .value = .{ .boolean = false } },
            .{ .key = .shuffle_weird_egg, .value = .{ .boolean = false } },
            .{ .key = .shuffle_freestanding, .value = .{ .boolean = true } },
            .{ .key = .shuffle_rupees, .value = .{ .boolean = false } },
            .{ .key = .shuffle_heart_containers, .value = .{ .boolean = true } },
            .{ .key = .shuffle_pots, .value = .{ .boolean = false } },
            .{ .key = .shuffle_dampe_dig_spots, .value = .{ .boolean = false } },
            .{ .key = .shuffle_fountain_fairies, .value = .{ .boolean = false } },
            .{ .key = .shuffle_npc, .value = .{ .boolean = true } },
            .{ .key = .shuffle_quest, .value = .{ .boolean = true } },
            .{ .key = .shuffle_scrubs, .value = .{ .boolean = false } },
            .{ .key = .scrub_prices, .value = .{ .choice = "random" } },
            .{ .key = .shuffle_fairies, .value = .{ .boolean = true } },
            .{ .key = .shuffle_house, .value = .{ .boolean = true } },
            .{ .key = .tokensanity, .value = .{ .choice = "off" } },
            .{ .key = .shopsanity, .value = .{ .choice = "off" } },
            .{ .key = .shop_prices, .value = .{ .choice = "random" } },
            .{ .key = .item_pool, .value = .{ .choice = "balanced" } },
            .{ .key = .refill_needs_item, .value = .{ .boolean = true } },
            .{ .key = .chest_size_matches, .value = .{ .boolean = false } },
            .{ .key = .maps_compasses, .value = .{ .choice = "start_with" } },
            .{ .key = .small_keys, .value = .{ .choice = "vanilla" } },
            .{ .key = .key_rings, .value = .{ .choice = "all" } },
            .{ .key = .key_ring_forest, .value = .{ .boolean = true } },
            .{ .key = .key_ring_fire, .value = .{ .boolean = true } },
            .{ .key = .key_ring_water, .value = .{ .boolean = true } },
            .{ .key = .key_ring_shadow, .value = .{ .boolean = true } },
            .{ .key = .key_ring_spirit, .value = .{ .boolean = true } },
            .{ .key = .key_ring_well, .value = .{ .boolean = true } },
            .{ .key = .key_ring_gtg, .value = .{ .boolean = true } },
            .{ .key = .key_ring_ganon, .value = .{ .boolean = true } },
            .{ .key = .boss_keys, .value = .{ .choice = "vanilla" } },
            .{ .key = .barren_dungeons, .value = .{ .choice = "off" } },
            .{ .key = .starting_inventory, .value = .{ .list = &.{} } },
            .{ .key = .random_start_items, .value = .{ .choice = "off" } },
            .{ .key = .hint_distribution, .value = .{ .choice = "strong" } },
            .{ .key = .gossip_stones, .value = .{ .choice = "no_mask" } },
            .{ .key = .skip_cutscenes, .value = .{ .boolean = true } },
            .{ .key = .skip_story_scenes, .value = .{ .boolean = false } },
            .{ .key = .skip_npc_dialogs, .value = .{ .boolean = false } },
            .{ .key = .skip_kaepora, .value = .{ .boolean = true } },
            .{ .key = .skip_opening, .value = .{ .boolean = true } },
            .{ .key = .skip_deku_talk, .value = .{ .boolean = true } },
            .{ .key = .quick_chests, .value = .{ .boolean = true } },
            .{ .key = .bag_bombs_no_bracelet, .value = .{ .boolean = true } },
            .{ .key = .dodongo_bag_bombs, .value = .{ .boolean = true } },
            .{ .key = .gs_any_time, .value = .{ .boolean = true } },
            .{ .key = .skip_ganon_trials, .value = .{ .boolean = true } },
            .{ .key = .saria_song_ocarina, .value = .{ .boolean = true } },
            .{ .key = .bunny_hood_speed_boost, .value = .{ .choice = "off" } },
            .{ .key = .anju_one_cucco, .value = .{ .boolean = true } },
            .{ .key = .big_poe_one, .value = .{ .boolean = true } },
            .{ .key = .hardcore_one_heart_start, .value = .{ .boolean = false } },
            .{ .key = .hardcore_scarce_heart_drops, .value = .{ .boolean = false } },
            .{ .key = .hardcore_lose_container_per_hit, .value = .{ .boolean = false } },
            .{ .key = .hardcore_shield_blocks_half_damage, .value = .{ .boolean = false } },
            .{ .key = .hardcore_delete_save_on_death, .value = .{ .boolean = false } },
        },
    },
    .{
        .name = "Standard",
        .tip =
            \\The usual randomizer: the forest exit open (Mido still wants a sword and shield), the Door of Time open, Zora's Fountain and Death Mountain as in the game, child Zelda skipped, the stones and
            \\medallions shuffled among the dungeon bosses, the Kokiri Sword, Business Scrubs (game's prices), the dungeon Gold
            \\Skulltulas, Dampe's dig spots and 2 items per shop shuffled, maps and compasses in their own dungeon, Balanced hints (Mask of
            \\Truth needed), Ganon's trials skipped and one Big Poe for the Poe shop.
        ,
        .values = &.{
            .{ .key = .logic_rules, .value = .{ .choice = "glitchless" } },
            .{ .key = .reachable_locations, .value = .{ .choice = "all" } },
            .{ .key = .open_forest, .value = .{ .choice = "closed_deku" } },
            .{ .key = .open_door, .value = .{ .choice = "open" } },
            .{ .key = .open_zora, .value = .{ .choice = "closed" } },
            .{ .key = .open_dmt, .value = .{ .choice = "closed" } },
            .{ .key = .starting_age, .value = .{ .choice = "child" } },
            .{ .key = .rainbow_bridge, .value = .{ .choice = "vanilla" } },
            .{ .key = .bridge_medallions, .value = .{ .int = 6 } },
            .{ .key = .bridge_medallions_random, .value = .{ .boolean = false } },
            .{ .key = .bridge_tokens, .value = .{ .int = 100 } },
            .{ .key = .bridge_tokens_random, .value = .{ .boolean = false } },
            .{ .key = .skip_child_zelda, .value = .{ .boolean = true } },
            .{ .key = .skip_epona_race, .value = .{ .boolean = false } },
            .{ .key = .skip_mask_quest, .value = .{ .boolean = false } },
            .{ .key = .randomize_enemies, .value = .{ .boolean = false } },
            .{ .key = .randomize_enemy_size, .value = .{ .boolean = false } },
            .{ .key = .shuffle_songs, .value = .{ .choice = "song" } },
            .{ .key = .shuffle_rewards, .value = .{ .choice = "reward" } },
            .{ .key = .shuffle_ocarinas, .value = .{ .boolean = false } },
            .{ .key = .shuffle_kokiri_sword, .value = .{ .boolean = true } },
            .{ .key = .shuffle_weird_egg, .value = .{ .boolean = false } },
            .{ .key = .shuffle_freestanding, .value = .{ .boolean = true } },
            .{ .key = .shuffle_rupees, .value = .{ .boolean = false } },
            .{ .key = .shuffle_heart_containers, .value = .{ .boolean = true } },
            .{ .key = .shuffle_pots, .value = .{ .boolean = false } },
            .{ .key = .shuffle_dampe_dig_spots, .value = .{ .boolean = true } },
            .{ .key = .shuffle_fountain_fairies, .value = .{ .boolean = false } },
            .{ .key = .shuffle_npc, .value = .{ .boolean = true } },
            .{ .key = .shuffle_quest, .value = .{ .boolean = true } },
            .{ .key = .shuffle_scrubs, .value = .{ .boolean = true } },
            .{ .key = .scrub_prices, .value = .{ .choice = "random" } },
            .{ .key = .shuffle_fairies, .value = .{ .boolean = true } },
            .{ .key = .shuffle_house, .value = .{ .boolean = true } },
            .{ .key = .tokensanity, .value = .{ .choice = "dungeons" } },
            .{ .key = .shopsanity, .value = .{ .choice = "2" } },
            .{ .key = .shop_prices, .value = .{ .choice = "random" } },
            .{ .key = .item_pool, .value = .{ .choice = "balanced" } },
            .{ .key = .refill_needs_item, .value = .{ .boolean = true } },
            .{ .key = .chest_size_matches, .value = .{ .boolean = false } },
            .{ .key = .maps_compasses, .value = .{ .choice = "own" } },
            .{ .key = .small_keys, .value = .{ .choice = "vanilla" } },
            .{ .key = .key_rings, .value = .{ .choice = "all" } },
            .{ .key = .key_ring_forest, .value = .{ .boolean = true } },
            .{ .key = .key_ring_fire, .value = .{ .boolean = true } },
            .{ .key = .key_ring_water, .value = .{ .boolean = true } },
            .{ .key = .key_ring_shadow, .value = .{ .boolean = true } },
            .{ .key = .key_ring_spirit, .value = .{ .boolean = true } },
            .{ .key = .key_ring_well, .value = .{ .boolean = true } },
            .{ .key = .key_ring_gtg, .value = .{ .boolean = true } },
            .{ .key = .key_ring_ganon, .value = .{ .boolean = true } },
            .{ .key = .boss_keys, .value = .{ .choice = "vanilla" } },
            .{ .key = .barren_dungeons, .value = .{ .choice = "off" } },
            .{ .key = .starting_inventory, .value = .{ .list = &.{} } },
            .{ .key = .random_start_items, .value = .{ .choice = "off" } },
            .{ .key = .hint_distribution, .value = .{ .choice = "balanced" } },
            .{ .key = .gossip_stones, .value = .{ .choice = "mask" } },
            .{ .key = .skip_cutscenes, .value = .{ .boolean = true } },
            .{ .key = .skip_story_scenes, .value = .{ .boolean = false } },
            .{ .key = .skip_npc_dialogs, .value = .{ .boolean = false } },
            .{ .key = .skip_kaepora, .value = .{ .boolean = true } },
            .{ .key = .skip_opening, .value = .{ .boolean = true } },
            .{ .key = .skip_deku_talk, .value = .{ .boolean = true } },
            .{ .key = .quick_chests, .value = .{ .boolean = true } },
            .{ .key = .bag_bombs_no_bracelet, .value = .{ .boolean = true } },
            .{ .key = .dodongo_bag_bombs, .value = .{ .boolean = true } },
            .{ .key = .gs_any_time, .value = .{ .boolean = true } },
            .{ .key = .skip_ganon_trials, .value = .{ .boolean = true } },
            .{ .key = .saria_song_ocarina, .value = .{ .boolean = true } },
            .{ .key = .bunny_hood_speed_boost, .value = .{ .choice = "off" } },
            .{ .key = .anju_one_cucco, .value = .{ .boolean = true } },
            .{ .key = .big_poe_one, .value = .{ .boolean = true } },
            .{ .key = .hardcore_one_heart_start, .value = .{ .boolean = false } },
            .{ .key = .hardcore_scarce_heart_drops, .value = .{ .boolean = false } },
            .{ .key = .hardcore_lose_container_per_hit, .value = .{ .boolean = false } },
            .{ .key = .hardcore_shield_blocks_half_damage, .value = .{ .boolean = false } },
            .{ .key = .hardcore_delete_save_on_death, .value = .{ .boolean = false } },
        },
    },
    .{
        .name = "Expert",
        .tip =
            \\For experienced players: a random starting age (child or adult, the spoiler log says which), everything
            \\closed as in the game (child Zelda too), the bridge needs all six
            \\medallions, songs and the stones and medallions anywhere, both ocarinas, the Weird Egg, freestanding rupees,
            \\pots, Dampe's dig spots,
            \\every Gold Skulltula, 4 items per shop and Business Scrubs shuffled at random prices up to 200 rupees, maps and
            \\compasses where they are in the game, Balanced hints (Mask of Truth needed), and the game's own rules: bombs need
            \\the Goron Bracelet, Gold Skulltulas keep their time and age, Saria needs Zelda's visit, Anju wants all her
            \\Cuccos, the Poe shop wants all its Big Poes and Ganon's trials stay.
        ,
        .values = &.{
            .{ .key = .logic_rules, .value = .{ .choice = "glitchless" } },
            .{ .key = .reachable_locations, .value = .{ .choice = "all" } },
            .{ .key = .open_forest, .value = .{ .choice = "closed" } },
            .{ .key = .open_door, .value = .{ .choice = "closed" } },
            .{ .key = .open_zora, .value = .{ .choice = "closed" } },
            .{ .key = .open_dmt, .value = .{ .choice = "closed" } },
            .{ .key = .starting_age, .value = .{ .choice = "random" } },
            .{ .key = .rainbow_bridge, .value = .{ .choice = "medallions" } },
            .{ .key = .bridge_medallions, .value = .{ .int = 6 } },
            .{ .key = .bridge_medallions_random, .value = .{ .boolean = false } },
            .{ .key = .bridge_tokens, .value = .{ .int = 100 } },
            .{ .key = .bridge_tokens_random, .value = .{ .boolean = false } },
            .{ .key = .skip_child_zelda, .value = .{ .boolean = false } },
            .{ .key = .skip_epona_race, .value = .{ .boolean = false } },
            .{ .key = .skip_mask_quest, .value = .{ .boolean = false } },
            .{ .key = .randomize_enemies, .value = .{ .boolean = false } },
            .{ .key = .randomize_enemy_size, .value = .{ .boolean = false } },
            .{ .key = .shuffle_songs, .value = .{ .choice = "anywhere" } },
            .{ .key = .shuffle_rewards, .value = .{ .choice = "anywhere" } },
            .{ .key = .shuffle_ocarinas, .value = .{ .boolean = true } },
            .{ .key = .shuffle_kokiri_sword, .value = .{ .boolean = true } },
            .{ .key = .shuffle_weird_egg, .value = .{ .boolean = true } },
            .{ .key = .shuffle_freestanding, .value = .{ .boolean = true } },
            .{ .key = .shuffle_rupees, .value = .{ .boolean = true } },
            .{ .key = .shuffle_heart_containers, .value = .{ .boolean = true } },
            .{ .key = .shuffle_pots, .value = .{ .boolean = true } },
            .{ .key = .shuffle_dampe_dig_spots, .value = .{ .boolean = true } },
            .{ .key = .shuffle_fountain_fairies, .value = .{ .boolean = false } },
            .{ .key = .shuffle_npc, .value = .{ .boolean = true } },
            .{ .key = .shuffle_quest, .value = .{ .boolean = true } },
            .{ .key = .shuffle_scrubs, .value = .{ .boolean = true } },
            .{ .key = .scrub_prices, .value = .{ .choice = "random_wallet" } },
            .{ .key = .shuffle_fairies, .value = .{ .boolean = true } },
            .{ .key = .shuffle_house, .value = .{ .boolean = true } },
            .{ .key = .tokensanity, .value = .{ .choice = "all" } },
            .{ .key = .shopsanity, .value = .{ .choice = "4" } },
            .{ .key = .shop_prices, .value = .{ .choice = "random_wallet" } },
            .{ .key = .item_pool, .value = .{ .choice = "balanced" } },
            .{ .key = .refill_needs_item, .value = .{ .boolean = true } },
            .{ .key = .chest_size_matches, .value = .{ .boolean = false } },
            .{ .key = .maps_compasses, .value = .{ .choice = "vanilla" } },
            .{ .key = .small_keys, .value = .{ .choice = "vanilla" } },
            .{ .key = .key_rings, .value = .{ .choice = "all" } },
            .{ .key = .key_ring_forest, .value = .{ .boolean = true } },
            .{ .key = .key_ring_fire, .value = .{ .boolean = true } },
            .{ .key = .key_ring_water, .value = .{ .boolean = true } },
            .{ .key = .key_ring_shadow, .value = .{ .boolean = true } },
            .{ .key = .key_ring_spirit, .value = .{ .boolean = true } },
            .{ .key = .key_ring_well, .value = .{ .boolean = true } },
            .{ .key = .key_ring_gtg, .value = .{ .boolean = true } },
            .{ .key = .key_ring_ganon, .value = .{ .boolean = true } },
            .{ .key = .boss_keys, .value = .{ .choice = "vanilla" } },
            .{ .key = .barren_dungeons, .value = .{ .choice = "off" } },
            .{ .key = .starting_inventory, .value = .{ .list = &.{} } },
            .{ .key = .random_start_items, .value = .{ .choice = "off" } },
            .{ .key = .hint_distribution, .value = .{ .choice = "balanced" } },
            .{ .key = .gossip_stones, .value = .{ .choice = "mask" } },
            .{ .key = .skip_cutscenes, .value = .{ .boolean = true } },
            .{ .key = .skip_story_scenes, .value = .{ .boolean = false } },
            .{ .key = .skip_npc_dialogs, .value = .{ .boolean = false } },
            .{ .key = .skip_kaepora, .value = .{ .boolean = true } },
            .{ .key = .skip_opening, .value = .{ .boolean = true } },
            .{ .key = .skip_deku_talk, .value = .{ .boolean = true } },
            .{ .key = .quick_chests, .value = .{ .boolean = true } },
            .{ .key = .bag_bombs_no_bracelet, .value = .{ .boolean = false } },
            .{ .key = .dodongo_bag_bombs, .value = .{ .boolean = false } },
            .{ .key = .gs_any_time, .value = .{ .boolean = false } },
            .{ .key = .skip_ganon_trials, .value = .{ .boolean = false } },
            .{ .key = .saria_song_ocarina, .value = .{ .boolean = false } },
            .{ .key = .bunny_hood_speed_boost, .value = .{ .choice = "off" } },
            .{ .key = .anju_one_cucco, .value = .{ .boolean = false } },
            .{ .key = .big_poe_one, .value = .{ .boolean = false } },
            .{ .key = .hardcore_one_heart_start, .value = .{ .boolean = false } },
            .{ .key = .hardcore_scarce_heart_drops, .value = .{ .boolean = false } },
            .{ .key = .hardcore_lose_container_per_hit, .value = .{ .boolean = false } },
            .{ .key = .hardcore_shield_blocks_half_damage, .value = .{ .boolean = false } },
            .{ .key = .hardcore_delete_save_on_death, .value = .{ .boolean = false } },
        },
    },
    .{
        .name = "Hell",
        .tip =
            \\Expert, made as hard as the tested options go: the bridge needs every Gold Skulltula token, medallion and
            \\Spiritual Stone, maps and compasses are somewhere in their own dungeon, shops and Business Scrubs cost up
            \\to 1000 rupees (the remake's Giant Wallet prices), and the hints are useless. Pots, Dampe's dig spots and
            \\everything Expert shuffles are shuffled too. No experimental option is used.
        ,
        .values = &.{
            .{ .key = .logic_rules, .value = .{ .choice = "glitchless" } },
            .{ .key = .reachable_locations, .value = .{ .choice = "all" } },
            .{ .key = .open_forest, .value = .{ .choice = "closed" } },
            .{ .key = .open_door, .value = .{ .choice = "closed" } },
            .{ .key = .open_zora, .value = .{ .choice = "closed" } },
            .{ .key = .open_dmt, .value = .{ .choice = "closed" } },
            .{ .key = .starting_age, .value = .{ .choice = "random" } },
            .{ .key = .rainbow_bridge, .value = .{ .choice = "everything" } },
            .{ .key = .bridge_medallions, .value = .{ .int = 6 } },
            .{ .key = .bridge_medallions_random, .value = .{ .boolean = false } },
            .{ .key = .bridge_tokens, .value = .{ .int = 100 } },
            .{ .key = .bridge_tokens_random, .value = .{ .boolean = false } },
            .{ .key = .skip_child_zelda, .value = .{ .boolean = false } },
            .{ .key = .skip_epona_race, .value = .{ .boolean = false } },
            .{ .key = .skip_mask_quest, .value = .{ .boolean = false } },
            .{ .key = .randomize_enemies, .value = .{ .boolean = false } },
            .{ .key = .randomize_enemy_size, .value = .{ .boolean = false } },
            .{ .key = .shuffle_songs, .value = .{ .choice = "anywhere" } },
            .{ .key = .shuffle_rewards, .value = .{ .choice = "anywhere" } },
            .{ .key = .shuffle_ocarinas, .value = .{ .boolean = true } },
            .{ .key = .shuffle_kokiri_sword, .value = .{ .boolean = true } },
            .{ .key = .shuffle_weird_egg, .value = .{ .boolean = true } },
            .{ .key = .shuffle_freestanding, .value = .{ .boolean = true } },
            .{ .key = .shuffle_rupees, .value = .{ .boolean = true } },
            .{ .key = .shuffle_heart_containers, .value = .{ .boolean = true } },
            .{ .key = .shuffle_pots, .value = .{ .boolean = true } },
            .{ .key = .shuffle_dampe_dig_spots, .value = .{ .boolean = true } },
            .{ .key = .shuffle_fountain_fairies, .value = .{ .boolean = false } },
            .{ .key = .shuffle_npc, .value = .{ .boolean = true } },
            .{ .key = .shuffle_quest, .value = .{ .boolean = true } },
            .{ .key = .shuffle_scrubs, .value = .{ .boolean = true } },
            .{ .key = .scrub_prices, .value = .{ .choice = "remake_giant" } },
            .{ .key = .shuffle_fairies, .value = .{ .boolean = true } },
            .{ .key = .shuffle_house, .value = .{ .boolean = true } },
            .{ .key = .tokensanity, .value = .{ .choice = "all" } },
            .{ .key = .shopsanity, .value = .{ .choice = "4" } },
            .{ .key = .shop_prices, .value = .{ .choice = "remake_giant" } },
            .{ .key = .item_pool, .value = .{ .choice = "balanced" } },
            .{ .key = .refill_needs_item, .value = .{ .boolean = true } },
            .{ .key = .chest_size_matches, .value = .{ .boolean = false } },
            .{ .key = .maps_compasses, .value = .{ .choice = "own" } },
            .{ .key = .small_keys, .value = .{ .choice = "vanilla" } },
            .{ .key = .key_rings, .value = .{ .choice = "all" } },
            .{ .key = .key_ring_forest, .value = .{ .boolean = true } },
            .{ .key = .key_ring_fire, .value = .{ .boolean = true } },
            .{ .key = .key_ring_water, .value = .{ .boolean = true } },
            .{ .key = .key_ring_shadow, .value = .{ .boolean = true } },
            .{ .key = .key_ring_spirit, .value = .{ .boolean = true } },
            .{ .key = .key_ring_well, .value = .{ .boolean = true } },
            .{ .key = .key_ring_gtg, .value = .{ .boolean = true } },
            .{ .key = .key_ring_ganon, .value = .{ .boolean = true } },
            .{ .key = .boss_keys, .value = .{ .choice = "vanilla" } },
            .{ .key = .barren_dungeons, .value = .{ .choice = "off" } },
            .{ .key = .starting_inventory, .value = .{ .list = &.{} } },
            .{ .key = .random_start_items, .value = .{ .choice = "off" } },
            .{ .key = .hint_distribution, .value = .{ .choice = "useless" } },
            .{ .key = .gossip_stones, .value = .{ .choice = "mask" } },
            .{ .key = .skip_cutscenes, .value = .{ .boolean = true } },
            .{ .key = .skip_story_scenes, .value = .{ .boolean = false } },
            .{ .key = .skip_npc_dialogs, .value = .{ .boolean = false } },
            .{ .key = .skip_kaepora, .value = .{ .boolean = true } },
            .{ .key = .skip_opening, .value = .{ .boolean = true } },
            .{ .key = .skip_deku_talk, .value = .{ .boolean = true } },
            .{ .key = .quick_chests, .value = .{ .boolean = true } },
            .{ .key = .bag_bombs_no_bracelet, .value = .{ .boolean = false } },
            .{ .key = .dodongo_bag_bombs, .value = .{ .boolean = false } },
            .{ .key = .gs_any_time, .value = .{ .boolean = false } },
            .{ .key = .skip_ganon_trials, .value = .{ .boolean = false } },
            .{ .key = .saria_song_ocarina, .value = .{ .boolean = false } },
            .{ .key = .bunny_hood_speed_boost, .value = .{ .choice = "off" } },
            .{ .key = .anju_one_cucco, .value = .{ .boolean = false } },
            .{ .key = .big_poe_one, .value = .{ .boolean = false } },
            .{ .key = .hardcore_one_heart_start, .value = .{ .boolean = false } },
            .{ .key = .hardcore_scarce_heart_drops, .value = .{ .boolean = false } },
            .{ .key = .hardcore_lose_container_per_hit, .value = .{ .boolean = false } },
            .{ .key = .hardcore_shield_blocks_half_damage, .value = .{ .boolean = false } },
            .{ .key = .hardcore_delete_save_on_death, .value = .{ .boolean = false } },
        },
    },
    .{
        .name = "Race",
        .tip =
            \\For racing: built like the tournament settings of the classic randomizer, fair and fast for everyone.
            \\The forest exit open (Mido still wants a sword and shield), the Door of Time open, child Zelda skipped, the bridge needs 4
            \\medallions, the stones and medallions shuffled among the dungeon bosses, songs at song spots, no Gold Skulltula,
            \\shop or Business Scrub shuffle (fewer places to check), every map and compass from the start, Strong hints
            \\without the Mask of Truth, and every confirmed time saver on. Make one seed and share its settings string with
            \\the other racers (turn Create Spoiler Log off on the General Settings tab if no one should see the spoiler).
        ,
        .values = &.{
            .{ .key = .logic_rules, .value = .{ .choice = "glitchless" } },
            .{ .key = .reachable_locations, .value = .{ .choice = "all" } },
            .{ .key = .open_forest, .value = .{ .choice = "closed_deku" } },
            .{ .key = .open_door, .value = .{ .choice = "open" } },
            .{ .key = .open_zora, .value = .{ .choice = "closed" } },
            .{ .key = .open_dmt, .value = .{ .choice = "closed" } },
            .{ .key = .starting_age, .value = .{ .choice = "child" } },
            .{ .key = .rainbow_bridge, .value = .{ .choice = "medallions" } },
            .{ .key = .bridge_medallions, .value = .{ .int = 4 } },
            .{ .key = .bridge_medallions_random, .value = .{ .boolean = false } },
            .{ .key = .bridge_tokens, .value = .{ .int = 100 } },
            .{ .key = .bridge_tokens_random, .value = .{ .boolean = false } },
            .{ .key = .skip_child_zelda, .value = .{ .boolean = true } },
            .{ .key = .skip_epona_race, .value = .{ .boolean = false } },
            .{ .key = .skip_mask_quest, .value = .{ .boolean = false } },
            .{ .key = .randomize_enemies, .value = .{ .boolean = false } },
            .{ .key = .randomize_enemy_size, .value = .{ .boolean = false } },
            .{ .key = .shuffle_songs, .value = .{ .choice = "song" } },
            .{ .key = .shuffle_rewards, .value = .{ .choice = "reward" } },
            .{ .key = .shuffle_ocarinas, .value = .{ .boolean = false } },
            .{ .key = .shuffle_kokiri_sword, .value = .{ .boolean = true } },
            .{ .key = .shuffle_weird_egg, .value = .{ .boolean = false } },
            .{ .key = .shuffle_freestanding, .value = .{ .boolean = true } },
            .{ .key = .shuffle_rupees, .value = .{ .boolean = false } },
            .{ .key = .shuffle_heart_containers, .value = .{ .boolean = true } },
            .{ .key = .shuffle_pots, .value = .{ .boolean = false } },
            .{ .key = .shuffle_dampe_dig_spots, .value = .{ .boolean = false } },
            .{ .key = .shuffle_fountain_fairies, .value = .{ .boolean = false } },
            .{ .key = .shuffle_npc, .value = .{ .boolean = true } },
            .{ .key = .shuffle_quest, .value = .{ .boolean = true } },
            .{ .key = .shuffle_scrubs, .value = .{ .boolean = false } },
            .{ .key = .scrub_prices, .value = .{ .choice = "random" } },
            .{ .key = .shuffle_fairies, .value = .{ .boolean = true } },
            .{ .key = .shuffle_house, .value = .{ .boolean = true } },
            .{ .key = .tokensanity, .value = .{ .choice = "off" } },
            .{ .key = .shopsanity, .value = .{ .choice = "off" } },
            .{ .key = .shop_prices, .value = .{ .choice = "random" } },
            .{ .key = .item_pool, .value = .{ .choice = "balanced" } },
            .{ .key = .refill_needs_item, .value = .{ .boolean = true } },
            .{ .key = .chest_size_matches, .value = .{ .boolean = false } },
            .{ .key = .maps_compasses, .value = .{ .choice = "start_with" } },
            .{ .key = .small_keys, .value = .{ .choice = "vanilla" } },
            .{ .key = .key_rings, .value = .{ .choice = "all" } },
            .{ .key = .key_ring_forest, .value = .{ .boolean = true } },
            .{ .key = .key_ring_fire, .value = .{ .boolean = true } },
            .{ .key = .key_ring_water, .value = .{ .boolean = true } },
            .{ .key = .key_ring_shadow, .value = .{ .boolean = true } },
            .{ .key = .key_ring_spirit, .value = .{ .boolean = true } },
            .{ .key = .key_ring_well, .value = .{ .boolean = true } },
            .{ .key = .key_ring_gtg, .value = .{ .boolean = true } },
            .{ .key = .key_ring_ganon, .value = .{ .boolean = true } },
            .{ .key = .boss_keys, .value = .{ .choice = "vanilla" } },
            .{ .key = .barren_dungeons, .value = .{ .choice = "off" } },
            .{ .key = .starting_inventory, .value = .{ .list = &.{} } },
            .{ .key = .random_start_items, .value = .{ .choice = "off" } },
            .{ .key = .hint_distribution, .value = .{ .choice = "strong" } },
            .{ .key = .gossip_stones, .value = .{ .choice = "no_mask" } },
            .{ .key = .skip_cutscenes, .value = .{ .boolean = true } },
            .{ .key = .skip_story_scenes, .value = .{ .boolean = false } },
            .{ .key = .skip_npc_dialogs, .value = .{ .boolean = false } },
            .{ .key = .skip_kaepora, .value = .{ .boolean = true } },
            .{ .key = .skip_opening, .value = .{ .boolean = true } },
            .{ .key = .skip_deku_talk, .value = .{ .boolean = true } },
            .{ .key = .quick_chests, .value = .{ .boolean = true } },
            .{ .key = .bag_bombs_no_bracelet, .value = .{ .boolean = true } },
            .{ .key = .dodongo_bag_bombs, .value = .{ .boolean = true } },
            .{ .key = .gs_any_time, .value = .{ .boolean = true } },
            .{ .key = .skip_ganon_trials, .value = .{ .boolean = true } },
            .{ .key = .saria_song_ocarina, .value = .{ .boolean = true } },
            .{ .key = .bunny_hood_speed_boost, .value = .{ .choice = "off" } },
            .{ .key = .anju_one_cucco, .value = .{ .boolean = true } },
            .{ .key = .big_poe_one, .value = .{ .boolean = true } },
            .{ .key = .hardcore_one_heart_start, .value = .{ .boolean = false } },
            .{ .key = .hardcore_scarce_heart_drops, .value = .{ .boolean = false } },
            .{ .key = .hardcore_lose_container_per_hit, .value = .{ .boolean = false } },
            .{ .key = .hardcore_shield_blocks_half_damage, .value = .{ .boolean = false } },
            .{ .key = .hardcore_delete_save_on_death, .value = .{ .boolean = false } },
        },
    },
};
