Everything on this page is drawn by the page itself. There are no files.

= The edge of a set

A point $c$ of the plane belongs to the Mandelbrot set if $z_(n+1) = z_n^2 + c$ stays small from $z_0 = 0$ on.

#let (wide, high, most) = (150, 100, 40)
#let escape(cx, cy) = {
  let (x, y, n) = (0.0, 0.0, 0)
  while n < most and x * x + y * y < 4 { (x, y) = (x * x - y * y + cx, 2 * x * y + cy); n += 1 }
  n / most
}
#let set-of = range(high).map(j => range(wide).map(i => escape(-2.1 + 3 * i / wide, -1 + 2 * j / high)))

#figure(field(set-of, height: 7cm), caption: [#(wide * high) points, each up to #most steps. The dark ones never left.]) <mandelbrot>

= A rule of eight

Each cell looks at itself and its two neighbours, and rule 30 says what it is next.

#let rule(number, width, rows) = {
  let row = range(width).map(i => if i == calc.quo(width, 2) { 1 } else { 0 })
  let out = (row,)
  for r in range(rows - 1) {
    row = range(width).map(i => {
      let (a, b, c) = (row.at(calc.rem(i + width - 1, width)), row.at(i), row.at(calc.rem(i + 1, width)))
      calc.rem(calc.quo(number, calc.pow(2, 4 * a + 2 * b + c)), 2)
    })
    out.push(row)
  }
  out
}

#figure(
  grid(columns: (1fr, 1fr, 1fr), gutter: 12pt, ..(30, 90, 110).map(n => [#field(rule(n, 121, 60), height: 2.3cm) Rule #n])),
  caption: [Three rules, from one cell.],
) <rules>

= Growing

#let branch(length, deep) = if deep > 0 {
  place(line(start: (0pt, 0pt), end: (0pt, -length), stroke: (paint: if deep < 3 { teal } else { clay }, thickness: deep * 0.45pt, cap: "round")))
  place(dy: -length, rotate(-24deg, origin: top + left, branch(length * 0.76, deep - 1)))
  place(dy: -length, rotate(19deg, origin: top + left, branch(length * 0.79, deep - 1)))
}

#figure(block(height: 6.4cm, width: 100%, place(bottom + center, box(branch(48pt, 9)))), caption: [A tree is a line with two trees on it.]) <tree>
