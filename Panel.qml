// Exoplanet Radar bar-widget entry point.
// Structure mirrors Solar Scope 1.1.0 & Black Hole Scope (qs.Ui Panel root +
// Local.BarWidget + KeyboardPanel + PanelKeyCatcher + FileView + Process + IpcHandler).
// Colours come strictly from Omarchy theme tokens (bar.foreground -> Commons.Color.foreground).
import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io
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
    readonly property string fontFamily: bar ? bar.fontFamily : Commons.Style.font.family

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
    // v1.2.0: hologram defaults ON when the entry has no "hologram" key; an explicit false is kept.
    readonly property bool settingHolo: _bool(setting("hologram", true), true)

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
    readonly property string pluginDir: decodeURIComponent(Qt.resolvedUrl(".").toString().replace("file://", ""))

    property var snapshotModel: null
    property var cachedModel: null
    property real cacheFetchedMs: NaN
    property string cacheFetchedIso: ""
    property string statusResult: ""      // "updated" | "skipped" | "error" | "snapshot" | ""
    property var changes: null            // status.json "changes" (v1.1.0 daily summary) -> ScopeView.changes
    property string statusError: ""
    property string refreshLine: ""       // last stdout line from update_catalog.py
    property string lastOpenedFetchedAt: ""
    property real now: Date.now()
    property real _lastAutoTryMs: 0
    property real _lastManualMs: 0

    readonly property var activeCatalog: cachedModel ? cachedModel : snapshotModel
    readonly property var scope: body   // the ScopeView inside the popout (used by the QA harness)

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

    // Label rules (v1.0.1): while a refresh runs -> "refreshing".
    // After a failed refresh: cache still within refreshHours -> "NASA Exoplanet Archive · updated 2 h ago · refresh failed"
    //                        cache older than refreshHours    -> "cached 2 d ago (offline)"
    // Otherwise a valid cache -> "NASA Exoplanet Archive · updated 3 h ago"; no valid cache -> "snapshot 21 Dec 2026".
    readonly property bool refreshFailed: root.statusResult === "error" || root.statusError !== ""
    readonly property string statusText: {
        if (refreshProc.running) {
            if (root.cachedModel && isFinite(root.cacheFetchedMs)) {
                var a0 = root._formatAge(root.now - root.cacheFetchedMs)
                return "NASA Exoplanet Archive · refreshing (cached " + (a0 === "just now" ? "just now" : a0 + " ago") + ")"
            }
            return "NASA Exoplanet Archive · refreshing…"
        }
        if (root.cachedModel && isFinite(root.cacheFetchedMs)) {
            var ageMs = root.now - root.cacheFetchedMs
            var age = root._formatAge(ageMs)
            var agePhrase = age === "just now" ? "just now" : (age + " ago")
            if (root.refreshFailed) {
                if (ageMs >= root.refreshHours * 3600000) return "cached " + agePhrase + " (offline)"
                return "NASA Exoplanet Archive · updated " + agePhrase + " · refresh failed"
            }
            return "NASA Exoplanet Archive · updated " + agePhrase
        }
        if (root.snapshotModel && root.snapshotModel.meta && root.snapshotModel.meta.snapshotDate) {
            return "snapshot " + F.fmtDate(root.snapshotModel.meta.snapshotDate)
        }
        return "snapshot"
    }

    // v1.4.2 resource limits (marketplace review #19990). Constants live in Formatters.js with the same names and values as update_catalog.py.

    // v1.4.3 bounded reads (review #19990 round 2). No FileView reads catalog.json, status.json or ui.json.
    // Each file is opened once by python3, which reads at most cap+1 bytes from that handle and prints
    // "OK\n" followed by the content, or "REJECT\n" / "MISSING\n" with no content.
    // Paths and caps are argv only; nothing is interpolated into the code string.
    readonly property string boundedReadCode: "import sys\npath = sys.argv[1]\ncap = int(sys.argv[2])\ntry:\n    f = open(path, 'rb')\nexcept OSError:\n    sys.stdout.write('MISSING\\n')\n    sys.exit(0)\ntry:\n    data = f.read(cap + 1)\nfinally:\n    f.close()\nif len(data) > cap:\n    sys.stdout.write('REJECT\\n')\n    sys.exit(0)\ntry:\n    text = data.decode('utf-8')\nexcept UnicodeDecodeError:\n    sys.stdout.write('REJECT\\n')\n    sys.exit(0)\nsys.stdout.write('OK\\n')\nsys.stdout.write(text)\n"
    readonly property string atomicWriteCode: "import os, sys, tempfile\npath = sys.argv[1]\ndata = sys.argv[2]\nd = os.path.dirname(path) or '.'\nos.makedirs(d, exist_ok=True)\nfd, tmp = tempfile.mkstemp(dir=d, prefix='.ui-')\ntry:\n    with os.fdopen(fd, 'w', encoding='utf-8') as f:\n        f.write(data)\n        f.flush()\n        os.fsync(f.fileno())\n    os.replace(tmp, path)\nexcept Exception:\n    try:\n        os.remove(tmp)\n    except OSError:\n        pass\n    raise\n"
    property bool _cacheReadQueued: false

    function requestSizeCheck() {
        if (catalogReadProc.running || statusReadProc.running || uiReadProc.running) {
            root._cacheReadQueued = true
            return
        }
        catalogReadProc.running = true
        statusReadProc.running = true
        uiReadProc.running = true
    }

    // Split the reader output into its status line and the content after it.
    function _parseBounded(out) {
        if (typeof out !== "string" || out.length === 0) return { ok: false, text: "" }
        var nl = out.indexOf("\n")
        var head = nl < 0 ? out.replace(/\n$/, "") : out.slice(0, nl)
        if (head !== "OK") return { ok: false, text: "" }
        return { ok: true, text: nl < 0 ? "" : out.slice(nl + 1) }
    }

    function _withinTextLimit(txt, limit) {
        return typeof txt === "string" && txt.length <= limit
    }

    function _clearCache() {
        root.cachedModel = null
        root.cacheFetchedMs = NaN
        root.cacheFetchedIso = ""
    }

    function _onCatalogRead(out) {
        var r = root._parseBounded(out)
        if (!r.ok) {
            root._clearCache()
            return
        }
        root._loadCacheText(r.text)
    }

    function _onStatusRead(out) {
        var r = root._parseBounded(out)
        if (!r.ok) return
        root._loadStatusText(r.text)
    }

    function _onUiRead(out) {
        var r = root._parseBounded(out)
        if (!r.ok || !root._withinTextLimit(r.text, F.MAX_SMALL_JSON_BYTES)) return
        try {
            var d = JSON.parse(r.text)
            if (d && typeof d.lastOpenedFetchedAt === "string") root.lastOpenedFetchedAt = d.lastOpenedFetchedAt
        } catch (e) {}
    }

    // Strict schema check before accepting cached catalog.json; invalid cache is ignored.
    function _validateCatalogRaw(raw) {
        if (!raw || typeof raw !== "object") return false
        if (raw.schemaVersion !== 1) return false
        if (!Array.isArray(raw.planets) || raw.planets.length < 6000 || raw.planets.length > F.MAX_ROWS) return false
        if (typeof raw.fetchedAt !== "string" || !isFinite(Date.parse(raw.fetchedAt))) return false
        if (!raw.counts || typeof raw.counts.kept !== "number" || raw.counts.kept < 6000) return false
        if (raw.counts.kept !== raw.planets.length) return false
        // Every row (not only the first and last) must be an object with a non-empty pl_name.
        for (var i = 0; i < raw.planets.length; i++) {
            var row = raw.planets[i]
            if (typeof row !== "object" || row === null || Array.isArray(row)) return false
            if (typeof row.pl_name !== "string" || row.pl_name.length === 0) return false
            var keys = Object.keys(row)
            if (keys.length > F.MAX_KEYS_PER_ROW) return false
            for (var k = 0; k < keys.length; k++) {
                if (keys[k].length > F.MAX_FIELD_CHARS) return false
                var v = row[keys[k]]
                if (typeof v === "string" && v.length > F.MAX_FIELD_CHARS) return false
            }
        }
        return true
    }

    function _loadCacheText(txt) {
        if (!txt || txt.trim().length === 0) { root.cachedModel = null; root.cacheFetchedMs = NaN; root.cacheFetchedIso = ""; return }
        if (!root._withinTextLimit(txt, F.MAX_CACHE_BYTES)) {
            console.warn("exoplanetradar: ignoring oversized cached catalog.json; falling back to snapshot")
            root.cachedModel = null
            root.cacheFetchedMs = NaN
            root.cacheFetchedIso = ""
            return
        }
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
            if (!model) {
                console.warn("exoplanetradar: catalog model refused the cache; falling back to snapshot")
                root.cachedModel = null
                root.cacheFetchedMs = NaN
                root.cacheFetchedIso = ""
                return
            }
            root.cachedModel = model
            root.cacheFetchedMs = Date.parse(raw.fetchedAt)
            root.cacheFetchedIso = raw.fetchedAt
            // A refresh that finishes while the panel is open is seen right away: no bar dot.
            if (root.opened) root._markOpenedSeen()
        } catch (e2) {
            console.warn("exoplanetradar: failed to build catalog model:", e2)
            root.cachedModel = null
            root.cacheFetchedMs = NaN
            root.cacheFetchedIso = ""
        }
    }

    function _loadStatusText(txt) {
        if (!txt || txt.trim().length === 0) return
        if (!root._withinTextLimit(txt, F.MAX_SMALL_JSON_BYTES)) return
        var d = null
        try { d = JSON.parse(txt) } catch (e) { return }
        if (!d || typeof d !== "object") return
        // A failure the panel saw itself (python3 missing, watchdog timeout, crash) may leave an older
        // ok status.json on disk; keep the panel's failure until a run succeeds or status.json says error.
        if (d.ok === false) {
            root.statusResult = "error"
            root.statusError = String(d.error || "refresh failed")
        } else if (!(root.statusResult === "error" && root.statusError !== "")) {
            root.statusResult = typeof d.result === "string" ? d.result : ""
            root.statusError = ""
        }
        root.changes = root._cleanChanges(d.changes)
    }

    // Accept only a well-formed changes object; anything else hides the "What's new" strip.
    function _cleanChanges(c) {
        if (!c || typeof c !== "object" || Array.isArray(c)) return null
        function num(v) { return typeof v === "number" && isFinite(v) ? Math.trunc(v) : 0 }
        var names = []
        if (Array.isArray(c.newNames))
            for (var i = 0; i < c.newNames.length && names.length < 5; i++)
                if (typeof c.newNames[i] === "string" && c.newNames[i] !== "") names.push(c.newNames[i])
        return { newCount: Math.max(0, num(c.newCount)), newNames: names,
                 removedCount: Math.max(0, num(c.removedCount)),
                 goldilocksYesDelta: num(c.goldilocksYesDelta), goldilocksMaybeDelta: num(c.goldilocksMaybeDelta),
                 comparedTo: typeof c.comparedTo === "string" ? c.comparedTo : "none" }
    }

    Component.onCompleted: {
        try {
            root.snapshotModel = F.fromShards([S1, S2, S3, S4])
        } catch (e) {
            console.warn("exoplanetradar: failed to load bundled shards:", e)
        }
        root.requestSizeCheck()
    }

    Process {
        id: catalogReadProc
        running: false
        command: ["python3", "-c", root.boundedReadCode, root.cacheDir + "/catalog.json", String(F.MAX_CACHE_BYTES)]
        stdout: StdioCollector {
            id: catalogReadOut
            onStreamFinished: root._onCatalogRead(text)
        }
    }
    Process {
        id: statusReadProc
        running: false
        command: ["python3", "-c", root.boundedReadCode, root.cacheDir + "/status.json", String(F.MAX_SMALL_JSON_BYTES)]
        stdout: StdioCollector {
            id: statusReadOut
            onStreamFinished: root._onStatusRead(text)
        }
    }
    Process {
        id: uiReadProc
        running: false
        command: ["python3", "-c", root.boundedReadCode, root.cacheDir + "/ui.json", String(F.MAX_SMALL_JSON_BYTES)]
        stdout: StdioCollector {
            id: uiReadOut
            onStreamFinished: root._onUiRead(text)
        }
    }
    // Write-only: ui.json is replaced atomically (temp file + os.replace). Nothing reads it here.
    Process {
        id: uiWriteProc
        running: false
        property string pendingText: ""
        function writeText(s) {
            pendingText = s
            if (!running) {
                command = ["python3", "-c", root.atomicWriteCode, root.cacheDir + "/ui.json", pendingText]
                running = true
            }
        }
        onRunningChanged: {
            if (running) return
            var want = ["python3", "-c", root.atomicWriteCode, root.cacheDir + "/ui.json", pendingText]
            if (JSON.stringify(command) !== JSON.stringify(want)) {
                command = want
                running = true
            }
        }
    }
    Connections {
        target: catalogReadProc
        function onRunningChanged() {
            if (catalogReadProc.running || statusReadProc.running || uiReadProc.running) return
            if (root._cacheReadQueued) {
                root._cacheReadQueued = false
                root.requestSizeCheck()
            }
        }
    }

    function _markOpenedSeen() {
        if (root.cacheFetchedIso !== "" && root.lastOpenedFetchedAt !== root.cacheFetchedIso) {
            root.lastOpenedFetchedAt = root.cacheFetchedIso
            uiWriteProc.writeText(JSON.stringify({ lastOpenedFetchedAt: root.lastOpenedFetchedAt }) + "\n")
        }
    }

    // ---- daily background refresh (non-blocking)
    function cacheNeedsRefresh() {
        if (!root.cachedModel || !isFinite(root.cacheFetchedMs)) return true
        return (Date.now() - root.cacheFetchedMs) >= root.refreshHours * 3600000
    }

    function runUpdate(force) {
        if (refreshProc.running || root._refreshActive) return false
        var args = ["python3", "update_catalog.py", "--cache-dir", root.cacheDir, "--max-age-hours", String(root.refreshHours)]
        if (force) args.push("--force")
        refreshProc.command = args
        root._refreshActive = true
        root._procStarted = false
        root.refreshLine = ""
        refreshErrText = ""
        refreshProc.running = true
        refreshWatchdog.restart()
        return true
    }

    function manualRefresh() {
        var t = Date.now()
        if (refreshProc.running || root._refreshActive) return false
        if (t - root._lastManualMs < 10000) return false
        root._lastManualMs = t
        return root.runUpdate(true)
    }

    // One result per run: OK -> reload cache; anything else (ERROR line, crash, python3 missing,
    // 90 s watchdog) -> mark failed. Clears the running state so later refreshes are never wedged.
    property bool _refreshActive: false
    property string refreshErrText: ""
    function _finishRefresh(ok, line) {
        if (!root._refreshActive) return
        root._refreshActive = false
        refreshWatchdog.stop()
        refreshKillTimer.stop()
        root.refreshLine = line
        root.now = Date.now()
        if (ok) {
            root.statusResult = ""
            root.statusError = ""
            root.requestSizeCheck()
        } else {
            root.statusResult = "error"
            root.statusError = line || "refresh failed"
            console.warn("exoplanetradar: refresh failed:", root.statusError)
            root.requestSizeCheck()
        }
    }

    Process {
        id: refreshProc
        running: false
        workingDirectory: root.pluginDir
        stdout: StdioCollector {
            id: refreshOut
            onStreamFinished: {
                var line = text.trim().split("\n").pop() || ""
                root.refreshLine = line
            }
        }
        stderr: StdioCollector {
            id: refreshErr
            onStreamFinished: root.refreshErrText = text.trim().split("\n").pop() || ""
        }
    }

    // End of a run is detected from runningChanged (Quickshell's exited signal uses a QProcess
    // enum that the lint types lack, and it is not emitted when python3 fails to start).
    // After the process stops, wait briefly for the stdout/stderr collectors, then judge the run:
    // "OK ..." line -> success; otherwise failed. Never started -> python3 missing.
    property bool _procStarted: false
    Connections {
        target: refreshProc
        function onStarted() { root._procStarted = true }
        function onRunningChanged() {
            if (!refreshProc.running && root._refreshActive) refreshSettle.restart()
        }
    }
    Timer {
        id: refreshSettle
        interval: 250
        repeat: false
        onTriggered: {
            if (!root._refreshActive || refreshProc.running) return
            if (!root._procStarted) { root._finishRefresh(false, "refresh failed: could not start python3"); return }
            var line = refreshOut.text.trim().split("\n").pop() || ""
            var err = refreshErr.text.trim().split("\n").pop() || ""
            // update_catalog.py prints exactly one line: "OK ..." (exit 0) or "ERROR ..." (exit 1).
            if (line.indexOf("OK ") === 0) root._finishRefresh(true, line)
            else root._finishRefresh(false, line.indexOf("ERROR") === 0 ? line : (err || "refresh failed"))
        }
    }

    // Watchdog: a hung refresh (e.g. stalled network read) is stopped after 90 s.
    Timer {
        id: refreshWatchdog
        interval: 90000
        repeat: false
        onTriggered: {
            if (!root._refreshActive) return
            console.warn("exoplanetradar: refresh timed out after 90 s, stopping it")
            if (refreshProc.running) {
                refreshProc.running = false   // SIGTERM
                refreshKillTimer.restart()    // SIGKILL if it ignores SIGTERM
            }
            root._refreshActive = false
            root.statusResult = "error"
            root.statusError = "refresh timed out"
            root.now = Date.now()
            root.requestSizeCheck()
        }
    }
    Timer {
        id: refreshKillTimer
        interval: 5000
        repeat: false
        onTriggered: if (refreshProc.running) refreshProc.signal(9)
    }

    // Minute clock for status age label, only active while the panel is open.
    Timer {
        id: ageClock
        interval: 60000
        repeat: true
        running: root.opened
        onTriggered: root.now = Date.now()
    }

    // Closed-panel daily refresh: once at shell start (after the cache files load) and then
    // every hour, so the bar count and NEW dot update even while the panel stays closed.
    // update_catalog.py itself skips when the cache is younger than refreshHours.
    function _backgroundRefreshCheck(why) {
        root.now = Date.now()
        if (root.cacheNeedsRefresh() && !refreshProc.running && !root._refreshActive) {
            root._lastAutoTryMs = root.now
            root.runUpdate(false)
        }
    }
    Timer {
        id: startupRefresh
        interval: 5000
        repeat: false
        running: true
        onTriggered: root._backgroundRefreshCheck("startup")
    }
    Timer {
        id: hourlyRefresh
        interval: 3600000
        repeat: true
        running: true
        onTriggered: root._backgroundRefreshCheck("hourly")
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

    // Full bar height, like Omarchy's own bar widgets (Ui/WidgetButton.qml: bar ? bar.barSize : Style.bar.sizeHorizontal).
    // The bar's GridLayout top-aligns plugin slots, so a slot shorter than the bar (the old statusSlot = 21 px)
    // put the icon above the bar's centre line.
    readonly property int barThickness: root.bar ? root.bar.barSize : Commons.Style.bar.sizeHorizontal

    // Icon-only bar mark (BarWidget.qml draws no count and no dot). It fills the slot and
    // scales with the slot, so it is drawn at ~85% of the bar thickness and centred in the bar.
    Item {
        id: button
        anchors.fill: parent
        implicitWidth: Math.max(root.barThickness, barContent.implicitWidth + 8)
        implicitHeight: root.barThickness

        Local.BarWidget {
            id: barContent
            anchors.fill: parent
            foreground: root.foreground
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
        contentWidth: panel.fittedContentWidth(Commons.Style.space(760))
        contentHeight: panel.fittedContentHeight(Commons.Style.space(900), Commons.Style.space(900))

        Item {
            id: panelContent
            anchors.fill: parent

            PanelKeyCatcher {
                id: keyCatcher
                anchors.fill: parent
                // Keep blocked so ScopeView.handleKey receives every key directly;
                // fallback handlers below mirror the same key map.
                blocked: true
                // Esc precedence lives in ScopeView.handleKey: clear search -> close details -> close panel.
                onCloseRequested: body.handleKey(Qt.Key_Escape, "")
                onMoveRequested: function(dx, dy) {
                    if (dy > 0) body.handleKey(Qt.Key_Down, "")
                    else if (dy < 0) body.handleKey(Qt.Key_Up, "")
                }
                onActivateRequested: body.handleKey(Qt.Key_Return, "")
                // Typed characters (incl. "/", digits, Space, "-") go through handleKey, which routes
                // them into the search box while "/" search is active and to shortcuts otherwise.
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
                    changes: root.changes
                    onHoloToggleRequested: root.setHolo(!root.holo)
                    onRefreshRequested: root.manualRefresh()
                    onCloseRequested: root.close()
                }
            }
        }
    }
}
