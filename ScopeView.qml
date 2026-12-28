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
    property alias list: list          // harness access to the table (visibleRows, rowH)
    readonly property bool lightBackground: 0.2126 * background.r + 0.7152 * background.g + 0.0722 * background.b > 0.5
    // holo: hologram cyan #3fd8ff on dark backgrounds (Solar Scope / Asteroid Radar holoGlow);
    // on light backgrounds a darker cyan so text stays readable
    readonly property color holoGlow: lightBackground ? "#0a6f8a" : "#3fd8ff"
    readonly property color holoInk: lightBackground ? "#07586e" : "#8eeeff"   // Asteroid Radar holo primary text on dark
    readonly property color holoAccent: lightBackground ? "#0a6f8a" : "#e8fdff"
    readonly property color ink: holo ? holoInk : fg
    function alphaInk(a) { return Qt.rgba(ink.r, ink.g, ink.b, a) }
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
    // ---- v1.4.0 "s" sort cycle: default -> distance up -> size down -> year up -> mass/sunlight down -> temp down -> default
    property int sortStep: 0
    // v1.4.1: only columns visible on the active tab and width. Page 1 has no temp column; narrow (< 660 px)
    // drops the 7th column, which is temp on Pages 2 and 3.
    readonly property var sortCycle: {
        var c = ["default", "distance", "size", "year", page === 2 ? "sunlight" : "mass"]
        if (root.wide && page !== 1) c.push("temp")
        return c
    }
    readonly property string sortKey: sortStep < sortCycle.length ? (sortCycle[sortStep] || "default") : "default"
    // wide -> narrow while sorted by temp: that column is gone, so fall back to default instead of a hidden sort
    onSortCycleChanged: if (sortStep >= sortCycle.length) sortStep = 0
    readonly property bool sortAsc: sortKey === "distance" || sortKey === "year"
    readonly property string sortLabel: sortKey === "default" ? "" : "sort: " + sortKey + (sortAsc ? " ↑" : " ↓")
    function sortValue(p, key) {
        if (!p) return null
        var v = key === "distance" ? p.distLy : key === "size" ? p.pl_rade : key === "year" ? p.pl_orbper
              : key === "mass" ? p.pl_bmasse : key === "sunlight" ? (F.isNull(p.insolUsed) ? p.pl_insol : p.insolUsed)
              : key === "temp" ? p.pl_eqt : null
        return F.isNull(v) ? null : v
    }
    function cycleSort() {
        var name = currentName()
        sortStep = (sortStep + 1) % sortCycle.length
        // keep the same planet selected; it moves to its new row
        var order = pageOrder
        for (var i = 0; i < order.length; i++)
            if (planets[order[i]] && planets[order[i]].pl_name === name) { selectedRow = i; break }
        Qt.callLater(function () { list.follow() })
        wake()
    }
    readonly property var pageOrder: {
        var base = baseOrder
        var q = searchActive ? searchQuery.trim().toLowerCase() : ""
        var out = []
        for (var i = 0; i < base.length; i++) {
            var p = planets[base[i]]
            if (!p) continue
            if (q === "" || String(p.pl_name || "").toLowerCase().indexOf(q) >= 0 || String(p.hostname || "").toLowerCase().indexOf(q) >= 0) out.push(base[i])
        }
        var key = sortKey
        if (key !== "default" && out.length > 1) {
            var asc = sortAsc, rows = []
            for (var j = 0; j < out.length; j++) rows.push({ id: out[j], pos: j, v: sortValue(planets[out[j]], key) })
            rows.sort(function (a, b) {   // stable; missing values always last
                if (a.v === null || b.v === null) {
                    if (a.v === null && b.v === null) return a.pos - b.pos
                    return a.v === null ? 1 : -1
                }
                if (a.v !== b.v) return asc ? a.v - b.v : b.v - a.v
                return a.pos - b.pos
            })
            out = rows.map(function (r) { return r.id })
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
        page = n; selectedRow = 0; detailOpen = false; sortStep = 0; rememberSelection(); wake()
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
        if (t === "s" || key === Qt.Key_S) { cycleSort(); return true }
        if (t === "g") { holoToggleRequested(); wake(); return true }
        if (t === "r") { refreshRequested(); wake(); return true }
        return false
    }
    Keys.onPressed: function (e) { if (handleKey(e.key, e.text)) e.accepted = true; else wake() }
    focus: true
    onOpenedChanged: if (opened) { page = 1; selectedRow = 0; detailOpen = false; sortStep = 0; searchActive = false; searchQuery = ""; rememberSelection(); forceActiveFocus() }
    Component.onCompleted: rememberSelection()

    Rectangle { anchors.fill: parent; color: root.background }

    // ------------------------------------------------------------ header (title + count, status on its own line)
    Column {
        id: header
        opacity: root.holoContentOpacity
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
        anchors.margins: root.sideMargin
        spacing: 1
        Item {
            width: parent.width; height: 24
            Text {
                textFormat: Text.PlainText
                id: title
                text: "EXOPLANET RADAR"; color: root.ink; font.family: root.fontFamily; font.pixelSize: 16; font.bold: true
                anchors.verticalCenter: parent.verticalCenter
            }
            Rectangle {  // HOLO pill button (Asteroid Radar look): always visible; dim outline when off, glowing when on
                id: holoPill
                visible: true
                objectName: "holoPill"
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                width: holoPillText.implicitWidth + 12; height: holoPillText.implicitHeight + 4
                radius: height / 2
                color: root.holo ? Qt.rgba(root.holoGlow.r, root.holoGlow.g, root.holoGlow.b, 0.15) : "transparent"
                border.width: 1
                border.color: root.holo ? Qt.rgba(root.holoGlow.r, root.holoGlow.g, root.holoGlow.b, 0.7)
                            : Qt.rgba(root.fg.r, root.fg.g, root.fg.b, holoPillMouse.containsMouse ? 0.5 : 0.3)
                MouseArea {
                    id: holoPillMouse
                    anchors.fill: parent
                    anchors.margins: -4
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: { root.holoToggleRequested(); root.wake() }
                }
                Text {
                    id: holoPillText
                    anchors.centerIn: parent
                    textFormat: Text.PlainText
                    text: "HOLO"
                    color: root.holo ? (root.lightBackground ? root.holoInk : root.holoAccent) : root.fg
                    opacity: root.holo ? 1 : 0.6
                    font.family: root.fontFamily; font.pixelSize: 10; font.bold: true
                }
            }
            Text {
                textFormat: Text.PlainText
                anchors.right: holoPill.left; anchors.rightMargin: 8
                anchors.verticalCenter: parent.verticalCenter
                text: F.fmtInt(root.planets.length) + " confirmed"
                color: root.ink; opacity: 0.55; font.family: root.fontFamily; font.pixelSize: 12
            }
        }
        Text {
            textFormat: Text.PlainText
            width: parent.width; elide: Text.ElideRight
            text: root.statusText !== "" ? root.statusText : root.fallbackStatus
            color: root.ink; opacity: root.lightBackground ? 0.8 : 0.7; font.family: root.fontFamily; font.pixelSize: 12
        }
    }

    // ------------------------------------------------------------ orbit map
    // ------------------------------------------------------------ hero band: orbit map + selected-planet scorecard
    // wide (>= 660 px, default 760): map on the left (~275x240), scorecard on the right, one ~245 px band.
    // narrow (< 660 px): stacked, map above the scorecard.
    readonly property bool wide: root.width >= 660
    // narrow panels use 8 px side margins so the 6-column table keeps planet >= 100 px and a clear gap after "star system"
    readonly property int sideMargin: root.wide ? 12 : 8
    Item {
        id: hero
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: header.bottom; anchors.topMargin: 4
        anchors.leftMargin: root.sideMargin; anchors.rightMargin: root.sideMargin
        height: root.wide ? 245 : map.height + 6 + strip.implicitHeight
        OrbitMap {
            id: map
            opacity: root.holoContentOpacity
        anchors.left: parent.left
        y: root.wide ? Math.round((parent.height - height) / 2) : 0
        width: root.wide ? 275 : parent.width
        height: root.wide ? 240 : Math.round(Math.min(root.width * 0.62, root.height * 0.36))
            planet: root.selectedPlanet
            siblings: root.selectedSiblings
            opened: root.opened
            fg: root.fg; accent: root.accent; background: root.background; holo: root.holo; fontFamily: root.fontFamily
        }
        MouseArea { anchors.fill: map; onPressed: function (m) { root.wake(); m.accepted = false } }

        // ------------------------------------------------------------ scorecard strip (sized by its content)
        Column {
            id: strip
            opacity: root.holoContentOpacity
        x: root.wide ? map.width + 16 : 0
        y: root.wide ? Math.max(0, Math.round((parent.height - implicitHeight) / 2)) : map.height + 6
        width: root.wide ? parent.width - map.width - 16 : parent.width
            spacing: 3
            readonly property var checks: F.scorecard(root.selectedPlanet)
            Item {
                id: stripHead
                width: parent.width
                height: 24
                readonly property int gap: 8
                readonly property bool showNew: root.showNewBadges && !!root.selectedPlanet && !!root.selectedPlanet.new
                // v1.4.1: keep ~200 px for the host name + distance (150 px left the host ~60 px, a stub like "OGL…25L"), so a long planet title elides instead of the host
                readonly property real hostReserve: 200
                TextMetrics {   // natural host width, so a short host never takes room from the planet title
                    id: hostMetrics
                    font.family: root.fontFamily; font.pixelSize: 13
                    text: root.selectedPlanet && root.selectedPlanet.hostname ? String(root.selectedPlanet.hostname) : ""
                }
                // reserve what the host + distance actually need, capped at ~200 px
                readonly property real hostWant: Math.min(hostReserve, hostMetrics.width + distMetrics.width + 4 + stripHead.gap)
                Text {
                    id: headName
                    textFormat: Text.PlainText
                    anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                    text: root.selectedPlanet ? root.selectedPlanet.pl_name : "no matches"
                    width: Math.min(implicitWidth, Math.max(40, stripHead.width - headBadge.width - stripHead.gap
                           - (stripHead.showNew ? headNew.width + stripHead.gap : 0) - stripHead.hostWant))
                    elide: Text.ElideMiddle
                    color: root.ink; font.family: root.fontFamily; font.pixelSize: 15; font.bold: true
                }
                Rectangle {  // verdict pill: Goldilocks: YES / MAYBE / NO / ?
                    id: headBadge
                    readonly property string verdict: root.selectedPlanet ? String(root.selectedPlanet.goldilocks || "?") : "?"
                    visible: !!root.selectedPlanet
                    anchors.left: headName.right; anchors.leftMargin: stripHead.gap
                    anchors.verticalCenter: parent.verticalCenter
                    width: headBadgeText.implicitWidth + 12; height: headBadgeText.implicitHeight + 3
                    radius: height / 2
                    color: verdict === "YES" ? root.alphaInk(0.16) : "transparent"
                    border.width: 1
                    border.color: root.alphaInk(verdict === "YES" || verdict === "MAYBE" ? 0.8 : 0.4)
                    Text {
                        id: headBadgeText
                        anchors.centerIn: parent
                        textFormat: Text.PlainText
                        text: F.verdictText(root.selectedPlanet)
                        color: root.ink; opacity: headBadge.verdict === "YES" ? 1 : 0.85
                        font.family: root.fontFamily; font.pixelSize: 12; font.bold: true
                    }
                }
                Text {
                    id: headNew
                    visible: stripHead.showNew
                    anchors.left: headBadge.right; anchors.leftMargin: stripHead.gap
                    anchors.verticalCenter: parent.verticalCenter
                    textFormat: Text.PlainText
                    text: "NEW"; color: root.ink; font.family: root.fontFamily; font.pixelSize: 9
                }
                // host name and distance are separate items so a long host name can never eat distance digits
                // room left for the host, measured without reading headHost.width (visible depending on its own
                // width, while the distance text depends on visible, made a binding loop)
                TextMetrics {
                    id: distMetrics
                    font.family: root.fontFamily; font.pixelSize: 13
                    text: !root.selectedPlanet ? "" : ((F.isNull(root.selectedPlanet.distLy) ? "" : "\u00b7 ") + F.fmtLy(root.selectedPlanet.distLy))
                }
                readonly property real hostLeft: (stripHead.showNew ? headNew.x + headNew.width : headBadge.x + headBadge.width) + stripHead.gap
                readonly property real hostRoom: stripHead.width - distMetrics.width - 4 - hostLeft
                Text {
                    id: headDist
                    objectName: "headDist"
                    textFormat: Text.PlainText
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    visible: !!root.selectedPlanet
                    // separator only when a host name is shown before it, and only when the distance is known
                    text: !root.selectedPlanet ? "" : ((headHost.visible && !F.isNull(root.selectedPlanet.distLy) ? "\u00b7 " : "") + F.fmtLy(root.selectedPlanet.distLy))
                    elide: Text.ElideNone   // the light-year distance is always shown in full
                    color: root.ink; opacity: 0.65; font.family: root.fontFamily; font.pixelSize: 13
                }
                Text {
                    id: headHost
                    objectName: "headHost"
                    textFormat: Text.PlainText
                    anchors.left: stripHead.showNew ? headNew.right : headBadge.right; anchors.leftMargin: stripHead.gap
                    anchors.right: headDist.left; anchors.rightMargin: 4
                    anchors.verticalCenter: parent.verticalCenter
                    horizontalAlignment: Text.AlignRight
                    // hidden when under 48 px would be left for it: never a 3-4 character stub like "OG…5L"
                    visible: !!root.selectedPlanet && !!root.selectedPlanet.hostname && stripHead.hostRoom >= 48
                    text: root.selectedPlanet && root.selectedPlanet.hostname ? String(root.selectedPlanet.hostname) : ""
                    elide: Text.ElideMiddle
                    color: root.ink; opacity: 0.65; font.family: root.fontFamily; font.pixelSize: 13
                }
            }
            Text {  // v1.4.0 one-line physical summary: size, year, mass, star type
                id: compareLine
                objectName: "compareLine"
                width: parent.width
                visible: !!root.selectedPlanet
                textFormat: Text.PlainText
                text: F.earthCompareLine(root.selectedPlanet)
                elide: Text.ElideRight
                color: root.ink; opacity: 0.8; font.family: root.fontFamily; font.pixelSize: 11
            }
            Repeater {
                model: strip.checks
                delegate: Item {
                    id: checkRow
                    required property var modelData
                    width: strip.width
                    readonly property string kind: modelData.kind
                    readonly property bool kelvinInline: modelData.label === "Temp" && modelData.metric !== ""
                    readonly property string metricStr: kelvinInline ? (modelData.est !== "" ? modelData.est : "")
                                                        : (modelData.est !== "" ? modelData.est + " " : "") + modelData.metric
                    // Temp: "1,471 °C (1,744 K) · scorching" instead of Kelvin alone on the right
                    readonly property string takeaway: {
                        var t = modelData.text
                        if (!kelvinInline) return t
                        var i = t.indexOf(" \u00b7 ")
                        return i < 0 ? t + " " + modelData.metric : t.slice(0, i) + " " + modelData.metric + t.slice(i)
                    }
                    readonly property bool barBelow: root.wide
                    readonly property real barW: 54 + 2 * (barHotLabel.implicitWidth + 3)
                    readonly property real textX: barBelow ? 78 + 6 + 62 + 8 : 78 + 6 + 62 + 6 + barW + 8
                    // one line when the takeaway and its metric both fit; otherwise the metric drops to a second line
                    readonly property bool oneLine: !barBelow && textX + takeawayText.implicitWidth + (metricStr !== "" ? metricText.implicitWidth + 12 : 0) <= width
                    height: oneLine ? 26 : 42
                    Text { textFormat: Text.PlainText; width: 78; text: checkRow.modelData.label; color: root.ink; opacity: 0.6
                           font.family: root.fontFamily; font.pixelSize: 13
                           y: (checkRow.oneLine ? checkRow.height : 26) / 2 - height / 2 }
                    Rectangle {
                        id: pill
                        x: 84
                        width: 62; height: 19; radius: 3
                        y: (checkRow.oneLine ? checkRow.height : 26) / 2 - height / 2
                        color: checkRow.kind === "yes" ? root.alphaInk(0.18) : checkRow.kind === "part" ? root.alphaInk(0.09) : "transparent"
                        border.width: 1
                        border.color: root.alphaInk(checkRow.kind === "yes" ? 0.85 : checkRow.kind === "part" ? 0.6 : checkRow.kind === "no" ? 0.35 : 0.25)
                        Text {
                            anchors.centerIn: parent
                            textFormat: Text.PlainText
                            text: checkRow.modelData.pill
                            color: root.ink; opacity: checkRow.kind === "no" ? 0.75 : 0.95
                            font.family: root.fontFamily; font.pixelSize: 11; font.bold: true
                        }
                    }
                    Item {  // 3-segment position bar HOT | ZONE | COLD (water zone row only; spacer keeps columns aligned)
                        x: checkRow.barBelow ? 84 : 152
                        y: checkRow.barBelow ? 24 : 0
                        width: 54 + 2 * (barHotLabel.implicitWidth + 3); height: checkRow.barBelow ? 16 : 26
                        readonly property bool isZone: checkRow.modelData.label === "Water zone"
                        Text {  // tiny end labels so a beginner can tell which end is hot
                            id: barHotLabel
                            visible: parent.isZone
                            anchors.left: parent.left; anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.PlainText; text: "hot"
                            color: root.ink; opacity: 0.6; font.family: root.fontFamily; font.pixelSize: 9
                        }
                        Text {
                            id: barColdLabel
                            visible: parent.isZone
                            anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                            textFormat: Text.PlainText; text: "cold"
                            color: root.ink; opacity: 0.6; font.family: root.fontFamily; font.pixelSize: 9
                        }
                        Row {
                            id: barSegs
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.verticalCenter: parent.verticalCenter
                            visible: parent.isZone
                            spacing: 2
                            Repeater {
                                model: ["HOT", "ZONE", "COLD"]
                                delegate: Rectangle {
                                    required property int index
                                    width: 16; height: index === 1 ? 8 : 6; radius: 1
                                    anchors.verticalCenter: parent ? parent.verticalCenter : undefined
                                    color: root.alphaInk(index === 1 ? 0.32 : 0.12)
                                }
                            }
                        }
                        Rectangle {
                            visible: parent.isZone && checkRow.modelData.pos >= 0
                            width: 6; height: 6; radius: 3
                            color: root.ink
                            y: (parent.height - height) / 2
                            x: barSegs.x + Math.max(0, Math.min(52 - width, checkRow.modelData.pos * 52 - 3))
                        }
                    }
                    Text {
                        id: takeawayText
                        textFormat: Text.PlainText
                        text: checkRow.takeaway
                        color: root.ink; opacity: 0.9; font.family: root.fontFamily; font.pixelSize: 13
                        x: checkRow.textX
                        y: (checkRow.oneLine ? checkRow.height : 26) / 2 - height / 2
                        elide: Text.ElideRight
                        width: Math.min(implicitWidth, Math.max(0, checkRow.width - x - (checkRow.oneLine && checkRow.metricStr !== "" ? metricText.implicitWidth + 12 : 0)))
                    }
                    Text {
                        id: metricText
                        x: checkRow.width - width
                        y: checkRow.oneLine ? checkRow.height / 2 - height / 2 : 26 + (16 - height) / 2
                        textFormat: Text.PlainText
                        text: checkRow.metricStr
                        color: root.ink; opacity: 0.55; font.family: root.fontFamily; font.pixelSize: 12
                    }
                }
            }
            Text {
                width: parent.width
                textFormat: Text.PlainText
                text: F.CAVEAT; wrapMode: Text.WordWrap
                color: root.ink; opacity: 0.45; font.family: root.fontFamily; font.pixelSize: 11
            }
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
        opacity: root.holoContentOpacity
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: hero.bottom
        anchors.leftMargin: root.sideMargin; anchors.rightMargin: root.sideMargin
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
        opacity: root.holoContentOpacity
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: whatsNew.bottom; anchors.topMargin: 6
        anchors.leftMargin: root.sideMargin; anchors.rightMargin: root.sideMargin
        height: 28; spacing: 8
        Repeater {
            model: 3
            delegate: Rectangle {
                id: tab
                required property int index
                readonly property bool on: root.page === index + 1
                width: tabText.implicitWidth + 24; height: 28; radius: 3
                color: tab.on ? root.alpha(0.12) : "transparent"
                border.width: 1; border.color: root.alpha(on ? 0.6 : 0.18)
                Text {
                    textFormat: Text.PlainText
                    id: tabText
                    anchors.centerIn: parent
                    text: (tab.index + 1) + " " + root.pageNames[tab.index]
                    color: root.ink; opacity: tab.on ? 1 : 0.55; font.family: root.fontFamily; font.pixelSize: 12
                }
                MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: { root.setPage(tab.index + 1); root.forceActiveFocus() } }
            }
        }
    }

    Text {  // active sort, right end of the tab row, only while non-default
        objectName: "sortIndicator"
        anchors.right: tabs.right; anchors.verticalCenter: tabs.verticalCenter
        opacity: root.holoContentOpacity * 0.85
        visible: root.sortStep !== 0
        textFormat: Text.PlainText
        text: root.sortLabel
        color: root.ink; font.family: root.fontFamily; font.pixelSize: 12
    }

    // ------------------------------------------------------------ inline search bar (only while "/" search is active)
    Item {
        id: searchBar
        opacity: root.holoContentOpacity
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: tabs.bottom
        anchors.leftMargin: root.sideMargin; anchors.rightMargin: root.sideMargin
        height: root.searchActive ? 26 : 0
        visible: root.searchActive
        Rectangle { anchors.fill: parent; anchors.topMargin: 2; radius: 3; color: "transparent"; border.width: 1; border.color: root.alpha(0.45) }
        Text {
            id: searchText
            anchors.left: parent.left; anchors.leftMargin: 6; anchors.verticalCenter: parent.verticalCenter; anchors.verticalCenterOffset: 1
            width: Math.min(implicitWidth, parent.width * 0.6)
            textFormat: Text.PlainText
            text: "/ " + root.searchQuery + "\u258f"
            elide: Text.ElideLeft
            color: root.ink; font.family: root.fontFamily; font.pixelSize: 12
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
    // ------------------------------------------------------------ column header (v1.3.0: 7 columns on every page)
    // Short columns get fixed pixel room sized for 13 px monospace (headers 12 px); the planet and
    // star-system columns share the rest (54 / 46), so long catalogue names elide there, never the values.
    // v1.4.0 columns: size, year, mass / sunlight replace the repeating water zone / surface / goldilocks pills.
    // Value columns get fixed pixel room sized for the longest value in the whole catalog at 13 px monospace
    // plus the cell gap (10 px wide, 8 px narrow); planet and star system share the rest.
    readonly property var columns: {
        var lw = Math.max(1, list.width - 2)
        var wide = root.wide
        var dist = wide ? 88 : 79
        var size = wide ? 70 : 63, year = wide ? 104 : 102
        var mass = wide ? 82 : 79, sun = wide ? 82 : 79, temp = wide ? 82 : 74, pub = 86
        var mid, last
        if (page === 1)      { mid = [["size", size], ["year", year], ["mass", mass]]; last = ["published", pub] }
        else if (page === 2) { mid = [["size", size], ["year", year], ["sunlight", sun]]; last = ["temp", temp] }
        else                 { mid = [["size", size], ["year", year], ["mass", mass]]; last = ["temp", temp] }
        var px
        if (!wide) {
            // narrow: drop the 7th column (published / temp); planet gets >= 100 px, star system takes the rest
            var restN = Math.max(60, lw - dist - mid[0][1] - mid[1][1] - mid[2][1])
            // planet >= 100 px at 528 and >= 128 px from 560; star system keeps >= 87 px so its header keeps a clear gap before "distance"
            var planetMin = root.width >= 560 ? 128 : 100
            var planetN = Math.max(Math.min(planetMin, restN - 40), Math.min(Math.round(restN * 0.55), restN - 87))
            px = [["planet", planetN], ["star system", restN - planetN], ["distance", dist]].concat(mid)
        } else {
            var fixed = dist + mid[0][1] + mid[1][1] + mid[2][1] + last[1]
            var rest = Math.max(60, lw - fixed)
            var planet = Math.round(rest * 0.54), star = rest - planet
            px = [["planet", planet], ["star system", star], ["distance", dist]].concat(mid, [last])
        }
        var tot = 0
        for (var i = 0; i < px.length; i++) tot += px[i][1]
        return px.map(function (c) { return [c[0], c[1] / tot] })
    }
    Item {
        id: colHead
        opacity: root.holoContentOpacity
        anchors.left: parent.left; anchors.right: parent.right; anchors.top: searchBar.bottom; anchors.topMargin: 6
        anchors.leftMargin: root.sideMargin; anchors.rightMargin: root.sideMargin
        height: 22
        Row {
            anchors.fill: parent
            Repeater {
                model: root.columns
                delegate: Text {
                    required property var modelData
                    textFormat: Text.PlainText
                    width: colHead.width * modelData[1]
                    height: colHead.height
                    verticalAlignment: Text.AlignVCenter
                    text: modelData[0]; color: root.ink; opacity: 0.45
                    font.family: root.fontFamily; font.pixelSize: 12
                    elide: Text.ElideRight
                }
            }
        }
    }

    // one list cell; ci is its column (0..6)
    component Cell: Item {
        id: cell
        required property var r   // the list row this cell belongs to
        required property int ci
        visible: cell.ci < root.columns.length   // 7th cell hidden in the narrow 6-column layout
        width: (list.width - 2) * (root.columns[cell.ci] ? root.columns[cell.ci][1] : 0)
        height: list.rowH
        Text {
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - (root.wide ? 10 : 8)   // breathing room before the next column
            textFormat: Text.PlainText
            text: cell.r.cells[cell.ci] !== undefined ? cell.r.cells[cell.ci] : ""
            color: root.ink
            opacity: cell.r.sel ? 1 : (cell.ci >= 3 && text === "YES") ? 1 : 0.78
            font.family: root.fontFamily; font.pixelSize: 13
            font.bold: (cell.r.sel && cell.ci === 0) || (cell.ci >= 3 && text === "YES") ? true : false
            // planet names elide in the middle so the trailing letter (b, c, d ...) stays visible
            elide: cell.ci === 0 ? Text.ElideMiddle : Text.ElideRight
        }
        Text {  // NEW tag after the planet name on page 1
            visible: cell.ci === 0 && root.page === 1 && root.showNewBadges && !!cell.r.p && !!cell.r.p.new
            anchors.right: parent.right; anchors.rightMargin: 6; anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: "NEW"; color: root.ink; font.pixelSize: 9; font.family: root.fontFamily
        }
    }

    // ------------------------------------------------------------ rows
    ListView {
        id: list
        opacity: root.holoContentOpacity
        anchors.left: parent.left; anchors.right: parent.right; anchors.leftMargin: root.sideMargin; anchors.rightMargin: root.sideMargin
        anchors.top: colHead.bottom
        readonly property real availH: Math.max(0, footerCol.y - 4 - (colHead.y + colHead.height))
        height: Math.floor(availH / rowH) * rowH   // whole rows only, never a sliced row at the bottom
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        model: root.pageOrder
        readonly property real rowH: 28
        readonly property int visibleRows: Math.floor(height / rowH)   // harness: whole rows on screen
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
                if (!p) return ["", "", "", "", "", "", ""]
                var head = [p.pl_name, p.hostname, F.fmtLy(p.distLy), F.colSize(p), F.colYear(p)]
                var sixth = root.page === 2 ? F.colSunlight(p) : F.colMass(p)
                if (!root.wide) return head.concat([sixth, ""])
                var seventh = root.page === 1 ? F.fmtPubdate(p.disc_pubdate) : F.tableTemp(p)
                return head.concat([sixth, seventh])
            }
            Row {
                id: cellRow
                anchors.fill: parent; anchors.leftMargin: 2
                // Seven fixed cells instead of a Repeater: created once per row, no per-scroll object churn.
                Cell { ci: 0; r: row }
                Cell { ci: 1; r: row }
                Cell { ci: 2; r: row }
                Cell { ci: 3; r: row }
                Cell { ci: 4; r: row }
                Cell { ci: 5; r: row }
                Cell { ci: 6; r: row }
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
        // details, the search bar and the "What's new" strip all shrink the list: keep the selected row in view
        onHeightChanged: follow()
        Connections { target: root; function onSelectedRowChanged() { list.follow() } function onPageChanged() { list.positionViewAtBeginning() }
            function onDetailOpenChanged() { list.follow() } }
    }

    // ------------------------------------------------------------ footer: details / counts / hints
    Rectangle {  // opaque backdrop: rows never show through the details / footer
        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
        y: footerCol.y - 4; height: parent.height - y
        color: root.background; opacity: 1
    }
    Column {
        id: footerCol
        opacity: root.holoContentOpacity
        anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
        anchors.leftMargin: root.sideMargin; anchors.rightMargin: root.sideMargin; anchors.bottomMargin: 4
        spacing: 0   // v1.4.1: tighter footer so the symbol key does not cost a planet row at 760x900
        Text {
            textFormat: Text.PlainText
            visible: root.detailOpen && !!root.selectedPlanet
            width: parent.width
            wrapMode: Text.WordWrap
            text: {
                var p = root.selectedPlanet
                if (!p) return ""
                return "mass " + F.massLong(p) + " (" + F.massProvenanceText(p) + ")" + " \u00b7 year length " + F.colYear(p)
                     + " \u00b7 size " + F.sizeLong(p) + " \u00b7 star " + F.starTypeDetail(p)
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
            color: root.ink; opacity: root.lightBackground ? 0.75 : 0.65; font.family: root.fontFamily; font.pixelSize: 10
        }
        Text {  // v1.4.1 one-line symbol key, shown on every tab (the scorecard shows mass prefixes on Page 2 too)
            id: symbolKey
            objectName: "symbolKey"
            width: parent.width
            textFormat: Text.PlainText
            text: "\u00d7 E Earth \u00b7 \u00d7 J Jupiter \u00b7 \u2265 min mass \u00b7 ~ est. mass"
            elide: Text.ElideNone
            color: root.ink; opacity: root.lightBackground ? 0.72 : 0.58; font.family: root.fontFamily; font.pixelSize: 10
        }
        Item {
            width: parent.width; height: 14
            Text {
                id: rowPos
                anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                text: root.rowPosition
                color: root.ink; opacity: root.lightBackground ? 0.8 : 0.7; font.family: root.fontFamily; font.pixelSize: 10
            }
            Text {
                anchors.left: parent.left; anchors.right: rowPos.left; anchors.rightMargin: 8; anchors.verticalCenter: parent.verticalCenter
                textFormat: Text.PlainText
                elide: Text.ElideRight
                text: (root.searchActive ? ["\u2191\u2193 select", "enter details", "esc clear search"]
                                         : (root.wide ? ["\u2191\u2193/jk select", "enter/2\u00d7click info", "/ search", "1-3 page", "s sort", "g holo", "r refresh"]
                                                      // 528 px is too narrow for "enter/2×click info" (469 px vs 450 px free): drop "info" there
                                                      : ["\u2191\u2193/jk", root.width >= 544 ? "enter/2\u00d7click info" : "enter/2\u00d7click", "/ search", "1-3 page", "s sort", "g holo", "r refresh"])).join(" \u00b7 ")
                color: root.ink; opacity: root.lightBackground ? 0.75 : 0.62; font.family: root.fontFamily; font.pixelSize: 10
            }
        }
    }

    // ------------------------------------------------------------ holo FX (Asteroid Radar recipe): scanlines, shine sweep, flicker
    readonly property bool holoFxActive: opened && holo
    property real holoFlicker: 1
    readonly property real holoContentOpacity: holo ? 0.88 * holoFlicker : 1
    readonly property bool holoFxTimerRunning: holoFxTimer.running
    readonly property bool holoSweepRunning: holoSweepAnim.running
    function triggerHoloSweep() { if (!holoFxActive) return; holoSweepAnim.restart() }
    function triggerHoloFlicker() { if (!holoFxActive) return; holoFlickerAnim.restart() }
    onHoloFxActiveChanged: {
        if (holoFxActive) { holoFxTimer.interval = 3000; holoFxTimer.restart() }
        else { holoFxTimer.stop(); holoSweepAnim.stop(); holoFlickerAnim.stop(); holoFlicker = 1 }
    }
    Timer {
        id: holoFxTimer
        objectName: "holoFxTimer"
        interval: 3000
        repeat: true
        running: false
        onTriggered: {
            interval = 4000 + Math.random() * 5000
            if (Math.random() < 0.35) root.triggerHoloFlicker(); else root.triggerHoloSweep()
        }
    }
    SequentialAnimation {
        id: holoFlickerAnim
        NumberAnimation { target: root; property: "holoFlicker"; to: 0.45; duration: 40 }
        NumberAnimation { target: root; property: "holoFlicker"; to: 0.95; duration: 60 }
        NumberAnimation { target: root; property: "holoFlicker"; to: 0.65; duration: 40 }
        NumberAnimation { target: root; property: "holoFlicker"; to: 1; duration: 120 }
    }
    Canvas {  // horizontal scanlines over the whole view; painted once per resize; mouse passes through
        id: holoScanlines
        objectName: "holoScanlines"
        anchors.fill: parent
        visible: root.holo
        z: 50
        onWidthChanged: requestPaint()
        onHeightChanged: requestPaint()
        onVisibleChanged: if (visible) requestPaint()
        Connections { target: root; function onLightBackgroundChanged() { holoScanlines.requestPaint() } }
        onPaint: {
            var ctx = getContext("2d")
            ctx.reset()
            ctx.fillStyle = root.lightBackground ? "rgba(10, 111, 138, 0.06)" : "rgba(0, 0, 0, 0.22)"
            for (var y = 0; y < height; y += 3) ctx.fillRect(0, y, width, 1)
        }
    }
    Rectangle {  // occasional sweeping shine beam
        id: holoSweep
        objectName: "holoSweep"
        x: 0; width: parent.width; height: 90
        y: -height
        z: 51
        visible: holoSweepAnim.running
        gradient: Gradient {
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: 0.5; color: Qt.rgba(root.holoGlow.r, root.holoGlow.g, root.holoGlow.b, root.lightBackground ? 0.07 : 0.13) }
            GradientStop { position: 0.56; color: root.lightBackground ? Qt.rgba(root.holoGlow.r, root.holoGlow.g, root.holoGlow.b, 0.06) : Qt.rgba(1, 1, 1, 0.12) }
            GradientStop { position: 1.0; color: "transparent" }
        }
        NumberAnimation {
            id: holoSweepAnim
            target: holoSweep
            property: "y"
            from: -holoSweep.height
            to: root.height
            duration: 1500
            easing.type: Easing.InOutSine
        }
    }
}
