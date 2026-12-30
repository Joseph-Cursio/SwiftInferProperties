Feature: Seeing which kinds of rule a project finds useful
  Each answer given in `swift-infer discover --interactive` is kept in .swiftinfer/decisions.json. `swift-infer metrics`
  adds the answers up for each kind of rule, to show which kinds are worth having and which are mostly turned down.

  Rule: The rates are counted from what was decided

    # The first suggestion is `sanitize`, then `normalize`, and then the pair.
    Scenario: One accepted, one rejected and one skipped
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
            public static func sanitize(_ text: String) -> String { text.filter { $0 != " " } }
            public static func encode(_ text: String) -> [Character] { Array(text) }
            public static func decode(_ text: [Character]) -> String { String(text) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, n, s"
      And I run "swift-infer metrics"
      Then it says:
        """
          | Template               | Total | Accepted | Rejected | Skipped | Acceptance | Rejection | Suppression |
          |------------------------|------:|---------:|---------:|--------:|-----------:|----------:|------------:|
          | idempotence            |     2 |        1 |        1 |       0 |      50.0% |     50.0% |        0.0% |
          | round-trip             |     1 |        0 |        0 |       1 |       0.0% |      0.0% |      100.0% |

        Tier-mix at decision time:
          | Tier       | Total | Accepted | Acceptance |
          |------------|------:|---------:|-----------:|
          | Strong     |     3 |        1 |      33.3% |
        """
      And it changes no file

    # `b` writes a conformance instead of a test of the one rule.
    Scenario: A suggestion answered with a conformance counts as accepted
      Given the Swift file:
        """swift
        public struct Tally: Equatable {
            public var votes: Int
            public static let empty: Tally = Tally(votes: 0)
            public static func merge(_ first: Tally, _ second: Tally) -> Tally {
                Tally(votes: first.votes + second.votes)
            }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "b, n, n"
      Then the decisions in ".swiftinfer/decisions.json" are:
        | rule             | decision              |
        | identity-element | acceptedAsConformance |
        | commutativity    | rejected              |
        | associativity    | rejected              |
      When I run "swift-infer metrics"
      Then it says "| identity-element       |     1 |        1 |        0 |       0 |     100.0% |"

    Scenario: Rates from fewer than 20 decisions are marked as weak
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      And I run "swift-infer metrics"
      Then it says "note: idempotence — fewer than 20 decisions; rates are advisory."

    Scenario: Rates from 20 decisions aren't marked as weak
      Given the file "app/decisions.json":
        """json
        {
          "schemaVersion": 2,
          "records": [
            { "template": "idempotence", "identityHash": "0000000000000001", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000002", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000003", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000004", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000005", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000006", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000007", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000008", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000009", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000010", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000011", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000012", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000013", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000014", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000015", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000016", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000017", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000018", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000019", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" },
            { "template": "idempotence", "identityHash": "0000000000000020", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z" }
          ]
        }
        """
      When I run "swift-infer metrics --decisions app/decisions.json"
      Then it says "| idempotence            |    20 |       20 |"
      And it doesn't say "fewer than 20 decisions"

    Scenario: Before anything was decided, it says so
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer metrics"
      Then it exits with 0
      And it says:
        """
        Per-template adoption:
          (no decisions yet)
        """

  Rule: The decisions of several projects can be added up

    Scenario Outline: When two files decide the same rule, the later decision counts, with <first> given first
      Given the file "app/decisions.json":
        """json
        {
          "schemaVersion": 2,
          "records": [
            {
              "template": "idempotence", "identityHash": "950887AD6500CC5E", "decision": "accepted", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-03-01T09:00:00Z"
            }
          ]
        }
        """
      And the file "site/decisions.json":
        """json
        {
          "schemaVersion": 2,
          "records": [
            {
              "template": "idempotence", "identityHash": "950887AD6500CC5E", "decision": "rejected", "tier": "strong",
              "scoreAtDecision": 75, "signalWeights": [], "timestamp": "2026-04-01T09:00:00Z"
            }
          ]
        }
        """
      When I run "swift-infer metrics --decisions <first>/decisions.json --decisions <second>/decisions.json"
      Then it says "Decisions: 1 across 2 sources"
      And it says "| idempotence            |     1 |        0 |        1 |       0 |       0.0% |    100.0% |        0.0% |"

      Examples:
        | first | second |
        | app   | site   |
        | site  | app    |

  Rule: A decisions file that can't be read is an error

    Scenario: A file that isn't there is named
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer metrics --decisions app/decisions.json"
      Then it says "warning: decisions file not found at app/decisions.json"

    # The table of exit codes in docs/user/reference.md says that `metrics` fails for a file given with `--decisions`
    # that is missing, and for one that isn't JSON. Today it warns, prints a report of 0 decisions and exits with 0, so
    # a script reads a mistyped path as "nothing was decided".
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/886
    @wip
    Scenario: A file that isn't there makes the command fail
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer metrics --decisions app/decisions.json"
      Then it fails

    # As for a missing file: today it warns, reports 0 decisions and exits with 0.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/886
    @wip
    Scenario: A file left with a merge conflict in it makes the command fail
      Given the file "app/decisions.json":
        """
        {
        <<<<<<< HEAD
          "schemaVersion": 2,
        """
      When I run "swift-infer metrics --decisions app/decisions.json"
      Then it fails
