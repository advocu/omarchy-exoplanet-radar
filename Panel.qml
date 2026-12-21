// Exoplanet Radar bar-widget entry point.
// Structure mirrors Solar Scope 1.1.0 & Black Hole Scope (qs.Ui Panel root +
// Local.BarWidget + KeyboardPanel + PanelKeyCatcher + FileView + Process + IpcHandler).
// Colours come strictly from Omarchy theme tokens (bar.foreground -> Commons.Color.foreground).
// UNTESTED against a live Omarchy shell (not available on the build box).
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "." as Local
import "Formatters.js" as F
import "exoplanets-data-1.js" as S1
import "exoplanets-data-2.js" as S2
import "exoplanets-data-3.js" as S3
import "exoplanets-data-4.js" as S4

Panel {
    id: root
    moduleName: "exoplanetradar"
    ipcTarget: "exoplanetradar"
    manageIpc: false

    implicitWidth: button.implicitWidth
    implicitHeight: button.implicitHeight

    // Bar slot click contract (Omarchy Bar.qml): left toggles, middle forces refresh.
    function triggerPress(b) {
        if (b === Qt.MiddleButton) root.manualRefresh()
        else if (b === Qt.LeftButton) root.toggle()
    }

    readonly property color foreground: bar ? bar.foreground : Commons.Color.foreground
    readonly property color background: Commons.Color.background
    readonly property color accent: Commons.Color.accent || "#7fd4d4"
    readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

    // ---- settings (manifest barWidget.defaults / schema)
    function _bool(v, fallback) {
        if (v === true || v === false) return v
        var s = String(v).trim().toLowerCase()
        if (["true", "1", "on", "yes"].indexOf(s) >= 0) return true
        if (["false", "0", "off", "no"].indexOf(s) >= 0) return false
        return fallback
    }
    function _int(v, fallback, lo, hi) {
        var n = parseInt(v, 10)
        if (!isFinite(n)) return fallback
        return Math.max(lo, Math.min(hi, n))
    }

    readonly property int refreshHours: _int(setting("refreshHours", 24), 24, 1, 168)
    readonly property bool showNewBadges: _bool(setting("showNewBadges", true), true)
    readonly property bool settingHolo: _bool(setting("hologram", false), false)

    property bool holo: settingHolo
    onSettingHoloChanged: holo = settingHolo

    function persistSettings(values) {
        var entry = { id: root.moduleName }
        for (var existing in root.settings) if (existing !== "id") entry[existing] = root.settings[existing]
        for (var key in values) {
            if (values[key] === undefined) delete entry[key]
            else entry[key] = values[key]
        }
        root.settings = entry
        if (root.bar && root.bar.shell && typeof root.bar.shell.updateEntryInline === "function")
            root.bar.shell.updateEntryInline(root.moduleName, entry)
    }
    function setHolo(on) {
        var b = !!on
        if (b === root.holo) return
        root.holo = b
        root.persistSettings({ hologram: b })
    }

    // ---- cache paths & data models (fresh cache -> older valid cache -> bundled snapshot)
    readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/omarchy/exoplanet-radar"
    readonly property string pluginDir: Qt.resolvedUrl(".").toString().replace("file://", "")

    property var snapshotModel: null
    property var cachedModel: null
    property real cacheFetchedMs: NaN
    property string cacheFetchedIso: ""
    property string statusResult: ""      // "updated" | "skipped" | "error" | "snapshot" | ""
    property string statusError: ""
    property string refreshLine: ""       // last stdout line from update_catalog.py
    property string lastOpenedFetchedAt: ""
    property real now: Date.now()
    property real _lastAutoTryMs: 0
    property real _lastManualMs: 0

    readonly property var activeCatalog: cachedModel ? cachedModel : snapshotModel
    readonly property int planetCount: {
        var c = root.activeCatalog
        if (!c) return 0
        if (c.meta && c.meta.counts && typeof c.meta.counts.kept === "number") return c.meta.counts.kept
        return c.planets ? c.planets.length : 0
    }
    readonly property int cachedNewCount: {
        var c = root.cachedModel
        if (!c || !c.meta || !c.meta.counts) return 0
        return typeof c.meta.counts.newCount === "number" ? c.meta.counts.newCount : 0
    }
    readonly property int barNewCount: (root.showNewBadges && root.cachedNewCount > 0 && root.cacheFetchedIso !== "" && root.cacheFetchedIso !== root.lastOpenedFetchedAt)
        ? root.cachedNewCount : 0

    function _formatAge(ms) {
        if (!isFinite(ms) || ms < 0) return "0 m"
        var mins = Math.floor(ms / 60000)
        if (mins < 1) return "just now"
        if (mins < 60) return mins + " m"
        var hrs = Math.floor(mins / 60)
        if (hrs < 48) return hrs + " h"
        var days = Math.floor(hrs / 24)
        return days + " d"
    }

    readonly property string statusText: {
        if (refreshProc.running) {
            if (root.cachedModel && isFinite(root.cacheFetchedMs)) {
                var a0 = root._formatAge(root.now - root.cacheFetchedMs)
                return "NASA Exoplanet Archive · refreshing (cached " + (a0 === "just now" ? "just now" : a0 + " ago") + ")"
            }
            return "NASA Exoplanet Archive · refreshing…"
        }
        if (root.cachedModel && isFinite(root.cacheFetchedMs)) {
            var age = root._formatAge(root.now - root.cacheFetchedMs)
            var agePhrase = age === "just now" ? "just now" : (age + " ago")
            if (root.statusResult === "error" || root.statusError !== "") {
                return "cached " + agePhrase + " (offline)"
            }
            return "NASA Exoplanet Archive · updated " + agePhrase
        }
        if (root.snapshotModel && root.snapshotModel.meta && root.snapshotModel.meta.snapshotDate) {
            return "snapshot " + F.fmtDate(root.snapshotModel.meta.snapshotDate)
        }
        return "snapshot"
    }

    // Strict schema check before accepting cached catalog.json; invalid cache is ignored.
    function _validateCatalogRaw(raw) {
        if (!raw || typeof raw !== "object") return false
        if (raw.schemaVersion !== 1) return false
        if (!Array.isArray(raw.planets) || raw.planets.length < 6000) return false
        if (typeof raw.fetchedAt !== "string" || !isFinite(Date.parse(raw.fetchedAt))) return false
        if (!raw.counts || typeof raw.counts.kept !== "number" || raw.counts.kept < 6000) return false
        var first = raw.planets[0], last = raw.planets[raw.planets.length - 1]
        if (!first || typeof first.pl_name !== "string" || first.pl_name.length === 0) return false
        if (!last || typeof last.pl_name !== "string" || last.pl_name.length === 0) return false
        return true
    }

    function _loadCacheText(txt) {
        if (!txt || txt.trim().length === 0) { root.cachedModel = null; root.cacheFetchedMs = NaN; root.cacheFetchedIso = ""; return }
        var raw = null
        try { raw = JSON.parse(txt) } catch (e) { raw = null }
        if (!root._validateCatalogRaw(raw)) {
            console.warn("exoplanetradar: ignoring invalid cached catalog.json; falling back to snapshot")
            root.cachedModel = null
            root.cacheFetchedMs = NaN
            root.cacheFetchedIso = ""
            return
        }
        try {
            var model = F.fromCatalog(raw)
            root.cachedModel = model
            root.cacheFetchedMs = Date.parse(raw.fetchedAt)
            root.cacheFetchedIso = raw.fetchedAt
        } catch (e2) {
            console.warn("exoplanetradar: failed to build catalog model:", e2)
            root.cachedModel = null
            root.cacheFetchedMs = NaN
            root.cacheFetchedIso = ""
        }
    }

    function _loadStatusText(txt) {
        if (!txt || txt.trim().length === 0) return
        var d = null
        try { d = JSON.parse(txt) } catch (e) { return }
        if (!d || typeof d !== "object") return
        root.statusResult = typeof d.result === "string" ? d.result : ""
        root.statusError = d.ok === false ? String(d.error || "offline") : ""
    }

    Component.onCompleted: {
        try {
            root.snapshotModel = F.fromShards([S1, S2, S3, S4])
        } catch (e) {
            console.warn("exoplanetradar: failed to load bundled shards:", e)
        }
    }

    FileView {
        id: catalogFile
        path: root.cacheDir + "/catalog.json"
        blockLoading: false
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root._loadCacheText(text())
    }

    FileView {
        id: statusFile
        path: root.cacheDir + "/status.json"
        blockLoading: false
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: root._loadStatusText(text())
    }

    FileView {
        id: uiFile
        path: root.cacheDir + "/ui.json"
        atomicWrites: true
        printErrors: false
        onLoaded: {
            try {
                var d = JSON.parse(text())
                if (d && typeof d.lastOpenedFetchedAt === "string") root.lastOpenedFetchedAt = d.lastOpenedFetchedAt
            } catch (e) {}
        }
    }

    function _markOpenedSeen() {
        if (root.cacheFetchedIso !== "" && root.lastOpenedFetchedAt !== root.cacheFetchedIso) {
            root.lastOpenedFetchedAt = root.cacheFetchedIso
            uiFile.setText(JSON.stringify({ lastOpenedFetchedAt: root.lastOpenedFetchedAt }) + "\n")
        }
    }

    // ---- daily background refresh (non-blocking)
    function cacheNeedsRefresh() {
        if (!root.cachedModel || !isFinite(root.cacheFetchedMs)) return true
        return (Date.now() - root.cacheFetchedMs) >= root.refreshHours * 3600000
    }

    function runUpdate(force) {
        if (refreshProc.running) return false
        var args = ["python3", "update_catalog.py", "--cache-dir", root.cacheDir, "--max-age-hours", String(root.refreshHours)]
        if (force) args.push("--force")
        refreshProc.command = args
        refreshProc.running = true
        return true
    }

    function manualRefresh() {
        var t = Date.now()
        if (refreshProc.running) return false
        if (t - root._lastManualMs < 10000) return false
        root._lastManualMs = t
        return root.runUpdate(true)
    }

    Process {
        id: refreshProc
        running: false
        workingDirectory: root.pluginDir
        stdout: StdioCollector {
            onStreamFinished: {
                var line = text.trim().split("\n").pop() || ""
                root.refreshLine = line
                root.now = Date.now()
                if (line.indexOf("OK ") === 0) {
                    root.statusError = ""
                    catalogFile.reload()
                    statusFile.reload()
                } else {
                    root.statusResult = "error"
                    root.statusError = line || "refresh failed"
                    statusFile.reload()
                }
            }
        }
    }

    // Minute clock for status age label, only active while the panel is open.
    Timer {
        id: ageClock
        interval: 60000
        repeat: true
        running: root.opened
        onTriggered: root.now = Date.now()
    }

    onOpenedChanged: {
        if (opened) {
            root.now = Date.now()
            root._markOpenedSeen()
            if (root.cacheNeedsRefresh() && (root.now - root._lastAutoTryMs >= 300000)) {
                root._lastAutoTryMs = root.now
                root.runUpdate(false)
            }
        }
    }

    // ---- IPC
    function _ipcOn(s) { return ["true", "1", "on", "yes"].indexOf(String(s).trim().toLowerCase()) >= 0 }
    IpcHandler {
        target: root.ipcTarget
        function open(): void { root.open() }
        function close(): void { root.close() }
        function toggle(): void { root.toggle() }
        function setPage(n: string): string {
            body.setPage(parseInt(n, 10))
            return String(body.page)
        }
        function setHolo(on: string): string {
            root.setHolo(root._ipcOn(on))
            return root.holo ? "holo" : "plain"
        }
        function refresh(): string {
            return root.manualRefresh() ? "refresh started" : "refresh skipped"
        }
        function state(): string {
            return JSON.stringify({
                opened: root.opened,
                page: body.page,
                count: root.planetCount,
                newCount: root.barNewCount,
                holo: root.holo,
                statusText: root.statusText,
                source: root.cachedModel ? "cache" : "snapshot"
            })
        }
    }

    // ---- Bar pill
    Item {
        id: button
        anchors.fill: parent
        implicitWidth: Math.max(Style.bar.statusSlot, barContent.implicitWidth + 10)
        implicitHeight: Math.max(Style.bar.statusSlot, barContent.implicitHeight)

        Local.BarWidget {
            id: barContent
            anchors.centerIn: parent
            foreground: root.foreground
            size: 14
            count: root.planetCount
            newCount: root.barNewCount
            fontFamily: root.fontFamily
            onPressed: function(b) { root.triggerPress(b) }
        }
    }

    // ---- Popout panel
    KeyboardPanel {
        id: panel
        WlrLayershell.namespace: "io.github.advocu.exoplanet-radar"
        anchorItem: button
        owner: root
        bar: root.bar
        open: root.opened
        focusTarget: body
        contentWidth: panel.fittedContentWidth(Style.space(560))
        contentHeight: panel.fittedContentHeight(Style.space(560), Style.space(760))

        Item {
            id: panelContent
            anchors.fill: parent

            PanelKeyCatcher {
                id: keyCatcher
                anchors.fill: parent
                // Keep blocked so ScopeView.handleKey receives every key directly;
                // fallback handlers below mirror the same key map.
                blocked: true
                onCloseRequested: body.handleKey(Qt.Key_Escape, "")
                onMoveRequested: function(dx, dy) {
                    if (dy > 0) body.handleKey(Qt.Key_Down, "")
                    else if (dy < 0) body.handleKey(Qt.Key_Up, "")
                }
                onActivateRequested: function(modifiers) { body.handleKey(Qt.Key_Return, "") }
                onTextKey: function(t, modifiers) { body.handleKey(0, t) }

                Local.ScopeView {
                    id: body
                    anchors.fill: parent
                    catalog: root.activeCatalog
                    statusText: root.statusText
                    opened: root.opened
                    fg: root.foreground
                    background: root.background
                    accent: root.accent
                    fontFamily: root.fontFamily
                    holo: root.holo
                    showNewBadges: root.showNewBadges
                    onHoloToggleRequested: root.setHolo(!root.holo)
                    onRefreshRequested: root.manualRefresh()
                    onCloseRequested: root.close()
                }
            }
        }
    }
}
