#!/usr/bin/env python3
"""Local, single-user RailCore Free evaluation. See research/kolkata/railcore.md."""
import argparse
import hashlib
import json
import mimetypes
import os
import re
import shutil
import time
from datetime import date, datetime, timedelta
from http.client import HTTPException, HTTPSConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from threading import Lock
from urllib.parse import unquote, urlsplit

if __package__:
    from . import check_railcore_sample as checks
else:
    import check_railcore_sample as checks


ADDRESS = ("127.0.0.1", 8776)
HOST = "%s:%s" % ADDRESS
ORIGIN = "http://" + HOST
APP = Path(__file__).resolve().parents[1] / "app/build/railcore"
FIELDS = {"number", "date", "origin", "terminus", "board", "alight", "departure", "arrival"}
MAX_ATTEMPTS = 20


class Problem(Exception):
    """HTTP status only. Provider text must stay out of responses and logs."""


def _require(ok, status=422):
    if not ok:
        raise Problem(status)


def _ms(stamp):
    return int(stamp.timestamp() * 1000)


def _match(query, gtfs, today):
    """Spend no quota until the exact service and both stops match the local ZIP."""
    _require(query.keys() == FIELDS, 400)
    _require(all(isinstance(query[k], str) for k in FIELDS - {"departure", "arrival"}), 400)
    _require(all(type(query[k]) is int for k in ("departure", "arrival")), 400)
    _require(re.fullmatch("[0-9]{5}", query["number"]), 400)
    day = date.fromisoformat(query["date"])
    _require(day.isoformat() == query["date"] and today - timedelta(days=1) <= day <= today)
    args = argparse.Namespace(gtfs=gtfs, mapping=checks.MAPPING, date=day,
                              train=query["number"], station=query["board"])
    stops = checks._itinerary(args)
    codes = [s[0] for s in stops]
    _require(codes[0] == query["origin"] and codes[-1] == query["terminus"])
    board, alight = codes.index(query["board"]), codes.index(query["alight"])
    _require(board < alight and _ms(stops[board][2]) == query["departure"]
             and _ms(stops[alight][1]) == query["arrival"])
    return stops


def _fresh(data, now):
    freshness = data.get("freshness")
    _require(isinstance(freshness, dict) and data.get("last_reported_at"), 404)
    report = checks._timestamp(data["last_reported_at"])
    fetched = checks._timestamp(freshness.get("retrieved_at"))
    _require(checks._timestamp(freshness.get("last_reported_at")) == report)
    _require(freshness.get("state") == "fresh" and -5 <= (now - report).total_seconds() < 90
             and -5 <= (now - fetched).total_seconds() < 90
             and report <= fetched + timedelta(seconds=5), 410)
    return report, fetched


def _stations(rows, stops):
    _require(isinstance(rows, list))
    halts = []
    for index, row in enumerate(rows, 1):
        _require(isinstance(row, dict) and type(row.get("sequence")) is int and row["sequence"] == index)
        _require(row.get("is_diverted") is False)
        if row.get("stop_type") == "PASSING":
            _require(row.get("is_stopping") is False)
        else:
            _require(row.get("is_stopping") is True)
            halts.append(row)
    _require(len(halts) == len(stops))
    for index, (row, (code, arrival, departure)) in enumerate(zip(halts, stops)):
        role = "ORIGIN" if index == 0 else "DESTINATION" if index == len(stops) - 1 else "HALT"
        _require(row.get("station_code") == code and row.get("stop_type") == role)
        if role != "ORIGIN":
            _require(checks._timestamp(row.get("scheduled_arrival")) == arrival)
        if role != "DESTINATION":
            _require(checks._timestamp(row.get("scheduled_departure")) == departure)
    return {row["station_code"]: row for row in halts}


