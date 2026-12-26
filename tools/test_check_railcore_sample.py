"""Offline, synthetic station-board contract tests. No API access or stored responses."""
import hashlib
import io
import json
import tempfile
import unittest
import zipfile
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timedelta
from pathlib import Path

if __package__:
    from . import check_railcore_sample as checker
else:
    import check_railcore_sample as checker


NOW = datetime.fromisoformat("2026-12-26T00:01:00+05:30")
CODES = {"rail_a": "AAA", "rail_b": "BBB", "rail_c": "CCC"}
TABLES = {
    "feed_info": "feed_version,feed_start_date,feed_end_date\n001,20260101,20261231\n",
    "routes": "route_id,route_type\nline,2\n",
    "trips": "route_id,trip_id,service_id\nline,rail_00123,fri\n",
    "calendar": (
        "service_id,monday,tuesday,wednesday,thursday,friday,saturday,sunday,start_date,end_date\n"
        "fri,0,0,0,0,1,0,0,20260101,20261231\n"
    ),
    "stop_times": (
        "trip_id,stop_id,stop_sequence,arrival_time,departure_time,timepoint\n"
        "rail_00123,rail_b,5,24:04:00,24:05:00,1\n"
        "rail_00123,rail_a,2,23:58:00,23:58:00,1\n"
        "rail_00123,rail_c,9,24:35:00,24:35:00,1\n"
    ),
}


def row(**changes):
    return {
        "train_number": "00123", "start_date": "2026-12-25",
        "source_station_code": "AAA", "destination_station_code": "CCC",
        "stop_type": "INTERMEDIATE", "status": "ON_ROUTE", "timing_basis": "live",
        "scheduled_departure": "2026-12-26T00:05:00+05:30",
        "estimated_departure": "2026-12-26T00:08:00+05:30", "departure_delay_minutes": 3,
        "last_reported_at": NOW.isoformat(),
        "cancellation": {"status": "NOT_CANCELLED", "fully_cancelled": False},
        "train_name": "PRIVATE", **changes,
    }


def board(*rows, station="BBB"):
    return {"success": True, "data": {"station_code": station, "trains": rows},
            "meta": {"fetched_at": NOW.isoformat(), "request_id": "PRIVATE"}}


