= Monday

Started the bench again after the holidays. The pump needs \~20 minutes to settle; before that the readings drift by \~3%.

- Pump on at 9:10, stable at 9:31
- Three runs at 40 °C, two at 60 °C
  - the second at 60 °C was stopped early
- Cells from batch C\#7

#note[*Remember:* write to the people who keep the reference samples, before Friday.]

= Tuesday

#let runs = (
  (name: "A1", temp: 40, values: (4.12, 4.08, 4.15, 4.11)),
  (name: "A2", temp: 40, values: (4.05, 4.09, 4.02, 4.07)),
  (name: "A3", temp: 40, values: (4.18, 4.14, 4.16, 4.21)),
  (name: "B1", temp: 60, values: (5.31, 5.22, 5.35, 5.27)),
  (name: "B2", temp: 60, values: (5.02, 5.44, 5.10)),
)

Typed the readings in as they came. What follows from them is worked out here, so it is right when they are.

#figure(
  table(
    columns: 5, align: (left, right, right, right, right),
    table.header([*Run*], [*°C*], [*n*], [*Mean*], [*Spread*]),
    ..runs.map(r => (r.name, [#r.temp], [#r.values.len()], fix(mean(r.values)), {
      let s = spread(r.values)
      if s > 0.1 { text(fill: clay, weight: "bold", fix(s, digits: 3)) } else { fix(s, digits: 3) }
    })).flatten(),
  ),
  caption: [All runs so far, in mmol/l. A spread over 0.1 is marked.],
) <runs>

#let at(t) = runs.filter(r => r.temp == t).map(r => r.values).flatten()

The step from 40 to 60 °C adds *#fix(mean(at(60)) - mean(at(40)))* mmol/l. B2 in @runs has to be done again.

= Wednesday

> is how one quotes in a mail; here it looks like this:

#quote(block: true, attribution: [R. W. Hamming])[The purpose of computing is insight, not numbers.]

```python
def drift(t, tau=6.5):
    """What is left of the drift after t minutes."""
    return math.exp(-t / tau)
```

#let left = calc.exp(-20 / 6.5)

With `tau=6.5` there is #fix(left * 100, digits: 1)% of it left after 20 minutes. #strike[That is good enough.] We wait 30.

/ Settled: less than 1% of the drift is left.
/ Run: four readings, a minute apart.
/ Batch: cells that were frozen on the same day.
