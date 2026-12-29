import QtQuick
import QtTest
import "../src/qml/Markup.js" as Markup
import "../src/qml/KbText.js" as KbText

// Typst written as if it were text: `|` is the caret, `[` and `]` in `pick` cases what is chosen.
TestCase {
    name: "markup"

    function did(t, e) { return e ? t.substring(0, e.pos) + e.inserted + t.substring(e.pos + e.removed) : t }
    function at(t) { var i = t.indexOf("|"); return { t: t.replace("|", ""), i: i } }
    function chosen(t) { var a = t.indexOf("«"), b = t.indexOf("»") - 1; return { t: t.replace(/[«»]/g, ""), a: a, b: b } }

    function test_typed_data() {
        return [
            { tag: "a letter", t: "ab|c", c: "x", to: "abxc" },
            { tag: "in bold", t: "a *b|* c", c: "x", to: "a *bx* c" },
            { tag: "a label of an equation of lines", t: "$ x &= y \\\n &= z $ <eq-m|", c: ">", to: "$ x &= y \\\n &= z $ <eq-m>" },
            { tag: "of a heading", t: "Text\n= A b <a|", c: ">", to: "Text\n= A b <a>" },
            { tag: "and of nothing", t: "= A\n\nText <a|", c: ">", to: "= A\n\nText \\<a>" },
            { tag: "a star is one until it is ended", t: "a |", c: "*", to: "a \\*" },
            { tag: "and bold then", t: "a \\*b c|", c: "*", to: "a *b c*" },
            { tag: "two of them, by habit", t: "a \\**b*|", c: "*", to: "a *b*" },
            { tag: "an underscore too", t: "a \\_b|", c: "_", to: "a _b_" },
            { tag: "not from within a word", t: "the \\_private and my|var", c: "_", to: "the \\_private and my\\_var" },
            { tag: "a name goes on", t: "a _b my_|", c: "v", to: "a \\_b my\\_v" },
            { tag: "an item has its sign", t: "- a\n- -|", c: " ", to: "- a\n- " },
            { tag: "or becomes one of another kind", t: "1. a\n  + -|", c: " ", to: "1. a\n  - " },
            { tag: "of numbers", t: "- a\n  - 1.|", c: " ", to: "- a\n  1. " },
            { tag: "with its box", t: "1. ☐ -|", c: " ", to: "- ☐ " },
            { tag: "a box", t: "[ ]|", c: " ", to: "- ☐ " },
            { tag: "of an item", t: "- [x]|", c: " ", to: "- ☑ " },
            { tag: "has its box", t: "- ☐ a\n- ☐ [ ]|", c: " ", to: "- ☐ a\n- ☐ " },
            { tag: "and its sign", t: "- ☐ a\n- ☐ -|", c: " ", to: "- ☐ a\n- ☐ " },
            { tag: "a star in a word is a star", t: "a|b", c: "*", to: "a\\*b" },
            { tag: "over the end of bold", t: "a *b|*", c: "*", to: "a *b*" },
            { tag: "a second star changes nothing", t: "a *|*", c: "*", to: "a **" },
            { tag: "nor one after the end", t: "a *b*|", c: "*", to: "a *b*" },
            { tag: "a dash and a space begin an item", t: "-|", c: " ", to: "- " },
        ]
    }
    // Text that repeats itself: a letter typed is where the caret is, and the caret between the same letters after.
    function test_diff_and_caret() {
        var d = KbText.diff("a the", "a tthe", 3)
        compare([d.pos, d.removed, d.inserted].join(), "2,0,t")
        d = KbText.diff("a tthe", "a the", 2)
        compare([d.pos, d.removed, d.inserted].join(), "2,1,")
        compare(KbText.moved("We weigh a thin the sample", "We weigh the sample", 16), 9)
        compare(KbText.moved("Alpha one two. BravoONE five six.", "Alpha uno dos tres. BravoONE cinco seis.", 23), 28)
    }
    function test_typed_through() {
        var t = "", p = 0, s = "the _private field and my_var and _it is_ **bold** so 2 * 3 *b*"
        s.split("").forEach(function(c) {
            var e = Markup.typed(t, p, c) || Markup.change(t, p, p, c)
            t = did(t, e)
            p = e.caret
        })
        compare(t, "the \\_private field and my\\_var and _it is_ *bold* so 2 \\* 3 *b*")
        compare(p, t.length)
    }
    function test_typed(d) {
        // Nothing: it goes in as it is.
        var c = at(d.t), e = Markup.typed(c.t, c.i, d.c) || { pos: c.i, removed: 0, inserted: d.c }
        compare(did(c.t, e), d.to)
    }

    function test_change_data() {
        return [
            { tag: "a letter in bold", t: "a *b«c»* d", put: "", to: "a *b* d" },
            { tag: "all that is bold", t: "a *«bc»* d", put: "", to: "a  d" },
            { tag: "one bracket of two", t: "See [12«]»", put: "", to: "See \\[12" },
            { tag: "the first of them", t: "See «[»12] ok", put: "", to: "See 12\\] ok" },
            { tag: "bold put before a letter", t: "some «»word", put: "*big*", to: "some #strong[big]word" },
            { tag: "bold among words", t: "some «» word", put: "*big*", to: "some *big* word" },
            { tag: "both", t: "a«[12]» b", put: "", to: "a b" },
            { tag: "beside brackets", t: "f[1](x)[2] «b»c", put: "", to: "f[1](x)[2] c" },
            { tag: "in brackets in bold", t: "*a [b«c»] d*", put: "", to: "*a [b] d*" },
            { tag: "not one of a content", t: "#link(\"u\")[ab«]»", put: "", to: "#link(\"u\")[ab]" },
            { tag: "from bold into plain", t: "a *b«c* d»e", put: "", to: "a #strong[b]e" },
            { tag: "a formula whole", t: "x «$y^2$» z", put: "", to: "x  z" },
            { tag: "written over", t: "x «y» z", put: "ab", to: "x ab z" },
        ]
    }
    function test_change(d) { var c = chosen(d.t); compare(did(c.t, Markup.change(c.t, c.a, c.b, d.put)), d.to) }

    function test_mark_data() {
        return [
            { tag: "a word", t: "a «bc» d", s: "b", to: "a *bc* d" },
            { tag: "off again", t: "a *«bc»* d", s: "b", to: "a bc d" },
            { tag: "inside a word", t: "a«b»c", s: "b", to: "a#strong[b]c" },
            { tag: "an address", t: "see «https://a.b/c» d", s: "b", to: "see #strong[https://a.b/c] d" },
            { tag: "italic in bold", t: "*a «b» c*", s: "i", to: "*a _b_ c*" },
        ]
    }
    function test_mark(d) { var c = chosen(d.t); compare(did(c.t, Markup.mark(c.t, c.a, c.b, d.s)), d.to) }

    function test_enter_data() {
        return [
            { tag: "parts a paragraph", t: "ab|cd", to: "abcd", split: 2 },
            { tag: "parts bold in two", t: "*ab|cd*", to: "*ab**cd*", split: 4 },
            { tag: "goes on with a list", t: "- a|", to: "- a\n- " },
            { tag: "and counts", t: "1. a|", to: "1. a\n2. " },
            { tag: "ends a list", t: "- a\n- |", to: "- a", split: 3 },
            { tag: "or parts it", t: "- a\n- |\n- b", to: "- a- b", split: 3 },
            { tag: "at its beginning", t: "- |\n- b", to: "- b", split: 0 },
        ]
    }
    function test_enter(d) { var c = at(d.t), e = Markup.enter(c.t, c.i); compare(did(c.t, e), d.to); compare(e.split, d.split) }

    function test_lone_marks() {
        var on = function(t) { return Markup.taken(t, Markup.loneMarks(t)) }
        compare(on("It is #lam * 2 in all, a*b."), "It is #lam \\* 2 in all, a*b.")
        compare(on("It is #lam *big* and _so_ \\* `*`"), "It is #lam *big* and _so_ \\* `*`")
    }
    function test_lines() {
        compare([Markup.fromMark("x\n- ☐ a\n- ☐ b", 6, 13), Markup.fromMark("- a b", 2, 4), Markup.fromMark("= a\nb", 2, 5)], [2, 2, 2])
        compare(["run `make te` now", "a `b c` d", "a `b c` d"].map(function(t, i) { return Markup.along(t, [9, 0, 3][i], [17, 4, 6][i]).text }), ["` te` now", "a `b`", "b c"])
        compare(did("ab", Markup.setLine("ab", 1, "=")), "= ab")
        compare(did("= ab", Markup.setLine("= ab", 3, "=")), "ab")
        compare(did("- a", Markup.indent("- a", 3, 1)), "  - a")
        var some = Markup.indentAll("- a\n- b\nx\n- c", 2, 13, 1)
        compare(did("- a\n- b\nx\n- c", some), "  - a\n  - b\nx\n  - c"); compare([some.from, some.to], [4, 19])
        compare(did("  - a\n- b\n  - c", Markup.indentAll("  - a\n- b\n  - c", 4, 15, -1)), "- a\n- b\n- c")
        compare(did("1. a\n  - b\n  - ", Markup.indent("1. a\n  - b\n  - ", 15, -1)), "1. a\n  - b\n2. ")
        compare(Markup.indent("1. a\n  - b\n  - ", 15, -1).caret, 14)
        compare(did("- a\n  - b", Markup.indent("- a\n  - b", 9, -1)), "- a\n- b")
        compare(did("    - a", Markup.indent("    - a", 6, -1)), "  - a")
        var n = Markup.indent("1. a\n2. b\n3. c", 9, 1)
        compare(did("1. a\n2. b\n3. c", n), "1. a\n  + b\n+ c"); compare(n.caret, 10)
        // Another's row below is not gone into, and a figure gets a row before its caption.
        var g = "#table(\n  columns: (auto, auto),\n  [a], [b],\n  [c], [d],\n)", p = g.indexOf("[b") + 2
        compare(did(g, Markup.nextCell(g, p, 1, true)), g.replace("[d]", "[d],\n  [], []")); compare(Markup.nextCell(g, p, 1).inserted, "")
        var f = "#figure(table(columns: 2, [a], [b]), caption: [c])"
        compare(did(f, Markup.nextCell(f, f.indexOf("[b]") + 2, 1)), "#figure(table(columns: 2, [a], [b],\n  [], []), caption: [c])")
        // A row that was new here as a column went.
        var had = "#table(\n  columns: (auto, auto, auto),\n  [a], [x], [b],\n  [1], [2], [3],\n)", has = "#table(\n  columns: (auto, auto),\n  [a], [b],\n  [1], [2], [3],\n)"
        compare(Markup.taken(has, Markup.evened(has, 45, had).steps), "#table(\n  columns: (auto, auto),\n  [a], [b],\n  [1], [3],\n)")
        compare(did("a\nb", Markup.eachLine("a\nb", 0, 3, function(l) { return Markup.asItem(l, "-") })), "- a\n- b")
        verify(Markup.isItem("3. x", "+") && !Markup.isItem("= x", "-"))
    }
    function test_beside() {
        var walk = function(t, dir) {
            var out = "", p = dir > 0 ? 0 : t.length
            for (var n = 0; n < 40; n++) { var q = Markup.beside(t, p, dir); if (q < 0) return out; out += q + " "; p = q }
        }
        compare(walk("a *b*", 1), "1 2 4 ")
        compare(walk("a *b*", -1), "3 1 0 ")
        compare(walk("- a\n- b", 1), "3 6 7 ")
        compare(walk("- a\n- b", -1), "6 3 2 ")
        compare(walk("x $y^2$", 1), "1 2 3 4 5 6 7 ")
        compare(walk("#link(\"a\")[hi]", -1), "12 11 ")
        compare(walk("a `b", -1), "3 2 1 0 ")
        compare(walk("  a  b  ", -1), "7 6 5 3 2 ")
        compare(walk("a `bc` d", -1), "7 6 4 3 1 0 ")
        var i = table.indexOf("b]"), q = Markup.beside(table, i, -1)
        compare(table.substring(q - 4, q), "One*")
    }
    function test_formulas() {
        var f = function(t) { var c = at(t), f = Markup.formulaAt(c.t, c.i, c.i); return f ? c.t.substring(f.from, f.to) : "" }
        compare([f("a $x|$ b"), f("a |$x$"), f("a $x$|"), f("$|$"), f("a $x| b")], ["$x$", "", "", "$$", ""])
        compare(f("#table(columns: 2, [a], [$x|^2$])"), "$x^2$")
        compare(f("- *a $x_|1$*"), "$x_1$")
        // Written in as it is, whatever it would be outside.
        compare(did("a $x$", Markup.change("a $x$", 4, 4, "*")), "a $x*$")
        compare(Markup.typed("a $x$", 4, "_"), null)
        // A name of code keeps its underscore, in a cell as well.
        var cell = "#table(\n  columns: 1,\n  [#speed],\n)", in_ = cell.indexOf("]")
        compare(did(cell, Markup.typed(cell, in_, "_")), cell.replace("speed", "speed_"))
        cell = cell.replace("speed", "speed_")
        compare(did(cell, Markup.typed(cell, in_ + 1, "o") || Markup.change(cell, in_ + 1, in_ + 1, "o")), cell.replace("speed_", "speed_o"))
        // What is pasted beside its like gets a label of its own.
        var taken = function(n) { return ["a", "a-2", "b.c"].indexOf(n) >= 0 }
        compare(Markup.relabel("#figure([x]) <a>\n\nSee @a. And @ab, #link(<b.c>)[there].", taken), "#figure([x]) <a-3>\n\nSee @a-3. And @ab, #link(<b.c>)[there].")
        compare(Markup.relabel("$ x $ <new>", taken), "$ x $ <new>")
        taken = function(n) { return ["e-1", "e-2"].indexOf(n) >= 0 }
        compare(Markup.relabel("$a$ <e-1>\n$b$ <e-2>\nSee @e-1 and @e-2.", taken), "$a$ <e-3>\n$b$ <e-4>\nSee @e-3 and @e-4.")
        var type = function(t) { var c = at(t), e = Markup.dollar(c.t, c.i); return did(c.t, e).substring(0, e.caret) + "|" + did(c.t, e).substring(e.caret) }
        compare(type("a |"), "a $|$")
        compare(type("$|$"), "$ | $")
        compare(type("$ x| $"), "$ x $|")
        compare(type("$ x $|"), "$ x $|")
        compare(type("$x|$ b"), "$x$| b")
        compare(type("$x|y$"), "$x\\$|y$")
    }
    function test_ends_in_code() {
        verify(Markup.endsInCode("a #x") && Markup.endsInCode("#table([a])") && Markup.endsInCode("#let a = 1"))
        verify(!Markup.endsInCode("a $x$") && !Markup.endsInCode("#x a") && !Markup.endsInCode("*a*") && !Markup.endsInCode(""))
    }
    readonly property string table: "#table(\n  columns: 2,\n  [*One*], [b],\n)"
    function test_a_table_is_written_in() {
        var c = chosen(table.replace("One", "«One»")), e = Markup.change(c.t, c.a, c.b, "S")
        compare(did(c.t, e), table.replace("One", "S"))
        compare(did(table, Markup.mark(table, table.indexOf("b]"), table.indexOf("b]") + 1, "b")), table.replace("[b]", "[*b*]"))
        var p = table.indexOf("b]") + 1
        compare(did(table, Markup.enter(table, p)), table.replace("[b]", "[b \\\n]"))
        var on = Markup.nextCell(table, table.indexOf("One"), 1)
        compare(table.substring(on.from, on.to), "b")
        var row = Markup.nextCell(table, p, 1), t = did(table, row)
        compare(t, table.replace("[b],", "[b],\n  [], [],"))
        compare(row.caret, t.indexOf("[]") + 1)
        compare(Markup.nextCell("- a", 2, 1), null)
    }
    // Rows and columns come and go, around the cell that has the caret.
    function test_a_table_grows_and_shrinks() {
        var t = "a\n#table(\n  columns: 2,\n  [A], [B],\n  [c], [d],\n)", at = function(s) { return t.indexOf(s) }
        function does(p, what, out) { var e = Markup.reshape(t, p, what, out), d = e.steps.reduce(did, t); return d.substring(0, e.caret) + "|" + d.substring(e.caret) }
        compare(does(at("A"), "row", false), t.replace("[B],", "[B],\n  [|], [],"))
        compare(does(at("A"), "row", true), "a\n#table(\n  columns: 2,\n  [|c], [d],\n)")
        compare(does(at("d]"), "row", true), "a\n#table(\n  columns: 2,\n  [A], [|B],\n)")
        compare(does(at("A"), "column", false), "a\n#table(\n  columns: (auto, auto, auto),\n  [A], [|], [B],\n  [c], [], [d],\n)")
        compare(does(at("d]"), "column", true), "a\n#table(\n  columns: (auto,),\n  [A],\n  [|c],\n)")
        compare(does(at("d]"), "above", false), "a\n#table(\n  columns: 2,\n  [A], [B],\n  [|], [],\n  [c], [d],\n)")
        compare(does(at("B"), "above", false), "a\n#table(\n  columns: 2,\n  [|], [],\n  [A], [B],\n  [c], [d],\n)")
        compare(does(at("d]"), "before", false), "a\n#table(\n  columns: (auto, auto, auto),\n  [A], [], [B],\n  [c], [|], [d],\n)")
        compare(does(at("c]"), "before", false), "a\n#table(\n  columns: (auto, auto, auto),\n  [], [A], [B],\n  [|], [c], [d],\n)")
        t = "#table(\n  columns: 2,\n  table.header([A], [B]),\n  [c], [d],\n)"
        compare(does(at("A"), "row", false), "#table(\n  columns: 2,\n  table.header([A], [B]),\n  [|], [],\n  [c], [d],\n)")
        t = "#table(columns: (1fr, auto), [A], [B])"
        compare(does(at("B"), "column", true), "#table(columns: (1fr,), [|A])")
        compare(Markup.reshape(t, at("B"), "row", true), null)
        // Two at once: both columns; a row gets the cell the other's column has in it; what was on its way
        // to a cell that is gone is found.
        t = "#table(\n  columns: (auto, auto),\n  [A], [B],\n  [c], [d],\n)"
        var one = Markup.reshape(t, at("A"), "column").steps, two = Markup.reshape(t, at("d]"), "column").steps
        compare(one[2].inserted + two[2].inserted, ", auto, auto"); verify(one[2].pos < two[2].pos && one[2].removed + two[2].removed === 0)
        t = "#table(\n  columns: (auto, auto, auto),\n  [A], [], [B],\n  [e], [f],\n  [c], [], [d],\n)"
        // The new column is where it is new, also when something is in it already.
        var before = "#table(\n  columns: (auto, auto),\n  [a], [b],\n  [1], [2],\n  [3], [4],\n)", now = "#table(\n  columns: (auto, auto, auto),\n  [a], [], [b],\n  [1], [5], [2],\n  [3], [4],\n)"
        compare(Markup.taken(now, Markup.evened(now, 60, before).steps), now.replace("[3], [4]", "[3], [], [4]"))
        var even = Markup.evened(t, at("f]") + 1)
        compare(even.steps.reduce(did, t), t.replace("[e], [f]", "[e], [], [f]")); compare(even.caret, at("f]") + 1 + 4)
        compare(Markup.evened(t.replace("[e], [f]", "[e], [], [f]"), 0), null)
        t = "#table(\n  columns: (auto, auto),\n  [A], [B] at the shop, so,\n  [c], [d],\n)"
        var out = Markup.outOfCells(t, at("shop"))
        compare(out.text, "at the shop, so"); compare(did(t, out), t.replace(" at the shop, so", " ")); compare(out.near, at("] at"))
        compare(Markup.outOfCells(t, at("d]")), null)
        // A comma that was typed is not the table's.
        ;[["[A] by eye, twice, [B]", "by eye, twice"], ["[A]by eye,, [B]", "by eye,"], ["[A], x [B]", "x"], ["[A], x, [B]", "x,"], ["[A], [B] x,", "x"], ["[A], [B]x", "x"]].forEach(function(c) {
            var s = "#table(\n  columns: (auto, auto),\n  " + c[0] + "\n)", o = Markup.outOfCells(s, s.indexOf(c[1]) + 1)
            compare(o.text, c[1])
            verify(Markup.tableAt(did(s, o), 3)); verify(!/,\s*,/.test(did(s, o)), did(s, o))
        })
        compare(Markup.tableAt("#table([a])", 0), null)
        // Taken out over cells, those stay.
        t = "#table(\n  columns: 2,\n  [*One*], [b],\n  [cc], [d],\n)"
        compare(did(t, Markup.change(t, at("ne*"), at("c]"), "")), "#table(\n  columns: 2,\n  [*O*], [],\n  [c], [d],\n)")
    }
    function test_where_one_goes_on() {
        verify(Markup.endsIndex("H#sub[2]O", 7)); verify(!Markup.endsIndex("H#sub[2]O", 6)); verify(!Markup.endsIndex("a [2] b", 4))
        compare(Markup.pastLabel("$ a $ <eq-x>", 5), 12); compare(Markup.pastLabel("$ a $ <eq-x> on", 5), 12); compare(Markup.pastLabel("$a$ or", 3), 3)
    }
    // Code from elsewhere is Typst's, and a list of words with a sign is not.
    function test_what_is_foreign() {
        verify(!Markup.foreign("#let twice(x) = {\n  let y = x * 2\n  y\n}")); verify(!Markup.foreign("#figure(\n  table())"))
        verify(Markup.foreign("#letters are not")); verify(Markup.foreign("# Heading\ntext")); verify(Markup.foreign("a * b"))
    }
    // What stays of a text is not written anew.
    function test_the_least() {
        function does(was, put) { var all = Markup.least(3, was, put); compare(all.reduce(did, "at " + was + " end"), "at " + put + " end"); return all.map(function(e) { return [e.pos, e.removed, e.inserted] }) }
        compare(does("word", "*word*"), [[7, 0, "*"], [3, 0, "*"]])
        compare(does("*word*", "word"), [[8, 1, ""], [3, 1, ""]])
        compare(does("one", "one more"), [[6, 0, " more"]])
        compare(does("30%", "50%"), [[3, 1, "5"]])
        compare(does("aaa", "aa"), [[5, 1, ""]])
        compare(does("same", "same"), [[7, 0, ""]])
        compare(does("cat", "dog"), [[3, 3, "dog"]])
        compare(does("ab", '#link("x")[ab]'), [[5, 0, "]"], [3, 0, '#link("x")[']])
    }
    // A star that ends nowhere is a star.
    function test_a_lone_star() {
        var t = "It is 5 * 3 for each.", e = Markup.enter(t, t.length)
        compare(did(t, e), t.replace("*", "\\*"))
        compare(did("5 **", Markup.typed("5 **", 3, " ")), "5 \\* ")
        compare(did("The [[", Markup.change("The [[", 5, 6, "")), "The [")
    }
    function test_plain_text_from_elsewhere() {
        compare(Markup.literal("We did 2 * 3 runs.\n- 4 #a // $5 a@b.org"), "We did 2 \\* 3 runs. \\\n\\- 4 \\#a /\\/ \\$5 a\\@b.org")
        compare(Markup.literal("see https://a.b/c_d"), "see https://a.b/c_d")
        compare(Markup.literal("a\n\nb"), "a\n\nb")
    }
    // And back.
    function test_plain_text_for_elsewhere() {
        compare(Markup.bareText("So #align(center, image(\"a.png\")) it is"), "So  it is")
        compare(Markup.bareText("= A *b*\n\nmail jo\\@x.org \\#12, \\$5 \\\n- *it* _is_ `raw_x` $x^2$ #link(\"https://x.org\")[here] <l>"), "A b\n\nmail jo@x.org #12, $5\n- it is raw_x $x^2$ here (https://x.org) ")
        compare(Markup.bareText("#table(\n  columns: 2,\n  table.header([*A*], [B]),\n  [1], [2 \\$],\n)"), "A\tB\n1\t2 $")
        compare(Markup.bareText("+ a\n+ b\n\n#line(length: 100%)"), "1. a\n2. b\n\n---")
        compare(Markup.bareText("```py\nx = 1\n```"), "x = 1")
        compare(Markup.bareText("so#footnote[a note] [it]"), "so (a note) [it]")
        compare(Markup.bareText("#let x = 5"), "#let x = 5")
        function eight(from, to) { return from === 3 && to === 11 ? "8" : "" }
        compare(Markup.bareText("So #(x * 2) or #y", eight), "So 8 or #y")
        compare(Markup.withLabel("#figure(rect()) <a> x", 0, 15), 19)
        compare(Markup.withLabel("a #figure(rect()) <a> x", 0, 17), 17)
        verify(Markup.refAt("a @b c", 3) && !Markup.refAt("a @b c", 0))
        compare(Markup.bareText("#let x = 5\n\n#set text(red)\n\nWords", null), "Words")
        compare(Markup.bareText("#table(columns: 2, ..(1, 2).map(n => ([#n], [#(n * n)])))", function(from, to) { return from === 0 ? "1\t1\n2\t4" : "no" }), "1\t1\n2\t4")
        compare(Markup.bareText("See @a-b.", function(from, to) { return from === 4 && to === 8 ? "Figure\u00a01" : "" }), "See Figure 1.")
        compare(Markup.bareText("#figure(table(columns: 2, [a], [b]), caption: [Two *by* two])"), "a\tb\nTwo by two")
        compare(Markup.bareText("so #table(columns: 2, [a $b$], [#c])", function(from, to) { return from === 32 && to === 34 ? "5" : "no" }), "so a $b$\t5")
    }
    function test_what_goes_along() {
        var t = "= So it #emph[is].#footnote[A note.]"
        compare(JSON.stringify(Markup.whole(t, 2, t.indexOf(".") + 1)), JSON.stringify({ from: 0, to: t.length }))
        compare(JSON.stringify(Markup.whole(t, 4, 6)), JSON.stringify({ from: 4, to: 6 }))
        ;["A line.#footnote[Low note.]", "It is #k", "- an item with #(n * 2)", "so #f(\")\")"].forEach(function(t) { verify(Markup.isSaid(t), t) })
        ;["#f[a]", "It is #", "It is #f(2", "So #f[a", "It #let a = 1", "```\na\n```"].forEach(function(t) { verify(!Markup.isSaid(t), t) })
    }
    function test_cells_are_poured() {
        var t = "#table(\n  columns: 2,\n  table.header([*A*], [*B*]),\n  [], [],\n)", p = t.indexOf("*A*") + 1
        compare(did(t, Markup.pour(t, p, "x\ty\n1\t#2\n")), "#table(\n  columns: 2,\n  table.header([*x*], [*y*]),\n  [1], [\\#2],\n)")
        var big = did(t, Markup.pour(t, p, "a\tb\tc\n1\t2\t3\n4\t5\t6")), g = Markup.tableAt(big, 0)
        compare([g.wide, g.cells.length, g.cells.map(function(c) { return big.substring(c.from, c.to).replace(/\*/g, "") }).join("")], [3, 9, "abc123456"])
        verify(big.indexOf("[*c*]") > 0, "headed like the others: " + big)
        compare(Markup.pour("so", 1, "a\tb"), null)
    }
    function test_parts() {
        var t = "one\n\n#f[\n\n x]\n\n```\n\n```\n\ntwo", at = 0
        var got = Markup.parts(t).map(function(p) { var s = t.substring(at, p.from); at = p.to; return s }).concat([t.substring(at)])
        compare(got, ["one", "#f[\n\n x]", "```\n\n```", "two"])
    }
    // What Markdown has a sign for, by habit.
    function test_habits() {
        var write = function(t, c) { var p = at(t); return did(p.t, Markup.typed(p.t, p.i, c)) }
        compare(write(">|", " "), "#quote(block: true)[]")
        compare(write("so [it](https://x.org/a|", ")"), 'so #link("https://x.org/a")[it]')
        compare(Markup.typed("so (it", 6, ")"), null)
        compare(write("a ~~no~|", "~"), "a #strike[no]")
        compare(did("---", Markup.enter("---", 3)), "#line(length: 100%)")
        compare(write("``|", "`"), "```\n```")
        // What is only text to its writer.
        compare(write("takes ~|", "5"), "takes \\~5")
        // Taken out of a listing, or out of code, the caret stays where it was.
        var list = "```proto\n  a = 1;     // one\n  b = 2;\n}\n```", e = Markup.change(list, 20, 21, "")
        compare([Markup.taken(list, [e]), e.caret], [list.replace("     //", "    //"), 20])
        e = Markup.change("so `abcd` it", 5, 6, ""); compare([e.pos, e.removed, e.inserted, e.caret], [5, 1, "", 5])
        e = Markup.change("so `abcd` it", 5, 7, "x"); compare([Markup.taken("so `abcd` it", [e]), e.caret], ["so `axd` it", 6])
        compare(write("*|*", "/"), "*\\/*"); compare(Markup.pastLabel("#figure(a) <l>", 10), 14); compare(Markup.pastLabel("so (a) <l>", 6), 6)
        compare(did("a /b", Markup.mark("a /b", 2, 4, "b")), "a *\\/b*")
        compare(write("- ``|", "`").indexOf("- ```\n```"), 0)
        compare(write("T~|", "4"), "T\\~4"); compare(write("see https://x.org/~|", "a"), "see https://x.org/~a"); compare(write("see https://x.org/a|", "_"), "see https://x.org/a_")
        // A price is closed by a second dollar, and is a formula then.
        function dollar(t) { var p = at(t); return did(p.t, Markup.dollar(p.t, p.i)) }
        compare(dollar("of \\$2 pi|"), "of $2 pi$"); compare(dollar("\\$2 x\\_1|"), "$2 x_1$"); compare(dollar("\\$5 and \\$2x|"), "\\$5 and $2x$")
        compare(dollar("\\$20 and |"), "\\$20 and $$"); compare(dollar("\\$20-|"), "\\$20-$$"); compare(dollar("\\$20/|"), "\\$20/$$"); compare(dollar("about ~|"), "about \\~$$")
        // Letters between < and > are a label only behind what can have one.
        compare(write("need <x|", ">"), "need \\<x>"); compare(write("a<b|", ">"), "a\\<b>"); compare(write("so <|", "5"), "so \\<5"); compare(write("to <tomas|", "@"), "to \\<tomas\\@")
        compare(Markup.typed("$ x $ <eq", 9, ">"), null); compare(Markup.typed("= Two <two", 10, ">"), null)
        compare(write("1:2 ~|", " "), "1:2 \\~ ")
        compare(Markup.formula("salinity"), '$"salinity"$'); compare(Markup.formula("alpha"), "$alpha$"); compare(Markup.formula("x^2"), "$x^2$"); compare(Markup.formula("x"), "$x$")
        compare(write("ana|", "@"), "ana\\@")
        compare(write("and/|", "/"), "and/\\/")
        compare(Markup.typed("https:/", 7, "/"), null)
        compare(Markup.typed("= Two <two>", 11, " "), null)
        compare(Markup.typed("so $x$ <two>", 12, " "), null)
    }
    function test_what_stands_alone() {
        verify(Markup.endsAlone("#table([a])") && Markup.endsAlone("a\n#figure(x) <b>") && Markup.endsAlone("```\na\n```") && Markup.endsAlone("#quote(block: true)[a]"))
        verify(!Markup.endsAlone("a") && !Markup.endsAlone("") && !Markup.endsAlone("#link(\"a\")[b]") && !Markup.endsAlone("#table([a]) b") && !Markup.endsAlone("`a`") && !Markup.endsAlone("#f(1)"))
        verify(Markup.computes("#let a = 1") && Markup.computes("is #f(3)") && !Markup.computes("a #link(\"b\")[c] \\#5"))
    }
    function test_what_the_page_says() {
        var t = "= A\nSome *bold* words, a #link(\"https://table.org\")[link], $x^2$ \\#5 #n // no\n#let a = 1", s = Markup.said(t)
        compare(s.text, "A\nSome bold words, a link, x^2 #5 \uFFFC  ")
        compare(s.at.length, s.text.length + 1)
        ;["bold", "words", "link", "x^2", "5"].forEach(function(w) { compare(t.substr(s.at[s.text.indexOf(w)], w.length), w) })
        compare(Markup.said("#table(columns: 2, [*One*], [Two])").text, "One\nTwo\n")
        // Words, and what is done to them, leave the markup alone.
        var u = "a #link(\"b\")[link x] *y*", l = u.indexOf("link x")
        compare([Markup.word(u, 1, 1), Markup.word(u, l + 4, 1), Markup.word(u, l + 6, 1), Markup.word(u, u.length, 1)], [l + 4, l + 6, u.indexOf("y") + 1, -1])
        compare([Markup.word(u, l + 4, -1), Markup.word(u, l, -1), Markup.word(u, 0, -1)], [l, 0, -1])
        compare(did(u, Markup.recase(u, 1, "upper")), u.replace("[link", "[LINK"))
        compare(did("*one* two", Markup.recase("*one* two", 0, "capital")), "*One* two")
        compare(did("ab", Markup.transpose("ab", 1)), "ba")
        compare(Markup.transpose("a *b*", 3), null)
    }
    function test_enter_in_code() {
        var t = "```py\nif a:\n  b\n```", p = t.indexOf("b") + 1, e = Markup.enter(t, p)
        compare(did(t, e), "```py\nif a:\n  b\n  \n```")
        t = "```py\na\n\n```"
        e = Markup.enter(t, 8)
        compare(did(t, e), "```py\na\n```")
        compare(e.split, t.length - 1)
    }
    // Enter on an empty line of a quote, and in a caption.
    function test_out_of_what_a_call_has() {
        var q = "#quote(block: true)[a\n\n]", e = Markup.enter(q, q.length - 1)
        compare(did(q, e), "#quote(block: true)[a]")
        compare(e.split, q.length - 2)
        var f = '#figure(\n  image("a.png"),\n  caption: [A bird],\n) <a>', c = Markup.enter(f, f.indexOf("bird") + 4)
        compare([c.removed, c.inserted, f.substring(c.split)], [0, "", ""])
    }
    function test_foreign() {
        ["# A", "a **b** c", "> a", "- [ ] a", "a\tb\n1\t2", "\\section{a}", "$\\alpha$", "a\nb", "$5 to $6", "a <b> c", "ana@b.org", "- a"].forEach(function(t) { verify(Markup.foreign(t), t) })
        ;["A word, or 2 (so).", "https://a.b/c_d#e", "it's 5 - 3 = 2"].forEach(function(t) { verify(!Markup.foreign(t), t) })
        ;["= A", "- a\n- b", "```\na", "#let a = 1", "$ x $", "3. a"].forEach(function(t) { verify(Markup.begins(t), t) })
        ;["a", "-a", "$x$ is", "#link(\"a\")[b]"].forEach(function(t) { verify(!Markup.begins(t), t) })
        verify(Markup.isLatex("$x_{i}$") && Markup.isLatex("$\\pi$") && !Markup.isLatex("$x_i \\{ a$"))
    }
    function test_what_is_referred_to() {
        var all = Markup.referable(["= One way\ntext", "== Two *b* <two>", "$ a $", "so $b$ $ c $ <c>", '#figure(image("a"), caption: [A bird])'])
        compare(all.map(function(it) { return [it.kind, it.title, it.label, it.block, it.at].join() }),
                ["heading,One way,,0,9", "heading,Two b,two,1,10", "equation,a,,2,5", "equation,c,c,3,12", "figure,A bird,,4,38"])
        compare(Markup.newLabel(all[0], ["one-way"]), "one-way-2")
        compare(Markup.newLabel(all[2], []), "eq-1")
        compare(Markup.newLabel(all[2], ["eq-1"]), "eq-2")
        compare(Markup.newLabel(all[4], []), "a-bird")
    }
    function test_a_number_is_found_and_turned() {
        var of = function(t, n) { var f = Markup.settingOf(t, n); if (f) compare(t.substring(f.from, f.to), f.text); return f && f.raw !== "" ? f.raw + "|" + f.unit : f ? f.text : null }
        compare(of("#let a = 40", "a"), "40|")
        compare(of("#let ab = 40\n#let a = -0.5cm // so", "a"), "-0.5|cm")
        compare(of("#let a = 1; #let a = 2", "a"), "2|")
        compare(of("#let a = 1\n#let f(x) = {\n  let a = 5\n  a }", "a"), "1|")
        compare(of("#{\n  let left-over = 3\n}", "left-over"), "3|")
        ;["#let a = 4 * 2", "#let a = b", "// #let a = 4", "#let a = 4.at(1)", "#let xa = 4", "#let a = (4, 5)", "#let a = truest", "#let a = \"4\" + b"].forEach(function(t) { compare(of(t, "a"), null, t) })
        compare(of("#let a = \"x \\\" y\" // so", "a"), "\"x \\\" y\"")
        compare(of("#let a = true", "a"), "true")
        ;["40", " 4.5cm ", "false", "\"so\""].forEach(function(t) { verify(Markup.setting(t), t) })
        ;["", "4 cm", "a", "4;", "\"a\" + b", "\"a", "3 +"].forEach(function(t) { verify(!Markup.setting(t), t) })
        compare(Markup.turned("40", 3), "43")
        compare(Markup.turned("0.25", -5), "0.20")
        compare(Markup.turned("3", -9), "-6")
        compare(Markup.turned("-3", 9), "6")
        compare(Markup.turned("-0.3", 3), "0.0")
        compare(Markup.turned("0", -1), "-1")
        // By a hundredth of it, rounded up.
        compare([Markup.turned("100", 1), Markup.turned("101", 1), Markup.turned("700", 1), Markup.turned("10000", -2), Markup.turned("2.50", 1)], ["101", "103", "707", "9800", "2.53"])
    }
    function test_a_cell_of_an_uneven_table() {
        var t = "#table(\n  columns: 2,\n  [a], [b],\n  [c], [d], [e],\n)"
        verify(Markup.inTable(t, t.indexOf("[e]") + 2))
        verify(!Markup.inTable(t, t.indexOf("[e]") + 3))
    }
    function test_pictures() {
        var one = '#image("a.png")', wide = Markup.setWidth(one, "60%")
        compare(wide, '#image("a.png", width: 60%)')
        compare(Markup.setWidth(wide, "35%"), '#image("a.png", width: 35%)')
        // As a new one is, in the middle.
        var mid = '#align(center, image("a.png"))'
        compare(Markup.setWidth(mid, "60%"), '#align(center, image("a.png", width: 60%))')
        compare(Markup.picture('#align(center, image("a.png", width: 60%))').width, "60%")
        compare(Markup.setWidth('#align(right)[#image("a.png", width: 60%)]', "35%"), '#align(right)[#image("a.png", width: 35%)]')
        compare(Markup.captioned(mid), Markup.captioned(one))
        compare(Markup.captioned('#align(right, image("a.png"))'), '#align(right, figure(\n  image("a.png"),\n  caption: [' + Markup.CAPTION + '],\n))')
        compare(Markup.picture('#align(center, table())'), null)
        var f = Markup.captioned(wide)
        compare(f, '#figure(\n  image("a.png", width: 60%),\n  caption: [What it shows],\n)')
        compare(Markup.setWidth(f, "35%"), f.replace("60%", "35%"))
        compare([Markup.picture(one), Markup.picture(f)], [{ width: "", caption: false }, { width: "60%", caption: true }])
        compare(Markup.picture("#f(1)"), null)
    }
}
