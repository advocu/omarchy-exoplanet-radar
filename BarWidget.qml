// BarWidget.qml — Exoplanet Radar bar icon (v1.1.1): one symbol only, a solid host world with a
// tilted orbit and an orbiting exoplanet bead. No count, no numbers, no new-planet dot.
// Craft and sizing follow Black Hole Scope's BarWidget: pure QtQuick + QtQuick.Shapes (CurveRenderer),
// transparent background, theme foreground token only, dead-centre iconBox at ~85% of the slot.
import QtQuick
import QtQuick.Shapes

Item {
    id: root
    property color foreground: "#cacccc"
    property int size: 22
    property string fontFamily: "monospace"
    property int count: 0
    property int newCount: 0
    property bool showCount: false
    signal pressed(int button)

    implicitWidth: size
    implicitHeight: size

    function ink(a) { return Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, a) }

    Item {
        id: iconBox
        objectName: "barIconBox"
        anchors.centerIn: parent
        readonly property real slot: Math.max(10, Math.min(root.width > 0 ? root.width : root.size, root.height > 0 ? root.height : root.size))
        readonly property real box: Math.max(10, Math.min(24, Math.round(slot * 0.85)))
        readonly property real s: box / 16.0
        width: box
        height: box

        readonly property real tilt: -35
        readonly property real rx: 7.1
        readonly property real ry: 3.6
        readonly property real beadT: -52          // ellipse parameter angle of the bead (upper right)
        readonly property real beadX: 8 + (rx * Math.cos(beadT * Math.PI / 180)) * Math.cos(tilt * Math.PI / 180) - (ry * Math.sin(beadT * Math.PI / 180)) * Math.sin(tilt * Math.PI / 180)
        readonly property real beadY: 8 + (rx * Math.cos(beadT * Math.PI / 180)) * Math.sin(tilt * Math.PI / 180) + (ry * Math.sin(beadT * Math.PI / 180)) * Math.cos(tilt * Math.PI / 180)

        Item {  // orbit, rotated
            anchors.fill: parent
            rotation: iconBox.tilt
            Shape {
                anchors.fill: parent
                preferredRendererType: Shape.CurveRenderer
                ShapePath {  // faint back arc (top half)
                    fillColor: "transparent"
                    strokeColor: root.ink(0.42)
                    strokeWidth: Math.max(0.9, 0.95 * iconBox.s)
                    capStyle: ShapePath.RoundCap
                    PathAngleArc { centerX: 8 * iconBox.s; centerY: 8 * iconBox.s; radiusX: iconBox.rx * iconBox.s; radiusY: iconBox.ry * iconBox.s; startAngle: 196; sweepAngle: 86 }
                }
                ShapePath {  // faint back arc, continuing past the bead with a clean gap
                    fillColor: "transparent"
                    strokeColor: root.ink(0.42)
                    strokeWidth: Math.max(0.9, 0.95 * iconBox.s)
                    capStyle: ShapePath.RoundCap
                    PathAngleArc { centerX: 8 * iconBox.s; centerY: 8 * iconBox.s; radiusX: iconBox.rx * iconBox.s; radiusY: iconBox.ry * iconBox.s; startAngle: 334; sweepAngle: 16 }
                }
                ShapePath {  // bold front arc (bottom), stopping short of the bead side
                    fillColor: "transparent"
                    strokeColor: root.ink(0.95)
                    strokeWidth: Math.max(1.1, 1.2 * iconBox.s)
                    capStyle: ShapePath.RoundCap
                    PathAngleArc { centerX: 8 * iconBox.s; centerY: 8 * iconBox.s; radiusX: iconBox.rx * iconBox.s; radiusY: iconBox.ry * iconBox.s; startAngle: 12; sweepAngle: 156 }
                }
            }
        }
        Shape {  // solid host world
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: root.foreground
                strokeColor: "transparent"
                PathAngleArc { centerX: 8 * iconBox.s; centerY: 8 * iconBox.s; radiusX: 3.1 * iconBox.s; radiusY: 3.1 * iconBox.s; startAngle: 0; sweepAngle: 360 }
            }
        }
        Shape {  // bold orbiting exoplanet bead
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: root.foreground
                strokeColor: "transparent"
                PathAngleArc { centerX: iconBox.beadX * iconBox.s; centerY: iconBox.beadY * iconBox.s; radiusX: 1.75 * iconBox.s; radiusY: 1.75 * iconBox.s; startAngle: 0; sweepAngle: 360 }
            }
        }

    }

    MouseArea {
        anchors.fill: parent
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onPressed: function (m) { root.pressed(m.button) }
    }
}
