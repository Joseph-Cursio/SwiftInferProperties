Feature: When `swift-infer drift` warns
  A baseline records the suggestions a project has already seen. `swift-infer drift` compares today's with it, and warns
  of each Strong one that is new, or wasn't Strong before, and that nobody has decided on, for a pull request to show
  (docs/SwiftInferProperties PRD v1.0.md, §9). It only warns: it never fails the build.

  # The suggestions here are idempotence ones: templates/idempotence.feature says why a method named `normalized` is
  # Strong in a struct and Likely in a class. The number after `0x` identifies the suggestion, worked out from the
  # template and the function's signature. Each `Path` has a `==`, as discover suggests no such rule for values that can't
  # be compared.

  Rule: A Strong suggestion that isn't in the baseline is a warning

    Scenario: A project with no baseline
      Given the Swift file:
        """swift
        struct Path {
          var parts: [String]
          func normalized() -> Path { self }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      Then `swift-infer drift` warns:
        """
        warning: drift: new Strong suggestion 0x0F72CD900ED8CEBC for normalized() at Sources/Demo/Demo.swift:3 — idempotence (no recorded decision)
        """

    Scenario: A function added since the baseline
      Given the Swift file:
        """swift
        struct Path {
          var parts: [String]
          func normalized() -> Path { self }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      And `swift-infer discover --update-baseline` has run
      When the Swift file is changed to:
        """swift
        struct Path {
          var parts: [String]
          func normalized() -> Path { self }
          func trimmed() -> Path { self }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      Then `swift-infer drift` warns:
        """
        warning: drift: new Strong suggestion 0x8DD9469E28AB7F74 for trimmed() at Sources/Demo/Demo.swift:4 — idempotence (no recorded decision)
        """

    Scenario: A renamed function counts as new
      Given the Swift file:
        """swift
        struct Path {
          var parts: [String]
          func normalized() -> Path { self }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      And `swift-infer discover --update-baseline` has run
      When the Swift file is changed to:
        """swift
        struct Path {
          var parts: [String]
          func canonicalized() -> Path { self }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      Then `swift-infer drift` warns:
        """
        warning: drift: new Strong suggestion 0x1778A3211D52EB59 for canonicalized() at Sources/Demo/Demo.swift:3 — idempotence (no recorded decision)
        """

    Scenario: A Likely suggestion is not worth a warning
      Given the Swift file:
        """swift
        class Path {
          var parts: [String] = []
          func normalized() -> Path { self }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      Then `swift-infer drift` warns of nothing

  Rule: A suggestion in the baseline is a warning only if it wasn't Strong then

    Scenario: Nothing has changed but where it is and what it does
      Given the Swift file:
        """swift
        struct Path {
          var parts: [String]
          func normalized() -> Path { self }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      And `swift-infer discover --update-baseline` has run
      When the Swift file is changed to:
        """swift
        /// A path in a file system.
        struct Path {
          var parts: [String]
          func normalized() -> Path { Path(parts: parts.filter { !$0.isEmpty }) }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      Then `swift-infer drift` warns of nothing

    Scenario: One that was Likely and is now Strong
      It isn't new, so the warning says what it was.

      Given the Swift file:
        """swift
        class Path {
          var parts: [String] = []
          func normalized() -> Path { self }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      And `swift-infer discover --update-baseline` has run
      When the Swift file is changed to:
        """swift
        struct Path {
          var parts: [String] = []
          func normalized() -> Path { self }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      Then `swift-infer drift` warns:
        """
        warning: drift: suggestion 0x0F72CD900ED8CEBC for normalized() at Sources/Demo/Demo.swift:3 is now Strong, was Likely — idempotence (no recorded decision)
        """

    # All targets share one file, and updating it for one target replaces the whole of it. The guide doesn't say so.
    # `discover --update-baseline` without `--target` covers them all. Should each target keep its own entries?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/891
    @undecided
    Scenario: Updating the baseline for one target makes drift warn about another
      Given the Swift file:
        """swift
        public struct Path {
            var parts: [String]
            public func normalized() -> Path { self }
          public static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      And the file "Sources/Shop/Shop.swift":
        """swift
        public func isFree(_ cents: Int) -> Bool { cents == 0 }
        """
      When I run "swift-infer discover --target Demo --update-baseline"
      And I run "swift-infer drift --target Demo"
      Then it says "No drift detected."
      When I run "swift-infer discover --target Shop --update-baseline"
      And I run "swift-infer drift --target Demo"
      Then it says "warning: drift: new Strong suggestion 0x0F72CD900ED8CEBC for normalized()"

  Rule: Once someone has decided on a suggestion, it is not a warning

    # §9 says "a recorded decision after the baseline date". The date makes no difference: any recorded decision counts.
    Scenario Outline: One that was <decision>
      Given the Swift file:
        """swift
        struct Path {
          var parts: [String]
          func normalized() -> Path { self }
          static func == (one: Path, other: Path) -> Bool { one.parts == other.parts }
        }
        """
      And the idempotence suggestion for "normalized()" was <decision>
      Then `swift-infer drift` warns of nothing

      Examples:
        | decision              |
        | accepted              |
        | acceptedAsConformance |
        | rejected              |
        | skipped               |
