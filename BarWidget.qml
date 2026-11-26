import QtQuick
import Quickshell
import Quickshell.Hyprland
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Bar pill for Skywatch: renders the aircraft icon and optional live count,
// and hosts the interactive world-map popup (Panel.qml).
BarWidget {
  id: root
  moduleName: "codesdilkhush.skywatch"

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  property var service: null

  function bindService() {
    var host = bar && bar.shell ? bar.shell : null
    var s = host && typeof host.serviceFor === "function" ? host.serviceFor("codesdilkhush.skywatch") : null
    if (s && service !== s) {
      service = s
    }
    if (service) service.applyWidgetSettings(root.settings)
    injectPanel()
  }

  onBarChanged: { bindService() }
  onSettingsChanged: { bindService() }

  Timer {
    interval: 250
    repeat: true
    running: root.service === null
    onTriggered: root.bindService()
  }

  Connections {
    target: root.service
    function onOpenRequested(action) {
      if (!root.onFocusedMonitor()) return
      if (!panelLoader.item) return
      if (action === "close") panelLoader.item.close()
      else if (action === "open") panelLoader.item.open()
      else panelLoader.item.toggle()
    }
  }

  function onFocusedMonitor() {
    var win = button.QsWindow ? button.QsWindow.window : null
    var mine = win && win.screen ? win.screen.name : ""
    var focused = Hyprland.focusedMonitor ? Hyprland.focusedMonitor.name : ""
    if (!mine) return true
    if (focused) return mine === focused
    return Quickshell.screens.length === 0 || mine === Quickshell.screens[0].name
  }

  readonly property bool showCount: setting("showCount", false) === true
  readonly property int flightCount: service && Array.isArray(service.aircraft) ? service.aircraft.length : 0
  readonly property bool isLoading: service ? service.loading : false
  readonly property string planeGlyph: "\uf072"

  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false
  readonly property bool popoutSwitchClosing: panelLoader.item ? panelLoader.item.popoutSwitchClosing === true : false

  onOpenedChanged: {
    if (service && onFocusedMonitor()) service.panelOpen = opened
  }

  function open() { if (panelLoader.item) panelLoader.item.open() }
  function close() { if (panelLoader.item) panelLoader.item.close() }
  function closeForPopoutSwitch() { if (panelLoader.item) panelLoader.item.closeForPopoutSwitch() }
  function togglePanel() { if (panelLoader.item) panelLoader.item.toggle() }

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    target.bar = root.bar
    target.settings = root.settings
    target.anchorItem = button
    target.hostWidget = root
    target.service = root.service
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.vertical || !root.showCount || root.flightCount <= 0
      ? root.planeGlyph
      : root.planeGlyph + "  " + Commons.I18n.formatNumber(root.flightCount)
    active: root.opened
    dimmed: root.isLoading && root.flightCount === 0
    tooltipText: {
      if (root.flightCount > 0) {
        var tpl = strings.tn("bar.tooltipCount", root.flightCount)
        var num = Commons.I18n.formatNumber(root.flightCount)
        return Model.sanitizeText(tpl.indexOf("%1") !== -1 ? tpl.arg(num) : (tpl + " " + num), 80)
      }
      return Model.sanitizeText(strings.t("bar.tooltipIdle"), 80)
    }
    pressFeedbackButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton

    onPressed: function(b) {
      if (b === Qt.MiddleButton) {
        if (root.service) root.service.refresh()
      } else if (b === Qt.RightButton) {
        if (panelLoader.item) panelLoader.item.openAndFocusSearch()
      } else {
        root.togglePanel()
      }
    }
  }
}
