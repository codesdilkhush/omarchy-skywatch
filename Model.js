.pragma library

var DEG = Math.PI / 180.0
var SPLIT_MARKER = "\n__SKYWATCH_SPLIT__\n"
var MAX_AIRCRAFT = 2200
var MAX_TEXT_LEN = 64

var WORLD_HUBS = [
  { code: "JFK", lat: 40.64, lon: -73.78 },
  { code: "LHR", lat: 51.50, lon: -0.12 },
  { code: "DXB", lat: 25.25, lon: 55.36 },
  { code: "DEL", lat: 28.56, lon: 77.10 },
  { code: "SIN", lat: 1.36, lon: 103.99 },
  { code: "HND", lat: 35.55, lon: 139.78 }
]

var ALTITUDE_STOPS = [
  { alt: 0,     r: 249, g: 115, b: 22  },
  { alt: 2000,  r: 234, g: 179, b: 8   },
  { alt: 8000,  r: 34,  g: 197, b: 94  },
  { alt: 16000, r: 6,   g: 182, b: 212 },
  { alt: 28000, r: 59,  g: 130, b: 246 },
  { alt: 40000, r: 168, g: 85,  b: 247 }
]

// Compact ICAO 24-bit hex ranges for deriving country on adsb.lol feeds.
var ICAO_RANGES = [
  [0xA00000, 0xAFFFFF, "United States"],
  [0xC00000, 0xC3FFFF, "Canada"],
  [0x400000, 0x43FFFF, "United Kingdom"],
  [0x380000, 0x3BFFFF, "France"],
  [0x3C0000, 0x3FFFFF, "Germany"],
  [0x300000, 0x33FFFF, "Italy"],
  [0x340000, 0x37FFFF, "Spain"],
  [0x480000, 0x487FFF, "Netherlands"],
  [0x4B0000, 0x4B7FFF, "Switzerland"],
  [0x4BA000, 0x4BFFFF, "Turkey"],
  [0x440000, 0x447FFF, "Austria"],
  [0x448000, 0x44FFFF, "Belgium"],
  [0x458000, 0x45FFFF, "Denmark"],
  [0x460000, 0x467FFF, "Finland"],
  [0x468000, 0x46FFFF, "Greece"],
  [0x478000, 0x47FFFF, "Norway"],
  [0x488000, 0x48FFFF, "Poland"],
  [0x490000, 0x497FFF, "Portugal"],
  [0x4A0000, 0x4A7FFF, "Romania"],
  [0x4A8000, 0x4AFFFF, "Sweden"],
  [0x4CA000, 0x4CFFFF, "Ireland"],
  [0x800000, 0x803FFF, "India"],
  [0x780000, 0x7BFFFF, "China"],
  [0x840000, 0x87FFFF, "Japan"],
  [0x718000, 0x71FFFF, "South Korea"],
  [0x7C0000, 0x7FFFFF, "Australia"],
  [0xC80000, 0xC87FFF, "New Zealand"],
  [0x896000, 0x896FFF, "United Arab Emirates"],
  [0x06A000, 0x06A3FF, "Qatar"],
  [0x710000, 0x717FFF, "Saudi Arabia"],
  [0x768000, 0x76FFFF, "Singapore"],
  [0x880000, 0x887FFF, "Thailand"],
  [0x8A0000, 0x8A7FFF, "Indonesia"],
  [0x750000, 0x757FFF, "Malaysia"],
  [0xE40000, 0xE7FFFF, "Brazil"],
  [0x0D0000, 0x0D7FFF, "Mexico"],
  [0xE00000, 0xE3FFFF, "Argentina"],
  [0x008000, 0x00FFFF, "South Africa"],
  [0x010000, 0x017FFF, "Egypt"],
  [0x100000, 0x1FFFFF, "Russia"]
]

function normalizeCountryName(name) {
  var s = sanitizeText(name || "", 48)
  if (!s) return ""
  var aliases = {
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
    "Bosnia and Herzegovina": "Bosnia and Herz."
  }
  return aliases[s] || s
}

function countryFromHex(hex) {
  var val = parseInt(String(hex || ""), 16)
  if (!isFinite(val)) return ""
  for (var i = 0; i < ICAO_RANGES.length; i++) {
    if (val >= ICAO_RANGES[i][0] && val <= ICAO_RANGES[i][1]) return ICAO_RANGES[i][2]
  }
  return ""
}

