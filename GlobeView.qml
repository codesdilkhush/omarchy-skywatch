import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Rotatable 3D orthographic globe with country borders, country & ocean labels,
// altitude-colored airplane icons, and country-wise / flight pop-up details.
Item {
  id: root

  property var aircraft: []
  property var allAircraft: []
  property var countryStats: ({})
  property string selectedHex: ""
  property string hoveredHex: ""
  property string activeHex: ""
  property var activeAircraft: null
  property var activeRoute: null
  property bool routeLoading: false
  property string units: "aviation"

  property var selectedCountry: null
  property int selectedCountryInAirspace: 0

  property real spin: 20.0
  property real viewLat: 24.0
  property real zoom: 1.0
  property real velocity: 0.0
  property bool dragging: false

  property color foreground: Commons.Color.foreground
  property color background: Commons.Color.popups.background
  property color accent: Commons.Color.accent
  property color urgent: Commons.Color.urgent
  property string fontFamily: Style.font.family

  property var countries: []
  property var countriesCoarse: []
  property var oceans: []
  property var plottedPlanes: []

  signal aircraftClicked(string hex)
  signal aircraftHovered(string hex)
  signal countrySelected(var countryObj)

  readonly property string pluginDir: String(Qt.resolvedUrl(".")).replace(/^file:\/\//, "").replace(/\/$/, "")
  readonly property real baseRadius: Math.max(40, Math.min(width, height) / 2 - Style.space(16))
  readonly property real radius: baseRadius * zoom
  readonly property bool reduced: dragging || flyAnim.running || Math.abs(velocity) > 0.02

  property bool _paintQueued: false
  function schedulePaint() {
    if (_paintQueued) return
    _paintQueued = true
    Qt.callLater(function() {
      _paintQueued = false
      canvas.requestPaint()
    })
  }

  function mixColor(a, b, t) {
    return Qt.rgba(
      a.r + (b.r - a.r) * t,
      a.g + (b.g - a.g) * t,
      a.b + (b.b - a.b) * t,
      a.a + (b.a - a.a) * t
    )
  }

  function flyTo(lat, lon, targetZoom) {
    flyAnim.stop()
    velocity = 0
    animSpin.from = spin
    animSpin.to = spin + Model.shortestTurn(spin, lon)
    animLat.from = viewLat
    animLat.to = Model.clamp(lat, -75, 75)
    animZoom.from = zoom
    animZoom.to = Model.clamp(targetZoom !== undefined ? targetZoom : zoom, 1.0, 5.5)
    flyAnim.restart()
  }

  function zoomBy(factor) {
    flyAnim.stop()
    zoom = Model.clamp(zoom * factor, 1.0, 5.5)
    schedulePaint()
  }

  function resetView() {
    flyTo(24.0, 20.0, 1.0)
  }

  onAircraftChanged: schedulePaint()
  onSelectedHexChanged: schedulePaint()
  onHoveredHexChanged: schedulePaint()
  onSelectedCountryChanged: schedulePaint()
  onReducedChanged: schedulePaint()
  onSpinChanged: schedulePaint()
  onViewLatChanged: schedulePaint()
  onZoomChanged: schedulePaint()
  onWidthChanged: schedulePaint()
  onHeightChanged: schedulePaint()
  onForegroundChanged: schedulePaint()
  onBackgroundChanged: schedulePaint()
  onAccentChanged: schedulePaint()

  ParallelAnimation {
    id: flyAnim
    NumberAnimation { id: animSpin; target: root; property: "spin"; duration: Style.duration(360); easing.type: Easing.OutCubic }
    NumberAnimation { id: animLat; target: root; property: "viewLat"; duration: Style.duration(360); easing.type: Easing.OutCubic }
    NumberAnimation { id: animZoom; target: root; property: "zoom"; duration: Style.duration(360); easing.type: Easing.OutCubic }
  }

  Timer {
    id: throwTimer
    interval: 16
    repeat: true
    running: !root.dragging && Math.abs(root.velocity) > 0.02
    onTriggered: {
      root.spin = Model.normalizeLon(root.spin + root.velocity)
      root.velocity *= 0.93
      if (Math.abs(root.velocity) <= 0.02) root.velocity = 0
    }
  }

  FileView {
    path: root.pluginDir + "/data/countries.json"
    printErrors: false
    onLoaded: {
      try {
        var parsed = JSON.parse(text())
        if (Array.isArray(parsed)) {
          root.countries = parsed
          var coarse = []
          for (var i = 0; i < parsed.length; i++) {
            var c = parsed[i]
            var cRings = []
            for (var j = 0; j < c.r.length; j++) {
              cRings.push(Model.decimateRing(c.r[j], 3, 6))
            }
            coarse.push({ n: c.n, r: cRings })
          }
          root.countriesCoarse = coarse
          root.schedulePaint()
        }
      } catch (e) { }
    }
  }

  FileView {
    path: root.pluginDir + "/data/oceans.json"
    printErrors: false
    onLoaded: {
      try {
        var parsed = JSON.parse(text())
        if (Array.isArray(parsed)) {
          root.oceans = parsed
          root.schedulePaint()
        }
      } catch (e) { }
    }
  }

  function hitTestAircraft(mx, my) {
    var hitDist = Style.space(14)
    var bestHex = ""
    var bestD = hitDist
    for (var i = plottedPlanes.length - 1; i >= 0; i--) {
      var p = plottedPlanes[i]
      var d = Math.hypot(mx - p.x, my - p.y)
      if (d <= bestD) {
        bestD = d
        bestHex = p.ac.hex
      }
    }
    return bestHex
  }

  readonly property var activeScreenPos: {
    if (!activeHex) return null
    for (var i = 0; i < plottedPlanes.length; i++) {
      if (plottedPlanes[i].ac.hex === activeHex) {
        return { x: plottedPlanes[i].x, y: plottedPlanes[i].y }
      }
    }
    return null
  }

  readonly property var countryScreenPos: {
    if (!selectedCountry || activeHex) return null
    var p = Model.projectGlobe(selectedCountry.lat, selectedCountry.lon, spin, viewLat, radius)
    if (!p.visible) return null
    return { x: width / 2.0 + p.x, y: height / 2.0 + p.y }
  }

  Canvas {
    id: canvas
    anchors.fill: parent
    renderTarget: Canvas.FramebufferObject
    renderStrategy: Canvas.Cooperative

    function strokePath(ctx, pts, r) {
      var segs = Model.visibleSegments(pts, root.spin, root.viewLat, r)
      for (var i = 0; i < segs.length; i++) {
        ctx.moveTo(segs[i][0].x, segs[i][0].y)
        for (var j = 1; j < segs[i].length; j++) ctx.lineTo(segs[i][j].x, segs[i][j].y)
      }
    }

    function drawPlane(ctx, x, y, angleRad, size, fillCol, outlineCol, isHighlighted, fastMode) {
      ctx.save()
      ctx.translate(x, y)
      ctx.rotate(angleRad)

      if (isHighlighted) {
        ctx.beginPath()
        ctx.arc(0, 0, size * 1.75, 0, Math.PI * 2)
        ctx.strokeStyle = root.foreground
        ctx.lineWidth = Math.max(1.4, Style.spaceReal(1.5))
        ctx.stroke()
      }

      ctx.beginPath()
      ctx.moveTo(0, -size)
      ctx.lineTo(size * 0.16, -size * 0.42)
      ctx.lineTo(size * 0.94, size * 0.16)
      ctx.lineTo(size * 0.94, size * 0.34)
      ctx.lineTo(size * 0.16, size * 0.08)
      ctx.lineTo(size * 0.14, size * 0.62)
      ctx.lineTo(size * 0.44, size * 0.86)
      ctx.lineTo(size * 0.44, size * 0.98)
      ctx.lineTo(0, size * 0.82)
      ctx.lineTo(-size * 0.44, size * 0.98)
      ctx.lineTo(-size * 0.44, size * 0.86)
      ctx.lineTo(-size * 0.14, size * 0.62)
      ctx.lineTo(-size * 0.16, size * 0.08)
      ctx.lineTo(-size * 0.94, size * 0.34)
      ctx.lineTo(-size * 0.94, size * 0.16)
      ctx.lineTo(-size * 0.16, -size * 0.42)
      ctx.closePath()

      ctx.fillStyle = fillCol
      ctx.fill()
      if (!fastMode) {
        ctx.lineWidth = Math.max(0.9, Style.spaceReal(1.0))
        ctx.strokeStyle = outlineCol
        ctx.stroke()
      }
      ctx.restore()
    }

    onPaint: {
      var ctx = getContext("2d")
      var w = width
      var h = height
      if (w <= 0 || h <= 0) return

      ctx.reset()
      ctx.translate(w / 2.0, h / 2.0)

      var r = root.radius
      var bg = root.background
      var fg = root.foreground
      var acc = root.accent
      var moving = root.reduced

      // Deep ocean sphere with subtle radial depth gradient.
      var oceanCenter = root.mixColor(bg, "#1e3a5f", 0.34)
      var oceanEdge = root.mixColor(bg, "#0b1628", 0.55)
      var grad = ctx.createRadialGradient(-r * 0.18, -r * 0.20, r * 0.08, 0, 0, r)
      grad.addColorStop(0.0, oceanCenter)
      grad.addColorStop(1.0, oceanEdge)

      ctx.beginPath()
      ctx.arc(0, 0, r, 0, Math.PI * 2)
      ctx.fillStyle = grad
      ctx.fill()

      ctx.save()
      ctx.beginPath()
      ctx.arc(0, 0, r, 0, Math.PI * 2)
      ctx.clip()

      // Graticule grid lines (meridians & parallels + Equator & Tropics).
      var gStep = moving ? 60 : (root.zoom >= 2.2 ? 15 : 30)
      var gPtsStep = moving ? 10 : 4
      ctx.lineWidth = Math.max(0.6, Style.spaceReal(0.8))

      ctx.beginPath()
      var lat, lon, pts
      for (lon = -180; lon < 180; lon += gStep) {
        pts = []
        for (lat = -85; lat <= 85; lat += gPtsStep) pts.push([lat, lon])
        strokePath(ctx, pts, r)
      }
      for (lat = -60; lat <= 60; lat += gStep) {
        if (lat === 0) continue
        pts = []
        for (lon = -180; lon <= 180; lon += gPtsStep) pts.push([lat, lon])
        strokePath(ctx, pts, r)
      }
      ctx.strokeStyle = Util.alpha(fg, 0.11)
      ctx.stroke()

      if (!moving) {
        ctx.beginPath()
        pts = []
        for (lon = -180; lon <= 180; lon += 4) pts.push([0, lon])
        strokePath(ctx, pts, r)
        ctx.strokeStyle = Util.alpha(acc, 0.24)
        ctx.stroke()

        var specialLats = [23.44, -23.44, 66.56, -66.56]
        ctx.beginPath()
        for (var sl = 0; sl < specialLats.length; sl++) {
          pts = []
          for (lon = -180; lon <= 180; lon += 6) pts.push([specialLats[sl], lon])
          strokePath(ctx, pts, r)
        }
        ctx.strokeStyle = Util.alpha(fg, 0.08)
        ctx.stroke()
      }

      // Ocean & Sea names.
      if (!moving && root.oceans.length > 0) {
        var oceanFont = "italic " + Math.max(8, Math.round(Style.font.caption * 0.85)) + "px \"" + root.fontFamily + "\""
        ctx.font = oceanFont
        ctx.textAlign = "center"
        ctx.textBaseline = "middle"
        ctx.fillStyle = Util.alpha("#93c5fd", 0.34)
        for (var oi = 0; oi < root.oceans.length; oi++) {
          var oc = root.oceans[oi]
          if (oc.rk > 2 && root.zoom < 1.35) continue
          var op = Model.projectGlobe(oc.lat, oc.lon, root.spin, root.viewLat, r)
          if (!op.visible || op.cosc < 0.22) continue
          var lines = String(oc.n).split("\n")
          for (var li = 0; li < lines.length; li++) {
            ctx.fillText(lines[li], op.x, op.y + (li - (lines.length - 1) / 2) * Style.space(11))
          }
        }
      }

      // Countries: fill land + crisp country border lines.
      var cList = (moving && root.countriesCoarse.length > 0) ? root.countriesCoarse : root.countries
      var selName = root.selectedCountry ? root.selectedCountry.n : ""

      if (cList.length > 0) {
        ctx.beginPath()
        for (var ci = 0; ci < cList.length; ci++) {
          var country = cList[ci]
          for (var ri = 0; ri < country.r.length; ri++) {
            var poly = Model.clipRingToDisc(country.r[ri], root.spin, root.viewLat, r)
            if (poly.length < 3) continue
            ctx.moveTo(poly[0].x, poly[0].y)
            for (var q = 1; q < poly.length; q++) ctx.lineTo(poly[q].x, poly[q].y)
            ctx.closePath()
          }
        }
        ctx.fillStyle = root.mixColor(bg, fg, 0.19)
        ctx.fill()
        if (!moving) {
          ctx.lineWidth = Math.max(0.7, Style.spaceReal(0.8))
          ctx.strokeStyle = Util.alpha(fg, 0.30)
          ctx.stroke()
        }

        // Highlight the selected country border and fill across its full territory.
        if (!moving && selName) {
          ctx.beginPath()
          for (var hi = 0; hi < root.countries.length; hi++) {
            if (root.countries[hi].n !== selName) continue
            var hr = root.countries[hi].r
            for (var hri = 0; hri < hr.length; hri++) {
              var hPoly = Model.clipRingToDisc(hr[hri], root.spin, root.viewLat, r)
              if (hPoly.length < 3) continue
              ctx.moveTo(hPoly[0].x, hPoly[0].y)
              for (var hq = 1; hq < hPoly.length; hq++) ctx.lineTo(hPoly[hq].x, hPoly[hq].y)
              ctx.closePath()
            }
          }
          ctx.fillStyle = Util.alpha(acc, 0.22)
          ctx.fill()
          ctx.lineWidth = Math.max(1.3, Style.spaceReal(1.4))
          ctx.strokeStyle = Util.alpha(acc, 0.90)
          ctx.stroke()
        }
      }

      // Country names (decluttered by rank & zoom level).
      if (!moving && root.countries.length > 0) {
        var maxRank = root.zoom >= 2.8 ? 6 : (root.zoom >= 1.6 ? 4 : 3)
        var minGap = Style.space(42)
        var placedLabels = []
        var cFontSize = Math.max(8, Math.round(Style.font.caption * 0.82))
        ctx.font = cFontSize + "px \"" + root.fontFamily + "\""
        ctx.textAlign = "center"
        ctx.textBaseline = "middle"

        var labelCand = []
        for (var li2 = 0; li2 < root.countries.length; li2++) {
          var lc = root.countries[li2]
          if (lc.rk > maxRank && lc.n !== selName) continue
          var lp = Model.projectGlobe(lc.lat, lc.lon, root.spin, root.viewLat, r)
          if (!lp.visible || lp.cosc < 0.20) continue
          labelCand.push({ n: lc.n, x: lp.x, y: lp.y, pop: lc.pop || 0, rk: lc.rk, keep: lc.n === selName })
        }
        labelCand.sort(function(a, b) {
          if (a.keep !== b.keep) return a.keep ? -1 : 1
          if (a.rk !== b.rk) return a.rk - b.rk
          return b.pop - a.pop
        })

        for (var pi2 = 0; pi2 < labelCand.length; pi2++) {
          var cand = labelCand[pi2]
          var clash = false
          if (!cand.keep) {
            for (var pj = 0; pj < placedLabels.length; pj++) {
              var ex = placedLabels[pj]
              if (Math.abs(cand.x - ex.x) < minGap && Math.abs(cand.y - ex.y) < Style.space(16)) {
                clash = true
                break
              }
            }
          }
          if (clash) continue
          placedLabels.push(cand)
          ctx.fillStyle = cand.keep ? acc : Util.alpha(fg, 0.58)
          ctx.fillText(cand.n, cand.x, cand.y)
        }
      }

      // Flight icons on top of the globe.
      var visible = []
      var activeEntry = null
      var planeSize = Model.clamp(Style.spaceReal(6.8) + (root.zoom - 1.0) * Style.spaceReal(1.2), Style.spaceReal(6.2), Style.spaceReal(10.5))
      var outline = "#11161d"
      var stride = (moving && root.aircraft.length > 420) ? 3 : 1

      for (var ai = 0; ai < root.aircraft.length; ai += stride) {
        var ac = root.aircraft[ai]
        var p = Model.projectGlobe(ac.lat, ac.lon, root.spin, root.viewLat, r)
        if (!p.visible) continue
        var sx = w / 2.0 + p.x
        var sy = h / 2.0 + p.y
        if (sx < -20 || sx > w + 20 || sy < -20 || sy > h + 20) continue
        var angle = moving
          ? ((ac.track || 0) * Model.DEG)
          : Model.globePlaneHeadingRad(ac.lat, ac.lon, ac.track, root.spin, root.viewLat, r)
        var entry = { ac: ac, px: p.x, py: p.y, x: sx, y: sy, angle: angle }
        visible.push(entry)
        if (ac.hex === root.activeHex) activeEntry = entry
      }

      for (var vi = 0; vi < visible.length; vi++) {
        var item = visible[vi]
        if (item.ac.hex === root.activeHex) continue
        var col = Model.altitudeColorHex(item.ac.alt, item.ac.onGround, item.ac.squawk, item.ac.emergency)
        var sz = item.ac.onGround ? planeSize * 0.76 : planeSize
        drawPlane(ctx, item.px, item.py, item.angle, sz, col, outline, false, moving)
      }

      if (activeEntry) {
        var aCol = Model.altitudeColorHex(activeEntry.ac.alt, activeEntry.ac.onGround, activeEntry.ac.squawk, activeEntry.ac.emergency)
        drawPlane(ctx, activeEntry.px, activeEntry.py, activeEntry.angle, planeSize * 1.30, aCol, "#ffffff", true, false)
      }

      ctx.restore()

      // Crisp atmospheric rim around the globe.
      ctx.beginPath()
      ctx.arc(0, 0, r, 0, Math.PI * 2)
      ctx.lineWidth = Math.max(1.0, Style.spaceReal(1.2))
      ctx.strokeStyle = Util.alpha("#93c5fd", 0.35)
      ctx.stroke()

      root.plottedPlanes = visible
    }
  }

  MouseArea {
    id: globeMouse
    anchors.fill: parent
    hoverEnabled: true
    acceptedButtons: Qt.LeftButton

    property real lastX: 0
    property real lastY: 0
    property real movedDist: 0

    onPressed: function(mouse) {
      flyAnim.stop()
      lastX = mouse.x
      lastY = mouse.y
      movedDist = 0
      root.dragging = true
      root.velocity = 0
    }

    onPositionChanged: function(mouse) {
      if (root.dragging) {
        var dx = mouse.x - lastX
        var dy = mouse.y - lastY
        movedDist += Math.abs(dx) + Math.abs(dy)
        var dragRate = 0.42 / Math.max(1.0, root.zoom * 0.75)
        root.spin = Model.normalizeLon(root.spin - dx * dragRate)
        root.viewLat = Model.clamp(root.viewLat + dy * dragRate * 0.85, -75, 75)
        root.velocity = -dx * dragRate * 0.85
        lastX = mouse.x
        lastY = mouse.y
      } else {
        var hit = root.hitTestAircraft(mouse.x, mouse.y)
        if (root.hoveredHex !== hit) root.aircraftHovered(hit)
      }
    }

    onReleased: function(mouse) {
      root.dragging = false
      if (movedDist < Style.space(5)) {
        root.velocity = 0
        var hit = root.hitTestAircraft(mouse.x, mouse.y)
        if (hit) {
          root.aircraftClicked(hit)
          return
        }
        root.aircraftClicked("")
        var pt = Model.unprojectGlobe(mouse.x - root.width / 2.0, mouse.y - root.height / 2.0, root.spin, root.viewLat, root.radius)
        var countryHit = pt ? Model.countryAtLatLon(root.countries, pt.lat, pt.lon) : null
        root.countrySelected(countryHit)
      }
    }

    onDoubleClicked: function(mouse) {
      var pt = Model.unprojectGlobe(mouse.x - root.width / 2.0, mouse.y - root.height / 2.0, root.spin, root.viewLat, root.radius)
      if (!pt) return
      var countryHit = Model.countryAtLatLon(root.countries, pt.lat, pt.lon)
      if (countryHit) {
        root.countrySelected(countryHit)
        root.flyTo(countryHit.lat, countryHit.lon, Math.max(root.zoom, 2.3))
      }
    }

    onExited: {
      if (!root.dragging && root.hoveredHex !== "") root.aircraftHovered("")
    }

    onWheel: function(wheel) {
      var factor = wheel.angleDelta.y > 0 ? 1.22 : (1.0 / 1.22)
      root.zoomBy(factor)
    }
  }

  // Floating pop-up detail card shown on hover or click of a flight icon.
  BorderSurface {
    id: detailPopup
    visible: root.activeAircraft !== null && root.activeScreenPos !== null && !root.dragging
    z: 10
    color: Util.alpha(root.background, 0.95)
    borderSpec: Border.controlSpec(root.selectedHex ? "selected" : "hover-cursor", root.foreground, root.accent)
    radius: Math.min(6, Style.cornerRadius)
    width: Math.max(Style.space(200), detailCol.implicitWidth + Style.space(16))
    height: detailCol.implicitHeight + Style.space(14)

    x: {
      if (!root.activeScreenPos) return 0
      var desired = root.activeScreenPos.x + Style.space(14)
      if (desired + width > root.width - Style.space(10)) {
        desired = root.activeScreenPos.x - width - Style.space(14)
      }
      return Math.max(Style.space(10), Math.min(desired, root.width - width - Style.space(10)))
    }
    y: {
      if (!root.activeScreenPos) return 0
      var desired = root.activeScreenPos.y - height / 2
      return Math.max(Style.space(10), Math.min(desired, root.height - height - Style.space(42)))
    }

    Column {
      id: detailCol
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.margins: Style.space(8)
      spacing: Style.space(4)

      readonly property var ac: root.activeAircraft

      Row {
        spacing: Style.space(6)

        Rectangle {
          width: Style.space(8)
          height: Style.space(8)
          radius: width / 2
          anchors.verticalCenter: parent.verticalCenter
          color: detailCol.ac
            ? Model.altitudeColorHex(detailCol.ac.alt, detailCol.ac.onGround, detailCol.ac.squawk, detailCol.ac.emergency)
            : root.accent
        }

        Text {
          textFormat: Text.PlainText
          text: detailCol.ac ? (detailCol.ac.callsign || detailCol.ac.reg || detailCol.ac.hex.toUpperCase()) : ""
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
          font.bold: true
        }

        Text {
          visible: !!detailCol.ac && detailCol.ac.type !== ""
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: detailCol.ac ? detailCol.ac.type : ""
          color: Qt.darker(root.foreground, 1.35)
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }

        Text {
          visible: !!detailCol.ac && detailCol.ac.military
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: "MIL"
          color: root.accent
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          font.bold: true
        }
      }

      Text {
        visible: !!detailCol.ac && detailCol.ac.country !== ""
        textFormat: Text.PlainText
        text: detailCol.ac ? detailCol.ac.country : ""
        color: Qt.darker(root.foreground, 1.3)
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }

      Text {
        visible: root.routeLoading || (root.activeRoute !== null && root.activeRoute.summary !== "")
        textFormat: Text.PlainText
        text: root.routeLoading ? "…" : (root.activeRoute ? root.activeRoute.summary : "")
        color: root.accent
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      Grid {
        columns: 2
        columnSpacing: Style.space(14)
        rowSpacing: Style.space(2)

        Text { textFormat: Text.PlainText; text: "Alt"; color: Qt.darker(root.foreground, 1.45); font.family: root.fontFamily; font.pixelSize: Style.font.caption }
        Text { textFormat: Text.PlainText; text: detailCol.ac ? Model.formatAltitude(detailCol.ac.alt, root.units, detailCol.ac.onGround, "GND") : "—"; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.caption; font.bold: true }

        Text { textFormat: Text.PlainText; text: "Speed"; color: Qt.darker(root.foreground, 1.45); font.family: root.fontFamily; font.pixelSize: Style.font.caption }
        Text { textFormat: Text.PlainText; text: detailCol.ac ? Model.formatSpeed(detailCol.ac.gs, root.units) : "—"; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.caption }

        Text { textFormat: Text.PlainText; text: "Heading"; color: Qt.darker(root.foreground, 1.45); font.family: root.fontFamily; font.pixelSize: Style.font.caption }
        Text { textFormat: Text.PlainText; text: detailCol.ac ? Model.formatHeading(detailCol.ac.track) : "—"; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.caption }

        Text { textFormat: Text.PlainText; text: "Vert"; color: Qt.darker(root.foreground, 1.45); font.family: root.fontFamily; font.pixelSize: Style.font.caption }
        Text { textFormat: Text.PlainText; text: detailCol.ac ? Model.formatVertRate(detailCol.ac.vrate, root.units) : "—"; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.caption }

        Text { visible: !!detailCol.ac && detailCol.ac.reg !== ""; textFormat: Text.PlainText; text: "Reg"; color: Qt.darker(root.foreground, 1.45); font.family: root.fontFamily; font.pixelSize: Style.font.caption }
        Text { visible: !!detailCol.ac && detailCol.ac.reg !== ""; textFormat: Text.PlainText; text: detailCol.ac ? detailCol.ac.reg : ""; color: root.foreground; font.family: root.fontFamily; font.pixelSize: Style.font.caption }

        Text { visible: !!detailCol.ac && detailCol.ac.squawk !== ""; textFormat: Text.PlainText; text: "Squawk"; color: Qt.darker(root.foreground, 1.45); font.family: root.fontFamily; font.pixelSize: Style.font.caption }
        Text {
          visible: !!detailCol.ac && detailCol.ac.squawk !== ""
          textFormat: Text.PlainText
          text: detailCol.ac ? detailCol.ac.squawk : ""
          color: detailCol.ac && Model.isEmergencySquawk(detailCol.ac.squawk, detailCol.ac.emergency) ? root.urgent : root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
      }
    }
  }

  // Country-wise pop-up when clicking on a country (shows whole-country flight totals).
  BorderSurface {
    id: countryPopup
    visible: root.selectedCountry !== null && root.countryScreenPos !== null && !root.activeAircraft && !root.dragging
    z: 9
    color: Util.alpha(root.background, 0.94)
    borderSpec: Border.controlSpec("selected", root.foreground, root.accent)
    radius: Math.min(6, Style.cornerRadius)
    width: Math.max(Style.space(180), countryCol.implicitWidth + Style.space(16))
    height: countryCol.implicitHeight + Style.space(14)

    x: {
      if (!root.countryScreenPos) return 0
      var desired = root.countryScreenPos.x + Style.space(10)
      if (desired + width > root.width - Style.space(10)) {
        desired = root.countryScreenPos.x - width - Style.space(10)
      }
      return Math.max(Style.space(10), Math.min(desired, root.width - width - Style.space(10)))
    }
    y: {
      if (!root.countryScreenPos) return 0
      var desired = root.countryScreenPos.y - height / 2
      return Math.max(Style.space(10), Math.min(desired, root.height - height - Style.space(42)))
    }

    Column {
      id: countryCol
      anchors.left: parent.left
      anchors.top: parent.top
      anchors.margins: Style.space(8)
      spacing: Style.space(4)

      readonly property int regCount: root.selectedCountry && root.countryStats
        ? (Number(root.countryStats[root.selectedCountry.n]) || 0) : 0

      Text {
        textFormat: Text.PlainText
        text: root.selectedCountry ? root.selectedCountry.n : ""
        color: root.accent
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        font.bold: true
      }

      Text {
        textFormat: Text.PlainText
        text: "Total shown: " + Commons.I18n.formatNumber(root.aircraft.length)
        color: root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
      }

      Text {
        textFormat: Text.PlainText
        text: "Airspace: " + Commons.I18n.formatNumber(root.selectedCountryInAirspace)
          + " · Registered: " + Commons.I18n.formatNumber(countryCol.regCount)
        color: Qt.darker(root.foreground, 1.35)
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
      }

      Button {
        text: "Show world"
        bordered: true
        fontSize: Style.font.caption
        horizontalPadding: Style.space(8)
        verticalPadding: Style.space(2)
        onClicked: root.countrySelected(null)
      }
    }
  }

  // Altitude color scale legend matching the reference radar bar.
  BorderSurface {
    anchors.left: parent.left
    anchors.bottom: parent.bottom
    anchors.margins: Style.space(8)
    color: Util.alpha(root.background, 0.85)
    borderSpec: Border.controlSpec("normal", root.foreground, root.accent)
    radius: Math.min(4, Style.cornerRadius)
    implicitWidth: legendCol.implicitWidth + Style.space(12)
    implicitHeight: legendCol.implicitHeight + Style.space(8)

    Column {
      id: legendCol
      anchors.centerIn: parent
      spacing: Style.space(2)

      Rectangle {
        width: Style.space(210)
        height: Style.space(5)
        radius: 2
        gradient: Gradient {
          orientation: Gradient.Horizontal
          GradientStop { position: 0.00; color: "#f97316" }
          GradientStop { position: 0.18; color: "#eab308" }
          GradientStop { position: 0.36; color: "#22c55e" }
          GradientStop { position: 0.56; color: "#06b6d4" }
          GradientStop { position: 0.78; color: "#3b82f6" }
          GradientStop { position: 1.00; color: "#a855f7" }
        }
      }

      Row {
        width: Style.space(210)
        Repeater {
          model: ["0", "2k", "8k", "16k", "28k", "40k+ ft"]
          delegate: Text {
            required property string modelData
            width: Style.space(210) / 6
            textFormat: Text.PlainText
            text: modelData
            color: Qt.darker(root.foreground, 1.35)
            font.family: root.fontFamily
            font.pixelSize: Math.max(8, Style.font.caption - 2)
          }
        }
      }
    }
  }
}
