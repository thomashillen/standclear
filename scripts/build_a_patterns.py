"""Optional scheduled A service only. python3 scripts/build_a_patterns.py regular.zip > a.json"""
import csv
import io
import json
import re
import sys
from zipfile import ZipFile


def rows(feed, name):
    with feed.open(name + ".txt") as raw:
        yield from csv.DictReader(io.TextIOWrapper(raw, encoding="utf-8-sig", newline=""))


def seconds(value):
    if not re.fullmatch(r"[0-9]{1,2}:[0-5][0-9]:[0-5][0-9]", value):
        raise ValueError(value)
    h, m, s = map(int, value.split(":"))
    return 3600 * h + 60 * m + s  # Service-day seconds can exceed 86400.


def build(feed):
    info, = rows(feed, "feed_info")
    agency, = rows(feed, "agency")
    calendar = {r["service_id"]: r for r in rows(feed, "calendar")}
    for r in rows(feed, "calendar_dates"):
        service = calendar[r["service_id"]]
        exceptions = service.setdefault("exceptions", {})
        if r["date"] in exceptions or r["exception_type"] not in ("1", "2"):
            raise ValueError(r)
        exceptions[r["date"]] = r["exception_type"] == "1"

    stops = {r["stop_id"]: r for r in rows(feed, "stops")}
    trips = {r["trip_id"]: r for r in rows(feed, "trips") if r["route_id"] == "A"}
    if not trips:
        raise ValueError("Missing A service")
    calls = {key: [] for key in trips}
    for r in rows(feed, "stop_times"):
        if r["trip_id"] in trips:
            if any(r.get(k) not in (None, "", "0") for k in ("pickup_type", "drop_off_type")):
                raise ValueError("Unsupported boarding restriction")
            calls[r["trip_id"]].append((int(r["stop_sequence"]), r["stop_id"],
                                        seconds(r["arrival_time"]), seconds(r["departure_time"])))

    stations = {}
    patterns = {}
    for key, trip in sorted(trips.items()):
        ordered = sorted(calls[key])
        if len(ordered) < 2 or trip["service_id"] not in calendar:
            raise ValueError(key)
        direction = ordered[0][1][-1]
        last_seq = last_time = -1
        platforms = []
        times = []
        for seq, child, arrival, departure in ordered:
            parent = stops[child]["parent_station"]
            station = stops[parent]
            if (direction not in ("N", "S") or child != parent + direction
                    or station["location_type"] != "1"
                    or stops[child]["location_type"] not in ("", "0")):
                raise ValueError(child)
            if seq <= last_seq or not last_time <= arrival <= departure:
                raise ValueError((key, seq))
            last_seq, last_time = seq, departure
            stations[parent] = dict(name=station["stop_name"], lat=float(station["stop_lat"]),
                                    lng=float(station["stop_lon"]))
            platforms.append(child)
            times.append([arrival, departure])

        identity = (tuple(platforms), trip["shape_id"], trip["trip_headsign"])
        pattern = patterns.setdefault(identity, dict(platforms=platforms, direction=direction,
                                                    shape=trip["shape_id"], headsign=trip["trip_headsign"],
                                                    trips=[]))
        pattern["trips"].append(dict(id=key, service=trip["service_id"], times=times))

    return dict(version=1, route="A", timezone=agency["agency_timezone"],
                feed={k: info[k] for k in ("feed_version", "feed_start_date", "feed_end_date")},
                calendar=calendar, stations=stations, patterns=[patterns[k] for k in sorted(patterns)])


if __name__ == "__main__":
    with ZipFile(sys.argv[1]) as archive:
        print(json.dumps(build(archive), sort_keys=True, separators=(",", ":"), allow_nan=False))
