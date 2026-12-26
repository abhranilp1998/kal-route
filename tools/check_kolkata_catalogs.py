#!/usr/bin/env python3
"""Review public catalogue metadata for possible Kolkata real-time sources.

Run with Python 3.9+ and optionally --json. A zero exit status means the
catalogues could be read. It says nothing about feed availability or approval.
No discovered feed URLs, passenger pages or restricted records are fetched.
"""
import argparse
import csv
import io
import json
import re
import sys
import zipfile
from datetime import datetime, timezone
from urllib.request import Request, urlopen

RECLAIM = "https://api.reclaim.city/transit/v1/systems"
MOBILITY = "https://files.mobilitydatabase.org/feeds_v2.csv"
IUDX = "https://cos.iudx.org.in/iudx/cat/v1/search"
ATLAS = "https://codeload.github.com/transitland/transitland-atlas/zip/refs/heads/main"
REGION = re.compile(
    r"kolkata|calcutta|howrah|sealdah|bidhannagar|west[ _-]*bengal|"
    r"wbtc|pathadisha|yatri[ _-]*sathi|কলকাতা|হাওড়া", re.I
)
# Broad screening rectangle, not an administrative boundary or proof of service.
BOUNDS = (22.20, 23.00, 88.00, 88.75)  # south, north, west, east
BOX = ["location.bounding_box." + k for k in (
    "minimum_latitude", "maximum_latitude", "minimum_longitude", "maximum_longitude"
)]
CAUTION = ("Public catalogue metadata only. Missing or overlapping metadata cannot "
           "establish coverage, freshness, licensing or release readiness.")


def fetch(url):
    """Only call with the fixed public catalogue URLs below."""
    request = Request(url, headers={"User-Agent": "KalRoute/1.2 (public catalogue review)"})
    limit = 32 * 1024 * 1024
    with urlopen(request, timeout=30) as response:
        if response.status != 200:
            raise ValueError(f"HTTP {response.status}")
        data = response.read(limit + 1)
    if not data or len(data) > limit:
        raise ValueError("empty response or catalogue over 32 MiB")
    return data


def reclaim(raw):
    doc = json.loads(raw)
    systems = doc["systems"]
    if not isinstance(systems, list) or len(systems) != doc["count"]:
        raise ValueError("incomplete Reclaim system list")
    flags = ("live_buses", "live_arrivals", "alerts")
    selected = {}
    for row in systems:
        key = row["id"]
        if key in ("kolkata", "wbtc") or REGION.search(json.dumps(row, ensure_ascii=False)):
            if key in selected or not all(type(row.get(k)) is bool for k in flags):
                raise ValueError(f"ambiguous or missing Reclaim flags for {key}")
            selected[key] = {k: row[k] for k in flags}
    if not {"kolkata", "wbtc"}.issubset(selected):
        raise ValueError("Kolkata or WBTC system missing, check for renamed IDs")
    return {"system_count": len(systems), "systems": selected}


def box_match(row):
    try:
        south, north, west, east = (float(row[k]) for k in BOX)
    except (TypeError, ValueError):
        return None
    if not (-90 <= south <= north <= 90 and -180 <= west <= east <= 180):
        return None
    s, n, w, e = BOUNDS
    return south <= n and north >= s and west <= e and east >= w


def mobility(raw):
    reader = csv.DictReader(io.StringIO(raw.decode("utf-8-sig"), newline=""), strict=True)
    fields = ("id", "data_type", "entity_type", "location.country_code",
              "location.subdivision_name", "location.municipality", "provider",
              "name", "status", "static_reference")
    if not set((*fields, *BOX)).issubset(reader.fieldnames or ()):
        raise ValueError("MobilityDatabase CSV header changed")
    rows = {}
    for row in reader:
        if None in row or None in row.values() or not row["id"] or row["id"] in rows:
            raise ValueError(f"invalid or duplicate MobilityDatabase row at line {reader.line_num}")
        rows[row["id"]] = row
    if not rows or not any(r["data_type"] == "gtfs_rt" for r in rows.values()):
        raise ValueError("missing worldwide GTFS Realtime records, verify CSV format")

    result = {"record_count": len(rows), "worldwide_gtfs_rt_count": sum(
                  r["data_type"] == "gtfs_rt" for r in rows.values()),
              "india_record_count": 0, "india_gtfs_rt": [], "regional_matches": [],
              "foreign_bbox_only_ids": [], "missing_or_invalid_bbox_count": 0,
              "unresolved_static_ids": [], "search_box_south_north_west_east": list(BOUNDS)}
    for row in rows.values():
        linked = [row]
        for ref in row["static_reference"].split("|"):
            if ref in rows:
                linked.append(rows[ref])
            elif ref:
                result["unresolved_static_ids"].append(ref)
        countries = {r["location.country_code"].upper() for r in linked} - {""}
        india = "IN" in countries
        # Search notes and URL text too, but avoid publishing either.
        label = any(REGION.search(" ".join(r.values())) for r in linked)
        boxes = [box_match(r) for r in linked]
        if boxes[0] is None:
            result["missing_or_invalid_bbox_count"] += 1
        summary = {k: row[k] for k in fields}
        if india:
            result["india_record_count"] += 1
        if india and row["data_type"] == "gtfs_rt":
            result["india_gtfs_rt"].append(summary)
        if label or (True in boxes and (india or not countries)):
            result["regional_matches"].append(dict(summary, label_match=label, bbox_overlap=True in boxes))
        elif True in boxes:
            # Outlier coordinates can make remote providers span much of the world.
            result["foreign_bbox_only_ids"].append(row["id"])
    return result


