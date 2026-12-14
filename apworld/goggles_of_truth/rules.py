"""The randomizer's logic, evaluated from the world data's rule trees.

The rules are written in C3 (src/logic/logic.c3, mirrored as data by src/archipelago/rules.c3); this module has none
of its own. A rule is true / false or one object (the format is at the top of src/archipelago/world_data.c3):
  {"all": [...]}, {"any": [...]}, {"not": r}, {"if": r, "then": r, "else": r},
  {"has": key, "count": n | "count_option": o}, {"sum": [keys], "count": n},
  {"owned": [keys], "count": n | "count_option": o}, {"option": o, "index"?: i}, {"option_is": o, "value": v},
  {"rule": name}.
Items are counted by item key through a `count(key) -> int` function, so the evaluator works with Archipelago's
CollectionState (see __init__.py) and with the plain counts of the tests alike. No Archipelago import here.
"""

from __future__ import annotations

from typing import Any, Callable

Count = Callable[[str], int]


class RuleEvaluator:
    """Evaluates rules with one player's options (the slot plan's) over the named rules of the world data."""

    def __init__(self, named_rules: dict[str, Any], options: dict[str, Any]) -> None:
        self.named_rules = named_rules
        self.options = options

    def _number(self, rule: dict[str, Any]) -> int:
        if "count_option" in rule:
            return int(self.options[rule["count_option"]])
        return int(rule["count"])

    def _option(self, rule: dict[str, Any]) -> bool:
        value = self.options[rule["option"]]
        if "index" in rule:
            return bool(value[rule["index"]])
        return bool(value)

    def evaluate(self, rule: Any, count: Count, memo: dict[str, bool] | None = None) -> bool:
        """`rule`'s value with the items `count` gives. `memo` keeps the named rules' values for one item set."""
        if memo is None:
            memo = {}
        return self._evaluate(rule, count, memo)

    def _evaluate(self, rule: Any, count: Count, memo: dict[str, bool]) -> bool:
        if rule is True or rule is False:
            return rule
        if "all" in rule:
            return all(self._evaluate(part, count, memo) for part in rule["all"])
        if "any" in rule:
            return any(self._evaluate(part, count, memo) for part in rule["any"])
        if "not" in rule:
            return not self._evaluate(rule["not"], count, memo)
        if "if" in rule:
            branch = rule["then"] if self._evaluate(rule["if"], count, memo) else rule["else"]
            return self._evaluate(branch, count, memo)
        if "has" in rule:
            return count(rule["has"]) >= self._number(rule)
        if "sum" in rule:
            return sum(count(key) for key in rule["sum"]) >= self._number(rule)
        if "owned" in rule:
            return sum(1 for key in rule["owned"] if count(key) >= 1) >= self._number(rule)
        if "option" in rule:
            return self._option(rule)
        if "option_is" in rule:
            return self.options[rule["option_is"]] == rule["value"]
        if "rule" in rule:
            name = rule["rule"]
            if name not in memo:
                # as the C3 logic's cache: a rule that reaches itself reads false while it is worked out
                memo[name] = False
                memo[name] = self._evaluate(self.named_rules[name], count, memo)
            return memo[name]
        raise ValueError(f"a rule this apworld doesn't know: {rule}")
