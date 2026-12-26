"""Synthetic provider, timetable and browser requests. No network or credentials."""
import hashlib
import io
import json
import tempfile
import unittest
import zipfile
from datetime import timedelta
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

if __package__:
    from . import railcore_pilot as pilot
    from . import test_check_railcore_sample as fixture
else:
    import railcore_pilot as pilot
    import test_check_railcore_sample as fixture


NOW = fixture.NOW
QUERY = dict(number="00123", date="2026-12-25", origin="AAA", terminus="CCC", board="BBB", alight="CCC",
             departure=pilot._ms(NOW + timedelta(minutes=4)), arrival=pilot._ms(NOW + timedelta(minutes=34)))


def stamp(minutes=0, seconds=0):
    return (NOW + timedelta(minutes=minutes, seconds=seconds)).isoformat()


def data():
    def stop(index, station, role, **fields):
        return dict(sequence=index, station_code=station, stop_type=role, is_diverted=False,
                    is_stopping=role != "PASSING", **fields)

    return {
        "train_number": "00123", "journey_date": "2026-12-25",
        "source_station_code": "AAA", "destination_station_code": "CCC",
        "last_reported_at": stamp(seconds=-7), "current_station_code": "AAA",
        "freshness": {"state": "fresh", "retrieved_at": stamp(), "last_reported_at": stamp(seconds=-7)},
        "status": "RUNNING", "delay_minutes": 3,
        "cancellation": {"status": "NOT_CANCELLED", "fully_cancelled": False},
        "private": "NEVER_RETURN_THIS",
        "stations": [
            stop(1, "AAA", "ORIGIN", scheduled_departure=stamp(-3)),
            stop(2, "XX", "PASSING"),
            stop(3, "BBB", "HALT", scheduled_arrival=stamp(3), scheduled_departure=stamp(4),
                 timing_basis="predicted", etd=stamp(7), has_departed=False,
                 delay_departure_minutes=3, platform_number="1A"),
            stop(4, "CCC", "DESTINATION", scheduled_arrival=stamp(34), timing_basis="estimated",
                 eta=stamp(36), has_arrived=False, delay_arrival_minutes=2, platform_number="11"),
        ],
    }