def iudx(raw):
    doc = json.loads(raw)
    rows = doc["results"]
    if (doc["title"] != "Success" or not isinstance(rows, list)
            or len(rows) != doc["totalHits"] or any(not row.get("id") for row in rows)):
        raise ValueError("IUDX returned incomplete results, review pagination or a changed schema")
    # Include all catalogue hits so a renamed resource is still visible. A record
    # describing a bus display's location is not an arrival or vehicle feed.
    return {"total": len(rows), "metadata": [
        {k: row[k] for k in ("id", "label", "name", "instance", "accessPolicy", "description") if k in row}
        for row in rows
    ]}


def atlas(raw):
    documents = records = realtime = 0
    matches = []
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        files = [f for f in archive.infolist() if "/feeds/" in f.filename and f.filename.endswith(".json")]
        if sum(f.file_size for f in files) > 64 * 1024 * 1024:
            raise ValueError("Transitland metadata exceeds 64 MiB uncompressed")
        for item in files:
            data = json.loads(archive.read(item))
            documents += 1
            feeds = data["feeds"]
            if not isinstance(feeds, list):
                raise ValueError("invalid Transitland feed list")
            records += len(feeds)
            count = sum(feed["spec"] == "gtfs-rt" for feed in feeds)
            realtime += count
            # Operators are sometimes listed at document level. Report the file
            # for review without attributing all of its feeds to the city.
            if REGION.search(item.filename + " " + json.dumps(data, ensure_ascii=False)):
                matches.append({"file": item.filename, "gtfs_rt_records_in_file": count})
    if not realtime:
        raise ValueError("missing Transitland GTFS Realtime records, verify archive layout")
    return {"file_count": documents, "record_count": records,
            "worldwide_gtfs_rt_count": realtime, "regional_text_matches": matches}


CHECKS = {
    "reclaim": (RECLAIM, reclaim),
    "mobility_database": (MOBILITY, mobility),
    "iudx_kolkata": (IUDX + "?q=%22Kolkata%22&limit=100", iudx),
    "iudx_wbtc": (IUDX + "?q=%22WBTC%22&limit=100", iudx),
    "transitland_atlas": (ATLAS, atlas),
}


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="emit one structured JSON report")
    args = parser.parse_args(argv)
    checks = {}
    failed = False
    for name, (url, parse) in CHECKS.items():
        try:
            checks[name] = {"source": url, "result": parse(fetch(url))}
        except Exception as error:
            # Keep other sources usable. Never turn an outage into "no matches".
            failed = True
            checks[name] = {"source": url, "error": f"{type(error).__name__}: {error}"}
    checked = datetime.now(timezone.utc).isoformat(timespec="seconds")
    if args.json:
        print(json.dumps({"checked_at": checked, "scope": CAUTION, "checks": checks},
                         ensure_ascii=False, indent=2))
    else:
        print(checked, CAUTION, sep="\n")
        for name, check in checks.items():
            if "error" in check:
                print(f"{name} failed — {check['error']} ({check['source']})", file=sys.stderr)
                continue
            print(f"\n{name}  {check['source']}")
            for key, data in check["result"].items():
                if key == "metadata":
                    data = [r.get("label") or r.get("name") or r.get("instance") or r["id"] for r in data]
                print(" ", key, json.dumps(data, ensure_ascii=False))
    return 2 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
