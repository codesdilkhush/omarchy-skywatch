import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// Session-wide flight data service for Skywatch.
// Delegates HTTP fetching and atomic caching to backend.py (Python stdlib only).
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

  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")
  readonly property string homeDir: Quickshell.env("HOME") || "/tmp"
  readonly property string cacheBase: Quickshell.env("XDG_CACHE_HOME") || (homeDir + "/.cache")
  readonly property string cachePath: cacheBase + "/codesdilkhush.skywatch/flights.json"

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

  property int _fetchSerial: 0

  function refresh() {
    if (fetchProc.running) return
    _fetchSerial += 1
    loading = true
    error = ""
    fetchProc.serial = _fetchSerial
    fetchProc.rawOut = ""
    fetchProc.exitedFlag = false
    fetchProc.streamFlag = false
    fetchProc.command = ["python3", "-I", "-B", pluginDir + "/backend.py", "fetch", feedMode]
    fetchProc.running = true
  }

  function handleFetchResult(serial, rawText) {
    if (serial !== _fetchSerial) return
    loading = false
    var parsed = null
    try { parsed = JSON.parse(rawText || "") } catch (e) { parsed = null }
    if (parsed && parsed.ok === true && Array.isArray(parsed.allAircraft)) {
      root.allAircraft = parsed.allAircraft
      root.aircraft = Array.isArray(parsed.aircraft)
        ? parsed.aircraft
        : Model.sampleBalanced(parsed.allAircraft, Model.MAX_AIRCRAFT)
      root.totalCount = Number(parsed.totalCount) || parsed.allAircraft.length
      root.countryStats = parsed.countryStats && typeof parsed.countryStats === "object"
        ? parsed.countryStats
        : ({})
      root.lastUpdated = Number(parsed.savedAt) || Date.now()
      root.error = ""
      return
    }
    if (root.allAircraft.length === 0) {
      root.error = "network"
    }
  }

  Process {
    id: fetchProc
    property int serial: 0
    property string rawOut: ""
    property bool exitedFlag: false
    property bool streamFlag: false
    running: false
    stdout: StdioCollector {
      onStreamFinished: {
        fetchProc.rawOut = text || ""
        fetchProc.streamFlag = true
        if (fetchProc.exitedFlag) root.handleFetchResult(fetchProc.serial, fetchProc.rawOut)
      }
    }
    onExited: {
      fetchProc.exitedFlag = true
      if (fetchProc.streamFlag) root.handleFetchResult(fetchProc.serial, fetchProc.rawOut)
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
    routeProc.rawOut = ""
    routeProc.exitedFlag = false
    routeProc.streamFlag = false
    routeProc.command = [
      "python3", "-I", "-B", pluginDir + "/backend.py", "route",
      ac.callsign, String(ac.lat.toFixed(3)), String(ac.lon.toFixed(3))
    ]
    routeProc.running = true
  }

  function handleRouteResult(targetKey, targetHex, rawText) {
    var parsed = null
    try {
      var obj = JSON.parse(rawText || "")
      parsed = obj && obj.route ? obj.route : null
    } catch (e) { parsed = null }
    var next = Object.assign({}, root.routeCache)
    if (Object.keys(next).length > 120) next = ({})
    next[targetKey] = parsed
    root.routeCache = next
    if (root.activeHex === targetHex) {
      root.activeRoute = parsed
      root.routeLoading = false
    }
  }

  Process {
    id: routeProc
    property string targetKey: ""
    property string targetHex: ""
    property string rawOut: ""
    property bool exitedFlag: false
    property bool streamFlag: false
    running: false
    stdout: StdioCollector {
      onStreamFinished: {
        routeProc.rawOut = text || ""
        routeProc.streamFlag = true
        if (routeProc.exitedFlag) {
          root.handleRouteResult(routeProc.targetKey, routeProc.targetHex, routeProc.rawOut)
        }
      }
    }
    onExited: {
      routeProc.exitedFlag = true
      if (routeProc.streamFlag) {
        root.handleRouteResult(routeProc.targetKey, routeProc.targetHex, routeProc.rawOut)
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
