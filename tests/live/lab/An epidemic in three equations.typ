#let days = 160
#let infects = 0.32
#let recovers = 0.10
#let first = 0.001

The _SIR_ model divides people into those who can catch a disease ($S$), those who have it ($I$) and those who are over it ($R$), as parts of 1:

$ (dif S) / (dif t) = -beta S I, quad (dif I) / (dif t) = beta S I - gamma I, quad (dif R) / (dif t) = gamma I. $ <sir>

Here $beta = #infects$ a day, $gamma = #recovers$ a day, and one in #int(1 / first) is ill on the first day. An ill person infects $R_0 = beta \/ gamma = #fix(infects / recovers, digits: 1)$ others while everybody can still catch it.

= One run

#let run(beta, gamma, days: days, dt: 0.25) = {
  let slope(s, i) = (-beta * s * i, beta * s * i - gamma * i)
  let (s, i) = (1 - first, first)
  let out = ((0, s, i),)
  for n in range(int(days / dt)) {
    // Runge and Kutta's step of the fourth order.
    let (a, b) = slope(s, i)
    let (c, d) = slope(s + dt / 2 * a, i + dt / 2 * b)
    let (e, f) = slope(s + dt / 2 * c, i + dt / 2 * d)
    let (g, h) = slope(s + dt * e, i + dt * f)
    s += dt / 6 * (a + 2 * c + 2 * e + g)
    i += dt / 6 * (b + 2 * d + 2 * f + h)
    out.push(((n + 1) * dt, s, i))
  }
  out
}
#let course = run(infects, recovers)
#let peak = course.sorted(key: p => p.at(2)).last()

#figure(
  plot(
    (name: [can catch it], points: course.map(p => (p.at(0), p.at(1))), ink: teal),
    (name: [ill], points: course.map(p => (p.at(0), p.at(2))), ink: clay),
    (name: [over it], points: course.map(p => (p.at(0), 1 - p.at(1) - p.at(2))), ink: amber),
    x: [days], y: [part of all], from: 0, to: 1,
  ),
  caption: [The course of @sir for $beta = #infects$, $gamma = #recovers$.],
) <course>

On day *#int(peak.at(0))* most people are ill: *#fix(peak.at(2) * 100, digits: 0)%*. By day #days, #fix((1 - course.last().at(1)) * 100, digits: 0)% have had it.

= How many get it in the end

Divide the first equation in @sir by the third and integrate. What is left of $S$ is the root of

$ S_infinity = e^(-R_0 (1 - S_infinity)). $ <final>

#let left-over(r) = { let s = 0.01; for n in range(60) { s = calc.exp(-r * (1 - s)) }; s }

#figure(
  table(
    columns: 5,
    align: (left, right, right, right, right),
    table.header([*$R_0$*], ..(1.5, 2, 3.2, 5).map(r => [*#r*])),
    [never ill, by @final], ..(1.5, 2, 3.2, 5).map(r => [#fix(left-over(r) * 100, digits: 1)%]),
    [never ill, by a run], ..(1.5, 2, 3.2, 5).map(r => [#fix(run(r * recovers, recovers, days: 400, dt: 0.5).last().at(1) * 100, digits: 1)%]),
  ),
  caption: [Two ways to the same number.],
) <ends>

= What if we act

#let sizes = (24, 16)
#let peaks = range(sizes.at(1)).map(j => range(sizes.at(0)).map(i => {
  let (b, g) = (0.05 + 0.45 * i / (sizes.at(0) - 1), 0.05 + 0.25 * j / (sizes.at(1) - 1))
  calc.max(..run(b, g, days: 160, dt: 4).map(p => p.at(2)))
}))

#figure(
  grid(
    columns: 2, gutter: 14pt, align: horizon,
    field(peaks, height: 5.2cm),
    align(left)[
      #set text(size: 10pt)
      Left to right: $beta$ from 0.05 to 0.5. \
      Top to bottom: $gamma$ from 0.05 to 0.3. \
      Dark: up to #fix(calc.max(..peaks.flatten()) * 100, digits: 0)% ill at once. \
      Pale: it dies out, $R_0 < 1$.
    ],
  ),
  caption: [The most people that are ill at once, for #(sizes.at(0) * sizes.at(1)) pairs of $beta$ and $gamma$.],
) <map>

Halving contacts moves us to the left in @map; finding cases sooner moves us down. Half the contacts or twice the pace of finding cases make the same $R_0$, and so the same peak; with the first it comes later, and lasts twice as long.
