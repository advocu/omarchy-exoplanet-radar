pragma ComponentBehavior: Bound
// OrbitMap.qml — moving vector star-system Goldilocks orbit map for Exoplanet Radar.
// Pure QtQuick + QtQuick.Shapes (no Quickshell types), so it runs in the offscreen harness.
// Host star at the centre, optimistic + conservative habitable-zone bands, the selected
// planet on a thin circle at its real orbit size, siblings as faint dots.
// Orbit speed is stylised (slow, readable), not real time.
// Motion only while `opened` is true; rests after spinIdleMs (20 s) without input.
import QtQuick
import QtQuick.Shapes
import QtQuick.Effects
import "Formatters.js" as F

Item {
    id: root
    // ---- in
    property var planet: null          // selected planet object (catalog fields), null = nothing selected
    property var siblings: []          // other planets of the same host star
    property bool opened: false        // Builder: panel open state; motion only while true
    property int spinIdleMs: 20000     // rest after 20 s without input (Asteroid Radar pattern)
    property color fg: "#cacccc"
    property color accent: "#7fd4d4"
    property bool holo: false
    property string fontFamily: "monospace"
    property int orbitPeriodMs: 48000  // one stylised revolution of the selected planet

    // ---- state
    property color background: "#101315"   // panel background, used to pick a readable holo colour
    readonly property bool lightBackground: 0.2126 * background.r + 0.7152 * background.g + 0.0722 * background.b > 0.5
    // holo: hologram cyan #3fd8ff on dark backgrounds (Solar Scope / Asteroid Radar holoGlow);
    // on light backgrounds a darker cyan so lines and text stay readable
    readonly property color holoGlow: lightBackground ? "#0a6f8a" : "#3fd8ff"
    readonly property color holoInk: holoGlow
    // MultiEffect needs a GPU scene graph; on the software renderer (offscreen QA) it draws nothing,
    // so soft halo strokes stand in there. GPU (the real bar): the Asteroid Radar glow.
    readonly property bool glowFx: holo && GraphicsInfo.api !== GraphicsInfo.Software
    readonly property bool haloOn: holo && !glowFx
    readonly property color ink: holo ? holoInk : fg
    property real angle: -Math.PI / 3  // selected planet's drawn angle (radians)
    property bool spinAwake: false
    readonly property bool moving: opened && spinAwake && model.orbitAu !== null
    property int motionTicks: 0        // harness: counts motion steps

    function wake() { if (!opened) return; spinAwake = true; spinIdle.restart() }
    onOpenedChanged: { if (opened) wake(); else { spinAwake = false; spinIdle.stop() } }

    Timer { id: spinIdle; interval: root.spinIdleMs; onTriggered: root.spinAwake = false }
    Timer {
        interval: 50; repeat: true; running: root.moving
        onTriggered: {
            root.angle += 2 * Math.PI * interval / root.orbitPeriodMs
            if (root.angle > Math.PI) root.angle -= 2 * Math.PI
            root.motionTicks++
        }
    }

    // ---- geometry (all AU values come from the catalog / Kopparapu math)
    readonly property var model: {
        var p = planet
        if (!p) return { hz: null, orbitAu: null, orbitSource: null, sibs: [], maxAu: 0, starR: 3 }
        var hz = F.hzRadii(p.st_lum, p.st_teff)
        var o = F.orbitAu(p)
        var sibs = []
        for (var i = 0; i < siblings.length; i++) {
            var s = siblings[i]
            if (!s || s.pl_name === p.pl_name) continue
            var so = F.orbitAu(s)
            if (so.au !== null && so.au > 0) sibs.push({ name: s.pl_name, au: so.au })
        }
        var maxAu = 0
        if (hz) maxAu = hz.optOuter
        if (o.au !== null) maxAu = Math.max(maxAu, o.au)
        for (var j = 0; j < sibs.length; j++) maxAu = Math.max(maxAu, sibs[j].au)
        var sr = 2.6
        if (!F.isNull(p.st_rad) && p.st_rad > 0) sr = Math.max(2.0, Math.min(5.0, 2.6 * Math.pow(p.st_rad, 0.25)))
        return { hz: hz, orbitAu: o.au, orbitSource: o.source, sibs: sibs, maxAu: maxAu, starR: sr }
    }
    readonly property real cx: width / 2
    readonly property real cy: height / 2
    readonly property real pad: 22
    readonly property real pxPerAu: model.maxAu > 0 ? (Math.min(width, height) / 2 - pad) / model.maxAu : 0
    // Linear AU scale, except orbits closer than insetAu are drawn at a small minimum
    // radius (still inside everything else) so the planet dot is not hidden by the star.
    // Linear AU scale, except orbits closer than insetAu are drawn at a small minimum
    // radius (still inside everything else) so the planet dot is not hidden by the star.
    readonly property real minOrbitPx: model.starR + 8      // closest drawn orbit radius: clears the star and the planet dot
    readonly property real insetAu: pxPerAu > 0 ? minOrbitPx / pxPerAu : 0
    readonly property real rMaxPx: Math.min(width, height) / 2 - pad
    // Smooth log scale when the linear scale would squash the selected orbit or the water zone
    // below 16 px (e.g. a far-out planet pushing the zone into the star, or a close-in planet).
    readonly property real scaleLoAu: {
        var lo = Infinity
        if (model.orbitAu !== null && model.orbitAu > 0) lo = Math.min(lo, model.orbitAu)
        if (model.hz) lo = Math.min(lo, model.hz.optInner)
        for (var i = 0; i < model.sibs.length; i++) lo = Math.min(lo, model.sibs[i].au)
        return isFinite(lo) ? lo : 0
    }
    readonly property bool logScale: {
        if (!(pxPerAu > 0) || !(model.maxAu > 0) || !(scaleLoAu > 0) || !(scaleLoAu < model.maxAu)) return false
        var o = model.orbitAu
        if (o !== null && o > 0 && o * pxPerAu < 16 && o < model.maxAu) return true
        if (model.hz && model.hz.optOuter * pxPerAu < 16) return true
        return false
    }
    readonly property real logInnerPx: minOrbitPx + 4
    function pxLinear(au) {
        if (au >= insetAu) return au * pxPerAu
        return Math.max(minOrbitPx, minOrbitPx * Math.sqrt(au / insetAu))
    }
    function px(au) {
        if (!(au > 0) || !(pxPerAu > 0)) return 0
        if (!logScale) return pxLinear(au)
        var lo = scaleLoAu, hi = model.maxAu
        if (au <= lo) return Math.max(minOrbitPx, logInnerPx * Math.sqrt(au / lo))
        var t = Math.log(au / lo) / Math.log(hi / lo)
        return logInnerPx + t * (rMaxPx - logInnerPx)
    }
    readonly property bool orbitInset: model.orbitAu !== null && model.orbitAu > 0 && !logScale && px(model.orbitAu) > model.orbitAu * pxPerAu + 1e-9
    readonly property bool anyInset: {
        if (orbitInset) return true
        if (logScale) return false
        for (var i = 0; i < model.sibs.length; i++) if (px(model.sibs[i].au) > model.sibs[i].au * pxPerAu + 1e-9) return true
        return false
    }
    readonly property string hzLabel: !planet ? "" : model.hz ? "" : "water zone data unavailable"
    readonly property string orbitLabel: !planet ? "" : model.orbitAu === null ? "orbit unknown" : ""

    // Harness: numeric geometry in pixels and AU.
    function geometry() {
        var m = model, hz = m.hz
        return {
            planet: planet ? planet.pl_name : null,
            pxPerAu: pxPerAu, cx: cx, cy: cy,
            hzAu: hz ? [hz.optInner, hz.consInner, hz.consOuter, hz.optOuter] : null,
            hzPx: hz ? [px(hz.optInner), px(hz.consInner), px(hz.consOuter), px(hz.optOuter)] : null,
            orbitAu: m.orbitAu, orbitSource: m.orbitSource, orbitPx: m.orbitAu === null ? null : px(m.orbitAu),
        starR: m.starR, minOrbitPx: minOrbitPx, bands: [optBand.bandGeometry(), consBand.bandGeometry()],
            siblings: m.sibs.map(function (s) { return { name: s.name, au: s.au, px: px(s.au) } }),
            hzLabel: hzLabel, orbitLabel: orbitLabel, moving: moving, angle: angle,
            logScale: logScale, rMaxPx: rMaxPx, scaleLoAu: scaleLoAu
        }
    }

    function alpha(a) { return Qt.rgba(root.ink.r, root.ink.g, root.ink.b, a) }
    function glow(a) { return Qt.rgba(root.holoGlow.r, root.holoGlow.g, root.holoGlow.b, a) }

    // GPU holo glow: a blurred copy of the map drawn behind it (Asteroid Radar recipe)
    layer.enabled: root.glowFx
    layer.effect: MultiEffect {
        shadowEnabled: true
        shadowColor: root.holoGlow
        shadowOpacity: 1
        shadowBlur: 0.7
        blurMax: 20
        shadowHorizontalOffset: 0
        shadowVerticalOffset: 0
        brightness: 0.08
    }

    // Radar reticle: faint concentric reference rings + cardinal ticks, for every planet
    Shape {
        id: reticle
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        visible: root.planet !== null
        ShapePath {
            strokeColor: root.alpha(0.10); strokeWidth: 1; fillColor: "transparent"
            PathMultiline {
                paths: {
                    var out = []
                    var R = root.rMaxPx
                    var fr = [0.36, 0.68, 1.0]
                    for (var i = 0; i < fr.length; i++) {
                        var r = R * fr[i], pts = []
                        for (var k = 0; k <= 120; k++) { var a = k / 120 * 2 * Math.PI; pts.push(Qt.point(root.cx + r * Math.cos(a), root.cy + r * Math.sin(a))) }
                        out.push(pts)
                    }
                    return out
                }
            }
        }
        ShapePath {  // cardinal crosshair ticks on the outer ring
            strokeColor: root.alpha(0.22); strokeWidth: 1; fillColor: "transparent"
            PathMultiline {
                paths: {
                    var R = root.rMaxPx, out = []
                    for (var k = 0; k < 4; k++) {
                        var a = k * Math.PI / 2, c = Math.cos(a), s = Math.sin(a)
                        out.push([Qt.point(root.cx + (R - 5) * c, root.cy + (R - 5) * s), Qt.point(root.cx + (R + 4) * c, root.cy + (R + 4) * s)])
                    }
                    return out
                }
            }
        }
    }

    Shape {  // software-renderer holo halo under the orbits
        id: orbitHalo
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        visible: root.haloOn && root.planet !== null
        ShapePath {
            strokeColor: root.glow(0.10); strokeWidth: 6; fillColor: "transparent"
            PathMultiline {
                paths: root.model.sibs.map(function (s) {
                    var r = root.px(s.au), pts = []
                    for (var k = 0; k <= 96; k++) { var a = k / 96 * 2 * Math.PI; pts.push(Qt.point(root.cx + r * Math.cos(a), root.cy + r * Math.sin(a))) }
                    return pts
                })
            }
        }
        ShapePath {
            strokeColor: root.glow(0.16); strokeWidth: 7; fillColor: "transparent"
            PathMultiline {
                paths: {
                    if (root.model.orbitAu === null) return []
                    var r = root.px(root.model.orbitAu), pts = []
                    for (var k = 0; k <= 128; k++) { var a = k / 128 * 2 * Math.PI; pts.push(Qt.point(root.cx + r * Math.cos(a), root.cy + r * Math.sin(a))) }
                    return [pts]
                }
            }
        }
    }

    Shape {
        id: shape
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        visible: root.planet !== null

        // sibling orbits
        ShapePath {
            strokeColor: root.alpha(0.14); strokeWidth: 1; fillColor: "transparent"
            PathMultiline {
                paths: root.model.sibs.map(function (s) {
                    var r = root.px(s.au), pts = []
                    for (var k = 0; k <= 96; k++) { var a = k / 96 * 2 * Math.PI; pts.push(Qt.point(root.cx + r * Math.cos(a), root.cy + r * Math.sin(a))) }
                    return pts
                })
            }
        }
        // selected planet orbit
        ShapePath {
            strokeColor: root.alpha(0.7); strokeWidth: 1.5; fillColor: "transparent"
            PathMultiline {
                paths: {
                    if (root.model.orbitAu === null) return []
                    var r = root.px(root.model.orbitAu), pts = []
                    for (var k = 0; k <= 128; k++) { var a = k / 128 * 2 * Math.PI; pts.push(Qt.point(root.cx + r * Math.cos(a), root.cy + r * Math.sin(a))) }
                    return [pts]
                }
            }
        }
    }

    // Habitable-zone bands: thick strokes centred between the band edges.
    // Edges are converted to pixels first, so the nonlinear inset near the star cannot distort them.
    component Band: Shape {
        id: band
        property real innerAu: 0
        property real outerAu: 0
        property real bandAlpha: 0.1
        readonly property real innerPx: root.px(band.innerAu)
        readonly property real outerPx: root.px(band.outerAu)
        readonly property real midPx: (innerPx + outerPx) / 2
        function bandGeometry() {
            return { innerAu: innerAu, outerAu: outerAu, innerPx: innerPx, outerPx: outerPx,
                     strokeWidth: bandPath.strokeWidth, radiusX: bandArc.radiusX, startX: bandPath.startX, cx: root.cx }
        }
        anchors.fill: parent
        visible: root.planet !== null && root.model.hz !== null && root.pxPerAu > 0
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            id: bandPath
            strokeColor: root.alpha(band.bandAlpha); fillColor: "transparent"
            strokeWidth: Math.max(0.5, band.outerPx - band.innerPx)
            capStyle: ShapePath.FlatCap
            startX: root.cx + band.midPx; startY: root.cy
            PathAngleArc {
                id: bandArc
                centerX: root.cx; centerY: root.cy
                radiusX: band.midPx; radiusY: radiusX
                startAngle: 0; sweepAngle: 360
            }
        }
    }
    Band { id: optBand; innerAu: root.model.hz ? root.model.hz.optInner : 0; outerAu: root.model.hz ? root.model.hz.optOuter : 0; bandAlpha: 0.07 }
    Band { id: consBand; innerAu: root.model.hz ? root.model.hz.consInner : 0; outerAu: root.model.hz ? root.model.hz.consOuter : 0; bandAlpha: 0.16 }

    Shape {  // crisp hairline rings on the four water-zone edges
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        visible: root.planet !== null && root.model.hz !== null && root.pxPerAu > 0
        ShapePath {
            strokeColor: root.alpha(0.32); strokeWidth: 0.75; fillColor: "transparent"
            PathMultiline {
                paths: {
                    var hz = root.model.hz
                    if (!hz) return []
                    var out = []
                    var edges = [hz.optInner, hz.consInner, hz.consOuter, hz.optOuter]
                    for (var i = 0; i < edges.length; i++) {
                        var r = root.px(edges[i]), pts = []
                        if (!(r > 0)) continue
                        for (var k = 0; k <= 120; k++) { var a = k / 120 * 2 * Math.PI; pts.push(Qt.point(root.cx + r * Math.cos(a), root.cy + r * Math.sin(a))) }
                        out.push(pts)
                    }
                    return out
                }
            }
        }
    }
    Text {  // subtle water zone label at the top of the outer zone edge
        id: zoneTag
        textFormat: Text.PlainText
        // hidden in the narrow side-by-side pane: it would sit under the top labels there, and the
        // bottom caption already names the water zone
        visible: root.width >= 400 && root.planet !== null && root.model.hz !== null && root.pxPerAu > 0
        text: "water zone"
        color: root.ink; opacity: 0.5; font.family: root.fontFamily; font.pixelSize: 9
        x: root.cx - width / 2
        y: root.cy - root.px(root.model.hz ? root.model.hz.optOuter : 0) - height - 1
    }

    // trailing orbital arc behind the moving planet (motion cue)
    Shape {
        anchors.fill: parent
        preferredRendererType: Shape.CurveRenderer
        visible: planetDot.visible
        ShapePath {
            fillColor: "transparent"
            strokeColor: root.alpha(0.35)
            strokeWidth: 2.5
            capStyle: ShapePath.RoundCap
            PathAngleArc {
                centerX: root.cx; centerY: root.cy
                readonly property real r: root.px(root.model.orbitAu || 0)
                radiusX: r; radiusY: r
                startAngle: -root.angle * 180 / Math.PI - 32
                sweepAngle: 30
            }
        }
        opacity: 1
    }

    // host star (filled dot, gently scaled by st_rad, capped)
    Rectangle {
        visible: root.planet !== null
        width: root.model.starR * 2; height: width; radius: root.model.starR
        color: root.ink
        x: root.cx - root.model.starR; y: root.cy - root.model.starR
    }
    // sibling dots (static, spread by index so they do not pile up)
    Repeater {
        model: root.planet ? root.model.sibs : []
        delegate: Rectangle {
            required property var modelData
            required property int index
            readonly property real a: -Math.PI / 2 + (index + 1) * 2.39996
            readonly property real r: root.px(modelData.au)
            width: 4; height: 4; radius: 2
            color: root.ink; opacity: 0.4
            x: root.cx + r * Math.cos(a) - 2
            y: root.cy + r * Math.sin(a) - 2
        }
    }
    Rectangle {  // software-renderer holo halo around the selected planet marker
        visible: root.haloOn && planetDot.visible
        readonly property real r: root.px(root.model.orbitAu || 0)
        width: 19; height: 19; radius: 9.5
        color: root.glow(0.22)
        x: root.cx + r * Math.cos(root.angle) - 9.5
        y: root.cy + r * Math.sin(root.angle) - 9.5
    }
    // selected planet dot
    Rectangle {
        id: planetDot
        visible: root.planet !== null && root.model.orbitAu !== null
        readonly property real r: root.px(root.model.orbitAu || 0)
        width: 7; height: 7; radius: 3.5
        color: root.ink
        x: root.cx + r * Math.cos(root.angle) - 3.5
        y: root.cy + r * Math.sin(root.angle) - 3.5
    }
    Rectangle {  // ring around the selected dot so it reads on top of a band
        visible: planetDot.visible
        readonly property real r: root.px(root.model.orbitAu || 0)
        width: 11; height: 11; radius: 5.5
        color: "transparent"; border.width: 1; border.color: root.alpha(0.6)
        x: root.cx + r * Math.cos(root.angle) - 5.5
        y: root.cy + r * Math.sin(root.angle) - 5.5
    }

    Text {  // small AU readout beside the selected planet marker
        id: auTag
        textFormat: Text.PlainText
        visible: planetDot.visible
        readonly property real r: root.px(root.model.orbitAu || 0)
        text: F.fmtAu(root.model.orbitAu)
        color: root.ink; opacity: 0.75; font.family: root.fontFamily; font.pixelSize: 9
        x: Math.max(2, Math.min(root.width - width - 2, root.cx + r * Math.cos(root.angle) + 9))
        y: Math.max(2, Math.min(root.height - height - 2, root.cy + r * Math.sin(root.angle) - height - 4))
    }
    Text {  // scale caption when the log scale is used
        textFormat: Text.PlainText
        visible: root.planet !== null && root.logScale
        text: "log scale"
        color: root.ink; opacity: 0.45; font.family: root.fontFamily; font.pixelSize: 9
        // narrow side-by-side pane: sit under the host-star name on the left, clear of the planet AU readout on the right
        anchors.left: parent.left; anchors.leftMargin: 6
        anchors.right: parent.right; anchors.rightMargin: 6
        anchors.top: parent.top; anchors.topMargin: 22
        horizontalAlignment: root.width < 400 ? Text.AlignLeft : Text.AlignRight
    }

    // labels
    Text {
        textFormat: Text.PlainText
        id: hostLabel
        anchors.left: parent.left; anchors.top: parent.top; anchors.margins: 6
        width: Math.min(implicitWidth, root.width * 0.42); elide: Text.ElideRight
        visible: root.planet !== null
        text: root.planet ? root.planet.hostname : ""
        color: root.ink; opacity: 0.85; font.family: root.fontFamily; font.pixelSize: 12
    }
    Text {
        textFormat: Text.PlainText
        anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 6
        width: Math.min(implicitWidth, root.width - hostLabel.width - 24); elide: Text.ElideRight
        horizontalAlignment: Text.AlignRight
        visible: root.planet !== null && root.model.orbitAu !== null
        text: root.planet ? root.planet.pl_name + " \u00b7 " + F.fmtAu(root.model.orbitAu)
              + (root.model.orbitSource === "insol" ? " (from starlight)" : "")  : ""
        color: root.ink; opacity: 0.7; font.family: root.fontFamily; font.pixelSize: 11
    }
    Text {
        textFormat: Text.PlainText
        anchors.left: parent.left; anchors.bottom: parent.bottom; anchors.margins: 6
        // hidden while "orbit unknown" sits bottom-right: on a narrow map the two captions ran into each other (AU Mic d)
        visible: root.model.hz !== null && root.orbitLabel === ""
        text: root.model.hz ? "water zone \u00b7 brighter = conservative" : ""
        color: root.ink; opacity: 0.5; font.family: root.fontFamily; font.pixelSize: 10
    }
    Column {
        anchors.right: parent.right; anchors.rightMargin: 6
        anchors.bottom: parent.bottom; anchors.bottomMargin: 6
        spacing: 1
        visible: root.planet !== null
        Text {
            textFormat: Text.PlainText
            anchors.horizontalCenter: parent.horizontalCenter
            visible: root.hzLabel !== ""
            leftPadding: 6; rightPadding: 6; topPadding: 1; bottomPadding: 1
            Rectangle {
                anchors.fill: parent; z: -1
                color: "transparent"; border.width: 1; border.color: root.alpha(0.3)
                radius: 3
                // dashed look via a shape outline
                visible: false
            }
            Canvas {
                id: hzDash
                anchors.fill: parent
                onPaint: {
                    var c = getContext("2d"); c.reset(); c.strokeStyle = root.ink; c.globalAlpha = 0.35
                    c.setLineDash([3, 3]); c.lineWidth = 1; c.strokeRect(0.5, 0.5, width - 1, height - 1)
                }
                Connections { target: root; function onInkChanged() { hzDash.requestPaint() } }
                Component.onCompleted: requestPaint()
            }
            text: root.hzLabel; color: root.ink; opacity: 0.7; font.family: root.fontFamily; font.pixelSize: 11
        }
        Text {
            textFormat: Text.PlainText
            anchors.horizontalCenter: parent.horizontalCenter
            visible: root.orbitLabel !== ""
            text: root.orbitLabel; color: root.ink; opacity: 0.7; font.family: root.fontFamily; font.pixelSize: 11
        }
    }
    Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        visible: root.planet === null
        text: "no planet selected"; color: root.ink; opacity: 0.5; font.family: root.fontFamily; font.pixelSize: 11
    }
}
