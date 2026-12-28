import QtQuick

// Under a word that is in no dictionary.
Image {
    required property var modelData
    property bool light: true
    objectName: "misspelt"
    x: modelData.x; y: modelData.y + modelData.h - 2
    // Drawn four times as large as it shows.
    width: modelData.w * 4; height: 14
    scale: 0.25
    transformOrigin: Item.TopLeft
    source: "marks/wave-" + (light ? "light" : "dark") + ".png"
    fillMode: Image.TileHorizontally
    mipmap: true
}
