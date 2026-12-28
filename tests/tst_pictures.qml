import QtQuick
import QtTest
import "../src/qml"

// Pictures.qml, over a store that has as little room as Basecamp's has much.
TestCase {
    name: "Pictures"
    property var there: []
    property var asked: []
    Pictures {
        id: pictures
        most: 3
        store: ({
            sourceFor: function(d) {
                if (there.indexOf(d) >= 0) return "image://" + d
                if (d === "bad" || there.length >= 3) return ""
                there = there.concat([d])
                return "image://" + d
            },
            release: function(u) { there = there.filter(function(d) { return "image://" + d !== u }) },
        })
    }
    function init() { there = []; pictures.kept.clear(); pictures.all.size = 0; pictures.makeRoom = function() { return false } }

    function test_one_that_two_show_stays_for_the_other() {
        var a = pictures.take("a")
        compare(pictures.take("a"), a)
        pictures.drop(a)
        compare(there, ["a"])
        pictures.drop(a)
        compare(there, [])
        pictures.drop(a)
        pictures.drop("")
        compare(pictures.all.size, 0)
    }
    function test_there_is_always_room_for_another() {
        var old = ["a", "b", "c"].map(function(d) { return pictures.take(d) })
        pictures.makeRoom = function() { if (old.length === 0) return false; pictures.drop(old.shift()); return true }
        compare(pictures.take("d"), "image://d")
        compare(there, ["b", "c", "d"])
        // With nothing left to let go of there is none, and that is all.
        old = []
        compare(pictures.take("e"), "")
        compare(pictures.take("bad"), "")
        compare(pictures.kept.size, 3)
        compare(pictures.take(undefined), "")
    }
}