function decimateRing(ring, keepEvery, minPoints) {
  var step = keepEvery === undefined ? 2 : keepEvery
  var floor = minPoints === undefined ? 8 : minPoints
  var n = ring.length / 2
  if (step < 2 || n <= floor) return ring
  var out = []
  for (var i = 0; i < n; i += step) out.push(ring[i * 2], ring[i * 2 + 1])
  var lastI = (n - 1) * 2
  if (out[out.length - 2] !== ring[lastI] || out[out.length - 1] !== ring[lastI + 1])
    out.push(ring[lastI], ring[lastI + 1])
  return out
}

function clamp(v, lo, hi) {
  var n = Number(v)
  if (!isFinite(n)) return lo
  return n < lo ? lo : (n > hi ? hi : n)
}

function normalizeLon(lon) {
  var n = Number(lon)
  if (!isFinite(n)) return 0
  n = ((n + 180) % 360 + 360) % 360 - 180
  return n === -180 ? 180 : n
}

function clampLat(lat) {
  return clamp(lat, -85.0, 85.0)
}

function sanitizeText(value, maxLen) {
  var limit = maxLen && maxLen > 0 ? maxLen : MAX_TEXT_LEN
  var s = String(value === undefined || value === null ? "" : value)
  s = s.replace(/[\u0000-\u001F\u007F]/g, " ")
  s = s.replace(/[<>]/g, "")
  s = s.replace(/\s+/g, " ").trim()
  if (s.length > limit) s = s.slice(0, limit - 1) + "…"
  return s
}

function isValidHex(hex) {
  return /^[0-9a-fA-F]{1,8}$/.test(String(hex || "").trim())
}

function isValidSearchQuery(query) {
  return /^[A-Za-z0-9-]{1,12}$/.test(String(query || "").trim())
}

function normalizeFeedMode(mode) {
  var m = String(mode || "").toLowerCase().trim()
  if (m === "viewport" || m === "mil" || m === "ladd" || m === "pia" || m === "search") return m
  return "world"
}

function buildSearchUrl(query, searchKind) {
  var clean = String(query || "").trim().toUpperCase()
  if (!isValidSearchQuery(clean)) return ""
  var kind = String(searchKind || "auto").toLowerCase()
  if (kind === "hex" || (kind === "auto" && /^[0-9A-F]{6}$/.test(clean) && /[A-F]/.test(clean) && !/^[A-Z]{3}/.test(clean))) {
    return "https://api.adsb.lol/v2/hex/" + clean.toLowerCase()
  }
  if (kind === "squawk" || (kind === "auto" && /^[0-7]{4}$/.test(clean))) {
    return "https://api.adsb.lol/v2/squawk/" + clean
  }
  if (kind === "reg" || (kind === "auto" && clean.indexOf("-") !== -1)) {
    return "https://api.adsb.lol/v2/reg/" + clean
  }
  if (kind === "type") {
    return "https://api.adsb.lol/v2/type/" + clean
  }
  return "https://api.adsb.lol/v2/callsign/" + clean
}

function buildFeedUrls(mode, lat, lon, radiusNm, searchQuery, searchKind) {
  var m = normalizeFeedMode(mode)
  if (m === "mil") return ["https://api.adsb.lol/v2/mil"]
  if (m === "ladd") return ["https://api.adsb.lol/v2/ladd"]
  if (m === "pia") return ["https://api.adsb.lol/v2/pia"]
  if (m === "search") {
    var u = buildSearchUrl(searchQuery, searchKind)
    return u ? [u] : []
  }
  if (m === "viewport") {
    var rLat = clamp(lat, -90, 90).toFixed(4)
    var rLon = normalizeLon(lon).toFixed(4)
    var dist = Math.round(clamp(radiusNm || 250, 25, 250))
    return ["https://api.adsb.lol/v2/lat/" + rLat + "/lon/" + rLon + "/dist/" + dist]
  }
  var urls = [
    "https://opensky-network.org/api/states/all",
    "https://api.adsb.lol/v2/mil"
  ]
  return urls
}

function parseAltitude(raw) {
  if (raw === "ground") return { alt: 0, onGround: true }
  var n = Number(raw)
  if (!isFinite(n)) return { alt: null, onGround: false }
  return { alt: Math.round(clamp(n, -2000, 120000)), onGround: n <= 0 }
}

