# Does the toolchain work, end to end?

**2026-08-01.** Not a scorecard — the leaderboard fixture tried to score `discover` in
isolation and the numbers were noise, because a perfect PropertyLawKit with nothing left to
infer would have scored it 0% recall. This asks the functional question instead: **pointed
at real types, does the kit run, and does it catch a bug planted for it?**

```
cd fixtures/toolchain-coverage && swift test
```

Path dependencies on both siblings (`../leaderboard-sort`, `../../../SwiftPropertyLaws`), so
it runs against whatever is checked out. Unlike the other fixtures this one **does** resolve
an external package, so it is not in the sub-second class.

## Verdict: yes

| check | result |
|---|---|
| kit passes the correct type (`PlayerScore`, ordinary domain) | ✅ |
| kit **catches** the planted bug (`ProjectedPlayerScore`) | ✅ `Hashable.equalityConsistency`, **Strict**, 17 trials |
| Equatable laws still pass on the broken type | ✅ — and that is the point |

The bug is a hand-written `==` comparing only `score`, alongside a `hash(into:)` Swift
synthesizes from **all** stored properties. `a == b ⟹ a.hashValue == b.hashValue` is
violated the moment two players share a score.

**The kit's verdict on that type is split, and the split is the finding.** The Equatable
suite says fine; the Hashable suite says broken. A projection is a legitimate equivalence
relation — reflexive, symmetric, transitive — so the Equatable laws pass *because* it is one,
and only the hash law looks at the field the `==` forgot. That is
`fixtures/equatable-signal`'s conclusion (three real swift-collections bugs pass 4 of 4)
reproduced against the live kit rather than by hand.

## What the run taught that wasn't planned

**One narrow generator serves every law on this type, since SwiftPropertyLaws 4.16.0.** The
projection bug needs draws that collide to be visible at all, so the generator makes only 12
different values. The correct type passes on it, and the broken type fails only the law it breaks.

On 2026-08-01 the correct type failed too, on `Hashable.distribution`. The law compared the number
of hashes with the 1000 trials, so any type with few values failed it. It now compares them with
the number of different values drawn, and fails when there are more than ten for each hash
([SwiftPropertyLaws#237](https://github.com/Joseph-Cursio/SwiftPropertyLaws/pull/237)).

**A narrow generator can still trip that law on a correct type,** if the type's hash leaves out a
field. A type that hashes only its `id` fails it when 1000 draws hold 4 ids and 60 names. The law
is `Heuristic`, so the kit reports that without throwing. Don't widen the generator to silence it.
That would hide the bug it was narrowed to find.

**What the change gives up.** Two things the old rule reported now pass:
- a generator that only ever makes one value;
- a constant hash, while ten or fewer different values are drawn.

## How a fixture asserts "the kit rejected this"

Not with `do`/`catch`. The kit records a swift-testing `Issue` itself on a Strict violation,
so a caught error still fails the enclosing test. `LawSuppression.intentionalViolation` is
the kit's own way to say *this violation is the documented design*: the outcome becomes
`.expectedViolation`, carrying the counterexample, and asserting on **that** proves detection
without the detection failing the suite.

Worth knowing before writing any fixture that expects a law to fail.

## Scope

Deliberately narrow. It answers "do the pipes connect", not "how much does the toolchain
cover" — the coverage question needs laws-owed as a denominator and three buckets (kit /
`discover` / nothing), and `owed-laws.frozen.json` holds a first draft of that denominator.
That is a larger measurement and this is not it.
