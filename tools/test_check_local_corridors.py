"""Tiny local GTFS fixtures for the scheduled corridor checklist."""
import hashlib
import io
import json
import unittest
import zipfile
from contextlib import redirect_stderr, redirect_stdout
from dataclasses import replace
from datetime import datetime, timedelta, timezone
from unittest.mock import patch

if __package__:
    from . import check_local_corridors as audit
else:
    import check_local_corridors as audit


class File:
    def __init__(self, contents):
        self.contents = contents

    def open(self, mode):
        return io.BytesIO(self.contents)


AT = datetime(2026, 12, 25, 0, 5, tzinfo=audit.rail.IST)
TABLES = {
    "feed_info": "feed_version,feed_start_date,feed_end_date\nV1,20261201,20261231\n",
    "routes": "route_id,route_type,route_long_name\nwest,2,West\neast,2,East\nbus,3,Bus\n",
    "trips": (
        "trip_id,route_id,service_id,direction_id\n"
        "rail_00123,west,all,0\nrail_00124,west,all,1\nrail_00125,east,all,1\nbus,bus,all,0\n"
    ),
    "calendar": (
        "service_id,start_date,end_date,monday,tuesday,wednesday,thursday,friday,saturday,sunday\n"
        "all,20261201,20261231,1,1,1,1,1,1,1\n"
    ),
    "frequencies": "trip_id\nbus\n",
    "stop_times": (
        "trip_id,stop_id,stop_sequence,arrival_time,departure_time,timepoint\n"
        "rail_00123,b,20,24:20:00,24:20:00,1\nrail_00123,a,10,23:50:00,23:50:00,1\n"
        "rail_00124,b,10,00:02:00,00:02:00,1\nrail_00124,a,20,00:09:00,00:09:00,1\n"
        "rail_00125,b,10,00:02:00,00:02:00,1\nrail_00125,a,20,00:09:00,00:09:00,1\n"
        "bus,other,1,06:00:00,06:00:00,0\n"
    ),
}


def fixture(*, version="V1", codes=None, count=6, **changes):
    output = io.BytesIO()
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as z:
        for table, rows in {**TABLES, **changes}.items():
            z.writestr(table + ".txt", rows)
    blob = output.getvalue()
    codes = codes or {"a": "AAA", "b": "BBB"}
    manifest = {
        "metadata": {"feed_version": version, "gtfs_sha256": hashlib.sha256(blob).hexdigest()},
        "summary": {"rail_routes": 2, "rail_stops": len(codes), "rail_stop_times": count, "exact_rail_trips": 3},
        "station_codes": codes,
    }
    return File(blob), File(json.dumps(manifest).encode())