def _event(row, departure, observed):
    """Return only a stop-specific forecast or actual event with consistent timing."""
    name, key, passed = (("departure", "etd", "has_departed") if departure
                         else ("arrival", "eta", "has_arrived"))
    occurred = row.get(passed)
    _require(type(occurred) is bool)
    basis = row.get("timing_basis")
    if basis == "scheduled":
        _require(not occurred)
        return None, False
    _require(basis in ("predicted", "estimated", "reported"))
    if key not in row:
        _require(not occurred)
        return None, False
    booked, event = checks._timestamp(row["scheduled_" + name]), checks._timestamp(row[key])
    delay = row.get("delay_" + name + "_minutes")
    _require(type(delay) is int and abs(delay) <= 1440
             and abs((event - booked).total_seconds() - delay * 60) < 60)
    if occurred:
        _require(checks._timestamp(row.get("actual_" + name)) == event
                 and event <= observed + timedelta(seconds=5))
    else:
        _require("actual_" + name not in row)
    return _ms(event), occurred


def _platform(row):
    value = row.get("platform_number")
    if isinstance(value, str) and re.fullmatch("[1-9][0-9]?[A-Z]?", value):
        return value
    return None


def _reported_delay(row, observed, delay):
    """Corroborate the last station delay if neither selected stop has a forecast."""
    if not row or row.get("timing_basis") != "reported" or type(delay) is not int:
        return False
    departure = row.get("has_departed") is True and row.get("stop_type") != "DESTINATION"
    event = "departure" if departure else "arrival"
    if not row.get("actual_" + event) or row.get("delay_" + event + "_minutes") != delay:
        return False
    _, occurred = _event(row, departure, observed)
    return occurred


def _reduce(payload, query, stops, now):
    data = payload.get("data")
    _require(payload.get("success") is True and isinstance(data, dict), 502)
    _require(data.get("train_number") == query["number"] and data.get("journey_date") == query["date"]
             and data.get("source_station_code") == query["origin"]
             and data.get("destination_station_code") == query["terminus"])
    report, fetched = _fresh(data, now)
    _require(stops[0][2].date() <= report.date() <= stops[0][2].date() + timedelta(days=1))
    halts = _stations(data.get("stations"), stops)
    cancel = data.get("cancellation")
    _require(isinstance(cancel, dict))
    disposition, status = cancel.get("status"), data.get("status")
    _require(disposition in ("CANCELLED", "PARTIALLY_CANCELLED", "NOT_CANCELLED"))
    _require(cancel.get("fully_cancelled") is (disposition == "CANCELLED")
             and (status == "CANCELLED") == (disposition == "CANCELLED"))
    result = {"service": query, "observedAt": _ms(report), "fetchedAt": _ms(fetched)}
    if disposition != "NOT_CANCELLED":
        return dict(result, state="cancelled" if disposition == "CANCELLED" else "partial")
    if status == "DIVERTED":
        return dict(result, state="diverted")
    state = {"RUNNING": "running", "AT_STATION": "atStation", "NOT_STARTED": "notStarted",
             "COMPLETED": "ended", "ARRIVED": "ended"}.get(status)
    _require(state and not data.get("official_notice"), 404)
    board, alight = halts[query["board"]], halts[query["alight"]]
    dep, left = _event(board, True, report)
    arr, reached = _event(alight, False, report)
    _require((not reached or left) and (dep is None or arr is None or dep <= arr))
    _require((state != "notStarted" or not left) and (state != "ended" or reached))
    current = data.get("current_station_code")
    if current is not None:
        _require(isinstance(current, str) and re.fullmatch("[A-Z0-9]{1,8}", current)
                 and any(row.get("station_code") == current for row in data["stations"]))
    delay = data.get("delay_minutes") if state != "notStarted" else None
    if dep is None and arr is None and not _reported_delay(halts.get(current), report, delay):
        delay = None
    _require(delay is None or (type(delay) is int and abs(delay) <= 1440))
    return dict(result, state=state, currentStation=current, delayMinutes=delay,
                boardPlatform=_platform(board), alightPlatform=_platform(alight),
                expectedDeparture=dep, expectedArrival=arr, boardPassed=left, alightPassed=reached)


def _read_train(query, key):
    # One fixed HTTPS host, no redirects, no third-party client or request logging.
    connection = HTTPSConnection("ir.railcore.tech", timeout=10)
    try:
        path = "/v1/trains/{number}/live?date={date}&from={origin}&to={terminus}".format(**query)
        connection.request("GET", path, headers={"X-RailCore-Key": key, "Accept": "application/json"})
        response = connection.getresponse()
        if response.status != 200:
            raise Problem({401: 403, 403: 403, 402: 429, 429: 429, 404: 404, 503: 503}.get(response.status, 502))
        _require(response.headers.get_content_type() == "application/json", 502)
        return checks._json(response.read(checks.crosswalk.MAX_INPUT + 1))
    finally:
        connection.close()


