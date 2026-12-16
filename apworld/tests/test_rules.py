"""Tests of the apworld's data and rule reading, without Archipelago.

The cross-check needs build/archipelago/world_data.json and rule_cases.json, which the C3 tests write
(test/archipelago/world_data_test.c3: `c3c test`): random item sets and options, each with logic.c3's answer for every
location. The Python evaluator must give the same answers. Run from the repository root:
    python apworld/tests/test_rules.py
"""

from __future__ import annotations

import base64
import json
import pathlib
import sys
import unittest

import importlib.util

PACKAGE = pathlib.Path(__file__).resolve().parents[1] / "goggles_of_truth"


def load_module(name: str):
    """A module of the apworld by its file: the package's __init__ imports Archipelago, these two don't."""
    spec = importlib.util.spec_from_file_location(f"goggles_of_truth_{name}", PACKAGE / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


data = load_module("data")
rules = load_module("rules")
SlotPlanError, WorldData, bits, read_slot_plan = data.SlotPlanError, data.WorldData, data.bits, data.read_slot_plan
RuleEvaluator = rules.RuleEvaluator

BUILD = pathlib.Path(__file__).resolve().parents[2] / "build" / "archipelago"


def load_build_file(name: str):
    path = BUILD / name
    if not path.exists():
        raise unittest.SkipTest(f"{path} is missing: run the C3 tests (c3c test) first")
    return json.loads(path.read_text(encoding="utf-8"))


class SmallRules(unittest.TestCase):
    def test_each_rule_kind(self):
        options = {"open_forest": "closed", "bridge_tokens": 3, "key_ring": [True, False], "start_adult": False}
        named = {"adult": {"any": [{"option": "start_adult"}, {"has": "Hookshot", "count": 2}]}}
        evaluator = RuleEvaluator(named, options)
        counts = {"Hookshot": 2, "Token_Gold": 3, "Medal_Fire": 1}
        count = lambda key: counts.get(key, 0)  # noqa: E731
        self.assertTrue(evaluator.evaluate(True, count))
        self.assertTrue(evaluator.evaluate({"rule": "adult"}, count))
        self.assertTrue(evaluator.evaluate({"has": "Token_Gold", "count_option": "bridge_tokens"}, count))
        self.assertTrue(evaluator.evaluate({"sum": ["Hookshot", "Longshot"], "count": 2}, count))
        self.assertFalse(evaluator.evaluate({"owned": ["Medal_Fire", "Medal_Water"], "count": 2}, count))
        self.assertTrue(evaluator.evaluate({"option": "key_ring", "index": 0}, count))
        self.assertFalse(evaluator.evaluate({"not": {"option_is": "open_forest", "value": "closed"}}, count))
        self.assertTrue(evaluator.evaluate({"if": {"option": "start_adult"}, "then": False, "else": True}, count))

    def test_bits_from_the_lowest(self):
        text = base64.b64encode(bytes([0b0000_1001, 0b0000_0010])).decode()
        self.assertEqual(bits(text, 10), [True, False, False, True, False, False, False, False, False, True])


class TheGamesData(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.world = WorldData(load_build_file("world_data.json"))

    def test_the_python_rules_give_the_logics_answers(self):
        cases = load_build_file("rule_cases.json")
        self.assertGreater(len(cases), 0)
        for case_index, case in enumerate(cases):
            evaluator = RuleEvaluator(self.world.rules, case["options"])
            counts = case["counts"]
            count = lambda key: counts.get(key, 0)  # noqa: E731
            expected = bits(case["reachable"], len(self.world.locations))
            memo: dict[str, bool] = {}
            for index, location in enumerate(self.world.locations):
                self.assertEqual(evaluator.evaluate(location["rule"], count, memo), expected[index],
                                 f"{location['name']} (case {case_index})")

    def test_the_default_plan_fits_archipelago(self):
        plan = read_slot_plan(self.world, None)
        # one item per location
        self.assertEqual(sum(plan.pool.values()), len(plan.shuffled))
        names = [location["name"] for location in self.world.locations]
        self.assertEqual(len(names), len(set(names)), "location names must differ")
        item_names = [item["name"] for item in self.world.items]
        self.assertEqual(len(item_names), len(set(item_names)), "item names must differ")
        self.assertIn("derived.win", self.world.rules)

    def test_a_plan_from_another_scan_is_refused(self):
        plan = dict(self.world.raw["default_plan"])
        plan["locations_hash"] = "0" * 16
        with self.assertRaises(SlotPlanError):
            read_slot_plan(self.world, json.dumps(plan))


if __name__ == "__main__":
    unittest.main()