class TestCorridors(unittest.TestCase):
    def test_offline_report_checks_every_available_direction(self):
        gtfs, mapping = fixture()
        text = audit.report(gtfs, AT.astimezone(timezone.utc), mapping)
        self.assertIn("3 trains scheduled to start on this date across 2 of 2 rail corridors", text)
        self.assertIn("3 scheduled journeys span the snapshot across 2 corridors", text)
        self.assertIn("3 selected runs", text)
        self.assertIn("00123 · AAA 23:50 (-1) → BBB 00:20", text)
        self.assertIn("00124 / 00125", text)
        self.assertIn("| East | 1 | 1 | — |", text)
        self.assertNotIn("| Bus |", text)
        self.assertIn("zero train-status requests", text)

    def test_calendar_exceptions_and_first_day_limit_carry_over(self):
        gtfs, mapping = fixture(calendar_dates="service_id,date,exception_type\nall,20261224,2\n")
        for at in (AT, AT.replace(day=1)):
            _, _, runs = audit.load(gtfs, mapping, at)
            self.assertTrue(all(r.day == at.date() for r in runs["west"]))
        gtfs, mapping = fixture(calendar_dates="service_id,date,exception_type\nall,20261225,2\n")
        text = audit.report(gtfs, AT, mapping)
        self.assertIn("0 trains scheduled to start", text)
        self.assertIn("00123 · AAA 23:50 (-1)", text)
        self.assertNotIn("00124", text)

    def test_departure_inclusive_arrival_exclusive_and_same_day_preference(self):
        gtfs, mapping = fixture()
        _, _, runs = audit.load(gtfs, mapping, AT)
        current = audit.select(runs["east"], AT)
        self.assertTrue(current.spans(current.start))
        self.assertFalse(current.spans(current.end))
        self.assertIn("Past", audit.describe(current, current.end))
        self.assertIn("Later", audit.describe(current, current.start - timedelta(seconds=1)))
        self.assertIsNone(audit.select([], AT))
        _, _, later = audit.load(gtfs, mapping, AT.replace(minute=20))
        self.assertEqual(len(later["west"]), 2)

    def test_equal_events_flagged_without_losing_the_full_run(self):
        times = TABLES["stop_times"].replace("rail_00125,a,20,00:09:00,00:09:00,1",
            "rail_00125,c,15,00:02:00,00:03:00,1\nrail_00125,a,20,00:09:00,00:10:00,1")
        gtfs, mapping = fixture(stop_times=times, codes={"a": "AAA", "b": "BBB", "c": "CCC"}, count=7)
        text = audit.report(gtfs, AT, mapping)
        self.assertIn("00125†", text)
        self.assertIn("1 adjacent station pair", text)
        self.assertIn("1 record", text)

    def test_run_lookup_catches_changed_numbers_and_reordered_calls(self):
        gtfs, mapping = fixture()
        _, _, runs = audit.load(gtfs, mapping, AT)
        run = next(r for r in runs["west"] if r.day < AT.date())
        audit.verify(run, gtfs, mapping)
        for invalid in [replace(run, number="99123"), replace(run, day=AT.date()),
                        replace(run, calls=run.calls[::-1])]:
            with self.subTest(run=invalid), self.assertRaises(ValueError):
                audit.verify(invalid, gtfs, mapping)

    def test_refuses_changed_input_missing_route_ambiguous_calendar_and_estimates(self):
        for changes in [
            {"codes": {"a": "AAA", "b": "AAA"}},
            {"codes": {"a": "AAA", "z": "ZZZ"}},
            {"version": "V2"}, {"count": 8},
            {"calendar_dates": "service_id,date,exception_type\nall,20261224,1\nall,20261224,2\n"},
            {"calendar": TABLES["calendar"].replace("all,", "unknown,")},
            {"routes": TABLES["routes"] + "north,2,North\n"},
            {"trips": TABLES["trips"].replace("rail_00123", "rail_123")},
            {"frequencies": "trip_id\nrail_00123\n"},
            {"stop_times": TABLES["stop_times"].replace("00:09:00,1", "00:09:00,0")},
            {"stop_times": TABLES["stop_times"].replace("b,20", "b,10")},
            {"stop_times": TABLES["stop_times"].replace("24:20", "22:20")},
        ]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                audit.load(*fixture(**changes), AT)
        gtfs, mapping = fixture()
        with self.assertRaises(ValueError):
            audit.load(File(gtfs.contents + b"x"), mapping, AT)
        with self.assertRaises(ValueError):
            audit.report(gtfs, AT.replace(year=2027), mapping)
        with self.assertRaises(ValueError):
            audit.report(gtfs, AT.replace(tzinfo=None), mapping)

    def test_failed_check_never_emits_partial_report(self):
        output = io.StringIO()
        with patch.object(audit, "report", side_effect=ValueError("mismatch")), \
                redirect_stdout(output), redirect_stderr(io.StringIO()):
            self.assertEqual(audit.main(["--gtfs", "unused"]), 1)
            self.assertEqual(audit.main(["--gtfs", "unused", "--at", "2026-12-25T25:00"]), 1)
        self.assertEqual(output.getvalue(), "")


if __name__ == "__main__":
    unittest.main()
