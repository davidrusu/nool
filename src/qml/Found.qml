import QtQuick

// Words that a search has found, lit behind the text. The ones it is at stand out.
Rectangle {
    required property var modelData
    property var th
    objectName: modelData.on ? "found" : "alsoFound"
    x: modelData.x - 1; y: modelData.y; width: modelData.w + 2; height: modelData.h
    radius: 3
    color: th.accent3
    opacity: modelData.on ? 0.6 : 0.2
}
