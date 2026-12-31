"""Offline tests for list mutation callbacks in Replit Database."""

import json
import unittest

from replit.database.database import dumps, item_to_observed


class TestObservedList(unittest.TestCase):
    """Check that mutations still reach the original callback after repetition."""

    def test_repeat_then_append(self) -> None:
        """In-place repetition preserves the observed list, even when cleared."""
        for count in (0, 1, 2):
            with self.subTest(count=count):
                writes: list[str] = []
                items = item_to_observed(lambda value: writes.append(dumps(value)), [1])
                original = items
                items *= count
                self.assertIs(items, original)
                self.assertEqual(json.loads(writes[-1]), [1] * count)
                items.append(3)
                self.assertEqual(json.loads(writes[-1]), [1] * count + [3])

    def test_nested_repeat_then_append(self) -> None:
        """A later append still notifies the parent without reloading the record."""
        writes: list[str] = []
        record = item_to_observed(
            lambda value: writes.append(dumps(value)), {"queue": [1]}
        )
        record["queue"] *= 2
        record["queue"].append(3)
        self.assertEqual(json.loads(writes[-1]), {"queue": [1, 1, 3]})
