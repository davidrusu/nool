import QtQuick
import QtTest

// The view makes the file dialog only when it is asked for, so nothing else notices that it cannot.
TestCase {
    name: "picker"
    function test_it_can_be_made() {
        var c = Qt.createComponent("../src/qml/ImagePicker.qml")
        compare(c.status, Component.Ready, c.errorString())
        var picker = c.createObject(null)
        verify(!/csv/.test(picker.nameFilters[0]))
        picker.anyFile = true
        verify(/csv/.test(picker.nameFilters[0]))
        picker.destroy()
    }
}
