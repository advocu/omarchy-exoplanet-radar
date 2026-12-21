// BarWidget.qml — Exoplanet Radar bar content: small vector icon (star dot + thin ring +
// orbiting dot) + confirmed non-disputed count (e.g. "6,429") + small dot when newCount > 0.
// Vector shapes scale cleanly with size. Pure QtQuick; Builder wraps it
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


    Row {
        id: row
        anchors.verticalCenter: parent.verticalCenter
        spacing: 5
        Item {
            width: root.size; height: root.size
            anchors.verticalCenter: parent.verticalCenter
            // vector icon drawn with rectangles/borders: stays crisp when `size` changes
            Rectangle {
                anchors.centerIn: parent
                width: root.size - 2; height: width; radius: width / 2
                color: "transparent"; border.width: 1; border.color: root.foreground; opacity: 0.6
            }
            Rectangle {
                anchors.centerIn: parent
                width: 3.2; height: 3.2; radius: 1.6
                color: root.foreground
            }
            Rectangle {
                readonly property real r: (root.size - 2) / 2
                width: 2.8; height: 2.8; radius: 1.4
                color: root.foreground
                x: parent.width / 2 + r * 0.707 - 1.4
                y: parent.height / 2 - r * 0.707 - 1.4
            }
        }
        Text {
            id: label
            visible: root.showCount
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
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
