"""The world data and slot plans the randomizer writes (docs/ARCHIPELAGO.md).

Everything here comes from the randomizer, written in C3: the items and locations (src/archipelago/world_data.c3) and a
player's slot plan (src/archipelago/slot_plan.c3: which locations are shuffled, the item pool, the starting items and
the logic's options). This module only reads them; it imports nothing from Archipelago, so its tests run on their own.
"""

from __future__ import annotations

import base64
import json
import pkgutil
from dataclasses import dataclass, field
from typing import Any

WORLD_DATA_FORMAT = 1
SLOT_PLAN_FORMAT = 1


class SlotPlanError(ValueError):
    """A slot plan that can't be used with this world data (the message says why, for the player)."""


def bits(text: str, count: int) -> list[bool]:
    """A base64 bitset as `count` flags: flag i is byte i // 8's bit i % 8, the lowest bit first."""
    data = base64.b64decode(text)
    return [bool(data[i // 8] & (1 << (i % 8))) if i // 8 < len(data) else False for i in range(count)]


@dataclass
class WorldData:
    """The world data file: items, locations (each with its rule), named rules and the default slot plan."""

    raw: dict[str, Any]
    items: list[dict[str, Any]] = field(init=False)
    locations: list[dict[str, Any]] = field(init=False)
    rules: dict[str, Any] = field(init=False)
    item_by_key: dict[str, dict[str, Any]] = field(init=False)
    item_by_name: dict[str, dict[str, Any]] = field(init=False)

    def __post_init__(self) -> None:
        if self.raw.get("format") != WORLD_DATA_FORMAT:
            raise ValueError(f"world data format {self.raw.get('format')} (this apworld reads {WORLD_DATA_FORMAT})")
        self.items = self.raw["items"]
        self.locations = self.raw["locations"]
        self.rules = self.raw["rules"]
        self.item_by_key = {item["key"]: item for item in self.items}
        self.item_by_name = {item["name"]: item for item in self.items}

    @property
    def game(self) -> str:
        return self.raw["game"]

    @property
    def locations_hash(self) -> str:
        return self.raw["locations_hash"]

    def item_name_to_id(self) -> dict[str, int]:
        return {item["name"]: item["id"] for item in self.items}

    def location_name_to_id(self) -> dict[str, int]:
        return {location["name"]: location["id"] for location in self.locations}


def load_world_data(package: str) -> WorldData:
    """The world data packed in the apworld (data/world_data.json of `package`)."""
    raw = pkgutil.get_data(package, "data/world_data.json")
    if raw is None:
        raise FileNotFoundError("data/world_data.json is missing from the apworld")
    return WorldData(json.loads(raw.decode("utf-8")))


@dataclass
class SlotPlan:
    """One player's plan: what the randomizer decided for their settings and seed."""

    seed: str
    settings_string: str
    options: dict[str, Any]
    shuffled: list[int]
    """The shuffled locations the logic can reach: Archipelago's locations of this player."""
    excluded: set[int]
    fixed: list[tuple[int, str]]
    pool: dict[str, int]
    start_inventory: list[str]
    unreachable: list[int]
    """Shuffled spots the logic never reaches: left out of Archipelago (the randomizer puts junk there)."""
    forbidden: dict[int, frozenset[str]]
    """Per location index: the item keys of this player's that may not go there (the randomizer's limits)."""


def read_slot_plan(world: WorldData, plan: dict[str, Any] | str | None) -> SlotPlan:
    """`plan` (JSON text, an object, or empty for the world data's default plan) checked against `world`."""
    if plan is None or (isinstance(plan, str) and plan.strip() == ""):
        plan = world.raw["default_plan"]
    elif isinstance(plan, str):
        try:
            plan = json.loads(plan)
        except json.JSONDecodeError as error:
            raise SlotPlanError(f"the slot plan isn't readable ({error}); export it again from the randomizer") from error
    if plan.get("format") != SLOT_PLAN_FORMAT:
        raise SlotPlanError(f"the slot plan is format {plan.get('format')}; this apworld reads {SLOT_PLAN_FORMAT}")
    if plan.get("locations_hash") != world.locations_hash:
        raise SlotPlanError("the slot plan was made from another version of the game data than this apworld; "
                            "export the plan and the apworld from the same randomizer")
    count = len(world.locations)
    shuffled_flags = bits(plan["shuffled"], count)
    excluded_flags = bits(plan["excluded"], count)
    unreachable_flags = bits(plan["unreachable"], count)
    for key in list(plan["pool"]) + list(plan["start_inventory"]) + [key for _, key in plan["fixed"]]:
        if key not in world.item_by_key:
            raise SlotPlanError(f"the slot plan has the item {key}, which this apworld doesn't know; "
                                "export the world data again and rebuild the apworld")
    if sum(plan["pool"].values()) != sum(1 for index in range(count) if shuffled_flags[index] and not unreachable_flags[index]):
        raise SlotPlanError("the slot plan's item pool doesn't fit its locations; export it again from the randomizer")
    return SlotPlan(
        seed=plan["seed"],
        settings_string=plan["settings_string"],
        options=plan["options"],
        shuffled=[index for index in range(count) if shuffled_flags[index] and not unreachable_flags[index]],
        excluded={index for index in range(count) if excluded_flags[index]},
        fixed=[(int(index), key) for index, key in plan["fixed"]],
        pool=dict(plan["pool"]),
        start_inventory=list(plan["start_inventory"]),
        unreachable=[index for index in range(count) if shuffled_flags[index] and unreachable_flags[index]],
        forbidden=read_forbidden(plan.get("forbidden", []), count),
    )


def read_forbidden(groups: list[dict[str, Any]], count: int) -> dict[int, frozenset[str]]:
    """The plan's "forbidden" groups as one set of refused item keys per location index."""
    forbidden: dict[int, frozenset[str]] = {}
    for group in groups:
        keys = frozenset(group["items"])
        for index, flag in enumerate(bits(group["locations"], count)):
            if flag:
                forbidden[index] = keys
    return forbidden
