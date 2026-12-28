#outline(title: none, indent: 1em)

= The theorem

#definition[Let $(M, d)$ be a metric space. A map $f: M -> M$ is a _contraction_ if there is a $q < 1$ with $d(f(x), f(y)) <= q dot d(x, y)$ for all $x, y in M$.]

#lemma[A contraction has at most one fixed point.]

#proof[If $f(x) = x$ and $f(y) = y$ then $d(x, y) = d(f(x), f(y)) <= q dot d(x, y)$. As $q < 1$, this is only so for $d(x, y) = 0$.]

#theorem(title: [Banach, 1922])[Let $M$ be complete and not empty. Then a contraction $f$ has exactly one fixed point $x^*$, and $f^n (x_0) -> x^*$ from every $x_0 in M$, with $ d(x_n, x^*) <= q^n / (1 - q) d(x_0, x_1). $ <bound>]

#proof[
  Let $x_(n+1) = f(x_n)$. Then $d(x_n, x_(n+1)) <= q^n d(x_0, x_1)$, and for $m > n$
  $ d(x_n, x_m) <= sum_(k=n)^(m-1) q^k d(x_0, x_1) <= q^n / (1 - q) d(x_0, x_1). $
  So $(x_n)$ is a Cauchy sequence, and has a limit $x^*$, as $M$ is complete. As $f$ is continuous, $f(x^*) = lim f(x_n) = lim x_(n+1) = x^*$. The bound is the line above for $m -> infinity$.
]

= It can be seen

The cosine is a contraction on $[0, 1]$, with $q = sin 1 approx #fix(calc.sin(1))$. Press the button of a calculator often enough, and it stops at the Dottie number.

#let iterate(f, x, n) = { let out = (x,); for i in range(n) { x = f(x); out.push(x) }; out }
#let cosine = iterate(calc.cos, 0.0, 40)
#let dottie = iterate(calc.cos, 0.7, 200).last()

#let q = calc.sin(1)

#figure(
  table(
    columns: 4, align: (right, left, right, right),
    table.header([*$n$*], [*$x_n$*], [*$abs(x_n - x^*)$*], [*@bound allows*]),
    ..(1, 2, 5, 10, 20, 40).map(n => ([#n], fix(cosine.at(n), digits: 6), fix(calc.abs(cosine.at(n) - dottie), digits: 6), fix(calc.pow(q, n) / (1 - q), digits: 4))).flatten(),
  ),
  caption: [$x_(n+1) = cos x_n$ from $x_0 = 0$.],
) <cosines>

The bound is far from sharp: close to $x^*$ the map contracts by $sin x^* approx #fix(calc.sin(dottie))$, and not by $q$.

= A system of equations

For $x = A x + b$ with $norm(A)_infinity < 1$ the same steps solve a linear system:

$ mat(x_1; x_2; x_3) = mat(0, 1/4, 1/4; 1/3, 0, 1/3; 1/5, 2/5, 0) mat(x_1; x_2; x_3) + mat(1; 2; 3) $ <system>

#let A = ((0, 1/4, 1/4), (1/3, 0, 1/3), (1/5, 2/5, 0))
#let b = (1, 2, 3)
#let once(x) = A.zip(b).map(((row, c)) => row.zip(x).map(((a, v)) => a * v).sum() + c)
#let solved = iterate(once, (0, 0, 0), 30).last()

After 30 steps @system gives $x approx (#solved.map(v => fix(v, digits: 4)).join(", "))$. Put back in, it is wrong by less than $10^(#{ calc.ceil(calc.log(calc.max(..once(solved).zip(solved).map(((a, c)) => calc.abs(a - c)), 1e-16))) })$.