function normalizeAircraftRecord(item) {
  if (!item || typeof item !== "object") return null
  var hex = String(item.hex || "").trim().toLowerCase()
  if (!isValidHex(hex)) return null

  var lat = Number(item.lat)
  var lon = Number(item.lon)
  if (!isFinite(lat) || !isFinite(lon)) return null
  if (lat < -90 || lat > 90 || lon < -180 || lon > 180) return null

  var altInfo = parseAltitude(item.alt !== undefined ? item.alt : (item.alt_baro !== undefined ? item.alt_baro : item.alt_geom))
  var gs = item.gs !== undefined && item.gs !== null && isFinite(Number(item.gs))
    ? clamp(Number(item.gs), 0, 3500) : null
  var track = item.track !== undefined && item.track !== null && isFinite(Number(item.track))
    ? ((Number(item.track) % 360) + 360) % 360 : null
  var vrateRaw = item.vrate !== undefined ? item.vrate : item.baro_rate
  var vrate = vrateRaw !== undefined && vrateRaw !== null && isFinite(Number(vrateRaw))
    ? Math.round(clamp(Number(vrateRaw), -30000, 30000)) : null

  var dbFlags = Number(item.dbFlags) || 0
  var country = normalizeCountryName(item.country || "")

  return {
    hex: hex,
    callsign: sanitizeText(item.callsign !== undefined ? item.callsign : (item.flight || ""), 16),
    reg: sanitizeText(item.reg !== undefined ? item.reg : (item.r || ""), 16),
    type: sanitizeText(item.type !== undefined ? item.type : (item.t || ""), 12),
    country: country,
    lat: lat,
    lon: lon,
    alt: altInfo.alt,
    onGround: item.onGround === true || altInfo.onGround,
    gs: gs,
    track: track,
    vrate: vrate,
    squawk: sanitizeText(item.squawk || "", 8),
    emergency: sanitizeText(item.emergency || "none", 16).toLowerCase(),
    category: sanitizeText(item.category || "", 8),
    military: item.military === true || (dbFlags & 1) !== 0,
    pia: item.pia === true || (dbFlags & 4) !== 0,
    ladd: item.ladd === true || (dbFlags & 8) !== 0
  }
}

function parseOpenSkyResponse(rawText) {
  var text = String(rawText || "").trim()
  if (!text || text.charAt(0) !== "{") return []
  var parsed
  try {
    parsed = JSON.parse(text)
  } catch (e) {
    return []
  }
  if (!parsed || !Array.isArray(parsed.states)) return []
  var out = []
  var rows = parsed.states
  for (var i = 0; i < rows.length; i++) {
    var s = rows[i]
    if (!Array.isArray(s) || s.length < 12) continue
    var hex = String(s[0] || "").trim().toLowerCase()
    if (!isValidHex(hex)) continue
    var lon = Number(s[5])
    var lat = Number(s[6])
    if (!isFinite(lat) || !isFinite(lon) || lat < -90 || lat > 90 || lon < -180 || lon > 180) continue
    var altM = s[7] !== null && s[7] !== undefined ? Number(s[7]) : (s[13] !== null && s[13] !== undefined ? Number(s[13]) : NaN)
    var onGround = s[8] === true
    var altFt = onGround ? 0 : (isFinite(altM) ? Math.round(clamp(altM * 3.28084, -2000, 120000)) : null)
    var gsKt = s[9] !== null && s[9] !== undefined && isFinite(Number(s[9]))
      ? Math.round(clamp(Number(s[9]) * 1.94384, 0, 3500)) : null
    var track = s[10] !== null && s[10] !== undefined && isFinite(Number(s[10]))
      ? ((Number(s[10]) % 360) + 360) % 360 : null
    var vrateFpm = s[11] !== null && s[11] !== undefined && isFinite(Number(s[11]))
      ? Math.round(clamp(Number(s[11]) * 196.8504, -30000, 30000)) : null

    out.push({
      hex: hex,
      callsign: sanitizeText(s[1] || "", 16),
      reg: "",
      type: "",
      country: normalizeCountryName(s[2] || "") || countryFromHex(hex),
      lat: lat,
      lon: lon,
      alt: altFt,
      onGround: onGround,
      gs: gsKt,
      track: track,
      vrate: vrateFpm,
      squawk: sanitizeText(s[14] || "", 8),
      emergency: "none",
      category: "",
      military: false,
      pia: false,
      ladd: false
    })
  }
  return out
}

