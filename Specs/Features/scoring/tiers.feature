Feature: A suggestion's score decides its tier
  Whatever SwiftInferProperties notices about a function is a signal with a weight: a name such as `encode` beside
  `decode`, a type signature that fits a law, a counter-signal that takes away. The weights add up to the suggestion's
  score, the score decides its tier, and the tier says whether `swift-infer discover` shows it unasked
  (docs/SwiftInferProperties PRD v1.0.md, §4.2).

  # "Shown by default" is what the tier alone says. `discover` also shows, at any score, a Possible law the code owes
  # by its role, such as a predicate answering for every input, which the PRD's table leaves out
  # (docs/design/predicate-display-order.md). That choice is made in SwiftInferCLI, and no scenario here covers it.

  Rule: The weights add up to the score, and a counter-signal takes away from it

    Scenario: A matching name and a fitting signature are Likely, not Strong
      Given a suggestion with these signals:
        | signal                  | weight |
        | exact name match        | +40    |
        | type symmetry signature | +30    |
      Then it scores 70
      And its tier is Likely, shown by default: yes

    Scenario: A third signal makes it Strong
      Given a suggestion with these signals:
        | signal                  | weight |
        | exact name match        | +40    |
        | type symmetry signature | +30    |
        | cross validation        | +20    |
      Then it scores 90
      And its tier is Strong, shown by default: yes

    Scenario: A counter-signal can cancel all there is
      A binary operation named `subtract` has the signature of a commutative one, and a name that says it isn't.

      Given a suggestion with these signals:
        | signal                    | weight |
        | type symmetry signature   | +30    |
        | anti commutativity naming | -30    |
      Then it scores 0
      And its tier is Suppressed, shown by default: no

  Rule: 75 and up is Strong, 40 to 74 is Likely, 20 to 39 is Possible, and below 20 is Suppressed

    Scenario Outline: Signals weighing <total> in all make a <tier> suggestion
      Given a suggestion whose signals weigh <total> in all
      Then its tier is <tier>, shown by default: <shown>

      Examples:
        | total | tier       | shown |
        | 200   | Strong     | yes   |
        | 75    | Strong     | yes   |
        | 74    | Likely     | yes   |
        | 40    | Likely     | yes   |
        | 39    | Possible   | no    |
        | 20    | Possible   | no    |
        | 19    | Suppressed | no    |
        | -25   | Suppressed | no    |

  Rule: A veto suppresses a suggestion whatever it scores

    Scenario: A veto among signals that would have made it Strong
      A body that reads the clock can't be idempotent, however well its name and signature fit. The veto has no weight
      of its own, so the score still says what the other signals came to.

      Given a suggestion with these signals:
        | signal                  | weight |
        | exact name match        | +40    |
        | non deterministic body  | veto   |
        | type symmetry signature | +30    |
        | cross validation        | +20    |
      Then it scores 90
      And its tier is Suppressed, shown by default: no

  Rule: Every tier is shown by default but Possible and Suppressed

    Scenario: The tiers
      `--include-possible` shows the Possible ones too. A score alone never gives the first and the last: Verified is
      for a Strong suggestion whose law `swift-infer verify` ran and found to hold, and Advisory for a note that isn't
      graded by score.

      Then these are all the tiers, in any order:
        | tier       | shown by default |
        | Verified   | yes              |
        | Strong     | yes              |
        | Likely     | yes              |
        | Possible   | no               |
        | Suppressed | no               |
        | Advisory   | yes              |