class Pilot:
    def __init__(self, gtfs, key):
        self.gtfs, self._key = gtfs, key
        self.lock = Lock()
        self.remaining = MAX_ATTEMPTS
        self.ready = 0
        self.run_ready = {}

    def check(self, query):
        _require(self.lock.acquire(blocking=False), 429)
        try:
            now = time.monotonic()
            _require(self.remaining and now >= self.ready, 429)
            stops = _match(query, self.gtfs, datetime.now(checks.IST).date())
            run = (query["number"], query["date"])
            _require(now >= self.run_ready.get(run, 0), 429)
            self.remaining -= 1
            self.ready, self.run_ready[run] = now + 5, now + 60
            try:
                payload = _read_train(query, self._key)
            except Problem as error:
                # End this session on throttling, exhaustion or provider backoff.
                if error.args[0] in (403, 429, 503):
                    self.remaining = 0
                raise
            return _reduce(payload, query, stops, datetime.now(checks.IST))
        finally:
            self.lock.release()


class Handler(BaseHTTPRequestHandler):
    timeout = 15

    def log_message(self, *_):
        pass

    def _headers(self, code, size=0, mime="application/json"):
        self.send_response(code)
        self.send_header("Content-Type", mime)
        self.send_header("Content-Length", str(size))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header("Referrer-Policy", "no-referrer")
        self.end_headers()

    def do_GET(self):
        if self.headers.get_all("Host") != [HOST]:
            return self._headers(403)
        try:
            path = unquote(urlsplit(self.path).path).lstrip("/") or "index.html"
            asset = (APP / path).resolve()
            if not asset.is_relative_to(APP) or not asset.is_file() or asset.name.startswith("."):
                return self._headers(404)
            with asset.open("rb") as handle:
                mime = mimetypes.guess_type(asset.name)[0] or "application/octet-stream"
                self._headers(200, asset.stat().st_size, mime)
                shutil.copyfileobj(handle, self.wfile)
        except (ValueError, OSError):
            return self._headers(404)

    def do_POST(self):
        if (self.path != "/pilot/train" or self.headers.get_all("Host") != [HOST]
                or self.headers.get_all("Origin") != [ORIGIN]
                or self.headers.get_content_type() != "application/json"
                or self.headers.get_all("X-Kal-Pilot") != ["train"]
                or self.headers.get("Transfer-Encoding")):
            return self._headers(403)
        try:
            size = int(self.headers.get("Content-Length", "0"))
            _require(0 < size <= 512, 400)
            query = checks._json(self.rfile.read(size))
            result = json.dumps(self.server.pilot.check(query)).encode()
        except Problem as problem:
            return self._headers(problem.args[0])
        except (ValueError, OverflowError, TypeError, RecursionError):
            return self._headers(422)
        except (OSError, HTTPException):
            return self._headers(502)
        self._headers(200, len(result))
        self.wfile.write(result)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gtfs", type=Path, required=True)
    args = parser.parse_args()
    key = os.environ.pop("RAILCORE_KEY", "")
    if not re.fullmatch("[!-~]{10,512}", key):
        parser.error("Supply a RailCore evaluation credential in RAILCORE_KEY on the local server.")
    if APP.is_symlink() or not (APP / "index.html").is_file():
        parser.error("Build the web pilot into app/build/railcore first.")
    metadata = json.loads(checks.MAPPING.read_text())["metadata"]
    if hashlib.sha256(checks.crosswalk._input(args.gtfs)).hexdigest() != metadata["gtfs_sha256"]:
        parser.error("Use the timetable ZIP that matches the reviewed station mapping.")
    with ThreadingHTTPServer(ADDRESS, Handler) as server:
        server.pilot = Pilot(args.gtfs, key)
        print(f"Private pilot · {ORIGIN}/ · {MAX_ATTEMPTS} attempts · Ctrl+C to stop", flush=True)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass


if __name__ == "__main__":
    main()