function parseAdsbResponse(rawText, maxItems) {
  var limit = maxItems && maxItems > 0 ? maxItems : 10000
  var text = String(rawText || "").trim()
  if (!text) return []
  var parsed
  try {
    parsed = JSON.parse(text)
  } catch (e) {
    return []
  }
  if (!parsed) return []
  if (Array.isArray(parsed.states)) return parseOpenSkyResponse(text)
  if (!Array.isArray(parsed.ac)) return []
  var out = []
  var count = Math.min(parsed.ac.length, limit)
  for (var i = 0; i < count; i++) {
    var rec = normalizeAircraftRecord(parsed.ac[i])
    if (rec) out.push(rec)
  }
  return out
}

function recordRichness(a) {
  var score = 0
  if (a.callsign) score += 4
  if (a.country) score += 2
  if (a.type) score += 3
  if (a.reg) score += 2
  if (a.alt !== null) score += 2
  if (a.track !== null) score += 1
  if (a.military) score += 1
  return score
}

// Compute per-country flight counts across the full global feed before sampling.
function computeCountryStats(list) {
  var counts = Object.create(null)
  if (!Array.isArray(list)) return counts
  for (var i = 0; i < list.length; i++) {
    var c = list[i].country
    if (!c) continue
    counts[c] = (counts[c] || 0) + 1
  }
  return counts
}

// Round-robin spatial sampling by 15x15 deg grid cell so every region of the
// world stays represented when capping rendered flights.
function sampleBalanced(list, maxItems) {
  if (!Array.isArray(list) || list.length <= maxItems) return list
  var buckets = Object.create(null)
  var keys = []
  for (var i = 0; i < list.length; i++) {
    var a = list[i]
    var gx = Math.floor((a.lon + 180) / 15)
    var gy = Math.floor((a.lat + 90) / 15)
    var k = gx + ":" + gy
    if (!buckets[k]) {
      buckets[k] = []
      keys.push(k)
    }
    buckets[k].push(a)
  }
  var out = []
  var layer = 0
  while (out.length < maxItems) {
    var added = false
    for (var j = 0; j < keys.length; j++) {
      var b = buckets[keys[j]]
      if (layer < b.length) {
        out.push(b[layer])
        added = true
        if (out.length >= maxItems) break
      }
    }
    if (!added) break
    layer += 1
  }
  return out
}

function mergeAircraftWithStats(rawOutput, maxItems) {
  var limit = maxItems && maxItems > 0 ? maxItems : MAX_AIRCRAFT
  var chunks = String(rawOutput || "").split(SPLIT_MARKER)
  var byHex = Object.create(null)
  var order = []

  for (var c = 0; c < chunks.length; c++) {
    var list = parseAdsbResponse(chunks[c], 12000)
    for (var i = 0; i < list.length; i++) {
      var item = list[i]
      var prev = byHex[item.hex]
      if (!prev) {
        byHex[item.hex] = item
        order.push(item.hex)
      } else {
        var richer = recordRichness(item) >= recordRichness(prev) ? item : prev
        var other = richer === item ? prev : item
        richer.country = richer.country || other.country
        richer.type = richer.type || other.type
        richer.reg = richer.reg || other.reg
        richer.callsign = richer.callsign || other.callsign
        richer.military = prev.military || item.military
        richer.ladd = prev.ladd || item.ladd
        richer.pia = prev.pia || item.pia
        byHex[item.hex] = richer
      }
    }
  }

  var fullList = []
  for (var k = 0; k < order.length; k++) {
    var entry = byHex[order[k]]
    if (!entry.country) entry.country = countryFromHex(entry.hex)
    fullList.push(entry)
  }
  var countryStats = computeCountryStats(fullList)
  var totalCount = fullList.length

  fullList.sort(function(a, b) {
    var eA = isEmergencySquawk(a.squawk, a.emergency) ? 1 : 0
    var eB = isEmergencySquawk(b.squawk, b.emergency) ? 1 : 0
    if (eA !== eB) return eB - eA
    var altA = a.alt === null ? -9999 : a.alt
    var altB = b.alt === null ? -9999 : b.alt
    if (altA !== altB) return altB - altA
    return String(a.callsign || a.hex).localeCompare(String(b.callsign || b.hex))
  })

  var sampled = sampleBalanced(fullList, limit)
  return {
    allAircraft: fullList,
    aircraft: sampled,
    totalCount: totalCount,
    countryStats: countryStats
  }
}

