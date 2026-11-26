// node --test tests/model.test.mjs
import { test } from "node:test"
import assert from "node:assert/strict"
import { readFileSync } from "node:fs"
import { fileURLToPath } from "node:url"
import path from "node:path"

const here = path.dirname(fileURLToPath(import.meta.url))
const source = readFileSync(path.join(here, "..", "Model.js"), "utf8").replace(/^\.pragma library\s*$/m, "")
const M = new Function(
  source +
  "\nreturn { SPLIT_MARKER, MAX_AIRCRAFT, WORLD_HUBS, normalizeCountryName, countryFromHex, clamp, normalizeLon, clampLat, sanitizeText, isValidHex, isValidSearchQuery, normalizeFeedMode, buildSearchUrl, buildFeedUrls, parseOpenSkyResponse, parseAdsbResponse, mergeAircraftWithStats, mergeAircraftOutput, isEmergencySquawk, parseRoutesetResponse, pointInFlatRing, countryAtLatLon, countFlightsInCountry, filterFlightsForCountry, projectGlobe, unprojectGlobe, globePlaneHeadingRad, decimateRing, altitudeColorHex, formatAltitude, formatSpeed, formatVertRate, formatHeading }"
)()

test("sanitizeText neutralizes markup-shaped input and control chars", () => {
  assert.equal(M.sanitizeText('<img src="https://evil.invalid/x">DAL123\n\t', 64), 'img src="https://evil.invalid/x"DAL123')
  assert.equal(M.sanitizeText("<script>alert(1)</script>"), "scriptalert(1)/script")
  assert.equal(M.sanitizeText("  N123AB \r\n "), "N123AB")
  assert.equal(M.sanitizeText("ABCDEFGHIJK", 6), "ABCDE…")
})

test("buildFeedUrls uses fixed https endpoints and validates input", () => {
  const world = M.buildFeedUrls("world", 0, 0, 250, "", "auto")
  assert.deepEqual(world, [
    "https://opensky-network.org/api/states/all",
    "https://api.adsb.lol/v2/mil"
  ])

  const area = M.buildFeedUrls("viewport", 51.5, -0.12, 999, "", "auto")
  assert.deepEqual(area, ["https://api.adsb.lol/v2/lat/51.5000/lon/-0.1200/dist/250"])

  assert.deepEqual(M.buildFeedUrls("mil"), ["https://api.adsb.lol/v2/mil"])
  assert.deepEqual(M.buildFeedUrls("ladd"), ["https://api.adsb.lol/v2/ladd"])
  assert.deepEqual(M.buildFeedUrls("search", 0, 0, 250, "$(whoami)", "auto"), [])
})

test("parseOpenSkyResponse extracts country-wise states and converts units", () => {
  const payload = JSON.stringify({
    time: 1795703732,
    states: [
      ["80162a", "IGO5YC  ", "India", 1795701994, 1795701994, 79.83, 13.52, 10000, false, 200, 292.6, 5.0, null, null, "0232", false, 0],
      ["bad!", "X", "Nowhere", 0, 0, 0, 0, 0, false, 0, 0, 0],
      ["a00001", "<b>UAL1</b>", "<img src=x>United States", 0, 0, -73.7, 40.6, 0, true, 10, 90, 0, null, null, "1200", false, 0]
    ]
  })
  const rows = M.parseOpenSkyResponse(payload)
  assert.equal(rows.length, 2)
  assert.equal(rows[0].country, "India")
  assert.equal(rows[0].callsign, "IGO5YC")
  assert.ok(rows[0].alt > 32000 && rows[0].alt < 33000)
  assert.equal(rows[1].country, "img src=xUnited States")
  assert.equal(rows[1].callsign, "bUAL1/b")
  assert.equal(rows[1].onGround, true)
})

test("mergeAircraftWithStats merges OpenSky + adsb.lol and computes countryStats", () => {
  const openSky = JSON.stringify({
    states: [
      ["111111", "BAW117 ", "United Kingdom", 0, 0, -0.5, 51.5, 10000, false, 220, 270, 0, null, null, "1000", false, 0],
      ["80162a", "IGO5YC ", "India", 0, 0, 77.2, 28.5, 9000, false, 210, 120, 0, null, null, "0232", false, 0]
    ]
  })
  const adsbMil = JSON.stringify({
    ac: [{ hex: "111111", t: "C17", r: "ZZ171", lat: 51.5, lon: -0.5, alt_baro: 33000, dbFlags: 1 }]
  })
  const res = M.mergeAircraftWithStats(openSky + M.SPLIT_MARKER + adsbMil, 100)
  assert.equal(res.totalCount, 2)
  assert.equal(res.countryStats["India"], 1)
  assert.equal(res.countryStats["United Kingdom"], 1)
  const baw = res.aircraft.find(a => a.hex === "111111")
  assert.equal(baw.country, "United Kingdom")
  assert.equal(baw.type, "C17")
  assert.equal(baw.military, true)
})

test("countryAtLatLon, countFlightsInCountry, and filterFlightsForCountry cover whole country", () => {
  const countries = [{
    n: "India",
    b: [68, 6, 98, 36],
    r: [[68, 6, 98, 6, 98, 36, 68, 36, 68, 6]]
  }]
  assert.equal(M.countryAtLatLon(countries, 20, 78).n, "India")
  assert.equal(M.countryAtLatLon(countries, 50, 10), null)
  const sample = [
    { hex: "1", lat: 19, lon: 73, country: "India" },
    { hex: "2", lat: 28, lon: 77, country: "United Arab Emirates" },
    { hex: "3", lat: 51, lon: 0, country: "India" },
    { hex: "4", lat: 51, lon: 0, country: "United Kingdom" }
  ]
  assert.equal(M.countFlightsInCountry(sample, countries[0]), 2)
  assert.deepEqual(M.filterFlightsForCountry(sample, countries[0]).map(a => a.hex), ["1", "2", "3"])
})

test("orthographic globe projection and unprojection roundtrip accurately", () => {
  const p = M.projectGlobe(40.64, -73.78, -30, 28, 250)
  assert.equal(p.visible, true)
  const back = M.unprojectGlobe(p.x, p.y, -30, 28, 250)
  assert.ok(Math.abs(back.lat - 40.64) < 0.01)
  assert.ok(Math.abs(back.lon - (-73.78)) < 0.01)

  const far = M.projectGlobe(0, 150, -30, 28, 250)
  assert.equal(far.visible, false)
  assert.equal(M.unprojectGlobe(300, 0, -30, 28, 250), null)
})

test("altitudeColorHex maps altitude bands and emergencies", () => {
  assert.equal(M.altitudeColorHex(35000, false, "7700", "none"), "#ef4444")
  assert.equal(M.altitudeColorHex(0, true, "", "none"), "#9ca3af")
  assert.equal(M.altitudeColorHex(0, false, "", "none"), "#f97316")
  assert.equal(M.altitudeColorHex(40000, false, "", "none"), "#a855f7")
})

test("formatters support aviation and metric units", () => {
  assert.equal(M.formatAltitude(36000, "aviation", false, "Ground"), "FL360")
  assert.equal(M.formatAltitude(3000, "aviation", false, "Ground"), "3000 ft")
  assert.equal(M.formatAltitude(10000, "metric", false, "Ground"), "3048 m")
  assert.equal(M.formatAltitude(0, "aviation", true, "Ground"), "Ground")
  assert.equal(M.formatSpeed(400, "aviation"), "400 kt")
  assert.equal(M.formatSpeed(400, "metric"), "741 km/h")
  assert.equal(M.formatHeading(270), "270° W")
})
