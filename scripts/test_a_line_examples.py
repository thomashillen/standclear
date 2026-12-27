import json
import unittest
from pathlib import Path

from a_line_examples import examples


class ALineExamplesTests(unittest.TestCase):
    def test_bundled_directions(self):
        root = Path(__file__).resolve().parents[1]
        guide = json.loads((root / "ios/StandClear/Assets.xcassets/AScheduledStops.dataset/examples.json").read_text())
        self.assertEqual((guide["version"], guide["date"]), (1, "20261226"))
        rows = guide["examples"]
        self.assertEqual(len({row["id"] for row in rows}), 8)
        for row, (kind, start, end, _, count) in zip(rows, examples, strict=True):
            stops = row["stops"]
            self.assertEqual((row["kind"], stops[0], stops[-1], len(stops)), (kind, start, end, count))
            self.assertEqual(len(set(stops)), count)
            self.assertTrue(all(guide["names"][stop] for stop in stops))
            self.assertIn("A61", stops)
            if "A65" in stops:
                branch = ["A61", "A63", "A64", "A65"]
                self.assertEqual(stops[-4:] if end == "A65" else stops[:4][::-1], branch)
                self.assertNotIn("H11", stops)
            else:
                self.assertTrue(set(stops).isdisjoint({"A63", "A64", "A65"}))
