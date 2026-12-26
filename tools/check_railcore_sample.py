#!/usr/bin/env python3
r"""Check a single authorized RailCore station board against local Calcutta Transport GTFS.

Contract: https://railcore.tech/docs/api/live-station-board
Usage: python3 tools/check_railcore_sample.py --gtfs timetable.zip --train 34137 \
       --date 2026-12-25 --station SDAH < board.json

Use the train's date at origin in India. Exit 0 means sample compatibility only,
1 rejection, 2 invalid arguments and 3 cancellation or other status for review.
This offline diagnostic never approves publication.
"""
import argparse
import csv
import hashlib
import io
import json
import re
import sys
import zipfile
import zlib
from datetime import date, datetime, time, timedelta, timezone
from pathlib import Path

if __package__:
    from . import build_rail_crosswalk as crosswalk
else:
    import build_rail_crosswalk as crosswalk


IST = timezone(timedelta(hours=5, minutes=30))
MAPPING = Path(__file__).resolve().parents[1] / "research/kolkata/rail-stations.json"
WEEK = "monday tuesday wednesday thursday friday saturday sunday".split()


class Rejected(ValueError):
    """All messages must be fixed text. Never print response contents."""


def _object(pairs):
    fields = {}
    for key, value in pairs:
        if key in fields:
            raise Rejected("Duplicate JSON field.")
        fields[key] = value
    return fields


def _nonfinite(_):
    raise Rejected("Non-finite JSON value.")


def _json(raw):
    if not raw or len(raw) > crosswalk.MAX_INPUT:
        raise Rejected("Empty input or size above 8 MiB.")
    obj = json.loads(raw.decode("utf-8-sig"), object_pairs_hook=_object, parse_constant=_nonfinite)
    if not isinstance(obj, dict):
        raise Rejected("Expected a single JSON object.")
    return obj


def _timestamp(value):
    if not isinstance(value, str) or not re.fullmatch(
        r"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-5][0-9]:[0-5][0-9](?:\.[0-9]{1,6})?(?:Z|[+-][0-9]{2}:[0-5][0-9])",
        value,
    ):
        raise Rejected("Missing or invalid timestamp with time zone.")
    return datetime.fromisoformat(value.replace("Z", "+00:00")).astimezone(IST)


def _service_time(day, value):
    if not re.fullmatch(r"(?:[0-3][0-9]|4[0-7]):[0-5][0-9]:[0-5][0-9]", value):
        raise Rejected("Missing or invalid GTFS stop time.")
    hours, minutes, seconds = map(int, value.split(":"))
    return datetime.combine(day, time.min, IST) + timedelta(hours=hours, minutes=minutes, seconds=seconds)


def _runs(table, service, day):
    ymd = day.strftime("%Y%m%d")
    exceptions = [r["exception_type"] for r in table("calendar_dates", "service_id date exception_type", True)
                  if r["service_id"] == service and r["date"] == ymd]
    if exceptions:
        return exceptions == ["1"]
    regular = [r for r in table("calendar", "service_id start_date end_date " + " ".join(WEEK), True)
               if r["service_id"] == service]
    return (len(regular) == 1 and regular[0]["start_date"] <= ymd <= regular[0]["end_date"]
            and regular[0][WEEK[day.weekday()]] == "1")


def _itinerary(args):
    gtfs = crosswalk._input(args.gtfs)
    mapping = _json(crosswalk._input(args.mapping))
    meta, codes = mapping.get("metadata"), mapping.get("station_codes")
    if not isinstance(meta, dict) or meta.get("gtfs_sha256") != hashlib.sha256(gtfs).hexdigest():
        raise Rejected("Station mapping does not match the GTFS archive.")
    if (not isinstance(codes, dict) or not codes or
            any(not isinstance(c, str) or not re.fullmatch("[A-Z0-9]{1,8}", c) for c in codes.values()) or
            len(set(codes.values())) != len(codes)):
        raise Rejected("Station coding is missing or ambiguous.")

    with zipfile.ZipFile(io.BytesIO(gtfs)) as archive:
        names = archive.namelist()

        def table(name, columns, optional=False):
            filename = name + ".txt"
            if optional and filename not in names:
                return ()
            if names.count(filename) != 1 or archive.getinfo(filename).file_size > 32 * 1024 * 1024:
                raise Rejected("Missing, ambiguous or oversized GTFS table.")
            return crosswalk._rows(archive.read(filename), columns)

        feeds = list(table("feed_info", "feed_version feed_start_date feed_end_date"))
        day = args.date.strftime("%Y%m%d")
        if (len(feeds) != 1 or not feeds[0]["feed_version"] or feeds[0]["feed_version"] != meta.get("feed_version")
                or not feeds[0]["feed_start_date"] <= day <= feeds[0]["feed_end_date"]):
            raise Rejected("Timetable version or service date outside coverage.")
        trip = "rail_" + args.train
        matches = [r for r in table("trips", "trip_id route_id service_id") if r["trip_id"] == trip]
        if len(matches) != 1:
            raise Rejected("Train missing or repeated in the timetable.")
        route = matches[0]["route_id"]
        if ([r["route_type"] for r in table("routes", "route_id route_type") if r["route_id"] == route] != ["2"]
                or any(r["trip_id"] == trip for r in table("frequencies", "trip_id", True))):
            raise Rejected("Expected one exact suburban rail service.")
        if not _runs(table, matches[0]["service_id"], args.date):
            raise Rejected("Train does not run on that Kolkata service date.")
        calls = {}
        for row in table("stop_times", "trip_id stop_id stop_sequence arrival_time departure_time"):
            if row["trip_id"] != trip:
                continue
            seq = row["stop_sequence"]
            if (not re.fullmatch("[0-9]+", seq) or int(seq) in calls or row["stop_id"] not in codes
                    or row.get("timepoint", "") not in ("", "1")):
                raise Rejected("Unmapped, repeated or estimated stop in GTFS.")
            calls[int(seq)] = (codes[row["stop_id"]], _service_time(args.date, row["arrival_time"]),
                               _service_time(args.date, row["departure_time"]))
    stops = [calls[k] for k in sorted(calls)]
    stations = [s[0] for s in stops]
    if len(stations) < 2 or args.station not in stations or len(set(stations)) != len(stations):
        raise Rejected("Missing or ambiguous station on this train.")
    times = [t for _, arrival, departure in stops for t in (arrival, departure)]
    if times != sorted(times) or stops[0][2].date() != args.date:
        raise Rejected("Invalid timetable sequence or origin day.")
    return stops


