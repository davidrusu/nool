// Every Typst document in this space starts with this.
#set text(font: "Libertinus Serif", size: 12pt)
#set par(justify: true, leading: 0.72em, spacing: 1.25em)
#set heading(numbering: "1.1")
#show heading: set block(above: 1.8em, below: 1em)
#set math.equation(numbering: "(1)")
#show raw.where(block: true): it => block(width: 100%, fill: luma(128, 10%), radius: 4pt, inset: 10pt, it)
#set table(stroke: (x, y) => (bottom: 0.5pt + luma(128)), inset: 6pt)
#show figure.caption: set text(size: 10pt)

#let clay = rgb("#c4623f")
#let teal = rgb("#3a8a83")
#let amber = rgb("#d39b2a")

// ── numbers ──
#let fix(x, digits: 2) = {
  let s = str(calc.round(calc.abs(x), digits: digits))
  let parts = s.split(".")
  let after = if parts.len() > 1 { parts.at(1) } else { "" }
  (if x < 0 { "\u{2212}" } else { "" }) + parts.at(0) + (if digits > 0 { "." + after + "0" * (digits - after.len()) } else { "" })
}
#let mean(xs) = xs.sum() / xs.len()
#let spread(xs) = { let m = mean(xs); calc.sqrt(xs.map(x => calc.pow(x - m, 2)).sum() / (xs.len() - 1)) }

// ── random numbers: each call gives a value in [0, 1) and the next seed ──
#let roll(seed) = { let next = calc.rem(seed * 48271, 2147483647); (next / 2147483647, next) }
#let rolls(seed, n) = {
  let out = ()
  let s = seed
  for i in range(n) { let (u, t) = roll(s); out.push(u); s = t }
  out
}
// Box and Muller's way from two of those to one that is normal.
#let normals(seed, n) = {
  let u = rolls(seed, 2 * n)
  range(n).map(i => calc.sqrt(-2 * calc.ln(u.at(2 * i) + 1e-12)) * calc.cos(2 * calc.pi * u.at(2 * i + 1)))
}

// ── plots ── `#plot((name: "a", points: ((0, 1), (1, 2))), x: [time])`
#let ticks(lo, hi, about: 5) = {
  let raw = (hi - lo) / about
  let ten = calc.pow(10.0, calc.floor(calc.log(raw)))
  let step = (1, 2, 5, 10).map(k => k * ten).find(k => k >= raw * 0.999)
  let first = calc.ceil(lo / step - 1e-9)
  range(calc.floor(hi / step + 1e-9) - first + 1).map(i => (first + i) * step)
}
#let plot(..series, x: none, y: none, height: 5.5cm, from: auto, to: auto) = layout(size => {
  let all = series.pos()
  let xs = all.map(s => s.points.map(p => p.at(0))).flatten()
  let ys = all.map(s => s.points.map(p => p.at(1))).flatten()
  let (x0, x1) = (calc.min(..xs), calc.max(..xs))
  let (y0, y1) = (if from == auto { calc.min(..ys) } else { from }, if to == auto { calc.max(..ys) } else { to })
  if x1 == x0 { x1 += 1 }
  if y1 == y0 { y1 += 1 }
  let (left, below) = (38pt, 34pt)
  let (w, tall) = (size.width - left - 4pt, height - below - 20pt)
  let at(p) = (left + (p.at(0) - x0) / (x1 - x0) * w, 20pt + (1 - (p.at(1) - y0) / (y1 - y0)) * tall)
  let small(it) = text(size: 9pt, it)
  let short(v) = if calc.abs(v - calc.round(v)) < 1e-9 { str(int(calc.round(v))) } else { str(calc.round(v, digits: 3)) }
  block(width: 100%, height: height, {
    for v in ticks(y0, y1) {
      let (_, top) = at((x0, v))
      place(dx: left, dy: top, line(length: w, stroke: 0.4pt + luma(128, 40%)))
      place(dx: 0pt, dy: top - 4pt, box(width: left - 6pt, align(right, small(short(v)))))
    }
    for v in ticks(x0, x1, about: 6) {
      let (over, _) = at((v, y0))
      place(dx: over - 20pt, dy: tall + 25pt, box(width: 40pt, align(center, small(short(v)))))
    }
    if x != none { place(dx: left, dy: tall + 38pt, box(width: w, align(center, small(x)))) }
    for (i, s) in all.enumerate() {
      let ink = s.at("ink", default: (clay, teal, amber).at(calc.rem(i, 3)))
      if s.at("dots", default: false) {
        for p in s.points { let (a, b) = at(p); place(dx: a - 1.6pt, dy: b - 1.6pt, circle(radius: 1.6pt, fill: ink)) }
      } else {
        place(curve(stroke: (paint: ink, thickness: s.at("width", default: 1.3pt), join: "round"), curve.move(at(s.points.first())), ..s.points.slice(1).map(p => curve.line(at(p)))))
      }
    }
    let named = all.enumerate().filter(((i, s)) => "name" in s)
    if named.len() > 0 or y != none {
      place(dx: left + 8pt, dy: 0pt, box(width: w - 8pt, {
        if y != none { small(y); h(1fr) }
        for (i, s) in named {
          let ink = s.at("ink", default: (clay, teal, amber).at(calc.rem(i, 3)))
          h(10pt)
          box(baseline: -2.5pt, line(length: 10pt, stroke: 1.6pt + ink))
          h(4pt)
          small(s.name)
        }
      }))
    }
  })
})
// A grid of numbers from 0 to 1 as a picture.
#let warm = gradient.linear(rgb("#fbf3e6"), rgb("#e9b872"), rgb("#c4623f"), rgb("#4a1f1a"))
#let field(rows, height: 6cm) = {
  let shades = range(256).map(i => { let c = rgb(warm.sample(i / 255 * 100%)).components(alpha: false); c.map(v => int(calc.round(v / 100% * 255))) })
  let data = rows.map(r => r.map(v => shades.at(int(calc.clamp(v, 0, 1) * 255)))).flatten()
  image(bytes(data), format: (encoding: "rgb8", width: rows.first().len(), height: rows.len()), height: height, scaling: "pixelated")
}

// ── statements ──
#let statements = counter("statement")
#let statement(kind, ink) = (title: none, body) => block(width: 100%, inset: (left: 12pt, y: 4pt), stroke: (left: 2pt + ink), {
  statements.step()
  [*#kind #context statements.display()*]
  if title != none [ (#title)]
  [. ]
  emph(body)
})
#let definition = statement("Definition", teal)
#let lemma = statement("Lemma", amber)
#let theorem = statement("Theorem", clay)
#let proof(body) = block(width: 100%)[_Proof._ #body #h(1fr) $square$]
#let note(body) = block(width: 100%, fill: rgb("#d39b2a26"), radius: 4pt, inset: 10pt, body)