function mergeAircraftOutput(rawOutput, maxItems) {
  return mergeAircraftWithStats(rawOutput, maxItems).aircraft
}

function isEmergencySquawk(squawk, emergency) {
  var sq = String(squawk || "").trim()
  if (sq === "7700" || sq === "7600" || sq === "7500") return true
  var em = String(emergency || "").trim().toLowerCase()
  return em !== "" && em !== "none" && em !== "unknown"
}

function parseRoutesetResponse(rawText) {
  var text = String(rawText || "").trim()
  if (!text) return null
  var parsed
  try {
    parsed = JSON.parse(text)
  } catch (e) {
    return null
  }
  if (!Array.isArray(parsed) || parsed.length === 0) return null
  var first = parsed[0]
  if (!first || typeof first !== "object") return null
  var airports = Array.isArray(first._airports) ? first._airports : []
  if (airports.length < 2) {
    var routeCode = sanitizeText(first.airport_codes || "", 24)
    if (!routeCode) return null
    return { summary: routeCode }
  }
  var orig = airports[0] || {}
  var dest = airports[airports.length - 1] || {}
  var origCode = sanitizeText(orig.iata || orig.icao || "", 8)
  var destCode = sanitizeText(dest.iata || dest.icao || "", 8)
  if (!origCode && !destCode) return null
  return { summary: origCode + " → " + destCode }
}

// ------------------------------------------------ Country Geometry & Hit Test

function pointInFlatRing(lon, lat, ring) {
  var inside = false
  var n = ring.length / 2
  for (var i = 0, j = n - 1; i < n; j = i++) {
    var xi = ring[i * 2], yi = ring[i * 2 + 1]
    var xj = ring[j * 2], yj = ring[j * 2 + 1]
    var intersect = ((yi > lat) !== (yj > lat)) &&
      (lon < (xj - xi) * (lat - yi) / ((yj - yi) || 1e-12) + xi)
    if (intersect) inside = !inside
  }
  return inside
}

function countryAtLatLon(countries, lat, lon) {
  if (!Array.isArray(countries)) return null
  for (var i = 0; i < countries.length; i++) {
    var c = countries[i]
    var b = c.b
    if (!b || lon < b[0] || lon > b[2] || lat < b[1] || lat > b[3]) continue
    for (var j = 0; j < c.r.length; j++) {
      if (pointInFlatRing(lon, lat, c.r[j])) return c
    }
  }
  return null
}

function countFlightsInCountry(aircraft, countryObj) {
  if (!Array.isArray(aircraft) || !countryObj) return 0
  var b = countryObj.b
  var count = 0
  for (var i = 0; i < aircraft.length; i++) {
    var ac = aircraft[i]
    if (ac.lon < b[0] || ac.lon > b[2] || ac.lat < b[1] || ac.lat > b[3]) continue
    for (var j = 0; j < countryObj.r.length; j++) {
      if (pointInFlatRing(ac.lon, ac.lat, countryObj.r[j])) {
        count += 1
        break
      }
    }
  }
  return count
}

function filterFlightsForCountry(allAircraft, countryObj) {
  if (!Array.isArray(allAircraft) || !countryObj) return []
  var b = countryObj.b
  var targetName = String(countryObj.n || "").toLowerCase()
  var out = []
  for (var i = 0; i < allAircraft.length; i++) {
    var ac = allAircraft[i]
    var inPoly = false
    if (b && ac.lon >= b[0] && ac.lon <= b[2] && ac.lat >= b[1] && ac.lat <= b[3]) {
      for (var j = 0; j < countryObj.r.length; j++) {
        if (pointInFlatRing(ac.lon, ac.lat, countryObj.r[j])) {
          inPoly = true
          break
        }
      }
    }
    if (inPoly || (targetName && String(ac.country || "").toLowerCase() === targetName)) {
      out.push(ac)
    }
  }
  return out
}

