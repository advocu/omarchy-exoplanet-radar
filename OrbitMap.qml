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
    readonly property real minOrbitPx: model.starR + 8      // closest drawn orbit radius: clears the star and the planet dot
    readonly property real insetAu: pxPerAu > 0 ? minOrbitPx / pxPerAu : 0
    readonly property bool orbitInset: model.orbitAu !== null && model.orbitAu > 0 && px(model.orbitAu) > model.orbitAu * pxPerAu + 1e-9
    function px(au) {
        if (!(au > 0) || insetAu <= 0) return 0
        if (au >= insetAu) return au * pxPerAu
        return Math.max(minOrbitPx, minOrbitPx * Math.sqrt(au / insetAu))
    }
    readonly property bool anyInset: {
        if (orbitInset) return true
        for (var i = 0; i < model.sibs.length; i++) if (px(model.sibs[i].au) > model.sibs[i].au * pxPerAu + 1e-9) return true
        return false
    }
    readonly property string hzLabel: !planet ? "" : model.hz ? "" : "habitable zone unknown"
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
            hzLabel: hzLabel, orbitLabel: orbitLabel, moving: moving, angle: angle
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
            strokeColor: root.alpha(0.55); strokeWidth: 1; fillColor: "transparent"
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
    Band { id: optBand; innerAu: root.model.hz ? root.model.hz.optInner : 0; outerAu: root.model.hz ? root.model.hz.optOuter : 0; bandAlpha: 0.08 }
    Band { id: consBand; innerAu: root.model.hz ? root.model.hz.consInner : 0; outerAu: root.model.hz ? root.model.hz.consOuter : 0; bandAlpha: 0.2 }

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
              + (root.model.orbitSource === "insol" ? " (from starlight)" : "") + (root.anyInset ? " \u00b7 orbit scaled up" : "") : ""
        color: root.ink; opacity: 0.7; font.family: root.fontFamily; font.pixelSize: 11
    }
    Text {
        textFormat: Text.PlainText
        anchors.left: parent.left; anchors.bottom: parent.bottom; anchors.margins: 6
        visible: root.model.hz !== null
        text: "Goldilocks zone \u00b7 darker = conservative"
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
