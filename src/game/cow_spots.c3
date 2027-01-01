// Cowsanity (0.9.2, written in C3: not in the Zig reference; OotrR and the original randomizer have cow checks, but
// not on this game's files): which of the game's cows are checks, how each kind of cow gives its milk, and the saved
// flag that says a cow's item was given. The game scan (game/world), the generator (generator/patches_cows,
// generator/pickups_cows) and the Checklist tab's Track save (core/seedchecklist) all read it here.
//
// The cows (dump: Banc/*/..._Dynamic|Static.bcett.byml, Gyaml Animal_Cow*): Lon Lon Ranch's two stable cows and the
// Hyrule Field cow grotto's (both in the Hyrule Field files), the Death Mountain Trail cow grotto's, Impa's house in
// Kakariko (Animal_Cow, a placement in each age's file), Gerudo Valley's (child, Animal_Cow_GerudoValley), the one
// the Gerudo keep at their fortress (adult, Animal_Cow_GerudoFortress) and the one in Link's house, there once Malon's
// horse race record is beaten (adult, Animal_Cow_LinkHouse: Presence MiniGame_HorseRace_IsNewRecord). Each placement
// is a check of its own (the child and the adult copy of a cow are two placements). Left out: adult Kakariko's cows,
// as its pots are (game/world: the area has a second adult version, and the logic can't tell which one is loaded).
//
// How a cow gives milk (dump: Event/EventFlow/Animal_Cow.bfevfl, the EventSetting table). Playing the ocarina next to a
// cow starts its ReplaceEventParam's event (NpcCommon's OcarinaReplaceEvent): for Animal_Cow row Animal_Cow_GiveMilk,
// entry GiveMilk of flow Animal_Cow, which calls that flow's Cow_GiveMilk. Cow_GiveMilk plays the ocarina, and for
// Epona's Song the cow moos and the event goes on to its EventName argument's event (EventTransition): the milk
// (Animal_Cow_PushToBottleMilk). Link's house's cow does the same from its own flow (Animal_Cow_LinkHouse:
// GiveMilk_LinkHouse, calling Animal_Cow:Cow_GiveMilk). The Gerudo cows' events (GiveMilk_GerudoValley and
// GiveMilk_GerudoFortress, in flow Animal_Cow) call Cow_GiveMilk_gerudo instead, which gives the milk directly (a call
// of PushToBottleMilk_LinkHouse0). See generator/patches_cows for how a cow's first Epona's Song gives its item.
//
// The gift flag. A cow keeps no save data of its own, so each shuffled cow gets a new saved Bool,
// "Rando_CowGift_<its placement hash>", set once its item is handed over.
module goggles::game::cow_spots;
import std::io;

<* How a kind of cow gives its milk (see above). *>
enum CowKind : char
{
	<* Animal_Cow: many placements share the actor, so each shuffled one gets an actor of its own *>
	PLAIN,
	<* Animal_Cow_LinkHouse: Cow_GiveMilk called from flow Animal_Cow_LinkHouse *>
	LINK_HOUSE,
	<* Animal_Cow_GerudoValley and Animal_Cow_GerudoFortress: Cow_GiveMilk_gerudo, in flow Animal_Cow *>
	GERUDO,
}

<* One kind of cow actor: its name, how it gives milk, and where its Epona's Song event calls the milk. *>
struct CowActor
{
	String actor;
	CowKind kind;
	<* the flow holding the event its ReplaceEventParam starts *>
	String event_flow;
	<* that event's entry point (the EventSetting row's EntryPointName) *>
	String event_entry;
	<* the EventSetting row its ReplaceEventParam names *>
	String event_row;
	<* the entry point of flow Animal_Cow the event calls to play the ocarina and give the milk *>
	String milk_entry;
}

const String COW_FLOW = "Animal_Cow";
const String COW_FLOW_PATH = "Event/EventFlow/Animal_Cow.bfevfl.zs";

<* The cows that are checks with Cowsanity on (see above). *>
const CowActor[*] SHUFFLED_COW_ACTORS = {
	{ "Animal_Cow", PLAIN, "Animal_Cow", "GiveMilk", "Animal_Cow_GiveMilk", "Cow_GiveMilk" },
	{ "Animal_Cow_LinkHouse", LINK_HOUSE, "Animal_Cow_LinkHouse", "GiveMilk_LinkHouse", "Animal_Cow_LinkHouse_GiveMilk", "Cow_GiveMilk" },
	{ "Animal_Cow_GerudoValley", GERUDO, "Animal_Cow", "GiveMilk_GerudoValley", "GiveMilk_GerudoValley", "Cow_GiveMilk_gerudo" },
	{ "Animal_Cow_GerudoFortress", GERUDO, "Animal_Cow", "GiveMilk_GerudoFortress", "GiveMilk_GerudoFortress", "Cow_GiveMilk_gerudo" },
};

<* The cow actor `actor` is, if it is one of the cows Cowsanity makes checks of. *>
fn CowActor*? cow_actor_of(String actor)
{
	foreach (&cow : SHUFFLED_COW_ACTORS)
	{
		if (cow.actor == actor) return cow;
	}
	return NOT_A_COW~;
}

excuse NOT_A_COW;

<* Is `actor` one of the cows Cowsanity makes checks of? *>
fn bool is_shuffled_cow(String actor) => @ok(cow_actor_of(actor));

<*
 The item a cow counts as in the item pool: a Recovery Heart, the nearest thing in the pool to the milk it gives (the
 original randomizer counts a cow's milk as junk).
*>
const String COW_VANILLA_ITEM = "Heart";

<* The gift flag's name, before the placement hash in decimal. *>
const String COW_GIFT_FLAG_PREFIX = "Rando_CowGift_";
<* The prefix plus the longest ulong in decimal (20 digits) fits. *>
const usz COW_GIFT_FLAG_BUFFER_LEN = COW_GIFT_FLAG_PREFIX.len + 20;

<*
 The saved Bool set once the cow with placement hash `placement_hash` has given its item ("Rando_CowGift_" and the
 hash in decimal), written into `buffer`.
*>
fn String cow_gift_flag_name(char[COW_GIFT_FLAG_BUFFER_LEN]* buffer, ulong placement_hash)
{
	// why !!: the buffer holds the prefix and 20 digits, and no ulong has more than 20 decimal digits
	return (String)io::bprintf(buffer, "%s%d", COW_GIFT_FLAG_PREFIX, placement_hash)!!;
}

<* cow_gift_flag_name, allocated with `allocator`. *>
fn String cow_gift_flag(Allocator allocator, ulong placement_hash)
{
	return string::format(allocator, "%s%d", COW_GIFT_FLAG_PREFIX, placement_hash);
}

<* The horse race record flag the cow in Link's house shows with (its Presence): the logic asks for Epona for it. *>
const String HORSE_RACE_RECORD_FLAG = "MiniGame_HorseRace_IsNewRecord";
