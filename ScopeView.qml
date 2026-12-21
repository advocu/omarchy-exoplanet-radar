pragma ComponentBehavior: Bound
// ScopeView.qml — Exoplanet Radar panel body: header, orbit map, Goldilocks checklist,
// three flippable pages (1 Latest, 2 Goldilocks, 3 Closest), details, footer hints.
// Pure QtQuick (no Quickshell types) so it runs in the offscreen harness.
// One hue per mode: fg (plain) or the holo tint; opacity steps only. Theme tokens come in as properties.
import QtQuick
import "Formatters.js" as F

Item {
    id: root
    // ---- in (Builder wires these)
    property var catalog: null         // normalized model from Formatters.fromShards / fromCatalog
    property string statusText: ""     // Builder header status: "NASA Exoplanet Archive · updated 3 h ago" etc.
    property bool opened: false        // panel open state; orbit motion only while true
    property color fg: "#cacccc"
    property color accent: "#7fd4d4"
    property color background: "#101315"
    property string fontFamily: "monospace"
    property bool holo: false
    property bool showNewBadges: true
    property int rowsShown: 40         // rows kept in each page's model window (ListView virtualises)

    // ---- out
    signal holoToggleRequested()
    signal closeRequested()
    signal refreshRequested()

    // ---- state
    property int page: 1               // opens on page 1
    property int selectedRow: 0        // row index within the current page
    property bool detailOpen: false
    property alias orbitMap: map       // harness access to the map state
    readonly property color ink: holo ? "#4cb4ff" : fg
    readonly property var planets: catalog ? catalog.planets : []
    readonly property var pageNames: ["Latest", "Goldilocks", "Closest"]
    readonly property var pageOrder: {
        if (!catalog) return []
        var k = page === 2 ? "goldilocks" : page === 3 ? "closest" : "latest"
        return catalog.pages[k] || []
    }
    readonly property var selectedPlanet: pageOrder.length && selectedRow < pageOrder.length ? planets[pageOrder[selectedRow]] : null
    readonly property var selectedSiblings: {
        var p = selectedPlanet
        if (!p || !catalog) return []
        var ids = catalog.byHost[p.hostname] || []
        return ids.map(function (i) { return planets[i] })
    }
    readonly property int nullDistanceCount: {
        if (!catalog) return 0
        if (catalog.meta && catalog.meta.counts && typeof catalog.meta.counts.nullDistance === "number") return catalog.meta.counts.nullDistance
        var n = 0
        for (var i = 0; i < planets.length; i++) if (F.isNull(planets[i].distLy)) n++
        return n
    }
    readonly property string fallbackStatus: catalog && catalog.meta ? "snapshot " + F.fmtDate(catalog.meta.snapshotDate) : "no data"

    function alpha(a) { return Qt.rgba(root.ink.r, root.ink.g, root.ink.b, a) }
    function wake() { map.wake() }

    function setPage(n) {
        n = parseInt(n)
        if (!(n >= 1 && n <= 3) || n === page) return
        page = n; selectedRow = 0; detailOpen = false; wake()
    }
    function selectRow(i) {
        if (!pageOrder.length) return
        selectedRow = Math.max(0, Math.min(pageOrder.length - 1, i)); wake()
    }
    function moveSelection(d) { selectRow(selectedRow + d) }
    function toggleDetail() { detailOpen = !detailOpen; wake() }

    // Returns true when the key was handled. Builder forwards PanelKeyCatcher events here.
    function handleKey(key, text) {
        var t = (text || "").toLowerCase()
        if (key === Qt.Key_1 || key === Qt.Key_2 || key === Qt.Key_3) { setPage(key - Qt.Key_0); return true }
        if (key === Qt.Key_Down || t === "j") { moveSelection(1); return true }
        if (key === Qt.Key_Up || t === "k") { moveSelection(-1); return true }
        if (key === Qt.Key_PageDown) { moveSelection(10); return true }
        if (key === Qt.Key_PageUp) { moveSelection(-10); return true }
        if (key === Qt.Key_Home) { selectRow(0); return true }
        if (key === Qt.Key_Return || key === Qt.Key_Enter) { toggleDetail(); return true }
        if (t === "g") { holoToggleRequested(); wake(); return true }
        if (t === "r") { refreshRequested(); wake(); return true }
        if (key === Qt.Key_Escape) { if (detailOpen) { detailOpen = false; return true } closeRequested(); return true }
        return false
    }
    Keys.onPressed: function (e) { if (handleKey(e.key, e.text)) e.accepted = true; else wake() }
    focus: true
    onOpenedChanged: if (opened) { page = 1; selectedRow = 0; detailOpen = false; forceActiveFocus() }

    Rectangle { anchors.fill: parent; color: root.background }

    // ------------------------------------------------------------ header (title + count, status on its own line)
    Column {
        id: header
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
        anchors.margins: 12
        spacing: 1
        Item {
            width: parent.width; height: 20
            Text {
                id: title
                text: "EXOPLANET RADAR"; color: root.ink; font.family: root.fontFamily; font.pixelSize: 14; font.bold: true
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                text: F.fmtInt(root.planets.length) + " confirmed"
                color: root.ink; opacity: 0.55; font.family: root.fontFamily; font.pixelSize: 11
            }
        }
        Text {
            width: parent.width; elide: Text.ElideRight
            text: root.statusText !== "" ? root.statusText : root.fallbackStatus
            color: root.ink; opacity: 0.6; font.family: root.fontFamily; font.pixelSize: 11
        }
    }

    // ------------------------------------------------------------ orbit map
    OrbitMap {
        id: map
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: header.bottom; anchors.topMargin: 4
        height: Math.round(Math.min(root.width * 0.62, root.height * 0.36))
        planet: root.selectedPlanet
        siblings: root.selectedSiblings
        opened: root.opened
        fg: root.fg; accent: root.accent; holo: root.holo; fontFamily: root.fontFamily
    }
    MouseArea { anchors.fill: map; onPressed: function (m) { root.wake(); m.accepted = false } }

    // ------------------------------------------------------------ checklist strip
    Item {
        id: strip
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: map.bottom; anchors.margins: 12
        height: 4 * 16 + 30
        readonly property var checks: F.checklist(root.selectedPlanet)
        Row {
            id: stripHead
            spacing: 8
            Text {
                text: root.selectedPlanet ? root.selectedPlanet.pl_name : F.NULL
                color: root.ink; font.family: root.fontFamily; font.pixelSize: 13; font.bold: true
            }
            Text {
                text: root.selectedPlanet ? root.selectedPlanet.hostname + " \u00b7 " + F.fmtLy(root.selectedPlanet.distLy) : ""
                color: root.ink; opacity: 0.65; font.family: root.fontFamily; font.pixelSize: 12
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                text: root.selectedPlanet ? "Goldilocks " + root.selectedPlanet.goldilocks : ""
                color: root.ink; opacity: root.selectedPlanet && root.selectedPlanet.goldilocks === "YES" ? 1 : 0.75
                font.family: root.fontFamily; font.pixelSize: 12; font.bold: true
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                visible: root.showNewBadges && !!root.selectedPlanet && !!root.selectedPlanet.new
                text: "NEW"; color: root.ink; font.family: root.fontFamily; font.pixelSize: 9
                anchors.verticalCenter: parent.verticalCenter
            }
        }
        Column {
            anchors.top: stripHead.bottom; anchors.topMargin: 3; anchors.left: parent.left; anchors.right: parent.right
            spacing: 0
            Repeater {
                model: strip.checks
                delegate: Row {
                    id: checkRow
                    required property var modelData
                    height: 16; spacing: 6
                    Text { width: 70; text: checkRow.modelData.label; color: root.ink; opacity: 0.6; font.family: root.fontFamily; font.pixelSize: 11 }
                    Text { width: 12; text: checkRow.modelData.mark; color: root.ink; opacity: 0.95; font.family: root.fontFamily; font.pixelSize: 11 }
                    Text { text: checkRow.modelData.text; color: root.ink; opacity: 0.85; font.family: root.fontFamily; font.pixelSize: 11 }
                }
            }
        }
        Text {
            anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
            text: F.CAVEAT; wrapMode: Text.WordWrap
            color: root.ink; opacity: 0.45; font.family: root.fontFamily; font.pixelSize: 10
        }
    }

    // ------------------------------------------------------------ tabs
    Row {
        id: tabs
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: strip.bottom; anchors.topMargin: 6
        anchors.leftMargin: 12; anchors.rightMargin: 12
        height: 22; spacing: 6
        Repeater {
            model: 3
            delegate: Rectangle {
                id: tab
                required property int index
                readonly property bool on: root.page === index + 1
                width: tabText.implicitWidth + 16; height: 22; radius: 3
                color: tab.on ? root.alpha(0.12) : "transparent"
                border.width: 1; border.color: root.alpha(on ? 0.6 : 0.18)
                Text {
                    id: tabText
                    anchors.centerIn: parent
                    text: (tab.index + 1) + " " + root.pageNames[tab.index]
                    color: root.ink; opacity: tab.on ? 1 : 0.55; font.family: root.fontFamily; font.pixelSize: 11
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.setPage(tab.index + 1); root.forceActiveFocus() } }
            }
        }
    }

    // ------------------------------------------------------------ column header
    readonly property var columns: page === 1
        ? [["planet", 0.25], ["star system", 0.19], ["distance", 0.13], ["badge", 0.08], ["facility", 0.20], ["published", 0.15]]
        : page === 2
        ? [["planet", 0.23], ["star system", 0.18], ["distance", 0.13], ["badge", 0.10], ["zone \u00b7 rocky \u00b7 temperate", 0.36]]
        : [["planet", 0.22], ["star system", 0.20], ["distance", 0.12], ["class", 0.20], ["size", 0.12], ["facility", 0.14]]
    Item {
        id: colHead
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: tabs.bottom; anchors.topMargin: 6
        anchors.leftMargin: 12; anchors.rightMargin: 12
        height: 16
        Row {
            anchors.fill: parent
            Repeater {
                model: root.columns
                delegate: Text {
                    required property var modelData
                    width: colHead.width * modelData[1]
                    text: modelData[0]; color: root.ink; opacity: 0.45
                    font.family: root.fontFamily; font.pixelSize: 10
                    elide: Text.ElideRight
                }
            }
        }
    }

    // ------------------------------------------------------------ rows
    ListView {
        id: list
        anchors.left: parent.left; anchors.right: parent.right; anchors.leftMargin: 12; anchors.rightMargin: 12
        anchors.top: colHead.bottom; anchors.bottom: footer.top; anchors.bottomMargin: 4
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: root.pageOrder
        readonly property real rowH: 20
        delegate: Rectangle {
            id: row
            required property int modelData   // global planet index
            required property int index       // row within page
            readonly property var p: root.planets[modelData]
            readonly property bool sel: index === root.selectedRow
            width: list.width; height: list.rowH
            color: sel ? root.alpha(0.12) : "transparent"
            function cells() {
                var p = row.p
                if (!p) return []
                if (root.page === 1) return [p.pl_name, p.hostname, F.fmtLy(p.distLy), p.goldilocks, F.fmtText(p.disc_facility), F.fmtPubdate(p.disc_pubdate)]
                if (root.page === 2) return [p.pl_name, p.hostname, F.fmtLy(p.distLy), p.goldilocks, F.checklistShort(p)]
                return [p.pl_name, p.hostname, F.fmtLy(p.distLy), F.fmtText(p.planetClass), F.fmtRadius(p.pl_rade), F.fmtText(p.disc_facility)]
            }
            Row {
                anchors.fill: parent; anchors.leftMargin: 2
                Repeater {
                    model: row.cells()
                    delegate: Item {
                        id: cell
                        required property var modelData
                        required property int index
                        width: (list.width - 2) * (root.columns[cell.index] ? root.columns[cell.index][1] : 0); height: list.rowH
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            width: parent.width - 6
                            text: cell.modelData
                            color: root.ink
                            opacity: row.sel ? 1 : (cell.index === 3 && root.page !== 3 && cell.modelData === "YES") ? 0.95 : 0.75
                            font.family: root.fontFamily; font.pixelSize: 11
                            font.bold: row.sel && cell.index === 0
                            elide: Text.ElideRight
                        }
                        Text {  // NEW tag after the planet name on page 1
                            visible: cell.index === 0 && root.page === 1 && root.showNewBadges && !!row.p && !!row.p.new
                            anchors.right: parent.right; anchors.rightMargin: 6; anchors.verticalCenter: parent.verticalCenter
                            text: "NEW"; color: root.ink; font.pixelSize: 8; font.family: root.fontFamily
                        }
                    }
                }
            }
            Rectangle { visible: row.sel; width: 2; height: parent.height; color: root.ink; opacity: 0.9 }
            MouseArea {
                anchors.fill: parent
                onClicked: { root.selectRow(row.index); root.forceActiveFocus() }
                onDoubleClicked: { root.selectRow(row.index); root.toggleDetail() }
            }
        }
        onMovementStarted: root.wake()
        function follow() {
            if (count > 0) positionViewAtIndex(Math.max(0, Math.min(count - 1, root.selectedRow)), ListView.Contain)
        }
        Connections { target: root; function onSelectedRowChanged() { list.follow() } function onPageChanged() { list.positionViewAtBeginning() } }
    }

    // ------------------------------------------------------------ footer: details / counts / hints
    Rectangle {  // keeps rows from showing through the footer
        anchors.fill: footer; anchors.margins: -6; color: root.background
    }
    Column {
        id: footer
        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
        anchors.margins: 12
        spacing: 3
        Text {
            visible: root.detailOpen && !!root.selectedPlanet
            width: parent.width
            wrapMode: Text.WordWrap
            text: {
                var p = root.selectedPlanet
                if (!p) return ""
                return "mass " + F.fmtMass(p.pl_bmasse, p.pl_bmassprov) + " \u00b7 period " + F.fmtPeriod(p.pl_orbper)
                     + " \u00b7 temp " + F.fmtTempDetail(p.pl_eqt) + " \u00b7 " + F.fmtText(p.discoverymethod)
                     + " \u00b7 " + F.fmtText(p.disc_telescope) + " \u00b7 " + F.fmtText(p.disc_year)
            }
            color: root.ink; opacity: 0.9; font.family: root.fontFamily; font.pixelSize: 11
        }
        Text {
            visible: root.page === 3
            text: F.fmtInt(root.pageOrder.length) + " with a known distance \u00b7 " + F.fmtInt(root.nullDistanceCount)
                  + " without a distance are not listed"
            color: root.ink; opacity: 0.55; font.family: root.fontFamily; font.pixelSize: 10
        }
        Text {
            width: parent.width; elide: Text.ElideRight
            text: ["\u2191\u2193 j k select", "enter details", "1 2 3 page", "g holo", "r refresh", "esc close"].join("  \u00b7  ")
            color: root.ink; opacity: 0.4; font.family: root.fontFamily; font.pixelSize: 10
        }
    }
}
