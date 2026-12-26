"""Offline tests. Run python3 -B -m unittest tools.test_check_kolkata_catalogs."""
import contextlib
import csv
import io
import json
import unittest
import zipfile
from unittest.mock import patch

if __package__:
    from . import check_kolkata_catalogs as catalogs
else:
    import check_kolkata_catalogs as catalogs


def systems():
    rows = [
        dict(id=key, live_buses=False, live_arrivals=False, alerts=False)
        for key in ("kolkata", "wbtc")
    ]
    return dict(count=len(rows), systems=rows)


def spreadsheet(*rows):
    out = io.StringIO()
    headers = ("id", "data_type", "entity_type", "location.country_code",
               "location.subdivision_name", "location.municipality", "provider",
               "name", "status", "static_reference", "urls.direct_download", *catalogs.BOX)
    writer = csv.DictWriter(out, fieldnames=headers)
    writer.writeheader()
    writer.writerows(rows)
    return out.getvalue().encode("utf-8-sig")


def record(key, country="IN", kind="gtfs_rt", bounds=(), **extras):
    return {"id": key, "location.country_code": country, "data_type": kind,
            **dict(zip(catalogs.BOX, bounds)), **extras}


def archive(files):
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as z:
        for name, value in files.items():
            z.writestr("atlas/" + name, json.dumps(value))
    return buffer.getvalue()


class CatalogueTests(unittest.TestCase):
    def test_reclaim_retains_changes_for_each_system(self):
        doc = systems()
        doc["systems"][0]["live_arrivals"] = True
        result = catalogs.reclaim(json.dumps(doc))
        self.assertIs(result["systems"]["kolkata"]["live_arrivals"], True)
        self.assertIs(result["systems"]["wbtc"]["live_arrivals"], False)

    def test_reclaim_rejects_missing_ids_and_ambiguous_flags(self):
        for change in ({"id": "renamed"}, {"id": "kolkata"}, {"alerts": "false"}, {"live_buses": None}):
            doc = systems()
            doc["systems"][1].update(change)
            with self.assertRaises(ValueError):
                catalogs.reclaim(json.dumps(doc))

    def test_mobility_linked_region_and_indian_rt_even_when_inactive(self):
        rows = [
            record("west", kind="gtfs", name="Kolkata, north"),
            record("unrelated", kind="gtfs", name="Delhi"),
            record("local", country="", static_reference="unrelated|west", status="inactive"),
            record("delhi", provider="Delhi Buses", entity_type="vp"),
        ]
        result = catalogs.mobility(spreadsheet(*rows))
        self.assertEqual([r["id"] for r in result["regional_matches"]], ["west", "local"])
        self.assertEqual([r["id"] for r in result["india_gtfs_rt"]], ["local", "delhi"])
        self.assertEqual(result["unresolved_static_ids"], [])

    def test_mobility_overlap_is_inclusive_and_separates_foreign_boxes(self):
        rows = [
            record("rail", kind="gtfs", bounds=(20, 25, 70, 90)),
            record("edge", country="", bounds=(22.2, 22.2, 88.75, 88.75)),
            record("broad", country="AU", bounds=(-40, 80, 0, 160)),
            record("west", country="US", name="West Bengal"),
            record("bad", country="IN", bounds=("NaN", 26, 87, 90), static_reference="absent"),
        ]
        result = catalogs.mobility(spreadsheet(*rows))
        self.assertEqual([r["id"] for r in result["regional_matches"]], ["rail", "edge", "west"])
        self.assertEqual(result["foreign_bbox_only_ids"], ["broad"])
        self.assertEqual(result["missing_or_invalid_bbox_count"], 2)
        self.assertEqual(result["unresolved_static_ids"], ["absent"])

    def test_mobility_rejects_invalid_or_duplicate_records(self):
        for data in (b"<html>error</html>", spreadsheet(), spreadsheet(record("x"), record("x"))):
            with self.assertRaises(ValueError):
                catalogs.mobility(data)

    def test_iudx_reports_metadata_without_treating_locations_as_etas(self):
        row = dict(id="pis", accessPolicy="SECURE", label="Display coordinates", personal="discard")
        result = catalogs.iudx(json.dumps(dict(title="Success", totalHits=1, results=[row])))
        self.assertEqual(result["metadata"], [dict(id="pis", accessPolicy="SECURE", label="Display coordinates")])
        with self.assertRaises(ValueError):
            catalogs.iudx(json.dumps(dict(title="Success", totalHits=2, results=[row])))

    def test_atlas_searches_top_level_operators_and_ignores_unrelated_files(self):
        data = archive({
            "feeds/vendor.dmfr.json": dict(operators=[dict(name="WBTC")], feeds=[dict(spec="gtfs")]),
            "feeds/other.dmfr.json": dict(feeds=[dict(spec="gtfs-rt")]),
            "docs/kolkata.json": dict(feeds=[]),
        })
        result = catalogs.atlas(data)
        self.assertEqual(result["file_count"], 2)
        self.assertEqual(result["worldwide_gtfs_rt_count"], 1)
        self.assertEqual(result["regional_text_matches"], [
            {"file": "atlas/feeds/vendor.dmfr.json", "gtfs_rt_records_in_file": 0}
        ])
        with self.assertRaises(ValueError):
            catalogs.atlas(archive({"unexpected/file.json": {"feeds": []}}))

    def test_json_cli_uses_only_catalogues_and_keeps_failures_distinct_from_empty_results(self):
        secret = "https://other.invalid/kolkata?secret=hidden"
        answers = {
            catalogs.RECLAIM: TimeoutError("provider timeout"),
            catalogs.MOBILITY: spreadsheet(record("x", **{"urls.direct_download": secret})),
            catalogs.ATLAS: archive({"feeds/a.json": dict(feeds=[dict(spec="gtfs-rt")])}),
        }
        def fixture(url):
            if url.startswith(catalogs.IUDX + "?"):
                return json.dumps(dict(title="Success", totalHits=0, results=[]))
            if isinstance(answers[url], Exception):
                raise answers[url]
            return answers[url]

        for expected in (2, 0):
            output = io.StringIO()
            with patch.object(catalogs, "fetch", side_effect=fixture) as fetch, contextlib.redirect_stdout(output):
                self.assertEqual(catalogs.main(["--json"]), expected)
            self.assertEqual(fetch.call_count, len(catalogs.CHECKS))
            self.assertNotIn("hidden", output.getvalue())
            report = json.loads(output.getvalue())
            self.assertEqual("error" in report["checks"]["reclaim"], bool(expected))
            self.assertEqual(report["checks"]["iudx_wbtc"]["result"]["total"], 0)
            answers[catalogs.RECLAIM] = json.dumps(systems())


if __name__ == "__main__":
    unittest.main()
