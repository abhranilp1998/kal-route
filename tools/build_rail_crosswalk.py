#!/usr/bin/env python3
"""Build an offline Calcutta Transport station-code crosswalk from a GTFS ZIP and data/rail/stops.csv.

Write one JSON object to stdout only after validating both inputs. The hashes
identify the supplied files. A timetable match says nothing about live coverage.
"""

import argparse
import csv
import hashlib
import io
import json
import re
import sys
import zipfile
from collections import defaultdict
from decimal import Decimal, InvalidOperation
from pathlib import Path


REPO = "arkodeepg/calcutta-transport"
RAW = f"https://raw.githubusercontent.com/{REPO}/main"
MAX_INPUT = 8 * 1024 * 1024


def _input(path):
    with path.open("rb") as handle:
        data = handle.read(MAX_INPUT + 1)
    if not data or len(data) > MAX_INPUT:
        raise ValueError("Missing or oversized input")
    return data


def _rows(data, columns):
    reader = csv.DictReader(io.StringIO(data.decode("utf-8-sig"), newline=""), strict=True)
    fields = reader.fieldnames or []
    if len(fields) != len(set(fields)) or not set(columns.split()).issubset(fields):
        raise ValueError(f"Expected distinct CSV headers including {columns}")
    for row in reader:
        if None in row or None in row.values():
            raise ValueError("CSV row does not match its header")
        yield row


def _indexed(rows, key):
    result = {}
    for row in rows:
        value = row[key]
        if not value or value.strip() != value or value in result:
            raise ValueError(f"Missing, padded or duplicate {key}")
        result[value] = row
    return result


def _coordinates(row, prefix):
    lat, lon = Decimal(row[prefix + "lat"]), Decimal(row[prefix + "lon"])
    if not -90 <= lat <= 90 or not -180 <= lon <= 180:
        raise ValueError("Invalid station coordinates")
    return lat, lon


def _station_codes(reference, timetable, rail_ids):
    stations = _indexed(_rows(reference, "stop_id stop_name lat lon notes"), "stop_id")
    if rail_ids != set(stations) or not rail_ids.issubset(timetable):
        raise ValueError("Rail GTFS and source station IDs differ")
    codes = {}
    for stop_id, station in stations.items():
        gtfs = timetable[stop_id]
        if not station["stop_name"] or station["stop_name"] != gtfs["stop_name"]:
            raise ValueError(f"Station name mismatch for {stop_id}")
        if _coordinates(station, "") != _coordinates(gtfs, "stop_"):
            raise ValueError(f"Station coordinates differ for {stop_id}")
        note = station["notes"]
        match = re.match(r"^IR code ([A-Z0-9]{1,8})(?:;|$)", note)
        if not match or note.count("IR code ") != 1:
            raise ValueError(f"Missing or ambiguous IR code for {stop_id}")
        codes[stop_id] = match.group(1)
    if len(set(codes.values())) != len(codes):
        raise ValueError("Duplicate IR station code")
    return codes


def _rail_calls(rows, trip_ids):
    calls = defaultdict(dict)
    stops = set()
    for row in rows:
        trip = row["trip_id"]
        if trip not in trip_ids:
            continue
        station, seq = row["stop_id"], row["stop_sequence"]
        if not re.fullmatch(r"[0-9]+", seq) or int(seq) in calls[trip]:
            raise ValueError(f"Invalid or repeated stop sequence in {trip}")
        times = (row["arrival_time"], row["departure_time"])
        if row.get("timepoint", "") not in ("", "1") or any(
            not re.fullmatch(r"(?:[0-3][0-9]|4[0-7]):[0-5][0-9]:[0-5][0-9]", t) for t in times
        ):
            raise ValueError(f"Missing or estimated rail time in {trip}")
        calls[trip][int(seq)] = (station, *times)
        stops.add(station)
    for trip in trip_ids:
        sequence = calls[trip]
        if len(sequence) < 2 or len({entry[0] for entry in sequence.values()}) != len(sequence):
            raise ValueError(f"Insufficient or repeated stations in {trip}")
        previous = "00:00:00"
        for seq in sorted(sequence):
            _, arrival, departure = sequence[seq]
            if not previous <= arrival <= departure:
                raise ValueError(f"Reversed times in {trip}")
            previous = departure
    return stops, sum(map(len, calls.values()))


def build(gtfs_path, stops_path):
    gtfs, source = _input(gtfs_path), _input(stops_path)
    with zipfile.ZipFile(io.BytesIO(gtfs)) as archive:
        names = archive.namelist()

        def table(name, columns):
            path = name + ".txt"
            if names.count(path) != 1 or archive.getinfo(path).file_size > 32 * 1024 * 1024:
                raise ValueError(f"Missing, repeated or oversized {path}")
            return _rows(archive.read(path), columns)

        feeds = list(table("feed_info", "feed_version"))
        if len(feeds) != 1 or not feeds[0]["feed_version"].strip():
            raise ValueError("Expected one timetable version")
        routes = _indexed(table("routes", "route_id route_type"), "route_id")
        rail_routes = {key for key, row in routes.items() if row["route_type"] == "2"}
        trips = _indexed(table("trips", "route_id trip_id"), "trip_id")
        rail_trips = {key for key, row in trips.items() if row["route_id"] in rail_routes}
        if not rail_trips or any(not re.fullmatch(r"rail_[0-9]{5}", key) for key in rail_trips):
            raise ValueError("Expected numbered rail_##### services")
        if {trips[key]["route_id"] for key in rail_trips} != rail_routes:
            raise ValueError("Rail route without trips")
        if "frequencies.txt" in names and any(
            row["trip_id"] in rail_trips for row in table("frequencies", "trip_id")
        ):
            raise ValueError("Cannot identify a frequency-based train by number alone")
        stops, count = _rail_calls(
            table("stop_times", "trip_id stop_id stop_sequence arrival_time departure_time"), rail_trips
        )
        timetable = _indexed(table("stops", "stop_id stop_name stop_lat stop_lon"), "stop_id")
        codes = _station_codes(source, timetable, stops)
    return {
        "metadata": {
            "feed_version": feeds[0]["feed_version"],
            "gtfs_url": f"{RAW}/gtfs/calcutta-transport-gtfs.zip",
            "stops_url": f"{RAW}/data/rail/stops.csv",
            "gtfs_sha256": hashlib.sha256(gtfs).hexdigest(),
            "stops_sha256": hashlib.sha256(source).hexdigest(),
            "attribution": "Calcutta Transport contributors and © OpenStreetMap contributors",
            "credits_url": f"https://github.com/{REPO}/blob/main/CREDITS.md",
            "license": "ODbL 1.0",
            "license_url": "https://opendatacommons.org/licenses/odbl/1-0/",
        },
        "summary": {
            "rail_routes": len(rail_routes),
            "exact_rail_trips": len(rail_trips),
            "rail_stops": len(codes),
            "rail_stop_times": count,
        },
        "station_codes": codes,
    }


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gtfs", type=Path, required=True, help="Calcutta Transport GTFS ZIP")
    parser.add_argument("--stops", type=Path, required=True, help="Corresponding data/rail/stops.csv")
    args = parser.parse_args(argv)
    try:
        result = build(args.gtfs, args.stops)
    except (OSError, ValueError, csv.Error, InvalidOperation, zipfile.BadZipFile, RuntimeError) as error:
        print(f"Crosswalk rejected · {error}", file=sys.stderr)
        return 1
    print(json.dumps(result, ensure_ascii=False, sort_keys=True, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
