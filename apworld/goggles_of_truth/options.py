"""The player's options for Goggles of Truth in Archipelago.

The randomizer's settings stay the randomizer's: a player makes their settings in the Goggles of Truth window, and its
Archipelago tab writes them into the player settings file as the slot plan (which locations are shuffled, the item
pool, the starting items, the logic's options). So this world has one option of its own.
"""

from dataclasses import dataclass

from Options import FreeText, PerGameCommonOptions


class SlotPlan(FreeText):
    """The randomizer's plan for this player, written by the Goggles of Truth window (Archipelago tab, Export Player
    Settings). Leave it empty to play the randomizer's default settings."""

    display_name = "Slot Plan"
    default = ""


@dataclass
class GogglesOfTruthOptions(PerGameCommonOptions):
    slot_plan: SlotPlan
