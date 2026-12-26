#!/usr/bin/env python3
"""Audit a reviewed local timetable and print a dated Markdown field checklist.

No timetable, provider, user or location requests. Times are in Kolkata.
"""
import argparse
import csv
import hashlib
import io
import re
import sys
import zipfile
import zlib
from collections import Counter, defaultdict
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from pathlib import Path

if __package__:
    from . import build_rail_crosswalk as crosswalk, check_railcore_sample as rail
else:
    import build_rail_crosswalk as crosswalk
    import check_railcore_sample as rail


MAPPING = Path(__file__).resolve().parents[1] / "app/assets/rail-stations.json"


@dataclass(frozen=True)
class Run:
    number: str
    day: date
    direction: str
    calls: tuple[tuple[str, datetime, datetime], ...]

    @property
    def start(self):
        return self.calls[0][2]

    @property
    def end(self):
        return self.calls[-1][1]

    @property
    def boundary_dwell(self):
        return self.calls[0][1] < self.start or self.calls[-1][2] > self.end

    def spans(self, at):
        return self.start <= at < self.end


def load(gtfs, mapping, at):
    """Index ordered calls once. Keep the previous service day at midnight."""
    raw = crosswalk._input(gtfs)
    manifest = rail._json(crosswalk._input(mapping))
    meta = manifest["metadata"]
    codes = manifest["station_codes"]
    if meta["gtfs_sha256"] != hashlib.sha256(raw).hexdigest():
        raise ValueError("Timetable differs from the reviewed ZIP")
    if (not codes or len(set(codes.values())) != len(codes) or
            any(not re.fullmatch("[A-Z0-9]{1,8}", code) for code in codes.values())):
        raise ValueError("Invalid or ambiguous station code")
    day = at.date()
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        names = archive.namelist()

        def table(name, columns, optional=False):
            entry = name + ".txt"
            if optional and entry not in names:
                return ()
            if names.count(entry) != 1 or archive.getinfo(entry).file_size > 32 * 1024 * 1024:
                raise ValueError("Missing, repeated or oversized " + entry)
            return crosswalk._rows(archive.read(entry), columns)

        feeds = list(table("feed_info", "feed_version feed_start_date feed_end_date"))
        if len(feeds) != 1 or not meta["feed_version"] or feeds[0]["feed_version"] != meta["feed_version"]:
            raise ValueError("Timetable version changed")
        feed = feeds[0]
        if not feed["feed_start_date"] <= day.strftime("%Y%m%d") <= feed["feed_end_date"]:
            raise ValueError("Outside timetable coverage")
        routes = crosswalk._indexed(table("routes", "route_id route_type route_long_name"), "route_id")
        corridors = {k: v["route_long_name"] for k, v in routes.items() if v["route_type"] == "2"}
        trips = crosswalk._indexed(table("trips", "trip_id route_id direction_id service_id"), "trip_id")
        trips = {k: v for k, v in trips.items() if v["route_id"] in corridors}
        if not trips or {t["route_id"] for t in trips.values()} != set(corridors):
            raise ValueError("Rail corridor without train records")
        if any(not re.fullmatch("rail_[0-9]{5}", k) or v["direction_id"] not in ("0", "1")
               for k, v in trips.items()):
            raise ValueError("Invalid train number or direction")
        if any(r["trip_id"] in trips for r in table("frequencies", "trip_id", True)):
            raise ValueError("Frequency service has no exact identity")
        times = [r for r in table("stop_times", "trip_id stop_id stop_sequence arrival_time departure_time")
                 if r["trip_id"] in trips]
        stations, count = crosswalk._rail_calls(times, trips)
        if stations != set(codes):
            raise ValueError("Rail station IDs differ from the crosswalk")
        if manifest["summary"] != dict(rail_stops=len(stations), rail_stop_times=count,
                                       rail_routes=len(corridors), exact_rail_trips=len(trips)):
            raise ValueError("Timetable counts differ from the crosswalk")
        services = {t["service_id"] for t in trips.values()}
        calendars = crosswalk._indexed(table("calendar", "service_id", True), "service_id")
        exceptions = list(table("calendar_dates", "service_id date exception_type", True))
        event_keys = {(row["service_id"], row["date"]) for row in exceptions}
        if len(event_keys) != len(exceptions) or any(row["exception_type"] not in ("1", "2") for row in exceptions):
            raise ValueError("Ambiguous calendar exception")
        if not services <= set(calendars) | {row["service_id"] for row in exceptions}:
            raise ValueError("Unknown service calendar")
        days = [day]
        if (day - timedelta(days=1)).strftime("%Y%m%d") >= feed["feed_start_date"]:
            days.append(day - timedelta(days=1))
        active = {(service, d) for service in services for d in days if rail._runs(table, service, d)}

    raw_calls = defaultdict(list)
    for row in times:
        raw_calls[row["trip_id"]].append((int(row["stop_sequence"]), codes[row["stop_id"]],
                                           row["arrival_time"], row["departure_time"]))
    runs = defaultdict(list)
    for key, trip in trips.items():
        rows = sorted(raw_calls[key])
        for d in days:
            if (trip["service_id"], d) not in active or (d != day and rows[-1][2] < "24:00:00"):
                continue
            calls = tuple((code, rail._service_time(d, arr), rail._service_time(d, dep))
                          for _, code, arr, dep in rows)
            run = Run(key[5:], d, trip["direction_id"], calls)
            if run.start.date() != d or run.end <= run.start:
                raise ValueError("Invalid origin day or elapsed time")
            if d == day or run.spans(at):
                runs[trip["route_id"]].append(run)
    return meta["feed_version"], corridors, runs


