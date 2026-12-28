*Question.* A walker takes a step of one to the left or to the right, each as likely. How far does it get in $n$ steps? The answer below is worked out twice: with a pen in @the-pen, and by walking in @the-walk. Both are part of this page, and the numbers in the text come from the code beside them.

= With a pen <the-pen>

Let $X_1, X_2, ...$ be independent with $PP(X_i = 1) = PP(X_i = -1) = 1/2$, and $S_n = X_1 + ... + X_n$. As $EE[X_i X_j] = 0$ for $i != j$,

$ EE[S_n^2] = sum_(i=1)^n EE[X_i^2] + 2 sum_(i<j) EE[X_i X_j] = n, $ <square>

so the walker is typically about $sqrt(n)$ away from home. How far it _is_ on average takes the central limit theorem:

$ EE |S_n| -> sqrt((2 n) / pi) approx 0.798 sqrt(n). $ <mean-distance>

= On foot <the-walk>

#let steps = 400
#let walkers = 60
#let walk(seed) = {
  let at = 0
  let path = (0,)
  for u in rolls(seed, steps) { at += if u < 0.5 { -1 } else { 1 }; path.push(at) }
  path
}
#let walks = range(walkers).map(i => walk(1000 + 7919 * i))

We let #walkers walkers take #steps steps each. @paths shows all of them, with the curves $plus.minus sqrt(n)$ of @square.

#figure(
  plot(
    ..walks.map(w => (points: range(0, steps + 1, step: 4).map(i => (i, w.at(i))), ink: luma(128, 35%), width: 0.5pt)),
    (name: $plus.minus sqrt(n)$, points: range(0, steps + 1, step: 4).map(i => (i, calc.sqrt(i))), ink: clay),
    (points: range(0, steps + 1, step: 4).map(i => (i, -calc.sqrt(i))), ink: clay),
    x: [steps], y: [place], height: 7cm,
  ),
  caption: [#walkers walks from the same place.],
) <paths>

#let distances = walks.map(w => calc.abs(w.last()))
#let far = mean(distances)
#let expected = calc.sqrt(2 * steps / calc.pi)

After #steps steps the walkers are *#fix(far, digits: 1)* away on average, where @mean-distance says *#fix(expected, digits: 1)*. That is #fix(calc.abs(far - expected) / (spread(distances) / calc.sqrt(walkers)), digits: 1) standard errors apart.

#figure(
  table(
    columns: 4,
    align: (left, right, right, right),
    table.header([*Steps*], [*Walked*], [*By @mean-distance*], [*Ratio*]),
    ..(1, 4, 9, 16).map(part => {
      let n = calc.quo(steps * part, 16)
      let got = mean(walks.map(w => calc.abs(w.at(n))))
      let by = calc.sqrt(2 * n / calc.pi)
      ([#n], fix(got), fix(by), fix(got / by))
    }).flatten(),
  ),
  caption: [How far they are on average along the way.],
) <along>

#note[*Try it.* Change `walkers` to 200 in the definitions above: the plot, the table and the sentence all follow.]

= What this does not show

- The steps are of the same length. With heavy tails @square has no meaning, and $sqrt(n)$ is not the right scale.
- The walkers do not meet. If they push each other away they get further.
+ Next we make the steps last a random time.
+ Then we put a wall at 0.
