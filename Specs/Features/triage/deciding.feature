Feature: Deciding on suggestions one by one
  `swift-infer discover --target Demo --interactive` shows each suggestion and waits for an answer: `a` accepts it and
  writes a test, `n` rejects it, `s` or Enter skips it. The answers are kept in `.swiftinfer/decisions.json`.

  # A suggestion is a rule that some functions may keep, such as "doing it twice is the same as doing it once"
  # (idempotence). What the written test holds is in written_test.feature, the answer `b` is in conformance.feature, and
  # what `drift` makes of the answers is in drift/warnings.feature.

  Rule: Every suggestion gets an answer, and every answer is remembered

    Scenario: Accept the first, reject the second and skip the third
      Three rules for adding up votes: adding an empty tally changes nothing, the order doesn't matter, and nor does
      the grouping. Only the accepted one gets a test. The other new file lets a test use the type.

      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static let empty: Tally = Tally(votes: 0)
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, n, s"
      Then it suggests:
        | rule             | functions                | score | tier   |
        | identity-element | merge(_:_:), Tally.empty | 75    | Strong |
        | commutativity    | merge(_:_:)              | 70    | Likely |
        | associativity    | merge(_:_:)              | 70    | Likely |
      And the decisions in ".swiftinfer/decisions.json" are:
        | rule             | decision |
        | identity-element | accepted |
        | commutativity    | rejected |
        | associativity    | skipped  |
      And it changes these files:
        | file                                                                                       | change |
        | .swiftinfer/decisions.json                                                                 | new    |
        | Tests/DemoTests/Generated/SwiftInfer/SwiftInferSendableShims.swift                         | new    |
        | Tests/DemoTests/Generated/SwiftInfer/identity-element/TallyMergeIdentityElementTests.swift | new    |

    Scenario Outline: Answering "<answer>" is remembered as <decision>
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "<answer>"
      Then the decisions in ".swiftinfer/decisions.json" are:
        | rule        | decision   |
        | idempotence | <decision> |

      Examples: Capitals make no difference, and an empty line is a skip
        | answer | decision |
        | a      | accepted |
        | A      | accepted |
        | n      | rejected |
        | N      | rejected |
        | S      | skipped  |
        |        | skipped  |

    Scenario: When the input ends early, the suggestions left are skipped, not accepted
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "n"
      Then the decisions in ".swiftinfer/decisions.json" are:
        | rule          | decision |
        | commutativity | rejected |
        | associativity | skipped  |

    Scenario: An error at one answer doesn't lose the answers before it
      Each answer is saved before the next question, so stopping with Ctrl+C keeps them too. Here the accepted test
      can't be written, because a plain file is in the way of its folder.

      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      And the file "Tests/DemoTests/Generated":
        """
        A note, not a folder.
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "n, a"
      Then it fails
      And the decisions in ".swiftinfer/decisions.json" are:
        | rule          | decision |
        | commutativity | rejected |

    # The question says that it stands for two functions, but not that only the first gets a test. The other is never
    # asked about. Should each have a question of its own?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/900
    @undecided
    Scenario: One answer decides for two functions, if their types have the same name inside other types
      Given the Swift file:
        """swift
        enum Page {
          struct Title: Equatable {
            var text: String
            static func normalize(_ title: Title) -> Title { Title(text: title.text.lowercased()) }
          }
        }

        enum Author {
          struct Title: Equatable {
            var name: String
            static func normalize(_ title: Title) -> Title { Title(name: title.name.uppercased()) }
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, a"
      Then it says "Collapsed 2 suggestions over 2 DIFFERENT declarations into this row"
      And it changes these files:
        | file                                                                                      | change |
        | .swiftinfer/decisions.json                                                                | new    |
        | Tests/DemoTests/Generated/SwiftInfer/SwiftInferSendableShims.swift                        | new    |
        | Tests/DemoTests/Generated/SwiftInfer/idempotence/PageTitleNormalizeIdempotenceTests.swift | new    |

  Rule: A question mark or a mistyped answer decides nothing, and the same question is asked again

    Scenario: A question mark lists the answers
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "?, n"
      Then it says "A — accept this suggestion."
      And it says "s — skip for now."
      And it says "n — reject."
      And the decisions in ".swiftinfer/decisions.json" are:
        | rule        | decision |
        | idempotence | rejected |

    Scenario: The help names the folder that the test then goes to
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "?, a"
      Then it says " Tests/DemoTests/Generated/SwiftInfer/<TemplateName>/<Suite>.swift"
      And it doesn't say " Tests/Generated/SwiftInfer"
      And it changes these files:
        | file                                                                             | change |
        | .swiftinfer/decisions.json                                                       | new    |
        | Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift | new    |

    Scenario: A word that isn't an answer
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "yes, n"
      Then it says "Unrecognized input 'yes'. Type ? for help."
      And the decisions in ".swiftinfer/decisions.json" are:
        | rule        | decision |
        | idempotence | rejected |

  Rule: With `--dry-run`, answers write nothing and are forgotten

    Scenario: Accepting only says where the test would go
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive --dry-run" and answer "a"
      Then it says:
        """
        [dry-run] would write Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift
        """
      And it changes no file

  Rule: An accepted or rejected suggestion isn't asked about again, for as long as the function keeps its name and types

    Scenario Outline: After "<answer>", there is nothing left to ask, even if the function's body has changed
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "<answer>"
      And the Swift file is changed to:
        """swift
        /// The text as we store it.
        func normalize(_ text: String) -> String { text.uppercased() }
        """
      And I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it says "No new suggestions to triage."
      And it changes no file

      Examples:
        | answer |
        | a      |
        | n      |

    Scenario: A function added since is the only one asked about
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "n"
      And the Swift file is changed to:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        func flatten(_ text: String) -> String { text.filter { $0 != "\n" } }
        """
      And I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it suggests:
        | rule        | functions   |
        | idempotence | flatten(_:) |
      And the decisions in ".swiftinfer/decisions.json" are:
        | rule        | decision |
        | idempotence | rejected |
        | idempotence | accepted |

    Scenario: A renamed function is asked about as if it were new
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "n"
      And the Swift file is changed to:
        """swift
        func canonicalize(_ text: String) -> String { text.lowercased() }
        """
      And I run "swift-infer discover --target Demo --interactive" and answer "n"
      Then it suggests:
        | rule        | functions        |
        | idempotence | canonicalize(_:) |

  Rule: Skipping means "not now", so a skipped suggestion comes back

    Scenario: Plain `discover` still lists a skipped suggestion
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "s"
      And I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     |
        | idempotence | normalize(_:) |

    Scenario: The next interactive run asks about a skipped suggestion again
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "s"
      And I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it suggests:
        | rule        | functions     |
        | idempotence | normalize(_:) |

  Rule: Plain `discover` lists only what nobody has accepted or rejected

    # Otherwise an empty list could be taken for "nothing found".
    Scenario Outline: A suggestion answered with "<answer>" is no longer listed, but it says that one is hidden
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "<answer>"
      And I run "swift-infer discover --target Demo"
      Then it suggests nothing
      And it says "1 suggestion is hidden, as already accepted or rejected in .swiftinfer/decisions.json."

      Examples:
        | answer |
        | a      |
        | n      |

    Scenario: The others are still listed
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static let empty: Tally = Tally(votes: 0)
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, n, s"
      And I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   |
        | associativity | merge(_:_:) |
      And it says "2 suggestions are hidden, as already accepted or rejected in .swiftinfer/decisions.json."
      And it changes no file
