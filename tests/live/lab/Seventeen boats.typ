#let boats = csv("boats.csv", row-type: dictionary).map(r => (length: float(r.length), speed: float(r.speed)))

*Abstract.* A hull that pushes water aside makes a wave as long as itself, and cannot easily climb it. So speed should go with the square root of length. We look at #boats.len() boats and find $v = a sqrt(L)$ with $a$ close to what theory says.

#grid(columns: (1fr, 1fr), gutter: 18pt)[
  *The theory.* A wave of length $L$ in deep water moves at $ v = sqrt((g L) / (2 pi)). $ <hull> For $L$ in metres and $v$ in knots this is $v approx 2.43 sqrt(L)$ @froude.
][
  *The data.* Length at the waterline and the best speed over an hour, made up for this page. Boats that plane are left out, as @hull is not about them @lamb.
]

= The fit

#let root(b) = calc.sqrt(b.length)
#let a = boats.map(b => root(b) * b.speed).sum() / boats.map(b => b.length).sum()
#let off = boats.map(b => b.speed - a * root(b))
#let error = calc.sqrt(off.map(o => o * o).sum() / (boats.len() - 1) / boats.map(b => b.length).sum())

$ a = (sum_i v_i sqrt(L_i)) / (sum_i L_i) = #fix(a, digits: 3) plus.minus #fix(error, digits: 3) $ <fit>

#let ends = (calc.min(..boats.map(b => b.length)), calc.max(..boats.map(b => b.length)))
#let along = range(41).map(i => ends.at(0) + (ends.at(1) - ends.at(0)) * i / 40)

#figure(
  plot(
    (name: [measured], points: boats.map(b => (b.length, b.speed)), dots: true, ink: teal),
    (name: [@fit], points: along.map(l => (l, a * calc.sqrt(l))), ink: clay),
    (name: [@hull], points: along.map(l => (l, 2.43 * calc.sqrt(l))), ink: amber),
    x: [length in m], y: [knots],
  ),
  caption: [Speed and length of #boats.len() boats.],
) <boats>

@boats shows both curves. The boats reach *#fix(a / 2.43 * 100, digits: 0)%* of the speed that @hull allows, and none is off by more than #fix(calc.max(..off.map(calc.abs)), digits: 1) knots.#footnote[The boats were loaded for the day, not for a race.]

#bibliography(bytes("
froude:
  type: article
  title: On the rolling of ships
  author: Froude, William
  date: 1861
  parent: { type: periodical, title: Transactions of the Institution of Naval Architects, volume: 2 }
lamb:
  type: book
  title: Hydrodynamics
  author: Lamb, Horace
  date: 1932
  publisher: Cambridge University Press
  edition: 6
"), title: [References])
