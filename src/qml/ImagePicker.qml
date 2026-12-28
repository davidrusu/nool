import QtQuick
import QtQuick.Dialogs

// Basecamp 0.4.x's image picker (its bridge has no pickFile): the system dialog. Only the
// chosen file's URL leaves this file; the backend reads it.
FileDialog {
    signal picked(string url)
    // A Typst document reads data too.
    property bool anyFile: false
    title: anyFile ? "Insert a file" : "Insert image"
    nameFilters: anyFile ? ["Pictures and data (*.png *.jpg *.jpeg *.svg *.csv *.json *.yaml *.yml *.toml *.xml *.txt *.typ *.bib)"]
                      : ["Images (*.png *.jpg *.jpeg)"]
    fileMode: FileDialog.OpenFile
    // Created with no parent object (see NoolView's imagePicker), so it has no
    // window to parent to and shows free-standing.
    onAccepted: picked(selectedFile.toString())
}
