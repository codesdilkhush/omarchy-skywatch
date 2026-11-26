import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// Session-wide flight data service for Skywatch.
// Uses OpenSky Network for worldwide country-by-country coverage and adsb.lol
// for military enrichment and route lookup, with instant XDG disk cache.
Item {
  id: root
  width: 0
  height: 0
  visible: false

  property var shell: null
  property var manifest: null
  property var pluginRegistry: null
  property var barWidgetRegistry: null
  property string omarchyPath: ""

  property var allAircraft: []
  property var aircraft: []
  property int totalCount: 0
  property var countryStats: ({})
  property bool loading: false
  property string error: ""
  property double lastUpdated: 0

  property string feedMode: "world"
  property string units: "aviation"

  property bool panelOpen: false
  property bool autoRefresh: true
  property bool backgroundRefresh: false
  property int refreshIntervalSec: 30
  property bool initializedSettings: false

  property string selectedHex: ""
  property string hoveredHex: ""
  property var selectedCountry: null
  property var routeCache: ({})
  property var activeRoute: null
  property bool routeLoading: false

  signal openRequested(string action)

  readonly property string homeDir: Quickshell.env("HOME") || "/tmp"
  readonly property string cacheBase: Quickshell.env("XDG_CACHE_HOME") || (homeDir + "/.cache")
  readonly property string cacheDir: cacheBase + "/codesdilkhush.skywatch"
  readonly property string cachePath: cacheDir + "/flights.json"
  property bool cacheDirReady: false

  readonly property string activeHex: selectedHex || hoveredHex

  readonly property var visibleAircraft: {
    if (!selectedCountry) return aircraft
    return Model.filterFlightsForCountry(allAircraft, selectedCountry)
  }

  readonly property var activeAircraft: {
    if (!activeHex) return null
    var pool = visibleAircraft
    for (var i = 0; i < pool.length; i++) {
      if (pool[i].hex === activeHex) return pool[i]
    }
    for (var j = 0; j < allAircraft.length; j++) {
      if (allAircraft[j].hex === activeHex) return allAircraft[j]
    }
    return null
  }

  Component.onCompleted: {
    mkdirProc.command = ["mkdir", "-p", "-m", "700", cacheDir]
    mkdirProc.running = true
  }

  Process {
    id: mkdirProc
    running: false
    onExited: function(exitCode) {
      if (exitCode === 0) root.cacheDirReady = true
    }
  }

  FileView {
    id: cacheFile
    path: root.cachePath
    printErrors: false
    onLoaded: {
      try {
        var parsed = JSON.parse(text())
        if (!parsed || !Array.isArray(parsed.ac)) return
        var restored = []
        var cap = Math.min(parsed.ac.length, 10000)
        for (var i = 0; i < cap; i++) {
          var rec = Model.normalizeAircraftRecord(parsed.ac[i])
          if (rec) restored.push(rec)
        }
        if (restored.length > 0 && root.allAircraft.length === 0) {
          root.allAircraft = restored
          root.aircraft = Model.sampleBalanced(restored, Model.MAX_AIRCRAFT)
          root.totalCount = Number(parsed.totalCount) || restored.length
          root.countryStats = parsed.countryStats && typeof parsed.countryStats === "object"
            ? parsed.countryStats
            : Model.computeCountryStats(restored)
          root.lastUpdated = Number(parsed.savedAt) || Date.now()
          if (typeof parsed.feedMode === "string") {
            root.feedMode = Model.normalizeFeedMode(parsed.feedMode)
          }
        }
      } catch (e) { }
    }
  }

  function saveCache() {
    if (!cacheDirReady || allAircraft.length === 0) return
    try {
      var payload = {
        savedAt: root.lastUpdated || Date.now(),
        feedMode: root.feedMode,
        totalCount: root.totalCount,
        countryStats: root.countryStats,
        ac: root.allAircraft
      }
      cacheFile.setText(JSON.stringify(payload))
    } catch (e) { }
  }

  function applyWidgetSettings(s) {
    if (!s || typeof s !== "object") return
    if (!initializedSettings) {
      initializedSettings = true
      if (typeof s.feedMode === "string") feedMode = Model.normalizeFeedMode(s.feedMode)
      if (s.autoRefresh !== undefined) autoRefresh = s.autoRefresh !== false
    }
    if (s.backgroundRefresh !== undefined) backgroundRefresh = s.backgroundRefresh === true
    if (s.refreshIntervalSec !== undefined) {
      refreshIntervalSec = Math.round(Model.clamp(Number(s.refreshIntervalSec) || 30, 10, 120))
    }
    if (typeof s.units === "string") {
      units = s.units === "metric" ? "metric" : "aviation"
    }
  }

  function setSelectedHex(hex) {
    selectedHex = String(hex || "").trim().toLowerCase()
    syncActiveRoute()
  }

  function setHoveredHex(hex) {
    var clean = String(hex || "").trim().toLowerCase()
    if (hoveredHex === clean) return
    hoveredHex = clean
    if (!selectedHex) syncActiveRoute()
  }

  function setSelectedCountry(countryObj) {
    selectedCountry = countryObj || null
    if (selectedHex && !activeAircraft) setSelectedHex("")
  }

  function syncActiveRoute() {
    var ac = activeAircraft
    if (!ac || !ac.callsign) {
      activeRoute = null
      routeLoading = false
      return
    }
    lookupRoute(ac)
  }

  function setFeedMode(mode) {
    var m = Model.normalizeFeedMode(mode)
    if (m === "viewport") m = "world"
    feedMode = m
    refresh()
  }

  property int _serial: 0
  property var _slotData: ["", ""]
  property var _slotDone: [false, false]
  property int _pendingCount: 0

  function startWorker(proc, slotIdx, url) {
    proc.serial = _serial
    proc.slotIdx = slotIdx
    proc.rawOut = ""
    proc.exitedFlag = false
    proc.streamFlag = false
    proc.command = [
      "curl", "-fsS",
      "--max-time", "12",
      "--connect-timeout", "5",
      "--proto", "=https",
      "--proto-redir", "=https",
      "--max-filesize", "4194304",
      url
    ]
    proc.running = true
  }

  function refresh() {
    if (proc0.running || proc1.running) return
    _serial += 1
    _slotData = ["", ""]
    _slotDone = [false, false]
    loading = true
    error = ""

    if (feedMode === "mil" || feedMode === "ladd" || feedMode === "pia") {
      var urls = Model.buildFeedUrls(feedMode, 0, 0, 250, "", "auto")
      _pendingCount = 1
      _slotDone = [false, true]
      startWorker(proc0, 0, urls[0])
      return
    }

    _pendingCount = 2
    startWorker(proc0, 0, "https://opensky-network.org/api/states/all")
    startWorker(proc1, 1, "https://api.adsb.lol/v2/mil")
  }

  function finishSlot(serial, slotIdx, textOut) {
    if (serial !== _serial) return
    if (_slotDone[slotIdx]) return
    _slotDone[slotIdx] = true
    _slotData[slotIdx] = textOut || ""
    _pendingCount = Math.max(0, _pendingCount - 1)

    if (_pendingCount === 0) {
      root.loading = false
      var combined = _slotData.filter(function(s) { return s.length > 0 }).join(Model.SPLIT_MARKER)
      if (combined) {
        var res = Model.mergeAircraftWithStats(combined, Model.MAX_AIRCRAFT)
        if (res.allAircraft.length > 0) {
          root.allAircraft = res.allAircraft
          root.aircraft = res.aircraft
          root.totalCount = res.totalCount
          root.countryStats = res.countryStats
          root.lastUpdated = Date.now()
          root.error = ""
          saveCache()
          return
        }
      }
      if (root.allAircraft.length === 0) {
        root.error = "network"
      }
    }
  }

  Process {
    id: proc0
    property int serial: 0
    property int slotIdx: 0
    property string rawOut: ""
    property bool exitedFlag: false
    property bool streamFlag: false
    running: false
    stdout: StdioCollector {
      onStreamFinished: {
        proc0.rawOut = text || ""
        proc0.streamFlag = true
        if (proc0.exitedFlag) root.finishSlot(proc0.serial, proc0.slotIdx, proc0.rawOut)
      }
    }
    onExited: {
      proc0.exitedFlag = true
      if (proc0.streamFlag) root.finishSlot(proc0.serial, proc0.slotIdx, proc0.rawOut)
    }
  }

  Process {
    id: proc1
    property int serial: 0
    property int slotIdx: 1
    property string rawOut: ""
    property bool exitedFlag: false
    property bool streamFlag: false
    running: false
    stdout: StdioCollector {
      onStreamFinished: {
        proc1.rawOut = text || ""
        proc1.streamFlag = true
        if (proc1.exitedFlag) root.finishSlot(proc1.serial, proc1.slotIdx, proc1.rawOut)
      }
    }
    onExited: {
      proc1.exitedFlag = true
      if (proc1.streamFlag) root.finishSlot(proc1.serial, proc1.slotIdx, proc1.rawOut)
    }
  }

  function lookupRoute(ac) {
    if (!ac || !ac.callsign || !/^[A-Za-z0-9]{2,10}$/.test(ac.callsign)) return
    var cacheKey = ac.callsign + "|" + Math.round(ac.lat) + "," + Math.round(ac.lon)
    if (routeCache[cacheKey] !== undefined) {
      activeRoute = routeCache[cacheKey]
      routeLoading = false
      return
    }
    if (routeProc.running) return
    routeLoading = true
    routeProc.targetKey = cacheKey
    routeProc.targetHex = ac.hex
    var payload = JSON.stringify({
      planes: [{ callsign: ac.callsign, lat: Number(ac.lat.toFixed(3)), lng: Number(ac.lon.toFixed(3)) }]
    })
    routeProc.command = [
      "curl", "-fsS",
      "--max-time", "5",
      "--connect-timeout", "3",
      "--proto", "=https",
      "--proto-redir", "=https",
      "--max-filesize", "262144",
      "-X", "POST",
      "-H", "Content-Type: application/json",
      "--data-raw", payload,
      "https://api.adsb.lol/api/0/routeset"
    ]
    routeProc.running = true
  }

  Process {
    id: routeProc
    property string targetKey: ""
    property string targetHex: ""
    running: false
    stdout: StdioCollector {
      onStreamFinished: {
        var parsed = Model.parseRoutesetResponse(text || "")
        var next = Object.assign({}, root.routeCache)
        if (Object.keys(next).length > 120) next = ({})
        next[routeProc.targetKey] = parsed
        root.routeCache = next
        if (root.activeHex === routeProc.targetHex) {
          root.activeRoute = parsed
          root.routeLoading = false
        }
      }
    }
    onExited: function(exitCode) {
      if (exitCode !== 0 && root.activeHex === routeProc.targetHex) {
        root.routeLoading = false
      }
    }
  }

  Timer {
    id: pollTimer
    interval: Math.max(10, root.refreshIntervalSec) * 1000
    repeat: true
    running: (root.panelOpen && root.autoRefresh) || root.backgroundRefresh
    triggeredOnStart: root.backgroundRefresh
    onTriggered: root.refresh()
  }

  ShellIpc {
    target: "codesdilkhush.skywatch"
    function open(): void { root.openRequested("open") }
    function close(): void { root.openRequested("close") }
    function toggle(): void { root.openRequested("toggle") }
    function refresh(): void { root.refresh() }
    function select(hex: string): void { root.setSelectedHex(hex) }
  }
}
