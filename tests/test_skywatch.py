"""Unit tests for Skywatch using Python standard library only (no external deps)."""

import json
import os
import sys
import tempfile
import unittest

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)

import backend  # noqa: E402


class TestSkywatchBackend(unittest.TestCase):
    def test_sanitize_text_neutralizes_markup_and_control_chars(self):
        self.assertEqual(
            backend.sanitize_text('<img src="https://evil.invalid/x">DAL123\n\t', 64),
            'img src="https://evil.invalid/x"DAL123',
        )
        self.assertEqual(
            backend.sanitize_text("<script>alert(1)</script>"),
            "scriptalert(1)/script",
        )
        self.assertEqual(backend.sanitize_text("  N123AB \r\n "), "N123AB")
        self.assertEqual(backend.sanitize_text("ABCDEFGHIJK", 6), "ABCDE…")

    def test_parse_opensky_payload_and_aliases(self):
        payload = {
            "time": 1795703732,
            "states": [
                ["80162a", "IGO5YC  ", "India", 0, 0, 79.83, 13.52, 10000, False, 200, 292.6, 5.0, None, None, "0232", False, 0],
                ["bad!", "X", "Nowhere", 0, 0, 0, 0, 0, False, 0, 0, 0],
                ["480001", "<b>KLM1</b>", "<img src=x>Kingdom of the Netherlands", 0, 0, 4.7, 52.3, 0, True, 10, 90, 0, None, None, "1200", False, 0],
            ],
        }
        rows = backend.parse_opensky_payload(payload)
        self.assertEqual(len(rows), 2)
        self.assertEqual(rows[0]["country"], "India")
        self.assertEqual(rows[0]["callsign"], "IGO5YC")
        self.assertTrue(32000 < rows[0]["alt"] < 33000)
        self.assertEqual(rows[1]["country"], "img src=xKingdom of the Netherlands")
        self.assertEqual(rows[1]["callsign"], "bKLM1/b")
        self.assertTrue(rows[1]["onGround"])

        self.assertEqual(backend.normalize_country_name("Russian Federation"), "Russia")
        self.assertEqual(backend.normalize_country_name("Republic of Korea"), "South Korea")

    def test_merge_raw_feeds_combines_opensky_and_adsb_with_country_stats(self):
        opensky = json.dumps({
            "states": [
                ["111111", "BAW117 ", "United Kingdom", 0, 0, -0.5, 51.5, 10000, False, 220, 270, 0, None, None, "1000", False, 0],
                ["80162a", "IGO5YC ", "India", 0, 0, 77.2, 28.5, 9000, False, 210, 120, 0, None, None, "0232", False, 0],
            ]
        })
        adsb_mil = json.dumps({
            "ac": [{"hex": "111111", "t": "C17", "r": "ZZ171", "lat": 51.5, "lon": -0.5, "alt_baro": 33000, "dbFlags": 1}]
        })
        res = backend.merge_raw_feeds([opensky, adsb_mil], max_items=100)
        self.assertEqual(res["totalCount"], 2)
        self.assertEqual(res["countryStats"]["India"], 1)
        self.assertEqual(res["countryStats"]["United Kingdom"], 1)
        baw = next(a for a in res["allAircraft"] if a["hex"] == "111111")
        self.assertEqual(baw["country"], "United Kingdom")
        self.assertEqual(baw["type"], "C17")
        self.assertTrue(baw["military"])

    def test_parse_routeset_text_sanitizes_output(self):
        raw = json.dumps([{
            "airport_codes": "DEL-BOM",
            "_airports": [
                {"iata": "DEL", "location": "<b>Delhi</b>"},
                {"iata": "BOM", "location": "Mumbai"},
            ],
        }])
        route = backend.parse_routeset_text(raw)
        self.assertEqual(route["summary"], "DEL → BOM")

    def test_save_cache_atomic_roundtrip(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = os.path.join(tmp, "sub", "flights.json")
            payload = {"savedAt": 12345, "totalCount": 1, "ac": [{"hex": "80162a"}]}
            backend.save_cache_atomic(payload, path=path)
            with open(path, "r", encoding="utf-8") as fh:
                loaded = json.load(fh)
            self.assertEqual(loaded, payload)

    def test_manifest_and_assets_are_valid(self):
        with open(os.path.join(ROOT, "manifest.json"), "r", encoding="utf-8") as fh:
            manifest = json.load(fh)
        self.assertEqual(manifest["schemaVersion"], 1)
        self.assertEqual(manifest["id"], "codesdilkhush.skywatch")
        with open(os.path.join(ROOT, "data", "countries.json"), "r", encoding="utf-8") as fh:
            countries = json.load(fh)
        self.assertGreater(len(countries), 150)
        self.assertTrue(any(c["n"] == "India" for c in countries))
        with open(os.path.join(ROOT, "data", "oceans.json"), "r", encoding="utf-8") as fh:
            oceans = json.load(fh)
        self.assertGreater(len(oceans), 10)


if __name__ == "__main__":
    unittest.main()