def select(options, at):
    """Prefer an in-window run, then a later start, otherwise a past run."""
    def rank(run):
        if run.spans(at):
            return 0, run.boundary_dwell, abs((run.end - at) - (at - run.start)), run.number
        if run.start > at:
            return 1, run.start - at, run.number
        return 2, at - run.end, run.number
    return min(options, key=rank, default=None)


def verify(run, gtfs, mapping):
    """Exercise the separate one-train resolver for the entire ordered run."""
    args = argparse.Namespace(gtfs=gtfs, mapping=mapping, date=run.day, train=run.number,
                              station=run.calls[0][0])
    if tuple(rail._itinerary(args)) != run.calls:
        raise ValueError("Run and station lookup disagree")


def describe(run, at):
    if run is None:
        return "—"
    phase = "Window" if run.spans(at) else "Later" if run.start > at else "Past"

    def clock(value):
        offset = (value.date() - at.date()).days
        return value.strftime("%H:%M") + (f" ({offset:+d})" if offset else "")

    return (f"{phase} · {run.number}{'†' if run.boundary_dwell else ''} · "
            f"{run.calls[0][0]} {clock(run.start)} → {run.calls[-1][0]} {clock(run.end)}")


def report(gtfs, at, mapping=MAPPING):
    if at.tzinfo is None:
        raise ValueError("Supply an instant with time zone")
    at = at.astimezone(rail.IST)
    version, names, grouped = load(gtfs, mapping, at)
    rows = []
    total = 0
    covered = 0
    active = []
    current = []
    for key, name in names.items():
        services = grouped[key]
        today = [r for r in services if r.day == at.date()]
        covered += bool(today)
        current.extend(today)
        windows = sum(r.spans(at) for r in services)
        active.append(windows)
        examples = []
        for direction in ("0", "1"):
            sample = select((r for r in services if r.direction == direction), at)
            if sample:
                verify(sample, gtfs, mapping)
                total += 1
            examples.append(describe(sample, at))
        rows.append(f"| {name} | {len(today)} | {windows} | {examples[0]} | {examples[1]} |")
    ties = Counter()
    signatures = defaultdict(list)
    for run in current:
        for a, b in zip(run.calls, run.calls[1:]):
            if a[2] == b[1]:
                ties[run.number] += 1
        signatures[run.calls].append(run.number)
    duplicate = [" / ".join(sorted(numbers)) for numbers in signatures.values() if len(numbers) > 1]
    return "\n".join([
        f"# Kolkata suburban rail checklist · {at:%d %B %Y, %H:%M} IST",
        "",
        "**Release on hold.** This offline timetable exercise made zero train-status requests. "
        "A scheduled window cannot establish movement, punctuality, cancellations or platforms.",
        "",
        f"Version {version} contains {len(current):,} trains scheduled to start on this date across "
        f"{covered} of {len(names)} rail corridors. "
        f"{sum(active)} scheduled journeys span the snapshot across {sum(n > 0 for n in active)} corridors. "
        f"The single-train resolver matched all ordered stops and times for {total} selected runs.",
        "",
        "## Which trains to check",
        "",
        "**Window** means the snapshot falls between scheduled departure (inclusive) and arrival (exclusive). "
        "**Later** and **Past** refer to other scheduled runs that day. A dash indicates no candidate in "
        "that direction. Direction IDs come from the timetable. When several trips overlap, the checklist "
        "favors runs without endpoint dwell and then trips near their midpoint. Times are IST. "
        "A day offset is relative to the snapshot. Use the train’s start date for enquiries.",
        "",
        "| Timetable corridor | Day starts | In window | Direction 0 | Direction 1 |",
        "|---|---:|---:|---|---|",
        *rows,
        "",
        "## Matching cautions",
        "",
        f"- † An endpoint has a dwell interval on {sum(r.boundary_dwell for r in current)} records. "
        "Some runs extend beyond the mapped area. The Kharagpur corridor is explicitly clipped. "
        "Check actual termini and the train’s original start date before accepting a provider match.",
        f"- {sum(r.end.date() > r.day for r in current)} scheduled arrivals fall on the following day. "
        "Earlier departures continuing past midnight count in the snapshot only while their window spans it.",
        f"- {sum(ties.values())} adjacent station pairs across {len(ties)} trains have identical departure "
        "and arrival minutes. Do not assign instant travel or a stop prediction to these pairs.",
        f"- {len(duplicate)} groups of trains share identical ordered station times"
        f"{' (' + ', '.join(sorted(duplicate)) + ')' if duplicate else ''}. Keep the exact five-digit train number.",
        "- For a passenger check, compare the same stop and event, service date, listed platform and update time "
        "on [Indian Railways NTES](https://enquiry.indianrail.gov.in/mntes/) and the selected source. "
        "Keep these [field observations](live-check-2026-12-25.md) separate from scheduled coverage.",
        "",
        "## Reproduce offline",
        "",
        "From the project root, use the ZIP matching the digest in the "
        "[app station map](../../app/assets/rail-stations.json). Omit the timestamp to inspect the current minute.",
        "",
        "```sh",
        f"python3 -B tools/check_local_corridors.py --gtfs /tmp/kal-gtfs.zip --at {at:%Y-%m-%dT%H:%M}",
        "python3 -B -m unittest tools.test_check_local_corridors",
        "```",
        "",
        "Timetable from [Calcutta Transport](https://github.com/arkodeepg/calcutta-transport). "
        "Calcutta Transport contributors and © OpenStreetMap contributors, "
        "[ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/).",
    ])


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gtfs", required=True, type=Path, help="Local Calcutta Transport GTFS ZIP")
    parser.add_argument("--at", help="Kolkata local time YYYY-MM-DDTHH:MM, defaults to this minute")
    args = parser.parse_args(argv)
    try:
        at = datetime.now(rail.IST).replace(second=0, microsecond=0)
        if args.at is not None:
            at = datetime.strptime(args.at, "%Y-%m-%dT%H:%M").replace(tzinfo=rail.IST)
        result = report(args.gtfs, at)
    except (ValueError, KeyError, TypeError, OSError, csv.Error, zipfile.BadZipFile, RuntimeError, zlib.error) as exc:
        print(f"Timetable check failed · {exc}", file=sys.stderr)
        return 1
    print(result)
    return 0


if __name__ == "__main__":
    sys.exit(main())
