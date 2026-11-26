#!/usr/bin/env python3
"""Zero-dependency Skywatch ADS-B flight backend using Python stdlib only."""

from concurrent.futures import ThreadPoolExecutor
import json
import math
import os
import re
import ssl
import sys
import tempfile
import time
import urllib.error
import urllib.request

MAX_HTTP_BYTES = 8 * 1024 * 1024
MAX_AIRCRAFT = 2200
MAX_TEXT_LEN = 64

COUNTRY_ALIASES = {
    "United States of America": "United States",
    "Kingdom of the Netherlands": "Netherlands",
    "Republic of Korea": "South Korea",
    "Russian Federation": "Russia",
    "Czech Republic": "Czechia",
    "Viet Nam": "Vietnam",
    "Libyan Arab Jamahiriya": "Libya",
    "United Republic of Tanzania": "Tanzania",
    "Islamic Republic of Iran": "Iran",
    "Dominican Republic": "Dominican Rep.",
    "Syrian Arab Republic": "Syria",
    "Lao People's Democratic Republic": "Laos",
    "Republic of Moldova": "Moldova",
    "Brunei Darussalam": "Brunei",
    "Bosnia and Herzegovina": "Bosnia and Herz.",
}

ICAO_RANGES = (
    (0xA00000, 0xAFFFFF, "United States"),
    (0xC00000, 0xC3FFFF, "Canada"),
    (0x400000, 0x43FFFF, "United Kingdom"),
    (0x380000, 0x3BFFFF, "France"),
    (0x3C0000, 0x3FFFFF, "Germany"),
    (0x300000, 0x33FFFF, "Italy"),
    (0x340000, 0x37FFFF, "Spain"),
    (0x480000, 0x487FFF, "Netherlands"),
    (0x4B0000, 0x4B7FFF, "Switzerland"),
    (0x4BA000, 0x4BFFFF, "Turkey"),
    (0x440000, 0x447FFF, "Austria"),
    (0x448000, 0x44FFFF, "Belgium"),
    (0x458000, 0x45FFFF, "Denmark"),
    (0x460000, 0x467FFF, "Finland"),
    (0x468000, 0x46FFFF, "Greece"),
    (0x478000, 0x47FFFF, "Norway"),
    (0x488000, 0x48FFFF, "Poland"),
    (0x490000, 0x497FFF, "Portugal"),
    (0x4A0000, 0x4A7FFF, "Romania"),
    (0x4A8000, 0x4AFFFF, "Sweden"),
    (0x4CA000, 0x4CFFFF, "Ireland"),
    (0x800000, 0x803FFF, "India"),
    (0x780000, 0x7BFFFF, "China"),
    (0x840000, 0x87FFFF, "Japan"),
    (0x718000, 0x71FFFF, "South Korea"),
    (0x7C0000, 0x7FFFFF, "Australia"),
    (0xC80000, 0xC87FFF, "New Zealand"),
    (0x896000, 0x896FFF, "United Arab Emirates"),
    (0x06A000, 0x06A3FF, "Qatar"),
    (0x710000, 0x717FFF, "Saudi Arabia"),
    (0x768000, 0x76FFFF, "Singapore"),
    (0x880000, 0x887FFF, "Thailand"),
    (0x8A0000, 0x8A7FFF, "Indonesia"),
    (0x750000, 0x757FFF, "Malaysia"),
    (0xE40000, 0xE7FFFF, "Brazil"),
    (0x0D0000, 0x0D7FFF, "Mexico"),
    (0xE00000, 0xE3FFFF, "Argentina"),
    (0x008000, 0x00FFFF, "South Africa"),
    (0x010000, 0x017FFF, "Egypt"),
    (0x100000, 0x1FFFFF, "Russia"),
)

