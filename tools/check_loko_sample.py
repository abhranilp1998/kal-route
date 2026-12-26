#!/usr/bin/env python3
r"""Inspect one authorized Loko response on standard input without network access.

Contract: https://loko.devh.in/docs/live-train-status
Usage: python3 tools/check_loko_sample.py --train 38305 --date 2026-12-25 \
       --stop SHM --stop SRC --depart 10:35 --arrive 10:45 < response.json

Use the actual service day and scheduled times. After midnight use 24:00 or later.
Exit 0 for sample compatibility only, 1 for rejection, 2 for usage, 3 for review.
This tool never approves publication.
"""

import argparse
import json
import re
import sys
from datetime import datetime, timedelta, timezone


IST = timezone(timedelta(hours=5, minutes=30))
MAX_BYTES = 8 * 1024 * 1024


class InvalidSample(ValueError):
    """Only use fixed diagnostic text here. A response may contain private data."""


def _unique_fields(pairs):
    fields = {}
    for key, value in pairs:
        if key in fields:
            raise InvalidSample("Duplicate JSON field.")
        fields[key] = value
    return fields


def _read(stream):
    raw = stream.read(MAX_BYTES + 1)
    if len(raw) > MAX_BYTES:
        raise InvalidSample("Response exceeds 8 MiB.")
    if raw.strip().startswith(b"Have a nice day!"):
        raise InvalidSample("Loko denied access. A text denial can arrive with HTTP 200.")
    try:
        data = json.loads(raw.decode("utf-8"), object_pairs_hook=_unique_fields, parse_constant=_reject_constant)
    except InvalidSample:
        raise
    except (ValueError, RecursionError):
        raise InvalidSample("Expected one JSON response. Check for a text denial or HTML error.") from None
    if not isinstance(data, dict):
        raise InvalidSample("Expected a top-level JSON object.")
    return data


def _reject_constant(_):
    raise InvalidSample("Non-finite number in JSON.")


def _minutes(value):
    if not re.fullmatch(r"(?:[0-3][0-9]|4[0-7]):[0-5][0-9]", value):
        raise argparse.ArgumentTypeError("Use HH:MM from 00:00 to 47:59.")
    return int(value[:2]) * 60 + int(value[3:])


def _check_stops(rows, codes, midnight, depart, arrive):
    if not isinstance(rows, list) or not rows:
        raise InvalidSample("No days_schedule stop list.")
    matched = {}
    for index, row in enumerate(rows):
        if not isinstance(row, dict) or not isinstance(row.get("station_code"), str):
            raise InvalidSample("Invalid station record.")
        code = row["station_code"]
        if code not in codes or row.get("stops") is not True:
            continue
        if code in matched:
            raise InvalidSample("A requested station appears twice. Match the stop sequence manually.")
        matched[code] = (index, row)
    if len(matched) != len(codes):
        raise InvalidSample("A requested station is missing or is a pass-through.")

    previous_index, previous_time = -1, midnight
    for code in codes:
        index, row = matched[code]
        if index <= previous_index:
            raise InvalidSample("Requested stations are out of order.")
        previous_index = index
        times = {}
        for field in ("sch_arrival_tm", "sch_departure_tm"):
            value = row.get(field)
            if value is None:
                continue
            if type(value) is not int or not midnight <= value < midnight + 2 * 86400:
                raise InvalidSample("Station time must be epoch seconds for the Kolkata service day or its overnight run.")
            if value < previous_time:
                raise InvalidSample("Scheduled times run backwards.")
            previous_time = value
            times[field] = (value - midnight) // 60
        if not times:
            raise InvalidSample("No scheduled epoch time at a requested station.")
        if code == codes[0] and depart is not None and times.get("sch_departure_tm") != depart:
            raise InvalidSample("First requested stop departure differs from the timetable.")
        if code == codes[-1] and arrive is not None and times.get("sch_arrival_tm") != arrive:
            raise InvalidSample("Last requested stop arrival differs from the timetable.")