class TestRailCore(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.gtfs = Path(temp.name) / "schedule.zip"
        self.mapping = Path(temp.name) / "mapping.json"
        self.files()

    def files(self, codes=CODES, **tables):
        with zipfile.ZipFile(self.gtfs, "w") as z:
            for name, contents in {**TABLES, **tables}.items():
                if contents is not None:
                    z.writestr(name + ".txt", contents)
        sha = hashlib.sha256(self.gtfs.read_bytes()).hexdigest()
        self.mapping.write_text(json.dumps({"station_codes": codes,
                                           "metadata": {"feed_version": "001", "gtfs_sha256": sha}}))

    def check(self, data, expected=1, station="BBB"):
        raw = data if isinstance(data, bytes) else json.dumps(data).encode()
        args = ["--gtfs", str(self.gtfs), "--mapping", str(self.mapping), "--train", "00123",
                "--date", "2026-12-25", "--station", station]
        output = io.StringIO()
        with redirect_stdout(output), redirect_stderr(output):
            status = checker.main(args, io.BytesIO(raw), NOW)
        text = output.getvalue()
        self.assertEqual(status, expected, text)
        self.assertIn("Publication remains on hold", text)
        for private in ("PRIVATE", "00123", "2026-12", "BBB"):
            self.assertNotIn(private, text)
        return text

    def test_overnight_source_date_offsets_sparse_sequences_and_other_runs(self):
        match = row(scheduled_departure="2026-12-25T18:35:00Z")
        self.check(board(row(train_number="00345"), row(start_date="2026-12-26"), match), 0)
        self.check(board(row(scheduled_departure="2026-12-25T00:05:00+05:30")))
        self.check(board(row(scheduled_arrival="2026-12-26T00:03:00+05:30")))

    def test_origin_and_destination_use_different_events(self):
        origin = row(stop_type="ORIGIN", scheduled_departure="2026-12-25T23:58:00+05:30",
                     estimated_departure=NOW.isoformat())
        self.check(board(origin, station="AAA"), 0, "AAA")
        dest = row(stop_type="DESTINATION", scheduled_arrival="2026-12-26T00:35:00+05:30",
                   estimated_arrival="2026-12-26T00:38:00+05:30", arrival_delay_minutes=3)
        for field in ("scheduled_departure", "estimated_departure", "departure_delay_minutes"):
            del dest[field]
        self.check(board(dest, station="CCC"), 0, "CCC")

    def test_identity_and_ambiguity(self):
        for change in (dict(train_number=123), dict(train_number="123"), dict(start_date="2026-12-26"),
                       dict(source_station_code="ABB"), dict(destination_station_code="BCB"),
                       dict(stop_type="ORIGIN"), dict(scheduled_departure="2026-12-26T00:05:01+05:30")):
            self.check(board(row(**change)))
        self.check(board(row(), station="AAA"))
        self.check(board(row(), row()))
        self.check(board(row(), row(source_station_code="ZZZ")))
        self.check(board(row(), station="ZZZ"), station="ZZZ")

    def test_report_age_boundaries_not_board_fetch_time(self):
        for age in (-6, -5, 0, 90, 91):
            stamp = (NOW - timedelta(seconds=age)).isoformat()
            self.check(board(row(last_reported_at=stamp)), 0 if -5 <= age <= 90 else 1)
        for stamp in (None, "", "2026-12-26T00:01:00", NOW.timestamp(), "PRIVATE"):
            self.check(board(row(last_reported_at=stamp)))

    def test_scheduled_zero_missing_or_conflicting_predictions(self):
        on_time = row(estimated_departure=row()["scheduled_departure"], departure_delay_minutes=0)
        self.check(board(on_time), 0)
        self.check(board(dict(on_time, timing_basis="scheduled")))
        self.check(board(row(departure_delay_minutes=True)))
        self.check(board(row(estimated_departure=None)))
        self.check(board(row(departure_delay_minutes=0)))
        self.check(board(row(rescheduled_minutes=60, estimated_departure="2026-12-26T01:08:00+05:30")), 0)

    def test_cancelled_partial_and_inactive_are_review_only(self):
        full = row(status="CANCELLED", cancellation={"status": "CANCELLED", "fully_cancelled": True})
        del full["estimated_departure"]
        self.assertIn("Full cancellation", self.check(board(full), 3))
        partial = row(cancellation={"status": "PARTIALLY_CANCELLED", "fully_cancelled": False})
        self.assertIn("Partial cancellation", self.check(board(partial), 3))
        self.check(board(row(status="CANCELLED")))
        self.check(board(row(cancellation=None)))
        self.check(board(row(status="PRIVATE")))
        for state in ("NOT_STARTED", "DEPARTED", "ARRIVED", "UNKNOWN", "DIVERTED"):
            self.check(board(row(status=state)), 3)

    def test_calendar_and_exceptions(self):
        header = "service_id,date,exception_type\n"
        self.files(calendar_dates=header + "fri,20261225,2\n")
        self.check(board(row()))
        self.files(calendar=None, calendar_dates=header + "fri,20261225,1\n")
        self.check(board(row()), 0)
        self.files(calendar=TABLES["calendar"].replace("1,0,0,2026", "0,0,0,2026"))
        self.check(board(row()))

    def test_wrong_archive_or_ambiguous_codes(self):
        self.gtfs.write_bytes(b"PRIVATE")
        self.check(board(row()))
        self.files(codes={**CODES, "rail_c": "BBB"})
        self.check(board(row()))
        self.files(codes={"rail_a": "AAA", "rail_b": "BBB"})
        self.check(board(row()))

    def test_no_estimates_repeated_stops_or_non_rail(self):
        self.files(frequencies="trip_id\nrail_00123\n")
        self.check(board(row()))
        self.files(stop_times=TABLES["stop_times"].replace("rail_c", "rail_b"))
        self.check(board(row()))
        self.files(stop_times=TABLES["stop_times"].replace("24:05:00,1", "24:05:00,0"))
        self.check(board(row()))
        self.files(routes="route_id,route_type\nline,3\n")
        self.check(board(row()))

    def test_error_envelopes_and_non_json_never_echo_provider(self):
        for data in ({"success": False, "error": {"message": "PRIVATE"}}, board(), board(None), [],
                     b"PRIVATE", b'{"success":true,"success":false}', b"<html>PRIVATE</html>", b'{"n":NaN}'):
            self.check(data)


if __name__ == "__main__":
    unittest.main()
