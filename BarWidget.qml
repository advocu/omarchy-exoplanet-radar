// BarWidget.qml — Exoplanet Radar bar content: small vector icon (star dot + thin ring +
// orbiting dot) + confirmed non-disputed count (e.g. "6,429") + small dot when newCount > 0.
// Static: paints once, repaints only on colour/size change. Pure QtQuick; Builder wraps it
// in the qs.Ui BarWidget shell (see Asteroid Radar / Solar Scope BarWidget.qml).
import QtQuick

Item {
    id: root
    property color foreground: "#cacccc"
    property int size: 14
    property int count: 0             // confirmed non-disputed planets (catalog meta.counts.kept)
    property int newCount: 0          // planets first seen since the previous cache
    property string fontFamily: "monospace"
    property bool showCount: true
    signal pressed(int button)

    readonly property string countText: count > 0 ? count.toLocaleString(Qt.locale("en_US"), "f", 0) : "\u2014"
    implicitWidth: row.implicitWidth
    implicitHeight: Math.max(size, label.implicitHeight)

    onForegroundChanged: icon.requestPaint()

    Row {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        spacing: 5
        Item {
            width: root.size; height: root.size
            anchors.verticalCenter: parent.verticalCenter
            Canvas {
                id: icon; anchors.fill: parent
                onPaint: {
                    var c = getContext("2d"), r = Math.min(width, height) / 2 - 1, cx = width / 2, cy = height / 2
                    c.reset(); c.strokeStyle = root.foreground; c.fillStyle = root.foreground; c.lineWidth = 1
                    c.globalAlpha = 0.6; c.beginPath(); c.arc(cx, cy, r, 0, 2 * Math.PI); c.stroke()
                    c.globalAlpha = 1
                    c.beginPath(); c.arc(cx, cy, 1.6, 0, 2 * Math.PI); c.fill()
                    c.beginPath(); c.arc(cx + r * 0.707, cy - r * 0.707, 1.4, 0, 2 * Math.PI); c.fill()
                }
            }
        }
        Text {
            id: label
            visible: root.showCount
            anchors.verticalCenter: parent.verticalCenter
            text: root.countText
            color: root.foreground; font.family: root.fontFamily; font.pixelSize: 12
        }
        Rectangle {
            visible: root.newCount > 0
            anchors.verticalCenter: parent.verticalCenter
            width: 4; height: 4; radius: 2; color: root.foreground
        }
    }
    MouseArea {
        anchors.fill: parent; acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: function (m) { root.pressed(m.button) }
    }
}
