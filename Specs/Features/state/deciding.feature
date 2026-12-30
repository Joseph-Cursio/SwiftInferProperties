Feature: Deciding on the rules suggested about an app's state

  Only a person can say whether a suggested rule is meant to be true. `swift-infer accept-interaction` writes down a
  decision on one rule, by the identity printed with it, and `discover-interaction --interactive` asks about each rule in
  turn. The decisions are kept in `.swiftinfer/interaction-decisions.json`, a file to commit with the code.

  Rule: A decision is written down by the rule's identity, and the last one counts

    Scenario: Accepting a rule writes the decision down
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear, reset }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer accept-interaction --target Demo --identity 458CE3CB615CCD5D --decision accepted"
      Then it exits with 0
      And it says "Recorded accepted for idempotence invariant 0x458CE3CB615CCD5D on reduce."
      And the decisions in ".swiftinfer/interaction-decisions.json" are:
        | rule        | decision |
        | idempotence | accepted |

    Scenario: A second decision on the same rule takes the place of the first
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear, reset }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer accept-interaction --target Demo --identity 458CE3CB615CCD5D --decision accepted"
      And I run "swift-infer accept-interaction --target Demo --identity 458CE3CB615CCD5D --decision rejected"
      Then the decisions in ".swiftinfer/interaction-decisions.json" are:
        | rule        | decision |
        | idempotence | rejected |

    # The identity is printed as `0x458CE3CB615CCD5D`. Today, copied like that, it is refused: "no current suggestion
    # matches identity 0x0x458CE3CB615CCD5D. Re-run discover-interaction to see the current set."
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/869
    @wip
    Scenario: The identity can be given just as it is printed
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear, reset }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer accept-interaction --target Demo --identity 0x458CE3CB615CCD5D --decision accepted"
      Then it exits with 0

    Scenario: An identity that no rule has is refused, and nothing is written
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear, reset }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer accept-interaction --target Demo --identity 0123456789ABCDEF --decision accepted"
      Then it exits with 1
      And it says "no current suggestion matches identity 0x0123456789ABCDEF"
      And it changes no file

    Scenario: A decision it doesn't know is refused with the ones it does, and nothing is written
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear, reset }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer accept-interaction --target Demo --identity 458CE3CB615CCD5D --decision maybe"
      Then it exits with 1
      And it says "Valid: accepted, accepted-as-conformance, rejected, skipped."
      And it changes no file

    # Today there is a warning that the file couldn't be parsed, and then a new file takes its place. It holds only the
    # new decision, and the rejected one is lost. A merge conflict leaves a file like this one.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/833
    @wip
    Scenario: A decisions file that can't be read is left as it is, so no decision is lost
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear, reset }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      And the file ".swiftinfer/interaction-decisions.json":
        """
        <<<<<<< HEAD
        {
          "records" : [
            {
              "decision" : "rejected",
              "family" : "determinism",
              "identityHash" : "215535B6355A2D49",
              "reducerQualifiedName" : "reduce",
              "scoreAtDecision" : 30,
              "tier" : "possible",
              "timestamp" : "2026-12-01T09:00:00Z"
            }
          ],
          "schemaVersion" : 1
        }
        """
      When I run "swift-infer accept-interaction --target Demo --identity 458CE3CB615CCD5D --decision accepted"
      Then it changes no file

  Rule: With --interactive, it asks about one rule after another

    Scenario: Accepted and rejected rules are written down, and a skipped one isn't
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case clear, reset, refresh, select(Int) }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer discover-interaction --target Demo --interactive" and answer "a, n, c, s, s"
      Then it exits with 0
      And the decisions in ".swiftinfer/interaction-decisions.json" are:
        | rule        | decision                |
        | idempotence | accepted                |
        | idempotence | rejected                |
        | idempotence | accepted-as-conformance |

    Scenario: A dry run asks the same questions and writes nothing
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear, reset }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer discover-interaction --target Demo --interactive --dry-run" and answer "a, n, s"
      Then it exits with 0
      And it says "Recorded accepted."
      And it changes no file

    # Accepting a rule about a function writes a test for it. For a rule about state, only the decision is kept, which is
    # all that the reference promises. The second requirements document plans a test here too. Should there be one?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/838
    @undecided
    Scenario: An accepted rule about state gets no test
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer discover-interaction --target Demo --interactive" and answer "a, a"
      Then it changes these files:
        | file                                    | change |
        | .swiftinfer/interaction-decisions.json | new    |

    # `discover --interactive` leaves out what has been decided. This one asks again, although the reference says that
    # skipping and rejecting behave as they do there. Should it leave decided rules out as well?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/872
    @undecided
    Scenario: A rule that was rejected is asked about again the next time
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer accept-interaction --target Demo --identity 458CE3CB615CCD5D --decision rejected"
      And I run "swift-infer discover-interaction --target Demo --interactive" and answer "s, s"
      Then it says:
        """
        [1/2] [Interaction-Invariant Suggestion]
        Family:    idempotence
        Score:     40 (Likely)
        Reducer:   reduce
        Predicate: .clear
        Identity:  0x458CE3CB615CCD5D
        """

    # Without --interactive, one rule is listed here, and the other is hidden as only Possible. `discover --interactive`
    # asks only about what it would list. Should this one do the same, unless --include-possible is given?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/872
    @undecided
    Scenario: It also asks about the rules that the plain list hides
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer discover-interaction --target Demo --interactive" and answer "s, s"
      Then it says:
        """
        [2/2] [Interaction-Invariant Suggestion]
        Family:    determinism
        Score:     30 (Possible)
        """
      And it says "1 interaction-invariant suggestion."

    # Today the two rules have the same identity, so the second decision takes the place of the first, and only the
    # rejection is kept.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/757
    @wip
    Scenario: Reducers with the same name in two modules are decided on separately
      Given the file "Package.swift":
        """swift
        // swift-tools-version: 6.0
        import PackageDescription

        let package = Package(name: "Music", targets: [.target(name: "Player"), .target(name: "Library")])
        """
      And the file "Sources/Player/Player.swift":
        """swift
        struct Queue: Equatable { var tracks: [String] = [] }
        enum QueueAction { case clear }

        func reduce(state: Queue, action: QueueAction) -> Queue { Queue() }
        """
      And the file "Sources/Library/Library.swift":
        """swift
        struct Shelf: Equatable { var albums: [String] = [] }
        enum ShelfAction { case clear }

        func reduce(state: Shelf, action: ShelfAction) -> Shelf { Shelf() }
        """
      When I run "swift-infer discover-interaction --target Player --target Library --interactive" and answer "a, n, s, s"
      Then the decisions in ".swiftinfer/interaction-decisions.json" are:
        | rule        | decision |
        | idempotence | accepted |
        | idempotence | rejected |

  Rule: metrics-interaction says how many of the rules were accepted

    Scenario: One rule accepted and one rejected make half
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear, reset }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer discover-interaction --target Demo --interactive" and answer "a, n, s"
      And I run "swift-infer metrics-interaction"
      Then it says:
        """
        | Family | Accepted | AsConformance | Rejected | Skipped | Acceptance rate | Skip rate |
        |---|---:|---:|---:|---:|---:|---:|
        | Idempotence | 1 | 0 | 1 | 0 | 50% | 0% |
        """