class TestPilot(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.zip = self.root / "schedule.zip"
        with zipfile.ZipFile(self.zip, "w") as archive:
            for name, contents in fixture.TABLES.items():
                archive.writestr(name + ".txt", contents)
        mapping = self.root / "mapping.json"
        meta = {"feed_version": "001", "gtfs_sha256": hashlib.sha256(self.zip.read_bytes()).hexdigest()}
        mapping.write_text(json.dumps({"metadata": meta, "station_codes": fixture.CODES}))
        patcher = patch.object(pilot.checks, "MAPPING", mapping)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.stops = pilot._match(QUERY, self.zip, NOW.date())

    def reduce(self, row, now=NOW):
        return pilot._reduce({"success": True, "data": row}, QUERY, self.stops, now)

    def reject(self, row, now=NOW):
        with self.assertRaises((ValueError, pilot.Problem)):
            self.reduce(row, now)

    def test_exact_overnight_train_two_forecasts_passing_station_and_no_raw_fields(self):
        result = self.reduce(data())
        self.assertEqual(result, dict(
            service=QUERY, state="running", currentStation="AAA", observedAt=pilot._ms(NOW) - 7000,
            fetchedAt=pilot._ms(NOW), boardPlatform="1A", alightPlatform="11", delayMinutes=3,
            expectedDeparture=QUERY["departure"] + 180000, expectedArrival=QUERY["arrival"] + 120000,
            boardPassed=False, alightPassed=False,
        ))
        self.assertNotIn("NEVER_RETURN", json.dumps(result))

    def test_query_identity_dates_and_exact_stops_before_quota(self):
        for changes in [dict(number=123), dict(date="2026-12-27"), dict(date="2026-12-24"),
                        dict(board="CCC"), dict(alight="AAA"), dict(number="00200"),
                        dict(origin="BBB"), dict(terminus="BBB"), dict(arrival=QUERY["arrival"] + 1),
                        dict(extra=True), dict(departure=True)]:
            with self.assertRaises((ValueError, pilot.Problem)):
                pilot._match(dict(QUERY, **changes), self.zip, NOW.date())

    def test_other_train_same_number_and_invalid_or_ambiguous_stops(self):
        for field in ["train_number", "journey_date", "source_station_code", "destination_station_code",
                      "current_station_code", "status"]:
            self.reject(dict(data(), **{field: "OTHER"}))
        for changes in [dict(sequence=2), dict(station_code="CCC"), dict(is_stopping=False),
                        dict(stop_type="PASSING"), dict(is_diverted=True), dict(scheduled_departure=stamp(5)),
                        dict(scheduled_arrival=stamp(2))]:
            row = data()
            row["stations"][2].update(changes)
            self.reject(row)
        row = data()
        row["stations"].reverse()
        self.reject(row)

    def test_source_time_must_agree_and_both_source_and_fetch_must_be_fresh(self):
        self.reject(data(), NOW + timedelta(seconds=83))
        self.reduce(data(), NOW + timedelta(seconds=82, milliseconds=999))
        self.reject(data(), NOW - timedelta(seconds=6))
        self.reject(dict(data(), last_reported_at=stamp()))
        self.reject(dict(data(), last_reported_at=None))
        for state in [dict(state="stale"), dict(retrieved_at=stamp(seconds=-91)),
                      dict(last_reported_at=stamp(seconds=-8)), dict(retrieved_at="not a time")]:
            row = data()
            row["freshness"].update(state)
            self.reject(row)

    def test_no_predictions_for_cancelled_partial_or_diverted(self):
        for state, status, full in [("cancelled", "CANCELLED", True), ("partial", "RUNNING", False)]:
            cancel = dict(status="CANCELLED" if full else "PARTIALLY_CANCELLED", fully_cancelled=full)
            result = self.reduce(dict(data(), status=status, cancellation=cancel))
            self.assertEqual(result["state"], state)
            self.assertNotIn("delayMinutes", result)
            self.assertNotIn("boardPlatform", result)
        self.assertEqual(self.reduce(dict(data(), status="DIVERTED"))["state"], "diverted")
        self.reject(dict(data(), status="CANCELLED"))
        self.reject(dict(data(), official_notice={"route": "changed"}))

    def test_no_implicit_on_time_or_unsourced_platform(self):
        row = data()
        for station in row["stations"][2:]:
            station.update(timing_basis="scheduled", platform_number="N/A")
        result = self.reduce(dict(row, delay_minutes=0))
        for field in ["expectedDeparture", "expectedArrival", "boardPlatform", "alightPlatform", "delayMinutes"]:
            self.assertIsNone(result[field])
        for change in [dict(etd=stamp(5)), dict(delay_departure_minutes=True), dict(has_departed=True),
                       dict(actual_departure=stamp(7)), dict(timing_basis="unknown")]:
            row = data()
            row["stations"][2].update(change)
            self.reject(row)

    def test_actual_departure_requires_matching_report_before_observation(self):
        row = data()
        row["stations"][2].update(has_departed=True, timing_basis="reported", actual_departure=stamp(7))
        self.reject(row)
        row["last_reported_at"] = stamp(8)
        row["freshness"].update(last_reported_at=stamp(8), retrieved_at=stamp(8))
        self.assertTrue(self.reduce(row, NOW + timedelta(minutes=8))["boardPassed"])

    def test_current_delay_can_survive_missing_forecasts_if_confirmed_at_a_reported_halt(self):
        row = data()
        for station in row["stations"][2:]:
            station.update(timing_basis="scheduled")
        row["stations"][0].update(timing_basis="reported", has_departed=True, actual_departure=stamp(-1),
                                  etd=stamp(-1), delay_departure_minutes=2)
        self.assertIsNone(self.reduce(row)["delayMinutes"])
        result = self.reduce(dict(row, delay_minutes=2))
        self.assertEqual(result["delayMinutes"], 2)
        self.assertIsNone(result["expectedArrival"])
        self.assertIsNone(result["expectedDeparture"])

    @patch.object(pilot, "HTTPSConnection")
    def test_only_fixed_upstream_and_no_redirect_or_private_error_forwarding(self, https):
        conn = https.return_value
        response = conn.getresponse.return_value
        for code, expected in [(302, 502), (401, 403), (403, 403), (402, 429), (404, 404), (429, 429), (503, 503)]:
            response.status = code
            with self.assertRaises(pilot.Problem) as error:
                pilot._read_train(QUERY, "server-only")
            self.assertEqual(error.exception.args, (expected,))
        response.read.assert_not_called()
        response.status = 200
        response.headers.get_content_type.return_value = "application/json"
        response.read.return_value = b'{"success":false}'
        self.assertEqual(pilot._read_train(QUERY, "server-only"), {"success": False})
        https.assert_called_with("ir.railcore.tech", timeout=10)
        conn.request.assert_called_with("GET", "/v1/trains/00123/live?date=2026-12-25&from=AAA&to=CCC",
                                        headers={"X-RailCore-Key": "server-only", "Accept": "application/json"})
        self.assertEqual(conn.close.call_count, 8)

    @patch.object(pilot, "datetime")
    @patch.object(pilot, "_read_train")
    @patch.object(pilot.time, "monotonic")
    def test_quota_cooldown_and_throttling_do_not_retry(self, clock, read, dt):
        dt.now.return_value = NOW
        clock.return_value = 1
        read.return_value = {"success": True, "data": data()}
        session = pilot.Pilot(self.zip, "server-only")
        session.check(QUERY)
        for t in [1, 6, 60]:
            clock.return_value = t
            with self.assertRaises(pilot.Problem):
                session.check(QUERY)
        self.assertEqual(read.call_count, 1)
        clock.return_value = 61
        read.side_effect = pilot.Problem(429)
        with self.assertRaises(pilot.Problem):
            session.check(QUERY)
        self.assertEqual(session.remaining, 0)
        clock.return_value = 122
        with self.assertRaises(pilot.Problem):
            session.check(QUERY)
        self.assertEqual(read.call_count, 2)

    def test_same_origin_browser_contract_and_no_access_to_project_files(self):
        app = self.root / "app"
        app.mkdir()
        (app / "index.html").write_text("fixture")
        (app / "link").symlink_to(self.zip)
        session = Mock()
        session.check.return_value = self.reduce(data())

        def request(path="/pilot/train", method="POST", **changes):
            body = json.dumps(QUERY).encode()
            headers = {"Host": pilot.HOST, "Origin": pilot.ORIGIN, "Content-Type": "application/json",
                       "Content-Length": str(len(body)), "X-Kal-Pilot": "train", **changes}
            head = "\r\n".join(f"{name}: {value}" for name, value in headers.items())
            wire = f"{method} {path} HTTP/1.1\r\n{head}\r\n\r\n".encode() + body
            output = bytearray()
            socket = Mock()
            socket.makefile.return_value = io.BytesIO(wire)
            socket.sendall.side_effect = output.extend
            with patch.object(pilot, "APP", app):
                pilot.Handler(socket, ("127.0.0.1", 9999), SimpleNamespace(pilot=session))
            return bytes(output)

        self.assertIn(b"fixture", request("/", "GET"))
        for path in ["/../mapping.json", "/link", "/%2e%2e/schedule.zip", "/pilot/train"]:
            self.assertIn(b"404", request(path, "GET"))
        for change in [dict(Origin="https://example.org"), dict(Host="localhost"),
                       {"Content-Type": "text/plain"}, {"X-Kal-Pilot": ""}, {"Transfer-Encoding": "chunked"}]:
            self.assertIn(b"403", request(**change))
        self.assertIn(b"400", request(**{"Content-Length": "9999"}))
        session.check.assert_not_called()
        response = request()
        self.assertIn(b"Cache-Control: no-store", response)
        self.assertEqual(json.loads(response.split(b"\r\n\r\n")[1]), session.check.return_value)
        session.check.assert_called_once_with(QUERY)


if __name__ == "__main__":
    unittest.main()