// ------------------------------------------------ Orthographic 3D Globe Math

function projectGlobe(lat, lon, spin, viewLat, r) {
  var phi = lat * DEG
  var lam = (lon - spin) * DEG
  var p0 = viewLat * DEG
  var cosc = Math.sin(p0) * Math.sin(phi) + Math.cos(p0) * Math.cos(phi) * Math.cos(lam)
  return {
    x: r * Math.cos(phi) * Math.sin(lam),
    y: -r * (Math.cos(p0) * Math.sin(phi) - Math.sin(p0) * Math.cos(phi) * Math.cos(lam)),
    visible: cosc > 0,
    cosc: cosc
  }
}

function unprojectGlobe(x, y, spin, viewLat, r) {
  if (!r || r <= 0) return null
  var nx = Number(x) / r
  var ny = -Number(y) / r
  var rho = Math.hypot(nx, ny)
  if (rho > 1.0) return null
  if (rho < 1e-6) return { lat: clampLat(viewLat), lon: normalizeLon(spin) }
  var c = Math.asin(Math.min(1.0, rho))
  var sinC = Math.sin(c)
  var cosC = Math.cos(c)
  var p0 = viewLat * DEG
  var lat = Math.asin(clamp(cosC * Math.sin(p0) + (ny * sinC * Math.cos(p0)) / rho, -1, 1)) / DEG
  var lon = spin + Math.atan2(nx * sinC, rho * Math.cos(p0) * cosC - ny * sinC * Math.sin(p0)) / DEG
  return { lat: clamp(lat, -90, 90), lon: normalizeLon(lon) }
}

function globePlaneHeadingRad(lat, lon, trackDeg, spin, viewLat, r) {
  var t = (trackDeg !== null && trackDeg !== undefined && isFinite(Number(trackDeg))) ? Number(trackDeg) : 0
  var rad = t * DEG
  var dLat = Math.cos(rad) * 0.45
  var cosLat = Math.max(0.15, Math.cos(lat * DEG))
  var dLon = (Math.sin(rad) * 0.45) / cosLat
  var p0 = projectGlobe(lat, lon, spin, viewLat, r)
  var p1 = projectGlobe(clamp(lat + dLat, -89.5, 89.5), lon + dLon, spin, viewLat, r)
  var dx = p1.x - p0.x
  var dy = p1.y - p0.y
  if (Math.hypot(dx, dy) < 1e-4) return rad
  return Math.atan2(dx, -dy)
}

function limbCrossing(a, b, spin, viewLat, r) {
  if (Math.abs(b[1] - a[1]) > 180) return null
  var lo = 0, hi = 1
  for (var i = 0; i < 8; i++) {
    var m = (lo + hi) / 2
    var p = projectGlobe(a[0] + (b[0] - a[0]) * m, a[1] + (b[1] - a[1]) * m, spin, viewLat, r)
    if (p.visible) lo = m; else hi = m
  }
  return projectGlobe(a[0] + (b[0] - a[0]) * lo, a[1] + (b[1] - a[1]) * lo, spin, viewLat, r)
}

function visibleSegments(pts, spin, viewLat, r) {
  var out = [], run = [], prev = null, prevVis = false
  function flush() { if (run.length > 1) out.push(run); run = [] }
  for (var i = 0; i < pts.length; i++) {
    var p = projectGlobe(pts[i][0], pts[i][1], spin, viewLat, r)
    if (p.visible) {
      if (run.length === 0 && prev !== null && !prevVis) {
        var enter = limbCrossing(pts[i], prev, spin, viewLat, r)
        if (enter) run.push(enter)
      }
      run.push(p)
    } else {
      if (run.length > 0 && prev !== null) {
        var exit = limbCrossing(prev, pts[i], spin, viewLat, r)
        if (exit) run.push(exit)
      }
      flush()
    }
    prev = pts[i]; prevVis = p.visible
  }
  flush()
  return out
}

