Feature: Seeing at a glance which rules a project keeps
  `swift-infer report` sums up what the tool knows about a project: how many rules it suggests, how many of them have
  been tried, and how that went. It reads the index that `swift-infer index` wrote, and what `swift-infer verify` found
  when it ran each rule against the code.

  # `verify` builds and runs a test, and keeps the outcome in .swiftinfer/verify-evidence.json. The scenarios give that
  # file as `verify` writes it, so that they don't have to wait for a build.

  Rule: The report counts the rules, and what trying them showed

    Scenario: Before anything was tried, it counts the suggestions and says how to try them
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
            public static func parse(_ text: String) -> Int? { Int(text) }
        }
        public func trimmed(_ text: String) -> String { text.filter { $0 != " " } }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer report"
      Then it says:
        """
        Algebraic surface — 4 properties
          Strong 1 · Likely 1 · Possible 2
          by template: idempotence 2, input-totality 1, value-round-trip 1

        Interaction surface — none indexed

        Measured verify — no evidence yet (run `swift-infer verify --all-from-index`)
        """
      And it changes no file

    Scenario: With no index yet, it says to make one
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer report"
      Then it says "No .swiftinfer/index.json found. Run `swift-infer index --target <X>`"

    # `sanitize("//")` is "/", and doing it again gives "".
    Scenario: After a run of verify, it counts the rules that held and those that didn't
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
            public static func sanitize(_ text: String) -> String { text.hasPrefix("/") ? String(text.dropFirst()) : text }
        }
        """
      And the file ".swiftinfer/verify-evidence.json":
        """json
        {
          "schemaVersion": 1,
          "records": [
            {
              "template": "idempotence", "identityHash": "950887AD6500CC5E", "outcome": "measured-bothPass",
              "subjectFingerprint": "856B235B83472ED5",
              "capturedAt": "2026-12-01T09:00:00Z", "swiftInferVersion": "1.160.0"
            },
            {
              "template": "idempotence", "identityHash": "38F10EA6EFF077C8", "outcome": "measured-defaultFails",
              "subjectFingerprint": "EED2A72C6185C510", "detail": "trial=107",
              "capturedAt": "2026-12-01T09:00:00Z", "swiftInferVersion": "1.160.0"
            }
          ]
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer report"
      Then it says:
        """
        Measured verify — 2 record(s)
          Proven 1 · Disproven 1 · Unverifiable 0 · Inconclusive 0
        """

    # It names the rule and the suggestion's number, but not the function. To learn that it is `sanitize`, the reader
    # has to look the number up with `swift-infer query`. Should the line name the function, and the input that broke
    # the rule?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/885
    @undecided
    Scenario: A rule that didn't hold is listed by its number, not by its function
      Given the Swift file:
        """swift
        public enum Slug {
            public static func sanitize(_ text: String) -> String { text.hasPrefix("/") ? String(text.dropFirst()) : text }
        }
        """
      And the file ".swiftinfer/verify-evidence.json":
        """json
        {
          "schemaVersion": 1,
          "records": [
            {
              "template": "idempotence", "identityHash": "38F10EA6EFF077C8", "outcome": "measured-defaultFails",
              "subjectFingerprint": "EED2A72C6185C510", "detail": "trial=107",
              "capturedAt": "2026-12-01T09:00:00Z", "swiftInferVersion": "1.160.0"
            }
          ]
        }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer report"
      Then it says:
        """
          Disproven — executed and refuted:
            ✗ idempotence  38F10EA6EFF077C8  — trial=107
        """
      And it doesn't say "sanitize"

    # docs/reference/report-command.md gives the tiers as Verified, Strong, Likely and Possible, and `discover` calls
    # this rule Verified, with a score of 125. Today the report says "Strong 1": the index never takes in what `verify`
    # found, so nothing in it is ever Verified.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/885
    @wip
    Scenario: A rule that held is counted as Verified
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      And the file ".swiftinfer/verify-evidence.json":
        """json
        {
          "schemaVersion": 1,
          "records": [
            {
              "template": "idempotence", "identityHash": "950887AD6500CC5E", "outcome": "measured-bothPass",
              "subjectFingerprint": "856B235B83472ED5",
              "capturedAt": "2026-12-01T09:00:00Z", "swiftInferVersion": "1.160.0"
            }
          ]
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     | score | tier     |
        | idempotence | normalize(_:) | 125   | Verified |
      When I run "swift-infer index --target Demo"
      And I run "swift-infer report"
      Then it says:
        """
        Algebraic surface — 1 property
          Verified 1
        """

  Rule: The report goes by the last run of verify and the whole index, even for code that has changed

    # `normalize` now adds a full stop each time, so doing it twice isn't the same as once. `docc` leaves such a rule
    # out, as the code is no longer the code that was tested. Should the report still call it proven?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/885
    @undecided
    Scenario: A rule that held is still counted as proven after its function has changed
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      And the file ".swiftinfer/verify-evidence.json":
        """json
        {
          "schemaVersion": 1,
          "records": [
            {
              "template": "idempotence", "identityHash": "950887AD6500CC5E", "outcome": "measured-bothPass",
              "subjectFingerprint": "856B235B83472ED5",
              "capturedAt": "2026-12-01T09:00:00Z", "swiftInferVersion": "1.160.0"
            }
          ]
        }
        """
      When the Swift file is changed to:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() + "." }
        }
        """
      And I run "swift-infer index --target Demo"
      And I run "swift-infer report"
      Then it says "Proven 1 · Disproven 0 · Unverifiable 0 · Inconclusive 0"

    # The index keeps the rules of deleted functions as history, unless it is made with `--fresh`: see
    # project/index_and_query.feature. The report doesn't say that some of what it counts is gone, and `insights` and
    # `suggest-refactors` go on suggesting changes to types that no longer have the function. Should they leave it out?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/885
    @undecided
    Scenario: The rules of a deleted function are still counted
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
            public static func trimmed(_ text: String) -> String { text.filter { $0 != " " } }
        }
        """
      When I run "swift-infer index --target Demo"
      And the Swift file is changed to:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      And I run "swift-infer index --target Demo"
      And I run "swift-infer report"
      Then it says:
        """
        Algebraic surface — 2 properties
          Strong 2
          by template: idempotence 2
        """
