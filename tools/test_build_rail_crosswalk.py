"""Offline tests for the station-code and numbered train checks."""

import hashlib
import io
import unittest
import zipfile
from contextlib import redirect_stderr, redirect_stdout
from unittest.mock import patch

if __package__:
    from . import build_rail_crosswalk as crosswalk
else:
    import build_rail_crosswalk as crosswalk


TABLES = {
    "feed_info": "feed_version\n001\n",
    "routes": "route_id,route_type\nrail_local,2\nbus_test,3\n",
    "trips": "route_id,trip_id\nrail_local,rail_00301\nbus_test,unrelated\n",
    "frequencies": "trip_id\nunrelated\n",
    "stops": (
        "stop_id,stop_name,stop_lat,stop_lon\n"
        "rail_a,Alpha,22.40,88.30\nrail_b,Beta,22.408,88.307\nbus_stop,Bus,22.42,88.33\n"
    ),
    "stop_times": (
        "trip_id,stop_id,arrival_time,departure_time,stop_sequence,timepoint\n"
        "rail_00301,rail_b,24:01:00,24:01:00,14,1\n"
        "rail_00301,rail_a,23:48:00,23:49:00,7,1\n"
        "unrelated,bus_stop,09:00:00,09:01:00,1,0\n"
    ),
}

SOURCE = (
    "\ufeffstop_id,stop_name,lat,lon,notes\r\n"
    'rail_b,Beta,22.408,88.307,"IR code BET; other data, not exported"\r\n'
    "rail_a,Alpha,22.4,88.3,IR code ALP; note\r\n"
)


def archive(**changes):
    output = io.BytesIO()
    with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as data:
        for table, text in {**TABLES, **changes}.items():
            if text is not None:
                data.writestr(table + ".txt", text)
    return output.getvalue()


class MemoryFile:
    def __init__(self, data):
        self.data = data

    def open(self, mode):
        return io.BytesIO(self.data)


def build(source=SOURCE, **changes):
    return crosswalk.build(MemoryFile(archive(**changes)), MemoryFile(source.encode()))


class TestCrosswalk(unittest.TestCase):
    def test_numbered_service_with_overnight_and_sparse_stops(self):
        gtfs = archive()
        output = crosswalk.build(MemoryFile(gtfs), MemoryFile(SOURCE.encode()))
        self.assertEqual(output["station_codes"], {"rail_a": "ALP", "rail_b": "BET"})
        self.assertEqual(output["summary"], {
            "rail_stops": 2, "rail_routes": 1, "exact_rail_trips": 1, "rail_stop_times": 2,
        })
        meta = output["metadata"]
        self.assertEqual(meta["feed_version"], "001")
        self.assertEqual(meta["stops_sha256"], hashlib.sha256(SOURCE.encode()).hexdigest())
        self.assertEqual(meta["gtfs_sha256"], hashlib.sha256(gtfs).hexdigest())
        self.assertEqual(meta["license"], "ODbL 1.0")
        self.assertNotIn("not exported", str(output))

    def test_crosswalk_requires_exact_id_name_and_coordinates(self):
        for original, changed in [("rail_a", "rail_wrong"), ("Alpha", "Beta"), ("22.408", "22.41")]:
            with self.subTest(changed=changed), self.assertRaises(ValueError):
                build(SOURCE.replace(original, changed))
        with self.assertRaises(ValueError):
            build(stops=TABLES["stops"].replace("rail_b", "unmapped"))

    def test_missing_ambiguous_or_duplicated_codes_and_ids(self):
        for code in ["", "IR code ALP", "IR code bet", "IR code BET; IR code NEW"]:
            with self.subTest(code=code), self.assertRaises(ValueError):
                build(SOURCE.replace("IR code BET", code))
        with self.assertRaises(ValueError):
            build(SOURCE.replace("rail_b", "rail_a"))
        with self.assertRaises(ValueError):
            build(SOURCE + "rail_c,Gamma,22.45,88.33,IR code GAM\n")

    def test_no_guessing_train_numbers_or_accepting_frequency_services(self):
        for number in ["301", "0301X", "30100A", "１２３４５"]:
            with self.subTest(number=number), self.assertRaises(ValueError):
                build(trips=TABLES["trips"].replace("00301", number))
        with self.assertRaises(ValueError):
            build(trips=TABLES["trips"] + "rail_local,rail_00301\n")
        with self.assertRaises(ValueError):
            build(frequencies="trip_id\nrail_00301\n")
        self.assertEqual(build(frequencies=None)["summary"]["exact_rail_trips"], 1)

    def test_missing_times_interpolation_and_duplicate_sequences(self):
        for old, new in [("24:01", "22:01"), (",14,1", ",14,0"), (",14,1", ",7,1"),
                         ("rail_b", "rail_a"), ("23:48:00", ""), ("23:49:00", "23:80:00")]:
            with self.subTest(change=(old, new)), self.assertRaises(ValueError):
                build(stop_times=TABLES["stop_times"].replace(old, new))
        with self.assertRaises(ValueError):
            build(trips=TABLES["trips"] + "rail_local,rail_00302\n")

    def test_missing_headers_tables_and_version(self):
        for changes in [{"feed_info": "feed_version\n"}, {"stops": None},
                        {"trips": "trip_id,trip_id\n"}, {"routes": "route_id,route_type\n"}]:
            with self.subTest(changes=changes), self.assertRaises(ValueError):
                build(**changes)

    def test_no_partial_output_on_rejection(self):
        stdout, stderr = io.StringIO(), io.StringIO()
        with patch.object(crosswalk, "_input", return_value=b"malformed"), \
                redirect_stdout(stdout), redirect_stderr(stderr):
            self.assertEqual(crosswalk.main(["--gtfs", "x", "--stops", "y"]), 1)
        self.assertEqual(stdout.getvalue(), "")
        self.assertIn("rejected", stderr.getvalue())


if __name__ == "__main__":
    unittest.main()