function clipRingToDisc(ring, spin, viewLat, r) {
  var pts = []
  for (var k = 0; k < ring.length; k += 2) pts.push([ring[k + 1], ring[k]])
  var out = []
  for (var i = 0; i < pts.length; i++) {
    var A = pts[i], B = pts[(i + 1) % pts.length]
    var pa = projectGlobe(A[0], A[1], spin, viewLat, r)
    var pb = projectGlobe(B[0], B[1], spin, viewLat, r)
    if (pa.visible && pb.visible) out.push({ p: pb, limb: false })
    else if (pa.visible) {
      var ex = limbCrossing(A, B, spin, viewLat, r)
      if (ex) out.push({ p: ex, limb: true })
    } else if (pb.visible) {
      var en = limbCrossing(B, A, spin, viewLat, r)
      if (en) out.push({ p: en, limb: true })
      out.push({ p: pb, limb: false })
    }
  }
  if (out.length < 3) return []

  var res = []
  for (var j = 0; j < out.length; j++) {
    res.push(out[j].p)
    var nx = out[(j + 1) % out.length]
    if (!out[j].limb || !nx.limb) continue
    var a0 = Math.atan2(out[j].p.y, out[j].p.x)
    var a1 = Math.atan2(nx.p.y, nx.p.x)
    var d = a1 - a0
    while (d > Math.PI) d -= 2 * Math.PI
    while (d < -Math.PI) d += 2 * Math.PI
    var steps = Math.max(1, Math.round(Math.abs(d) / 0.15))
    for (var t = 1; t < steps; t++) {
      var a = a0 + d * t / steps
      res.push({ x: r * Math.cos(a), y: r * Math.sin(a) })
    }
  }
  return res
}

function shortestTurn(fromDeg, toDeg) {
  return ((toDeg - fromDeg + 540) % 360) - 180
}

// ------------------------------------------------ Altitude Color Scale

function toHex2(n) {
  var s = Math.max(0, Math.min(255, Math.round(n))).toString(16)
  return s.length < 2 ? "0" + s : s
}

function altitudeColorHex(altFeet, onGround, squawk, emergency) {
  if (isEmergencySquawk(squawk, emergency)) return "#ef4444"
  if (onGround) return "#9ca3af"
  if (altFeet === null || altFeet === undefined || !isFinite(Number(altFeet))) return "#38bdf8"
  var alt = clamp(Number(altFeet), 0, 42000)
  for (var i = 0; i < ALTITUDE_STOPS.length - 1; i++) {
    var s0 = ALTITUDE_STOPS[i]
    var s1 = ALTITUDE_STOPS[i + 1]
    if (alt <= s1.alt) {
      var t = (alt - s0.alt) / Math.max(1, s1.alt - s0.alt)
      var r = s0.r + (s1.r - s0.r) * t
      var g = s0.g + (s1.g - s0.g) * t
      var b = s0.b + (s1.b - s0.b) * t
      return "#" + toHex2(r) + toHex2(g) + toHex2(b)
    }
  }
  var last = ALTITUDE_STOPS[ALTITUDE_STOPS.length - 1]
  return "#" + toHex2(last.r) + toHex2(last.g) + toHex2(last.b)
}

// ------------------------------------------------ Formatters

function formatAltitude(altFeet, units, onGround, groundLabel) {
  if (onGround) return groundLabel || "GND"
  if (altFeet === null || altFeet === undefined || !isFinite(Number(altFeet))) return "—"
  var ft = Math.round(Number(altFeet))
  if (units === "metric") return Math.round(ft * 0.3048) + " m"
  if (ft >= 18000) return "FL" + Math.round(ft / 100)
  return ft + " ft"
}

function formatSpeed(knots, units) {
  if (knots === null || knots === undefined || !isFinite(Number(knots))) return "—"
  var kt = Math.round(Number(knots))
  if (units === "metric") return Math.round(kt * 1.852) + " km/h"
  return kt + " kt"
}

function formatVertRate(fpm, units) {
  if (fpm === null || fpm === undefined || !isFinite(Number(fpm))) return "—"
  var val = Math.round(Number(fpm))
  var arrow = val > 60 ? "▲ " : (val < -60 ? "▼ " : "")
  if (units === "metric") {
    var ms = (val * 0.00508).toFixed(1)
    return arrow + (val > 0 ? "+" : "") + ms + " m/s"
  }
  return arrow + (val > 0 ? "+" : "") + val + " fpm"
}

function formatHeading(track) {
  if (track === null || track === undefined || !isFinite(Number(track))) return "—"
  var deg = Math.round(((Number(track) % 360) + 360) % 360)
  var dirs = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
  return deg + "° " + dirs[Math.round(deg / 45) % 8]
}