def inspect_sample(data, args, now):
    """Return compatibility notes. Never forward a provider response or build a feed."""
    if data.get("start_date") != args.date.strftime("%d-%m-%Y"):
        raise InvalidSample("Missing or mismatched train origin date.")
    echoed = data.get("train_number")
    if echoed is not None and str(echoed) != args.train:
        raise InvalidSample("Train number differs from the lookup.")
    # The published example omits the train number and includes both spellings.
    status = data.get("running_status")
    if status not in ("running", "end", "cancelled", "not_started") or data.get("running status", status) != status:
        raise InvalidSample("Missing, unrecognized or conflicting running status.")
    stamp = data.get("lastUpdateIsoDate")
    try:
        if not isinstance(stamp, str) or "T" not in stamp:
            raise ValueError
        observed = datetime.fromisoformat(stamp[:-1] + "+00:00" if stamp.endswith("Z") else stamp)
        if observed.tzinfo is None:
            raise ValueError
    except ValueError:
        raise InvalidSample("Missing or invalid lastUpdateIsoDate with time zone.") from None
    age = (now - observed).total_seconds()
    if age < -5 or age > 90:
        raise InvalidSample("Provider update is stale or more than five seconds ahead.")
    midnight = int(args.date.replace(tzinfo=IST).timestamp())
    if status == "running" and not midnight <= observed.timestamp() < midnight + 2 * 86400:
        raise InvalidSample("Active report falls outside the service day or its overnight run.")
    _check_stops(data.get("days_schedule"), args.stop, midnight, args.depart, args.arrive)
    notes = []
    if echoed is None:
        notes.append("No train number echoed. Independently confirm the request and run identity.")
    if args.depart is None and args.arrive is None:
        notes.append("Supply --depart or --arrive to compare against the local timetable.")
    if status != "running":
        notes.append("No active running train in this response.")
    elif type(data.get("delay")) is not int:
        notes.append("No integer delay in minutes. Do not infer on-time service.")
    print(f"Status {status} · source update {age:.1f}s old · {len(args.stop)} requested stops matched in order")
    return notes


def main(argv=None, stream=None, now=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--train", required=True, help="Five-digit train number including leading zeroes")
    parser.add_argument("--date", required=True, help="Departure date at the train's origin in IST, YYYY-MM-DD")
    parser.add_argument("--stop", required=True, action="append", help="Station code. Repeat in journey order.")
    parser.add_argument("--depart", type=_minutes, help="Scheduled departure at the first requested stop, HH:MM IST")
    parser.add_argument("--arrive", type=_minutes, help="Scheduled arrival at the last requested stop, HH:MM IST")
    args = parser.parse_args(argv)
    if not re.fullmatch(r"[0-9]{5}", args.train):
        parser.error("Expected a five-digit train number.")
    if not re.fullmatch(r"[0-9]{4}-[0-9]{2}-[0-9]{2}", args.date):
        parser.error("Expected a date in YYYY-MM-DD format.")
    try:
        args.date = datetime.strptime(args.date, "%Y-%m-%d")
    except ValueError:
        parser.error("Expected a valid date in YYYY-MM-DD format.")
    args.stop = [code.upper() for code in args.stop]
    if len(set(args.stop)) != len(args.stop) or not all(re.fullmatch("[A-Z0-9]{1,8}", code) for code in args.stop):
        parser.error("Use distinct station codes in travel order.")

    print("Offline sample only · Train data by Loko, https://loko.devh.in")
    try:
        data = _read(sys.stdin.buffer if stream is None else stream)
        notes = inspect_sample(data, args, now or datetime.now(timezone.utc))
    except InvalidSample as error:
        print(f"Rejected · {error}")
        return 1
    for note in notes:
        print(f"Review · {note}")
    return 3 if notes else 0


if __name__ == "__main__":
    sys.exit(main())
