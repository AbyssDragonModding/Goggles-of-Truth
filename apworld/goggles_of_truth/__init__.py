"""Goggles of Truth (the Ocarina of Time remake randomizer) as an Archipelago world.

A thin world (docs/ARCHIPELAGO.md): everything about the game comes from the randomizer, written in C3, as data
packed in this apworld (data/world_data.json) and the player's slot plan (options.py). Archipelago places the items;
this world only tells it what there is:
  - the locations the player's plan shuffles, each with its rule from the randomizer's logic (rules.py evaluates the
    rule trees; there are no rules written here);
  - the plan's item pool and starting items;
  - the unshuffled locations whose item the logic reads, as events holding that item, so the logic still finds it;
  - the goal: the logic's "win" rule (Ganon beaten).
After Archipelago generates, the randomizer's window reads the slot's placements and makes the seed (step 5).
"""

from __future__ import annotations

from typing import Any, ClassVar

from BaseClasses import CollectionState, Item, ItemClassification, Location, LocationProgressType, Region
from Fill import fill_restrictive
from Options import OptionError
from worlds.AutoWorld import WebWorld, World

from .data import SlotPlan, SlotPlanError, load_world_data, read_slot_plan
from .options import GogglesOfTruthOptions
from .rules import RuleEvaluator

WORLD_DATA = load_world_data(__name__)
GAME_NAME = WORLD_DATA.game

#: An event item holding a fixed location's item is named "<item name> (fixed)"; the logic counts both.
FIXED_SUFFIX = " (fixed)"

#: An item of this player's goes in before the shared fill (pre_fill) when fewer than this share of the world's
#: locations may hold it: a dungeon's keys, map and compass, songs at song spots... Left to the shared fill, such an
#: item can find all its few spots already taken ("No more spots to place"); items refused at only a few spots
#: (progressive items kept out of big chests) stay in the shared fill, so they can still go to other worlds.
PRE_FILL_SHARE = 0.5

#: The Gold Skulltula Token's item key: the logic counts them (the Skulltula House rewards), see fill_hook.
TOKEN_KEY = "Token_Gold"

#: A location's index in the world data, by its name.
LOCATION_INDEX: dict[str, int] = {location["name"]: index for index, location in enumerate(WORLD_DATA.locations)}


class GogglesOfTruthItem(Item):
    game = GAME_NAME


class GogglesOfTruthLocation(Location):
    game = GAME_NAME


class GogglesOfTruthWeb(WebWorld):
    theme = "grass"