def inspect_sample(board, args, now):
    data = board.get("data")
    if board.get("success") is not True or not isinstance(data, dict) or data.get("station_code") != args.station:
        raise Rejected("Unsuccessful response or different board station.")
    rows = data.get("trains")
    if not isinstance(rows, list) or any(
        not isinstance(r, dict) or not isinstance(r.get("train_number"), str)
        or not isinstance(r.get("start_date"), str) for r in rows
    ):
        raise Rejected("Invalid station board rows.")
    candidates = [r for r in rows if r.get("train_number") == args.train and r.get("start_date") == args.date.isoformat()]
    if len(candidates) != 1:
        raise Rejected("Missing or ambiguous train number and origin date.")
    row = candidates[0]
    stops = _itinerary(args)
    first, last = stops[0][0], stops[-1][0]
    if (row.get("source_station_code"), row.get("destination_station_code")) != (first, last):
        raise Rejected("Train termini differ from the timetable.")
    role = "ORIGIN" if args.station == first else "DESTINATION" if args.station == last else "INTERMEDIATE"
    if row.get("stop_type") != role:
        raise Rejected("Station role differs from the timetable.")
    _, arrival, departure = next(stop for stop in stops if stop[0] == args.station)
    event = "arrival" if role == "DESTINATION" else "departure"
    scheduled = arrival if event == "arrival" else departure
    if _timestamp(row.get("scheduled_" + event)) != scheduled:
        raise Rejected("Scheduled station time differs from GTFS.")
    if role == "INTERMEDIATE" and "scheduled_arrival" in row and _timestamp(row["scheduled_arrival"]) != arrival:
        raise Rejected("Scheduled intermediate arrival differs from GTFS.")

    if row.get("timing_basis") != "live":
        raise Rejected("No live timing basis. A scheduled zero delay is insufficient.")
    reported = _timestamp(row.get("last_reported_at"))
    if not -5 <= (now - reported).total_seconds() <= 90:
        raise Rejected("Source report is stale or ahead of the clock.")
    if not args.date <= reported.date() <= args.date + timedelta(days=1):
        raise Rejected("Report outside the origin day or overnight service.")

    status, cancel = row.get("status"), row.get("cancellation")
    if not isinstance(cancel, dict) or cancel.get("status") not in ("NOT_CANCELLED", "PARTIALLY_CANCELLED", "CANCELLED"):
        raise Rejected("Missing or invalid cancellation information.")
    full = cancel["status"] == "CANCELLED"
    if cancel.get("fully_cancelled") is not full or (status == "CANCELLED") != full:
        raise Rejected("Conflicting cancellation indicators.")
    if full:
        return "Full cancellation. No active prediction."
    if cancel["status"] == "PARTIALLY_CANCELLED":
        return "Partial cancellation. Verify the affected section."
    if status in ("NOT_STARTED", "ARRIVED", "DEPARTED", "DIVERTED", "UNKNOWN"):
        return "No confirmed active approach. Check service state."
    if status not in ("ON_ROUTE", "AT_STATION", "SEVERELY_DELAYED"):
        raise Rejected("Missing or unknown train status.")
    expected = _timestamp(row.get("estimated_" + event))
    delay = row.get(event + "_delay_minutes")
    moved = row.get("rescheduled_minutes", 0)
    if type(delay) is not int or type(moved) is not int or moved < 0:
        raise Rejected("Missing or invalid live delay.")
    if abs((expected - scheduled).total_seconds() - (moved + delay) * 60) >= 60:
        raise Rejected("Delay and estimated time disagree.")
    return None


def main(argv=None, stream=None, now=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--gtfs", type=Path, required=True)
    parser.add_argument("--mapping", type=Path, default=MAPPING)
    parser.add_argument("--train", required=True, help="Five-digit number, retaining leading zeroes")
    parser.add_argument("--date", type=date.fromisoformat, required=True, help="Origin date in IST, YYYY-MM-DD")
    parser.add_argument("--station", required=True, type=str.upper, help="Station code for the supplied board")
    args = parser.parse_args(argv)
    if not re.fullmatch("[0-9]{5}", args.train) or not re.fullmatch("[A-Z0-9]{1,6}", args.station):
        parser.error("Expected a five-digit train number and a station code.")
    print("Offline RailCore diagnostic only · Publication remains on hold.")
    try:
        response = _json((stream or sys.stdin.buffer).read(crosswalk.MAX_INPUT + 1))
        note = inspect_sample(response, args, now or datetime.now(timezone.utc))
    except Rejected as error:
        print(f"Rejected · {error}")
        return 1
    except (ValueError, OverflowError, RecursionError, OSError, RuntimeError, csv.Error, zipfile.BadZipFile, zlib.error):
        print("Rejected · Cannot read the response, timetable or station mapping.")
        return 1
    if note:
        print(f"Review · {note}")
        return 3
    print("Compatible sample · One matching run with a fresh source report and consistent live timing.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
