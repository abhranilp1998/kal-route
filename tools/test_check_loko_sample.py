"""Synthetic offline fixtures only. Run with python3 -B -m unittest tools.test_check_loko_sample."""

import io
import json
import unittest
from contextlib import redirect_stderr, redirect_stdout
from datetime import datetime, timedelta
from unittest.mock import patch

if __package__:
    from . import check_loko_sample as checker
else:
    import check_loko_sample as checker


NOW = datetime.fromisoformat("2026-12-25T10:42:00+05:30")
MIDNIGHT = int(NOW.replace(hour=0, minute=0).timestamp())
ARGS = "--train 38305 --date 2026-12-25 --stop SHM --stop SRC --depart 10:35 --arrive 10:45".split()


def fixture():
    return {
        "running_status": "running",
        "start_date": "25-12-2026",
        "train_number": "38305",
        "lastUpdateIsoDate": NOW.isoformat(),
        "delay": 3,
        "unused": "PRIVATE",
        "days_schedule": [
            {"station_code": "SHM", "stops": True, "sch_departure_tm": MIDNIGHT + 635 * 60},
            {"station_code": "PDPK", "stops": True, "sch_arrival_tm": MIDNIGHT + 640 * 60},
            {"station_code": "SRC", "stops": True, "sch_arrival_tm": MIDNIGHT + 645 * 60},
        ],
    }


class TestLokoSample(unittest.TestCase):
    def check(self, data, expected=1, args=ARGS, now=NOW):
        raw = data if isinstance(data, bytes) else json.dumps(data).encode()
        output = io.StringIO()
        with redirect_stdout(output):
            status = checker.main(args, io.BytesIO(raw), now)
        text = output.getvalue()
        self.assertEqual(status, expected, text)
        self.assertIn("Train data by Loko, https://loko.devh.in", text)
        self.assertNotIn("PRIVATE", text)
        return text

    def test_current_run_and_ordered_subset(self):
        self.assertIn("2 requested stops", self.check(fixture(), 0))
        self.check(dict(fixture(), delay=0, lastUpdateIsoDate="2026-12-25T05:12:00Z"), 0)

    def test_provider_sample_can_omit_identity(self):
        record = fixture()
        del record["train_number"]
        self.assertIn("No train number echoed", self.check(record, 3))
        self.check(dict(record, train_number="99999"))
        self.check(dict(record, start_date="24-12-2026"))

    def test_delay_and_running_status_are_distinct(self):
        for state in ["not_started", "cancelled", "end"]:
            self.assertIn("No active", self.check(dict(fixture(), running_status=state), 3))
        self.check(dict(fixture(), running_status="PRIVATE"))
        self.check({**fixture(), "running status": "cancelled"})
        for delay in [None, False, "0"]:
            self.assertIn("Do not infer", self.check(dict(fixture(), delay=delay), 3))

    def test_age_and_clock_skew_boundaries(self):
        for offset, code in [(-90, 0), (-91, 1), (5, 0), (6, 1)]:
            stamp = (NOW + timedelta(seconds=offset)).isoformat()
            self.check(dict(fixture(), lastUpdateIsoDate=stamp), code)
        for value in [None, 123, "2026-12-25T10:42:00", "PRIVATE"]:
            self.check(dict(fixture(), lastUpdateIsoDate=value))
        future = dict(fixture(), start_date="26-12-2026")
        self.check(future, args=[*ARGS[:3], "2026-12-26", *ARGS[4:]])

    def test_unusable_stops_and_inconsistent_order(self):
        stops = fixture()["days_schedule"]
        for rows in [None, [], [None], stops[:1], stops[::-1], stops + stops,
                     [dict(stops[0], stops=False), stops[2]],
                     [stops[0], dict(stops[2], sch_arrival_tm=MIDNIGHT + 20)],
                     [stops[0], dict(stops[2], sch_arrival_tm=MIDNIGHT * 1000)]]:
            self.check(dict(fixture(), days_schedule=rows))

    def test_schedule_checks_use_booked_time(self):
        self.check(fixture(), args=ARGS[:-1] + ["10:46"])
        self.check(fixture(), args=ARGS[:-3] + ["10:36"])
        self.assertIn("--depart", self.check(fixture(), 3, ARGS[:8]))

    def test_overnight_stop_uses_train_origin_date(self):
        night = fixture()
        night["days_schedule"][-1]["sch_arrival_tm"] += 86400
        night["lastUpdateIsoDate"] = (NOW + timedelta(days=1)).isoformat()
        self.check(night, 0, ARGS[:-1] + ["34:45"], NOW + timedelta(days=1))

    def test_malformed_or_oversized_response(self):
        self.assertIn("denied", self.check(b"Have a nice day! PRIVATE"))
        for raw in [b"<html>PRIVATE", b"\xff", b"", b"[]", b'{"k":1,"k":2}', b'{"delay": NaN}']:
            self.check(raw)
        with patch.object(checker, "MAX_BYTES", 8):
            self.assertIn("exceeds", self.check(b"123456789"))

    def test_invalid_arguments(self):
        for index, value in [(1, "3"), (3, "2026-02-29"), (7, "SHM"), (9, "12:60"), (11, "48:10")]:
            args = ARGS.copy()
            args[index] = value
            with redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as raised:
                checker.main(args, io.BytesIO(b""), NOW)
            self.assertEqual(raised.exception.code, 2)


if __name__ == "__main__":
    unittest.main()