HEX_RE = re.compile(r"^[0-9a-fA-F]{1,8}$")
CALLSIGN_RE = re.compile(r"^[A-Za-z0-9]{2,10}$")
ALLOWED_FEED_URLS = {
    "world": (
        "https://opensky-network.org/api/states/all",
        "https://api.adsb.lol/v2/mil",
    ),
    "mil": ("https://api.adsb.lol/v2/mil",),
    "ladd": ("https://api.adsb.lol/v2/ladd",),
    "pia": ("https://api.adsb.lol/v2/pia",),
}
ROUTESET_URL = "https://api.adsb.lol/api/0/routeset"


def clamp(val, lo, hi):
    try:
        n = float(val)
    except (TypeError, ValueError):
        return lo
    if not math.isfinite(n):
        return lo
    return lo if n < lo else (hi if n > hi else n)


def sanitize_text(value, max_len=MAX_TEXT_LEN):
    if value is None:
        return ""
    s = str(value)
    s = re.sub(r"[\x00-\x1f\x7f]", " ", s)
    s = s.replace("<", "").replace(">", "")
    s = re.sub(r"\s+", " ", s).strip()
    if len(s) > max_len:
        s = s[: max_len - 1] + "…"
    return s


def normalize_country_name(name):
    s = sanitize_text(name, 48)
    if not s:
        return ""
    return COUNTRY_ALIASES.get(s, s)


def country_from_hex(hex_str):
    try:
        val = int(hex_str, 16)
    except (TypeError, ValueError):
        return ""
    for lo, hi, country in ICAO_RANGES:
        if lo <= val <= hi:
            return country
    return ""


def normalize_feed_mode(mode):
    m = str(mode or "").strip().lower()
    return m if m in ALLOWED_FEED_URLS else "world"


def is_emergency_squawk(squawk, emergency):
    sq = str(squawk or "").strip()
    if sq in ("7700", "7600", "7500"):
        return True
    em = str(emergency or "").strip().lower()
    return em not in ("", "none", "unknown")


def parse_altitude(raw):
    if raw == "ground":
        return 0, True
    if raw is None or isinstance(raw, bool):
        return None, False
    try:
        n = float(raw)
    except (TypeError, ValueError):
        return None, False
    if not math.isfinite(n):
        return None, False
    return round(clamp(n, -2000, 120000)), n <= 0


def normalize_aircraft_record(item):
    if not isinstance(item, dict):
        return None
    hex_id = str(item.get("hex") or "").strip().lower()
    if not HEX_RE.match(hex_id):
        return None

    try:
        lat = float(item.get("lat"))
        lon = float(item.get("lon"))
    except (TypeError, ValueError):
        return None
    if not (math.isfinite(lat) and math.isfinite(lon)):
        return None
    if not (-90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0):
        return None

    alt_raw = item.get("alt")
    if alt_raw is None:
        alt_raw = item.get("alt_baro")
    if alt_raw is None:
        alt_raw = item.get("alt_geom")
    alt_val, on_ground = parse_altitude(alt_raw)
    if item.get("onGround") is True:
        on_ground = True

    gs = None
    if item.get("gs") is not None:
        try:
            gs_f = float(item["gs"])
            if math.isfinite(gs_f):
                gs = round(clamp(gs_f, 0, 3500), 1)
        except (TypeError, ValueError):
            pass

    track = None
    if item.get("track") is not None:
        try:
            tr_f = float(item["track"])
            if math.isfinite(tr_f):
                track = round(tr_f % 360.0, 2)
        except (TypeError, ValueError):
            pass

    vrate = None
    v_raw = item.get("vrate") if item.get("vrate") is not None else item.get("baro_rate")
    if v_raw is not None:
        try:
            vr_f = float(v_raw)
            if math.isfinite(vr_f):
                vrate = round(clamp(vr_f, -30000, 30000))
        except (TypeError, ValueError):
            pass

    db_flags = 0
    try:
        db_flags = int(item.get("dbFlags") or 0)
    except (TypeError, ValueError):
        db_flags = 0

    callsign = sanitize_text(
        item.get("callsign") if item.get("callsign") is not None else item.get("flight"), 16
    )
    reg = sanitize_text(
        item.get("reg") if item.get("reg") is not None else item.get("r"), 16
    )
    ac_type = sanitize_text(
        item.get("type") if item.get("type") is not None else item.get("t"), 12
    )

    return {
        "hex": hex_id,
        "callsign": callsign,
        "reg": reg,
        "type": ac_type,
        "country": normalize_country_name(item.get("country") or ""),
        "lat": round(lat, 5),
        "lon": round(lon, 5),
        "alt": alt_val,
        "onGround": on_ground,
        "gs": gs,
        "track": track,
        "vrate": vrate,
        "squawk": sanitize_text(item.get("squawk") or "", 8),
        "emergency": sanitize_text(item.get("emergency") or "none", 16).lower(),
        "category": sanitize_text(item.get("category") or "", 8),
        "military": bool(item.get("military") is True or (db_flags & 1)),
        "pia": bool(item.get("pia") is True or (db_flags & 4)),
        "ladd": bool(item.get("ladd") is True or (db_flags & 8)),
    }