class GogglesOfTruthWorld(World):
    """The Legend of Zelda: Ocarina of Time remake, randomized by Goggles of Truth."""

    game = GAME_NAME
    web = GogglesOfTruthWeb()
    options_dataclass = GogglesOfTruthOptions
    options: GogglesOfTruthOptions
    topology_present = False

    item_name_to_id: ClassVar[dict[str, int]] = WORLD_DATA.item_name_to_id()
    location_name_to_id: ClassVar[dict[str, int]] = WORLD_DATA.location_name_to_id()

    plan: SlotPlan
    evaluator: RuleEvaluator

    # ------------------------------------------------------------------------------------------ the plan

    def generate_early(self) -> None:
        try:
            self.plan = read_slot_plan(WORLD_DATA, self.options.slot_plan.value)
        except SlotPlanError as error:
            raise OptionError(f"{self.player_name}: {error}") from error
        self.evaluator = RuleEvaluator(WORLD_DATA.rules, self.plan.options)

    # ------------------------------------------------------------------------------------------ the logic

    def _count_function(self, state: CollectionState):
        """`count(key)`: the copies of item `key` this player holds in `state`, fixed spots' events included."""
        player = self.player

        def count(key: str) -> int:
            name = WORLD_DATA.item_by_key[key]["name"]
            return state.count(name, player) + state.count(name + FIXED_SUFFIX, player)

        return count

    def _rule(self, rule: Any):
        """An access rule for Archipelago: `rule` (a tree of the world data) with this player's options."""
        evaluator = self.evaluator

        def access(state: CollectionState) -> bool:
            # the named rules are worked out once per call (the C3 logic caches them per item set the same way)
            return evaluator.evaluate(rule, self._count_function(state), {})

        return access

    def _item_rule(self, refused_keys: frozenset[str]):
        """An item rule for Archipelago: none of this player's items in `refused_keys` (the randomizer's limits)."""
        player = self.player
        refused_names = frozenset(WORLD_DATA.item_by_key[key]["name"] for key in refused_keys)

        def item_rule(item: Item) -> bool:
            return item.player != player or item.name not in refused_names

        return item_rule

    # ------------------------------------------------------------------------------------------ items

    def create_item(self, name: str) -> GogglesOfTruthItem:
        item = WORLD_DATA.item_by_name[name]
        classification = ItemClassification.progression if item["progression"] else ItemClassification.filler
        return GogglesOfTruthItem(name, classification, item["id"], self.player)

    def get_filler_item_name(self) -> str:
        # the commonest item of the pool that the logic never reads (rupees, mostly); a pool with none (never with
        # the randomizer's settings) falls back on any item the logic never reads
        filler = [key for key in self.plan.pool if not WORLD_DATA.item_by_key[key]["progression"]]
        if filler:
            return WORLD_DATA.item_by_key[max(filler, key=lambda key: self.plan.pool[key])]["name"]
        return next(item["name"] for item in WORLD_DATA.items if not item["progression"])

    def create_items(self) -> None:
        for key, copies in self.plan.pool.items():
            name = WORLD_DATA.item_by_key[key]["name"]
            for _ in range(copies):
                self.multiworld.itempool.append(self.create_item(name))
        for key in self.plan.start_inventory:
            self.multiworld.push_precollected(self.create_item(WORLD_DATA.item_by_key[key]["name"]))

    # ------------------------------------------------------------------------------------------ locations

    def create_regions(self) -> None:
        menu = Region("Menu", self.player, self.multiworld)
        hyrule = Region("Hyrule", self.player, self.multiworld)
        self.multiworld.regions += [menu, hyrule]
        menu.connect(hyrule)
        for index in self.plan.shuffled:
            entry = WORLD_DATA.locations[index]
            location = GogglesOfTruthLocation(self.player, entry["name"], entry["id"], hyrule)
            if index in self.plan.excluded:
                location.progress_type = LocationProgressType.EXCLUDED
            hyrule.locations.append(location)
        for index, key in self.plan.fixed:
            entry = WORLD_DATA.locations[index]
            event = GogglesOfTruthLocation(self.player, entry["name"] + FIXED_SUFFIX, None, hyrule)
            name = WORLD_DATA.item_by_key[key]["name"] + FIXED_SUFFIX
            event.place_locked_item(GogglesOfTruthItem(name, ItemClassification.progression, None, self.player))
            hyrule.locations.append(event)

    def set_rules(self) -> None:
        for location in self.multiworld.get_region("Hyrule", self.player).locations:
            name = location.name[:-len(FIXED_SUFFIX)] if location.address is None else location.name
            index = LOCATION_INDEX[name]
            location.access_rule = self._rule(WORLD_DATA.locations[index]["rule"])
            if location.address is not None and index in self.plan.forbidden:
                location.item_rule = self._item_rule(self.plan.forbidden[index])
        win = self._rule({"rule": "derived.win"})
        self.multiworld.completion_condition[self.player] = win

    # ------------------------------------------------------------------------------------------ the fill

    def _allowed_locations(self, item_name: str, locations: list[Location]) -> list[Location]:
        """The locations of `locations` the randomizer's limits let hold this player's item `item_name`."""
        allowed = []
        for location in locations:
            refused = self.plan.forbidden.get(LOCATION_INDEX[location.name], frozenset())
            if not any(WORLD_DATA.item_by_key[key]["name"] == item_name for key in refused):
                allowed.append(location)
        return allowed

    def pre_fill(self) -> None:
        """Places this player's items that only a few of its locations may hold (PRE_FILL_SHARE), before the shared
        fill: the fewest allowed spots first, and in each group the items the logic reads before the others (which
        alone may go to excluded spots). The items still to be placed count as found meanwhile, as Archipelago's own
        worlds place dungeon items; an item an earlier group placed counts only once its spot is reached."""
        own_locations = [location for location in self.multiworld.get_region("Hyrule", self.player).locations
                         if location.address is not None]
        limit = len(own_locations) * PRE_FILL_SHARE
        allowed_by_name: dict[str, list[Location]] = {}
        groups: dict[frozenset[str], list[Item]] = {}
        for item in list(self.multiworld.itempool):
            if item.player != self.player:
                continue
            if item.name not in allowed_by_name:
                allowed_by_name[item.name] = self._allowed_locations(item.name, own_locations)
            allowed = allowed_by_name[item.name]
            if len(allowed) >= limit:
                continue
            self.multiworld.itempool.remove(item)
            groups.setdefault(frozenset(location.name for location in allowed), []).append(item)
        if not groups:
            return
        ordered = sorted(groups.items(), key=lambda group: (len(group[0]), sorted(group[0])))
        for position, (spot_names, items) in enumerate(ordered):
            items.sort(key=lambda item: item.name)
            self.random.shuffle(items)
            # the shared pool and the later groups' items count as found; the earlier groups' items don't: they sit at
            # their spots now, and the state's sweep finds them there once those spots are reached. (Counting them as
            # found too let two groups each lean on the other: the Slingshot locked where only a song reaches, and
            # that song where only the Slingshot reaches, so neither was ever found and the seed couldn't be won.)
            state = self.multiworld.get_all_state(False)
            for _, later_items in ordered[position + 1:]:
                for item in later_items:
                    state.collect(item, True)
            state.sweep_for_advancements()
            spots = [location for location in own_locations if location.name in spot_names and location.item is None]
            logic_items = [item for item in items if item.advancement]
            other_items = [item for item in items if not item.advancement]
            if logic_items:
                ordinary_spots = [spot for spot in spots if spot.progress_type != LocationProgressType.EXCLUDED]
                fill_restrictive(self.multiworld, state, ordinary_spots, logic_items, single_player_placement=True,
                                 lock=True, name=f"{GAME_NAME} limited items")
                spots = [spot for spot in spots if spot.item is None]
            if other_items:
                fill_restrictive(self.multiworld, state, spots, other_items, single_player_placement=True,
                                 lock=True, allow_excluded=True, name=f"{GAME_NAME} limited items")

    def fill_hook(self, progitempool: list[Item], usefulitempool: list[Item], filleritempool: list[Item],
                  fill_locations: list[Location]) -> None:
        """Has the shared fill place this player's Gold Skulltula Tokens before its other items the logic reads.
        The fill places items in reverse: each goes where the items still to place reach, so the last ones placed get
        the fewest spots. The Skulltula House rewards need 10 to 50 tokens; with a token among the last items, a key
        item at the 50 reward (the Forest Temple's Boss Key, say) can be cut off for want of that one token, and with
        it most of the world, so the token finds no spot (Archipelago: "No more spots to place"). Placed first, the
        tokens are placed while every other item still counts as found. Other players' items keep their places."""
        token_name = WORLD_DATA.item_by_key[TOKEN_KEY]["name"]
        positions = [index for index, item in enumerate(progitempool) if item.player == self.player]
        own_items = [progitempool[index] for index in positions]
        # the fill takes each player's items from the end of the list: the tokens go last, so they're placed first
        reordered = ([item for item in own_items if item.name != token_name]
                     + [item for item in own_items if item.name == token_name])
        for index, item in zip(positions, reordered):
            progitempool[index] = item

    # ------------------------------------------------------------------------------------------ the seed

    def fill_slot_data(self) -> dict[str, Any]:
        # what the randomizer's window needs to make this player's seed (step 5): the same seed and settings as the
        # plan, so the Random options come out the same
        # the items the game can be sent (step 7): this slot's items found in other worlds, each a record of the
        # seed's mailbox ([finder's player, finder's location, item id]), and those in its own world ([location,
        # item id]): the client is told only item ids, so it counts the copies found here (delivery.c3)
        incoming = []
        own_items = []
        for location in self.multiworld.get_locations():
            item = location.item
            if item is None or item.player != self.player or item.code is None or location.address is None:
                continue
            if location.player == self.player:
                own_items.append([location.address, item.code])
            else:
                incoming.append([location.player, location.address, item.code])
        incoming.sort()
        own_items.sort()
        return {
            "seed": self.plan.seed,
            # the room: a seed made for one room is never used in another made from the same player file
            "room": self.multiworld.seed_name,
            "settings_string": self.plan.settings_string,
            "locations_hash": WORLD_DATA.locations_hash,
            "incoming": incoming,
            "own_items": own_items,
        }

