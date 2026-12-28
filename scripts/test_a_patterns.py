"""Run python3 scripts/test_a_patterns.py. Fixture is five complete trips from
https://rrgtfsfeeds.s3.amazonaws.com/gtfs_subway.zip (version in feed_info.txt).
"""
import io
import unittest
from pathlib import Path
from zipfile import ZipFile

from build_a_patterns import build


def fixture(reverse=False, replace=None):
    with ZipFile(io.BytesIO(), "w") as archive:
        for path in Path(__file__).with_name("fixtures").joinpath("a-patterns").glob("*.txt"):
            text = path.read_text()
            if path.stem == "stop_times" and reverse:
                header, *calls = text.splitlines()
                text = "\n".join([header, *reversed(calls)])
            if replace:
                text = text.replace(*replace)
            archive.writestr(path.name, text)
        return build(archive)


class Patterns(unittest.TestCase):
    def test_branches(self):
        data = fixture()
        self.assertEqual(data, fixture(reverse=True))
        self.assertEqual(data["stations"]["A65"]["name"], "Ozone Park-Lefferts Blvd")
        patterns = {p["shape"]: p["platforms"] for p in data["patterns"]}
        self.assertEqual(len(patterns), 5)
        trunk = "A02 A03 A05 A06 A07 A09 A12 A15 A24 A27 A28 A31 A32 A34 A36 A38 A40 A41 A42 A46 A48 A51 A55 A57 A59 A60 A61"
        far = " H02 H03 H04 H06 H07 H08 H09 H10 H11"
        for shape, ids in [("S58", trunk + far), ("S57", trunk + " A63 A64 A65"),
                           ("S43", "A55 A57 A59 A60 A61 A63 A64 A65")]:
            self.assertEqual(patterns[f"A..{shape}R"], [x + "S" for x in ids.split()])
        local = patterns["A..S74R"]
        self.assertEqual(len(local), 58)
        self.assertIn("A18S", local)
        self.assertEqual(local[-1], "H11S")
        for stops in patterns.values():
            self.assertFalse({"H11", "A65"} <= {s[:-1] for s in stops})

    def test_service_day(self):
        data = fixture()
        self.assertEqual(data["timezone"], "America/New_York")
        self.assertFalse(data["calendar"]["Weekday"]["exceptions"]["20261225"])
        self.assertTrue(data["calendar"]["Sunday"]["exceptions"]["20261225"])
        trip = next(p["trips"][0] for p in data["patterns"] if p["shape"] == "A..N09R")
        self.assertEqual(trip["service"], "Saturday")
        self.assertEqual(trip["times"][-1][1], 86400 + 240)

    def test_reject_wrong_parent(self):
        with self.assertRaises(ValueError):
            fixture(replace=(",,A65\n", ",,A61\n"))


if __name__ == "__main__":
    unittest.main()