def parse_opensky_payload(parsed):
    states = parsed.get("states") if isinstance(parsed, dict) else None
    if not isinstance(states, list):
        return []
    out = []
    for s in states:
        if not isinstance(s, list) or len(s) < 12:
            continue
        hex_id = str(s[0] or "").strip().lower()
        if not HEX_RE.match(hex_id):
            continue
        try:
            lon = float(s[5])
            lat = float(s[6])
        except (TypeError, ValueError):
            continue
        if not (math.isfinite(lat) and math.isfinite(lon)):
            continue
        if not (-90.0 <= lat <= 90.0 and -180.0 <= lon <= 180.0):
            continue

        on_ground = s[8] is True
        alt_m = s[7] if s[7] is not None else (s[13] if len(s) > 13 else None)
        alt_ft = 0 if on_ground else None
        if not on_ground and alt_m is not None:
            try:
                am = float(alt_m)
                if math.isfinite(am):
                    alt_ft = round(clamp(am * 3.28084, -2000, 120000))
            except (TypeError, ValueError):
                pass

        gs_kt = None
        if s[9] is not None:
            try:
                gf = float(s[9])
                if math.isfinite(gf):
                    gs_kt = round(clamp(gf * 1.94384, 0, 3500))
            except (TypeError, ValueError):
                pass

        track = None
        if s[10] is not None:
            try:
                tf = float(s[10])
                if math.isfinite(tf):
                    track = round(tf % 360.0, 2)
            except (TypeError, ValueError):
                pass

        vrate_fpm = None
        if s[11] is not None:
            try:
                vf = float(s[11])
                if math.isfinite(vf):
                    vrate_fpm = round(clamp(vf * 196.8504, -30000, 30000))
            except (TypeError, ValueError):
                pass

        squawk = sanitize_text(s[14] if len(s) > 14 else "", 8)
        out.append({
            "hex": hex_id,
            "callsign": sanitize_text(s[1] or "", 16),
            "reg": "",
            "type": "",
            "country": normalize_country_name(s[2] or "") or country_from_hex(hex_id),
            "lat": round(lat, 5),
            "lon": round(lon, 5),
            "alt": alt_ft,
            "onGround": on_ground,
            "gs": gs_kt,
            "track": track,
            "vrate": vrate_fpm,
            "squawk": squawk,
            "emergency": "none",
            "category": "",
            "military": False,
            "pia": False,
            "ladd": False,
        })
    return out


def parse_feed_text(raw_text):
    text = str(raw_text or "").strip()
    if not text or not text.startswith("{"):
        return []
    try:
        parsed = json.loads(text)
    except ValueError:
        return []
    if not isinstance(parsed, dict):
        return []
    if isinstance(parsed.get("states"), list):
        return parse_opensky_payload(parsed)
    ac_list = parsed.get("ac")
    if not isinstance(ac_list, list):
        return []
    out = []
    for item in ac_list[:12000]:
        rec = normalize_aircraft_record(item)
        if rec:
            out.append(rec)
    return out


def _record_richness(a):
    score = 0
    if a["callsign"]:
        score += 4
    if a["country"]:
        score += 2
    if a["type"]:
        score += 3
    if a["reg"]:
        score += 2
    if a["alt"] is not None:
        score += 2
    if a["track"] is not None:
        score += 1
    if a["military"]:
        score += 1
    return score


