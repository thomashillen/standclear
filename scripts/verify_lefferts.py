"""Verify the direct pilot against extracted MTA gtfs_subway.zip (pass its directory)."""
import json
import re
import sys
from pathlib import Path

from build_a_patterns import build


class DirectoryFeed:
    def open(self, name):
        return (Path(sys.argv[1]) / name).open("rb")


data = build(DirectoryFeed())
assert data["feed"] == dict(feed_version="20261028-fall-2026-pick-with-long-term-supplements",
                            feed_start_date="20261101", feed_end_date="20270515")
assert data["timezone"] == "America/New_York"
root = Path(__file__).resolve().parents[1]
source = (root / "ios/StandClear/TripPlanner.swift").read_text()
catalog = json.loads((root / "public/gtfsData.json").read_text())["stationCatalog"]
assert catalog["feedVersion"] == data["feed"]["feed_version"]
days = {s["id"]: s["routeDays"].get("A") for s in catalog["stations"]}
for day in ("monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"):
    assert any(c[day] == "1" and c["start_date"] == "20261101" and c["end_date"] == "20270515"
               for c in data["calendar"].values())
assert data["calendar"]["Weekday"]["monday"] == "1"
assert not any("20261228" in c.get("exceptions", {}) for c in data["calendar"].values())
for shape, suffix, terminal in [("A..S57R", "S", "A65"), ("A..N54R", "N", "A02"),
                                ("A..S58R", "S", "H11"), ("A..N55R", "N", "A02")]:
    pattern, = [p for p in data["patterns"] if p["shape"] == shape]
    ids = [s[:-1] for s in pattern["platforms"]]
    assert pattern["direction"] == suffix and ids[-1] == terminal
    assert {t["service"] for t in pattern["trips"]} == {"Weekday", "Saturday", "Sunday"}
    assert len(ids) == len(set(ids))
    if "A65" in ids:
        assert all(days.get(s) == 127 for s in ids)
        assert not any(s.startswith("H") for s in ids)
        assert pattern["headsign"] == data["stations"][terminal]["name"]
        match = re.search(re.escape(shape) + r'", "([^"]+)", "([^"]+)"', source)
        assert match and match[1] == pattern["headsign"] and match[2].split() == ids
    else:
        assert "H03" in ids and "H11" in ids and "A65" not in ids
        assert ("H01" in ids) == (suffix == "N")
    print(shape, len(ids), len(pattern["trips"]), pattern["headsign"])
