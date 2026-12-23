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
    property var changes: null         // status.json "changes": {newCount, newNames, removedCount, goldilocksYesDelta, goldilocksMaybeDelta}

    // ---- out
    signal holoToggleRequested()
    signal closeRequested()
    signal refreshRequested()

    // ---- state
    property int page: 1               // opens on page 1
    property int selectedRow: 0        // row index within the current page
    property bool detailOpen: false
    property alias orbitMap: map       // harness access to the map state
    readonly property bool lightBackground: 0.2126 * background.r + 0.7152 * background.g + 0.0722 * background.b > 0.5
    // holo: hologram cyan #3fd8ff on dark backgrounds (Solar Scope / Asteroid Radar holoGlow);
    // on light backgrounds a darker cyan so text stays readable
    readonly property color holoGlow: lightBackground ? "#0a6f8a" : "#3fd8ff"
    readonly property color holoInk: holoGlow
    readonly property color ink: holo ? holoInk : fg
    readonly property var planets: catalog ? catalog.planets : []
    readonly property var pageNames: ["Latest", "Goldilocks", "Closest"]
    readonly property var baseOrder: {
        if (!catalog) return []
        var k = page === 2 ? "goldilocks" : page === 3 ? "closest" : "latest"
        return catalog.pages[k] || []
    }
    // ---- instant "/" search: filters the current page by planet or star system name
    property bool searchActive: false
    property string searchQuery: ""
    readonly property var pageOrder: {
        var base = baseOrder
        var q = searchActive ? searchQuery.trim().toLowerCase() : ""
        if (q === "") return base
        var out = []
        for (var i = 0; i < base.length; i++) {
            var p = planets[base[i]]
            if (!p) continue
            if (String(p.pl_name || "").toLowerCase().indexOf(q) >= 0 || String(p.hostname || "").toLowerCase().indexOf(q) >= 0) out.push(base[i])
        }
        return out
    }
    readonly property string rowPosition: pageOrder.length ? F.fmtInt(Math.min(selectedRow + 1, pageOrder.length)) + " / " + F.fmtInt(pageOrder.length) : "0 / 0"
    readonly property string searchSummary: {
        if (!searchActive) return ""
        var q = searchQuery.trim()
        if (q === "") return "/ search planet or star system\u2026"
        return "Search \"" + q + "\" \u00b7 " + F.fmtInt(pageOrder.length) + (pageOrder.length === 1 ? " match" : " matches")
    }
    function startSearch() { searchActive = true; searchQuery = ""; wake() }
    function clearSearch() {
        if (!searchActive) return
        searchActive = false; searchQuery = ""; wake()
        Qt.callLater(resolveSelection)   // go back to the planet that was selected before searching, if listed
    }
    function handleTextInput(text) {   // typed characters; Panel.qml forwards text here while search is active
        if (!searchActive || !text) return false
        var add = ""
        for (var i = 0; i < text.length; i++) { var c = text.charAt(i); if (c >= " " && c !== "\u007f") add += c }
        if (add === "") return false
        searchQuery += add; selectedRow = 0; wake()
        return true
    }
    function searchBackspace() {
        if (!searchActive) return false
        if (searchQuery.length) { searchQuery = searchQuery.slice(0, -1); selectedRow = 0 }
        wake()
        return true
    }
    readonly property var selectedPlanet: pageOrder.length && selectedRow < pageOrder.length ? planets[pageOrder[selectedRow]] : null
    readonly property var selectedSiblings: {
        var p = selectedPlanet
        if (!p || !catalog) return []
        var ids = catalog.byHost[p.hostname] || []
        return ids.map(function (i) { return planets[i] })
    }
    readonly property int nullDistanceCount: {   // Closest lists only planets with a known distance
        if (!catalog || !catalog.pages || !catalog.pages.closest) return 0
        return Math.max(0, planets.length - catalog.pages.closest.length)
    }
    property string selectedName: ""   // pl_name of the selected planet, kept across catalog refreshes

    // Read the name straight from the current row. The selectedPlanet binding can still
    // hold the previous row's planet while onSelectedRowChanged runs, which left
    // selectedName one step behind and made a refresh jump to the previous planet.
    function currentName() {
        if (!pageOrder.length || selectedRow < 0 || selectedRow >= pageOrder.length) return ""
        var p = planets[pageOrder[selectedRow]]
        return p ? p.pl_name : ""
    }
    function rememberSelection() {
        if (searchActive) return   // keep the pre-search planet so Esc can restore it
        selectedName = currentName()
    }
    function resolveSelection() {   // after a catalog update, find the same planet again on this page
        if (!selectedName || !pageOrder.length) return
        for (var i = 0; i < pageOrder.length; i++)
            if (planets[pageOrder[i]] && planets[pageOrder[i]].pl_name === selectedName) { selectedRow = i; return }
        selectedRow = Math.min(selectedRow, pageOrder.length - 1)
        rememberSelection()
    }
    onCatalogChanged: Qt.callLater(resolveSelection)   // after pageOrder/planets bindings settle
    onSelectedRowChanged: rememberSelection()
    onPageChanged: rememberSelection()
    readonly property string fallbackStatus: catalog && catalog.meta ? "snapshot " + F.fmtDate(catalog.meta.snapshotDate) : "no data"

    function alpha(a) { return Qt.rgba(root.ink.r, root.ink.g, root.ink.b, a) }
    function wake() { map.wake() }

    function setPage(n) {
        n = parseInt(n)
        if (!(n >= 1 && n <= 3) || n === page) return
        page = n; selectedRow = 0; detailOpen = false; rememberSelection(); wake()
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
        if (key === Qt.Key_Escape) {   // search first, then details, then close
            if (searchActive) { clearSearch(); return true }
            if (detailOpen) { detailOpen = false; return true }
            closeRequested(); return true
        }
        if (searchActive) {   // letters and digits type into the search box; arrows and Enter still navigate
            if (key === Qt.Key_Backspace) return searchBackspace()
            if (key === Qt.Key_Down) { moveSelection(1); return true }
            if (key === Qt.Key_Up) { moveSelection(-1); return true }
            if (key === Qt.Key_Return || key === Qt.Key_Enter) { toggleDetail(); return true }
            if (key === Qt.Key_PageDown) { moveSelection(10); return true }
            if (key === Qt.Key_PageUp) { moveSelection(-10); return true }
            if (text && text !== "/") return handleTextInput(text)
            // digit keys delivered without text still type into the search box
            if (key >= Qt.Key_0 && key <= Qt.Key_9) return handleTextInput(String(key - Qt.Key_0))
            return text === "/"
        }
        if (text === "/" || key === Qt.Key_Slash) { startSearch(); return true }
        if (key === Qt.Key_1 || key === Qt.Key_2 || key === Qt.Key_3) { setPage(key - Qt.Key_0); return true }
        if (t === "1" || t === "2" || t === "3") { setPage(parseInt(t)); return true }
        if (key === Qt.Key_Down || t === "j") { moveSelection(1); return true }
        if (key === Qt.Key_Up || t === "k") { moveSelection(-1); return true }
        if (key === Qt.Key_PageDown) { moveSelection(10); return true }
        if (key === Qt.Key_PageUp) { moveSelection(-10); return true }
        if (key === Qt.Key_Home) { selectRow(0); return true }
        if (key === Qt.Key_Return || key === Qt.Key_Enter) { toggleDetail(); return true }
        if (t === "g") { holoToggleRequested(); wake(); return true }
        if (t === "r") { refreshRequested(); wake(); return true }
        return false
    }
    Keys.onPressed: function (e) { if (handleKey(e.key, e.text)) e.accepted = true; else wake() }
    focus: true
    onOpenedChanged: if (opened) { page = 1; selectedRow = 0; detailOpen = false; searchActive = false; searchQuery = ""; rememberSelection(); forceActiveFocus() }
    Component.onCompleted: rememberSelection()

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
                textFormat: Text.PlainText
                id: title
                text: "EXOPLANET RADAR"; color: root.ink; font.family: root.fontFamily; font.pixelSize: 14; font.bold: true
                anchors.verticalCenter: parent.verticalCenter
            }
            Rectangle {  // HOLO pill badge (Asteroid Radar / Solar Scope look), only in holo mode
                id: holoPill
                visible: root.holo
                objectName: "holoPill"
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                width: holoPillText.implicitWidth + 12; height: holoPillText.implicitHeight + 4
                radius: height / 2
                color: Qt.rgba(root.holoGlow.r, root.holoGlow.g, root.holoGlow.b, 0.15)
                border.width: 1
                border.color: Qt.rgba(root.holoGlow.r, root.holoGlow.g, root.holoGlow.b, 0.7)
                Text {
                    id: holoPillText
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: "HOLO"; color: root.ink
                    font.family: root.fontFamily; font.pixelSize: 9; font.bold: true
                }
            }
            Text {
                textFormat: Text.PlainText
                anchors.right: root.holo ? holoPill.left : parent.right; anchors.rightMargin: root.holo ? 8 : 0
                anchors.verticalCenter: parent.verticalCenter
                text: F.fmtInt(root.planets.length) + " confirmed"
                color: root.ink; opacity: 0.55; font.family: root.fontFamily; font.pixelSize: 11
            }
        }
        Text {
            textFormat: Text.PlainText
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
        fg: root.fg; accent: root.accent; background: root.background; holo: root.holo; fontFamily: root.fontFamily
    }
    MouseArea { anchors.fill: map; onPressed: function (m) { root.wake(); m.accepted = false } }

    // ------------------------------------------------------------ checklist strip (sized by its content)
    Column {
        id: strip
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: map.bottom; anchors.margins: 12
        spacing: 3
        readonly property var checks: F.checklist(root.selectedPlanet)
        Row {
            id: stripHead
            width: parent.width
            spacing: 8
            readonly property bool showNew: root.showNewBadges && !!root.selectedPlanet && !!root.selectedPlanet.new
            Text {
                id: headName
                textFormat: Text.PlainText
                text: root.selectedPlanet ? root.selectedPlanet.pl_name : F.NULL
                width: Math.min(implicitWidth, stripHead.width * 0.42); elide: Text.ElideRight
                color: root.ink; font.family: root.fontFamily; font.pixelSize: 13; font.bold: true
            }
            Text {
                id: headBadge
                textFormat: Text.PlainText
                text: root.selectedPlanet ? "Goldilocks " + root.selectedPlanet.goldilocks : ""
                color: root.ink; opacity: root.selectedPlanet && root.selectedPlanet.goldilocks === "YES" ? 1 : 0.75
                font.family: root.fontFamily; font.pixelSize: 12; font.bold: true
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                id: headNew
                visible: stripHead.showNew
                textFormat: Text.PlainText
                text: "NEW"; color: root.ink; font.family: root.fontFamily; font.pixelSize: 9
                anchors.verticalCenter: parent.verticalCenter
            }
            Text {
                textFormat: Text.PlainText
                text: root.selectedPlanet ? root.selectedPlanet.hostname + " \u00b7 " + F.fmtLy(root.selectedPlanet.distLy) : ""
                width: Math.max(0, Math.min(implicitWidth, stripHead.width - headName.width - headBadge.width
                       - (stripHead.showNew ? headNew.width + stripHead.spacing : 0) - 2 * stripHead.spacing))
                elide: Text.ElideRight
                color: root.ink; opacity: 0.65; font.family: root.fontFamily; font.pixelSize: 12
                anchors.verticalCenter: parent.verticalCenter
            }
        }
        Repeater {
            model: strip.checks
            delegate: Row {
                id: checkRow
                required property var modelData
                height: 16; spacing: 6
                Text { textFormat: Text.PlainText; width: 70; text: checkRow.modelData.label; color: root.ink; opacity: 0.6; font.family: root.fontFamily; font.pixelSize: 11 }
                Text { textFormat: Text.PlainText; width: 12; text: checkRow.modelData.mark; color: root.ink; opacity: 0.95; font.family: root.fontFamily; font.pixelSize: 11 }
                Text { textFormat: Text.PlainText; text: checkRow.modelData.text; color: root.ink; opacity: 0.85; font.family: root.fontFamily; font.pixelSize: 11 }
            }
        }
        Text {
            width: parent.width
            textFormat: Text.PlainText
            text: F.CAVEAT; wrapMode: Text.WordWrap
            color: root.ink; opacity: 0.45; font.family: root.fontFamily; font.pixelSize: 10
        }
    }

    // ------------------------------------------------------------ "What's new" banner (1 line, 0 height when nothing new)
    readonly property string whatsNewText: {
        var c = changes
        if (!c || !(c.newCount > 0)) return ""
        var n = c.newCount
        var names = (c.newNames || []).slice(0, 5)
        var t = F.fmtInt(n) + " new today"
        if (names.length) t += ": " + names.join(", ") + (n > names.length ? " +" + F.fmtInt(n - names.length) + " more" : "")
        return t
    }
    Item {
        id: whatsNew
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: strip.bottom
        anchors.leftMargin: 12; anchors.rightMargin: 12
        readonly property bool shown: root.whatsNewText !== ""
        height: shown ? 20 : 0
        visible: shown
        Rectangle { anchors.fill: parent; radius: 3; color: root.alpha(0.08) }
        Text {
            anchors.fill: parent; anchors.leftMargin: 6; anchors.rightMargin: 6
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: root.whatsNewText; elide: Text.ElideRight
            color: root.ink; opacity: 0.85; font.family: root.fontFamily; font.pixelSize: 11
        }
    }

    // ------------------------------------------------------------ tabs
    Row {
        id: tabs
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: whatsNew.bottom; anchors.topMargin: 6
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
                    textFormat: Text.PlainText
                    id: tabText
                    anchors.centerIn: parent
                    text: (tab.index + 1) + " " + root.pageNames[tab.index]
                    color: root.ink; opacity: tab.on ? 1 : 0.55; font.family: root.fontFamily; font.pixelSize: 11
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.setPage(tab.index + 1); root.forceActiveFocus() } }
            }
        }
    }

    // ------------------------------------------------------------ inline search bar (only while "/" search is active)
    Item {
        id: searchBar
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: tabs.bottom
        anchors.leftMargin: 12; anchors.rightMargin: 12
        height: root.searchActive ? 22 : 0
        visible: root.searchActive
        Rectangle { anchors.fill: parent; anchors.topMargin: 2; radius: 3; color: "transparent"; border.width: 1; border.color: root.alpha(0.45) }
        Text {
            id: searchText
            anchors.left: parent.left; anchors.leftMargin: 6; anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: 1
            width: Math.min(implicitWidth, parent.width * 0.6)
            textFormat: Text.PlainText
            text: "/ " + root.searchQuery + "\u258f"
            elide: Text.ElideLeft
            color: root.ink; font.family: root.fontFamily; font.pixelSize: 11
        }
        Text {
            anchors.right: parent.right; anchors.rightMargin: 6; anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: 1
            width: Math.max(0, Math.min(implicitWidth, parent.width - searchText.width - 20))
            textFormat: Text.PlainText
            text: root.searchQuery.trim() === "" ? "planet or star system \u00b7 esc clears" : F.fmtInt(root.pageOrder.length) + (root.pageOrder.length === 1 ? " match" : " matches")
            elide: Text.ElideRight
            color: root.ink; opacity: 0.6; font.family: root.fontFamily; font.pixelSize: 10
        }
    }

    // ------------------------------------------------------------ column header
    // Page 3 widths follow the list width: planet names like "Proxima Cen b" (about 86 px) and
    // 16-char facilities (about 106 px) get fixed pixel room; spare room goes to the star column.
    readonly property var page3Columns: {
        var lw = Math.max(1, list.width - 2)
        var planet = Math.max(92, lw * 0.18), dist = Math.max(66, lw * 0.13), cls = Math.max(80, lw * 0.16)
        var size = Math.max(59, lw * 0.12), fac = Math.max(112, lw * 0.22)
        var star = Math.max(24, lw - planet - dist - cls - size - fac)   // star names may elide on narrow panels
        var tot = planet + star + dist + cls + size + fac
        return [["planet", planet / tot], ["star system", star / tot], ["distance", dist / tot], ["class", cls / tot], ["size", size / tot], ["facility", fac / tot]]
    }
    readonly property var columns: page === 1
        ? [["planet", 0.18], ["star system", 0.16], ["distance", 0.15], ["badge", 0.09], ["facility", 0.27], ["published", 0.15]]
        : page === 2
        ? [["planet", 0.21], ["star system", 0.17], ["distance", 0.16], ["badge", 0.10], ["zone \u00b7 rocky \u00b7 temp", 0.36]]
        : page3Columns
    Item {
        id: colHead
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: searchBar.bottom; anchors.topMargin: 6
        anchors.leftMargin: 12; anchors.rightMargin: 12
        height: 16
        Row {
            anchors.fill: parent
            Repeater {
                model: root.columns
                delegate: Text {
                    required property var modelData
                    textFormat: Text.PlainText
                    width: colHead.width * modelData[1]
                    text: modelData[0]; color: root.ink; opacity: 0.45
                    font.family: root.fontFamily; font.pixelSize: 10
                    elide: Text.ElideRight
                }
            }
        }
    }

    // one list cell; ci is its column (0..5). Column 5 is hidden on page 2.
    component Cell: Item {
        id: cell
        required property var r   // the list row this cell belongs to
        required property int ci
        visible: cell.ci < 5 || root.page !== 2
        width: visible ? (list.width - 2) * (root.columns[cell.ci] ? root.columns[cell.ci][1] : 0) : 0
        height: list.rowH
        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 4
            textFormat: Text.PlainText
            text: cell.r.cells[cell.ci] !== undefined ? cell.r.cells[cell.ci] : ""
            color: root.ink
            opacity: cell.r.sel ? 1 : (cell.ci === 3 && root.page !== 3 && text === "YES") ? 0.95 : 0.75
            font.family: root.fontFamily; font.pixelSize: 11
            font.bold: cell.r.sel && cell.ci === 0
            elide: Text.ElideRight
        }
        Text {  // NEW tag after the planet name on page 1
            visible: cell.ci === 0 && root.page === 1 && root.showNewBadges && !!cell.r.p && !!cell.r.p.new
            anchors.right: parent.right; anchors.rightMargin: 6; anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: "NEW"; color: root.ink; font.pixelSize: 8; font.family: root.fontFamily
        }
    }

    // ------------------------------------------------------------ rows
    ListView {
        id: list
        anchors.left: parent.left; anchors.right: parent.right; anchors.leftMargin: 12; anchors.rightMargin: 12
        anchors.top: colHead.bottom
        readonly property real availH: Math.max(0, footerCol.y - 4 - (colHead.y + colHead.height))
        height: Math.floor(availH / rowH) * rowH   // whole rows only, never a sliced row at the bottom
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
            readonly property var cells: {
                var p = row.p
                if (!p) return ["", "", "", "", "", ""]
                if (root.page === 1) return [p.pl_name, p.hostname, F.fmtLy(p.distLy), p.goldilocks, F.fmtFacility(p.disc_facility), F.fmtPubdate(p.disc_pubdate)]
                if (root.page === 2) return [p.pl_name, p.hostname, F.fmtLy(p.distLy), p.goldilocks, F.checklistShort(p), ""]
                return [p.pl_name, p.hostname, F.fmtLy(p.distLy), F.fmtClass(p.planetClass), F.fmtRadius(p.pl_rade), F.fmtFacility(p.disc_facility)]
            }
            Row {
                id: cellRow
                anchors.fill: parent; anchors.leftMargin: 2
                // Six fixed cells instead of a Repeater: created once per row, no per-scroll object churn.
                Cell { ci: 0; r: row }
                Cell { ci: 1; r: row }
                Cell { ci: 2; r: row }
                Cell { ci: 3; r: row }
                Cell { ci: 4; r: row }
                Cell { ci: 5; r: row }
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
    Rectangle {  // opaque backdrop: rows never show through the details / footer
        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
        y: footerCol.y - 4; height: parent.height - y
        color: root.background; opacity: 1
    }
    Column {
        id: footerCol
        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
        anchors.leftMargin: 12; anchors.rightMargin: 12; anchors.bottomMargin: 12
        spacing: 3
        Text {
            textFormat: Text.PlainText
            visible: root.detailOpen && !!root.selectedPlanet
            width: parent.width
            wrapMode: Text.WordWrap
            text: {
                var p = root.selectedPlanet
                if (!p) return ""
                return "mass " + F.fmtMass(p.pl_bmasse, p.pl_bmassprov) + " \u00b7 period " + F.fmtPeriod(p.pl_orbper)
                     + " \u00b7 temp " + F.fmtTempDetail(p.pl_eqt) + " \u00b7 " + F.fmtText(p.discoverymethod)
                     + " \u00b7 " + F.fmtText(p.disc_telescope) + " \u00b7 " + F.fmtText(p.disc_facility) + " \u00b7 " + F.fmtText(p.disc_year)
            }
            color: root.ink; opacity: 0.9; font.family: root.fontFamily; font.pixelSize: 11
        }
        Text {
            textFormat: Text.PlainText
            visible: root.page === 3
            text: F.fmtInt(root.pageOrder.length) + " with a known distance \u00b7 " + F.fmtInt(root.nullDistanceCount)
                  + " without a distance are not listed"
            color: root.ink; opacity: 0.55; font.family: root.fontFamily; font.pixelSize: 10
        }
        Item {
            width: parent.width; height: 14
            Text {
                id: rowPos
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: root.rowPosition
                color: root.ink; opacity: 0.6; font.family: root.fontFamily; font.pixelSize: 10
            }
            Text {
                anchors.left: parent.left; anchors.right: rowPos.left; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                elide: Text.ElideRight
                text: (root.searchActive ? ["\u2191\u2193 select", "enter details", "esc clear search"]
                                         : ["\u2191\u2193/jk select", "enter info", "/ search", "1-3 page", "g holo", "r refresh"]).join(" \u00b7 ")
                color: root.ink; opacity: 0.4; font.family: root.fontFamily; font.pixelSize: 10
            }
        }
    }
}