def compute_country_stats(aircraft_list):
    counts = {}
    for a in aircraft_list:
        c = a.get("country")
        if c:
            counts[c] = counts.get(c, 0) + 1
    return counts


def sample_balanced(aircraft_list, max_items=MAX_AIRCRAFT):
    if len(aircraft_list) <= max_items:
        return list(aircraft_list)
    buckets = {}
    keys = []
    for a in aircraft_list:
        gx = int((a["lon"] + 180.0) // 15.0)
        gy = int((a["lat"] + 90.0) // 15.0)
        k = (gx, gy)
        if k not in buckets:
            buckets[k] = []
            keys.append(k)
        buckets[k].append(a)
    out = []
    layer = 0
    while len(out) < max_items:
        added = False
        for k in keys:
            b = buckets[k]
            if layer < len(b):
                out.append(b[layer])
                added = True
                if len(out) >= max_items:
                    break
        if not added:
            break
        layer += 1
    return out


def merge_raw_feeds(raw_texts, max_items=MAX_AIRCRAFT):
    by_hex = {}
    for raw in raw_texts:
        for item in parse_feed_text(raw):
            hx = item["hex"]
            prev = by_hex.get(hx)
            if prev is None:
                by_hex[hx] = item
            else:
                richer, other = (item, prev) if _record_richness(item) >= _record_richness(prev) else (prev, item)
                richer["country"] = richer["country"] or other["country"]
                richer["type"] = richer["type"] or other["type"]
                richer["reg"] = richer["reg"] or other["reg"]
                richer["callsign"] = richer["callsign"] or other["callsign"]
                richer["military"] = prev["military"] or item["military"]
                richer["ladd"] = prev["ladd"] or item["ladd"]
                richer["pia"] = prev["pia"] or item["pia"]
                by_hex[hx] = richer

    full_list = list(by_hex.values())
    for entry in full_list:
        if not entry["country"]:
            entry["country"] = country_from_hex(entry["hex"])

    full_list.sort(
        key=lambda a: (
            0 if is_emergency_squawk(a["squawk"], a["emergency"]) else 1,
            -(a["alt"] if a["alt"] is not None else -9999),
            a["callsign"] or a["hex"],
        )
    )
    country_stats = compute_country_stats(full_list)
    sampled = sample_balanced(full_list, max_items)
    return {
        "allAircraft": full_list,
        "aircraft": sampled,
        "totalCount": len(full_list),
        "countryStats": country_stats,
    }


def parse_routeset_text(raw_text):
    text = str(raw_text or "").strip()
    if not text:
        return None
    try:
        parsed = json.loads(text)
    except ValueError:
        return None
    if not isinstance(parsed, list) or not parsed:
        return None
    first = parsed[0]
    if not isinstance(first, dict):
        return None
    airports = first.get("_airports")
    if not isinstance(airports, list) or len(airports) < 2:
        code = sanitize_text(first.get("airport_codes") or "", 24)
        return {"summary": code} if code else None
    orig = airports[0] if isinstance(airports[0], dict) else {}
    dest = airports[-1] if isinstance(airports[-1], dict) else {}
    orig_code = sanitize_text(orig.get("iata") or orig.get("icao") or "", 8)
    dest_code = sanitize_text(dest.get("iata") or dest.get("icao") or "", 8)
    if not orig_code and not dest_code:
        return None
    return {"summary": f"{orig_code} → {dest_code}"}


def _http_get(url, timeout=12):
    if not url.startswith("https://"):
        raise ValueError("Only HTTPS endpoints are permitted")
    ctx = ssl.create_default_context()
    req = urllib.request.Request(
        url,
        headers={"User-Agent": "omarchy-skywatch/1.0", "Accept": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=timeout, context=ctx) as resp:
        data = resp.read(MAX_HTTP_BYTES + 1)
        if len(data) > MAX_HTTP_BYTES:
            raise ValueError("Response exceeded maximum allowed size")
        return data.decode("utf-8", errors="replace")


def _http_post_json(url, payload, timeout=6):
    if not url.startswith("https://"):
        raise ValueError("Only HTTPS endpoints are permitted")
    ctx = ssl.create_default_context()
    body = json.dumps(payload).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=body,
        method="POST",
        headers={
            "User-Agent": "omarchy-skywatch/1.0",
            "Content-Type": "application/json",
            "Accept": "application/json",
        },
    )
    with urllib.request.urlopen(req, timeout=timeout, context=ctx) as resp:
        data = resp.read(262144 + 1)
        if len(data) > 262144:
            return ""
        return data.decode("utf-8", errors="replace")


def cache_file_path():
    base = os.environ.get("XDG_CACHE_HOME") or os.path.join(os.path.expanduser("~"), ".cache")
    return os.path.join(base, "codesdilkhush.skywatch", "flights.json")


def save_cache_atomic(payload, path=None):
    target = path or cache_file_path()
    parent = os.path.dirname(target)
    os.makedirs(parent, mode=0o700, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".flights.", suffix=".tmp", dir=parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(payload, fh, separators=(",", ":"))
        os.chmod(tmp_path, 0o600)
        os.replace(tmp_path, target)
    finally:
        if os.path.exists(tmp_path):
            try:
                os.unlink(tmp_path)
            except OSError:
                pass


def fetch_feed(mode="world"):
    norm_mode = normalize_feed_mode(mode)
    urls = ALLOWED_FEED_URLS[norm_mode]
    raw_texts = []
    with ThreadPoolExecutor(max_workers=len(urls)) as pool:
        futures = [pool.submit(_http_get, u) for u in urls]
        for fut in futures:
            try:
                raw_texts.append(fut.result())
            except (urllib.error.URLError, TimeoutError, ValueError, OSError):
                pass
    if not raw_texts:
        return {"ok": False, "error": "network"}

    merged = merge_raw_feeds(raw_texts, MAX_AIRCRAFT)
    if merged["totalCount"] == 0:
        return {"ok": False, "error": "network"}

    saved_at = int(time.time() * 1000)
    cache_payload = {
        "savedAt": saved_at,
        "feedMode": norm_mode,
        "totalCount": merged["totalCount"],
        "countryStats": merged["countryStats"],
        "ac": merged["allAircraft"],
    }
    try:
        save_cache_atomic(cache_payload)
    except OSError:
        pass

    return {
        "ok": True,
        "savedAt": saved_at,
        "feedMode": norm_mode,
        "totalCount": merged["totalCount"],
        "countryStats": merged["countryStats"],
        "aircraft": merged["aircraft"],
        "allAircraft": merged["allAircraft"],
    }


def lookup_route(callsign, lat, lon):
    cs = sanitize_text(callsign, 12).upper()
    if not CALLSIGN_RE.match(cs):
        return None
    try:
        lat_f = round(float(lat), 3)
        lon_f = round(float(lon), 3)
    except (TypeError, ValueError):
        return None
    if not (math.isfinite(lat_f) and math.isfinite(lon_f)):
        return None
    try:
        raw = _http_post_json(
            ROUTESET_URL,
            {"planes": [{"callsign": cs, "lat": lat_f, "lng": lon_f}]},
        )
        return parse_routeset_text(raw)
    except (urllib.error.URLError, TimeoutError, ValueError, OSError):
        return None


def main(argv):
    if len(argv) < 2:
        print(json.dumps({"ok": False, "error": "usage"}))
        return 1
    cmd = argv[1]
    if cmd == "fetch":
        mode = argv[2] if len(argv) > 2 else "world"
        res = fetch_feed(mode)
        print(json.dumps(res, separators=(",", ":")))
        return 0 if res.get("ok") else 1
    if cmd == "route" and len(argv) >= 5:
        res = lookup_route(argv[2], argv[3], argv[4])
        print(json.dumps({"route": res}, separators=(",", ":")))
        return 0
    print(json.dumps({"ok": False, "error": "usage"}))
    return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
