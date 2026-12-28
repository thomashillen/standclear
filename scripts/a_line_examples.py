"""Project verified Saturday trips for the bundled A line guide. Read build_a_patterns.py JSON on stdin."""
import json
import sys

# Each direction is a separate actual trip. Fail closed when the schedule changes.
examples = [
    ("Daytime", "A02", "A65", 44370, 30),
    ("Daytime", "A02", "H11", 43770, 36),
    ("Daytime", "A65", "A02", 43350, 30),
    ("Daytime", "H11", "A02", 43860, 37),
    ("Overnight local", "A02", "H11", 4170, 58),
    ("Overnight local", "H11", "A02", 8520, 59),
    ("Overnight shuttle", "A55", "A65", 4380, 8),
    ("Overnight shuttle", "A65", "A55", 4800, 8),
]


def project(data):
    date = "20261226"
    version = "20261028-fall-2026-pick-with-long-term-supplements"
    service = data["calendar"]["Saturday"]
    if not (data["version"] == 1 and data["route"] == "A"
            and data["timezone"] == "America/New_York" and data["feed"]["feed_version"] == version
            and service["start_date"] <= date <= service["end_date"]
            and service["exceptions"].get(date, service["saturday"] == "1")):
        raise ValueError("Revalidate sample service date and feed")
    rows = []
    names = {}
    for kind, start, end, time, count in examples:
        [(pattern, trip)] = [(p, t) for p in data["patterns"] for t in p["trips"]
                             if t["service"] == "Saturday" and t["times"][0][1] == time
                             and p["platforms"][0][:-1] == start and p["platforms"][-1][:-1] == end]
        ids = [s[:-1] for s in pattern["platforms"]]
        if len(set(ids)) != count or len(ids) != count:
            raise ValueError(trip["id"])
        names.update({s: data["stations"][s]["name"] for s in ids})
        rows.append(dict(kind=kind, stops=ids, id=trip["id"]))
    return dict(version=1, date=date, feed=version, names=names, examples=rows)


if __name__ == "__main__":
    print(json.dumps(project(json.load(sys.stdin)), sort_keys=True, indent=2))
