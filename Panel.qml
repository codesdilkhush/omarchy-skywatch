import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Minimal Skywatch popup: rotatable 3D globe with country borders, ocean details,
// whole-country area selection, altitude-colored flight icons, and hover/click pop-ups.
Panel {
  id: root
  moduleName: "codesdilkhush.skywatch"
  ipcTarget: "codesdilkhush.skywatch"
  manageIpc: false

  property var anchorItem: null
  property var hostWidget: null
  property var service: null
  readonly property var barIdentity: hostWidget || root

  Commons.Translations {
    id: translations
    directory: Qt.resolvedUrl("i18n")
  }
  readonly property alias strings: translations

  readonly property color fg: Commons.Color.popups.text
  readonly property color bg: Commons.Color.popups.background
  readonly property color accentColor: Commons.Color.accent
  readonly property color urgentColor: Commons.Color.urgent
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property var visibleAircraft: service ? service.visibleAircraft : []
  readonly property var allAircraft: service ? service.allAircraft : []
  readonly property int totalCount: service ? service.totalCount : 0
  readonly property var countryStats: service ? service.countryStats : ({})
  readonly property var selectedCountry: service ? service.selectedCountry : null
  readonly property bool loading: service ? service.loading : false
  readonly property string errorCode: service ? service.error : ""
  readonly property double lastUpdated: service ? service.lastUpdated : 0
  readonly property string feedMode: service ? service.feedMode : "world"
  readonly property string units: service ? service.units : "aviation"

  readonly property var globeItem: panel.loadedContent ? panel.loadedContent.globeItem : null

  function open() {
    root.controller.show()
    if (service && (service.allAircraft.length === 0 || (Date.now() - service.lastUpdated) > 30000)) {
      service.refresh()
    }
  }

  function close() {
    if (service) {
      service.setSelectedHex("")
      service.setHoveredHex("")
      service.setSelectedCountry(null)
    }
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) close()
    else open()
  }

  function switchPanel(direction) {
    if (root.bar && typeof root.bar.switchPanelFrom === "function")
      return root.bar.switchPanelFrom(root.barIdentity, direction)
    return false
  }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    popoutSwitching: root.popoutSwitching
    popoutSwitchClosing: root.popoutSwitchClosing
    contentWidth: fittedContentWidth(Style.space(660), 760)
    contentHeight: fittedContentHeight(Style.space(600), 720)
    focusTarget: panel.loadedContent

    content: Component {
      PanelKeyCatcher {
        id: keyCatcher
        anchors.fill: parent

        readonly property alias globeItem: globeView

        onCloseRequested: root.close()
        onTextKey: function(t, modifiers) {
          if (t === "r" || t === "R") {
            if (root.service) root.service.refresh()
          } else if (t === "+" || t === "=") {
            globeView.zoomBy(1.25)
          } else if (t === "-" || t === "_") {
            globeView.zoomBy(1.0 / 1.25)
          } else if (t === "0") {
            globeView.resetView()
            if (root.service) {
              root.service.setSelectedCountry(null)
              root.service.setFeedMode("world")
            }
          }
        }

        ColumnLayout {
          anchors.fill: parent
          spacing: Style.spacing.sm

          RowLayout {
            Layout.fillWidth: true
            spacing: Style.spacing.sm

            Text {
              textFormat: Text.PlainText
              text: "\uf072"
              color: root.accentColor
              font.family: root.fontFamily
              font.pixelSize: Style.font.heading
            }

            Text {
              textFormat: Text.PlainText
              text: strings.t("plugin.name")
              color: root.fg
              font.family: root.fontFamily
              font.pixelSize: Style.font.heading
              font.bold: true
            }

            Text {
              textFormat: Text.PlainText
              text: {
                if (root.loading && root.visibleAircraft.length === 0) return strings.t("header.loading")
                var shown = root.selectedCountry ? root.visibleAircraft.length : (root.totalCount || root.visibleAircraft.length)
                var tpl = strings.tn("header.flights", shown)
                var num = Commons.I18n.formatNumber(shown)
                var base = tpl.indexOf("%1") !== -1 ? tpl.arg(num) : num
                if (root.selectedCountry) base += " · " + root.selectedCountry.n
                if (root.loading) base += " · " + strings.t("header.loading")
                return base
              }
              color: Qt.darker(root.fg, 1.45)
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
            }

            Item { Layout.fillWidth: true }

            Button {
              visible: root.selectedCountry !== null
              text: strings.t("country.clearFilter")
              bordered: true
              fontSize: Style.font.caption
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.space(3)
              onClicked: if (root.service) root.service.setSelectedCountry(null)
            }

            Button {
              text: strings.t("feed.world")
              selected: root.feedMode === "world" && !root.selectedCountry
              bordered: true
              fontSize: Style.font.caption
              horizontalPadding: Style.spacing.sm
              verticalPadding: Style.space(3)
              onClicked: {
                if (root.service) {
                  root.service.setSelectedCountry(null)
                  root.service.setFeedMode("world")
                }
              }
            }

            PanelActionButton {
              iconText: "\uf021"
              tooltipText: strings.t("header.refresh")
              hoverColor: root.accentColor
              bordered: true
              enabled: !root.loading
              onClicked: if (root.service) root.service.refresh()
            }

            PanelActionButton {
              iconText: "\uf00d"
              tooltipText: strings.t("header.close")
              hoverColor: root.urgentColor
              onClicked: root.close()
            }
          }

          BorderSurface {
            visible: root.errorCode !== ""
            Layout.fillWidth: true
            color: Style.hoverFillFor(root.urgentColor, root.urgentColor)
            borderSpec: Border.controlSpec("normal", root.urgentColor, root.urgentColor)
            radius: Math.min(4, Style.cornerRadius)
            implicitHeight: errTxt.implicitHeight + Style.space(8)

            Text {
              id: errTxt
              anchors.centerIn: parent
              textFormat: Text.PlainText
              color: root.urgentColor
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              text: strings.t("error.network")
            }
          }

          Item {
            Layout.fillWidth: true
            Layout.fillHeight: true

            GlobeView {
              id: globeView
              anchors.fill: parent
              aircraft: root.visibleAircraft
              allAircraft: root.allAircraft
              countryStats: root.countryStats
              selectedCountry: root.selectedCountry
              selectedHex: root.service ? root.service.selectedHex : ""
              hoveredHex: root.service ? root.service.hoveredHex : ""
              activeHex: root.service ? root.service.activeHex : ""
              activeAircraft: root.service ? root.service.activeAircraft : null
              activeRoute: root.service ? root.service.activeRoute : null
              routeLoading: root.service ? root.service.routeLoading : false
              units: root.units
              foreground: root.fg
              background: root.bg
              accent: root.accentColor
              urgent: root.urgentColor
              fontFamily: root.fontFamily

              onAircraftClicked: function(hex) {
                if (root.service) root.service.setSelectedHex(hex)
              }
              onAircraftHovered: function(hex) {
                if (root.service) root.service.setHoveredHex(hex)
              }
              onCountrySelected: function(countryObj) {
                if (root.service) root.service.setSelectedCountry(countryObj)
                globeView.selectedCountryInAirspace = countryObj
                  ? Model.countFlightsInCountry(root.allAircraft, countryObj)
                  : 0
              }
            }

            BorderSurface {
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              anchors.margins: Style.space(8)
              color: Util.alpha(root.bg, 0.88)
              borderSpec: Border.controlSpec("normal", root.fg, root.accentColor)
              radius: Math.min(4, Style.cornerRadius)
              implicitWidth: zoomCol.implicitWidth + Style.space(6)
              implicitHeight: zoomCol.implicitHeight + Style.space(6)

              Column {
                id: zoomCol
                anchors.centerIn: parent
                spacing: Style.space(2)

                PanelActionButton {
                  iconText: "\uf067"
                  tooltipText: strings.t("map.zoomIn")
                  hoverColor: root.accentColor
                  onClicked: globeView.zoomBy(1.25)
                }
                PanelActionButton {
                  iconText: "\uf068"
                  tooltipText: strings.t("map.zoomOut")
                  hoverColor: root.accentColor
                  onClicked: globeView.zoomBy(1.0 / 1.25)
                }
                PanelActionButton {
                  iconText: "\uf0ac"
                  tooltipText: strings.t("map.resetView")
                  hoverColor: root.accentColor
                  onClicked: {
                    globeView.resetView()
                    if (root.service) {
                      root.service.setSelectedCountry(null)
                      root.service.setFeedMode("world")
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
