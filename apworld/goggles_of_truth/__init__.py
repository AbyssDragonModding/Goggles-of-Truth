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
from Options import OptionError
from worlds.AutoWorld import WebWorld, World

from .data import SlotPlan, SlotPlanError, load_world_data, read_slot_plan
from .options import GogglesOfTruthOptions
from .rules import RuleEvaluator

WORLD_DATA = load_world_data(__name__)
GAME_NAME = WORLD_DATA.game

#: An event item holding a fixed location's item is named "<item name> (fixed)"; the logic counts both.
FIXED_SUFFIX = " (fixed)"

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
            "settings_string": self.plan.settings_string,
            "locations_hash": WORLD_DATA.locations_hash,
            "incoming": incoming,
            "own_items": own_items,
        }

