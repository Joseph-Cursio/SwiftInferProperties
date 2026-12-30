Feature: Checking again after the code has changed
  A rule that held last month may not hold today. `swift-infer accept-check` tests the rules you accepted once more, and
  `swift-infer verify --replay-only` those that were ever found broken. This feature also says which of
  these runs end with an error, so that a build server can stop on it (docs/user/reference.md, Exit codes).

  # Accepting a suggestion is answering `a` to it in `discover --interactive`, which writes it to
  # .swiftinfer/decisions.json.

  Rule: accept-check says which accepted rules still hold and which no longer do

    # `trim` took the spaces off the front of a title. After the change it takes off whatever comes first, so doing it
    # twice takes off more than doing it once.
    @builds
    Scenario: Of two accepted rules, one still holds and the other is broken by a change
      Given the Swift file:
        """swift
        public enum Slug {
          public static func normalize(_ title: String) -> String { title.lowercased() }
          public static func trim(_ title: String) -> String { String(title.drop { $0 == " " }) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, a"
      And the Swift file is changed to:
        """swift
        public enum Slug {
          public static func normalize(_ title: String) -> String { title.lowercased() }
          public static func trim(_ title: String) -> String { String(title.dropFirst()) }
        }
        """
      And I run "swift-infer accept-check"
      Then it says:
        """
          950887AD6500CC5E  idempotence  still-passes (bothPass)
          9EE9020F34B5BF22  idempotence  now-fails (defaultFails)

        Summary:
          still-passes: 1
          now-fails: 1
          obsolete: 0
          error: 0
        """

    # The hyphen is added again each time, so the accepted rule is false now. But `discover` can tell from the code that
    # it is, and suggests it no longer, so today accept-check says "obsolete" and tests nothing. If verify or
    # accept-check has run in the same folder before, the index still has the rule, and the answer is "now-fails".
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/882
    @wip
    Scenario: An accepted rule that a change plainly breaks no longer holds, though discover drops it
      Given the Swift file:
        """swift
        public enum Slug {
          public static func normalize(_ title: String) -> String { title.lowercased() }
          public static func trim(_ title: String) -> String { String(title.drop { $0 == " " }) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, s"
      And the Swift file is changed to:
        """swift
        public enum Slug {
          public static func normalize(_ title: String) -> String { title.lowercased() + "-" }
          public static func trim(_ title: String) -> String { String(title.drop { $0 == " " }) }
        }
        """
      And I run "swift-infer accept-check"
      Then it says "950887AD6500CC5E  idempotence  now-fails"

    # Once accept-check, verify or index has run, the index remembers the old function. Today accept-check then tries to
    # call it, and says "error (build failed (exit 1))". With no index it says "obsolete", as it should.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/882
    @builds @wip
    Scenario: An accepted rule about a function that has been renamed is obsolete, not an error
      Given the Swift file:
        """swift
        public enum Slug {
          public static func normalize(_ title: String) -> String { title.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      And I run "swift-infer index --target Demo"
      And the Swift file is changed to:
        """swift
        public enum Slug {
          public static func canonicalize(_ title: String) -> String { title.lowercased() }
        }
        """
      And I run "swift-infer accept-check"
      Then it says "950887AD6500CC5E  idempotence  obsolete"

    # This rule says that `parse` never crashes. Accepting it writes a test, but verify can't run a rule of its kind.
    Scenario: An accepted rule that can't be tested is an error, not one that still holds
      Given the Swift file:
        """swift
        public enum Name {
          public static func parse(_ text: String) -> [String] { text.split(separator: " ").map(String.init) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      And I run "swift-infer accept-check"
      Then it says:
        """
        Summary:
          still-passes: 0
          now-fails: 0
          obsolete: 0
          error: 1
        """

    Scenario: With nothing accepted there is nothing to check
      Given the Swift file:
        """swift
        public enum Slug {
          public static func normalize(_ title: String) -> String { title.lowercased() }
        }
        """
      When I run "swift-infer accept-check"
      Then it exits with 0
      And it says "no accepted decisions to re-check"

  Rule: A rule that was ever broken is tested again on every run, which fails while the rule doesn't hold

    # The inputs that broke a rule are kept in .swiftinfer/verify-corpus.json.
    @builds
    Scenario: The run fails before the lost minus sign is put right, and passes afterwards
      Given the Swift file:
        """swift
        public struct ZigZag {
          public static func encode(_ value: Int) -> UInt { value.magnitude }
          public static func decode(_ raw: UInt) -> Int { Int(truncatingIfNeeded: raw) }
        }
        """
      When I run "swift-infer verify --suggestion 0xAC62B43C7E943E95"
      And I run "swift-infer verify --replay-only"
      Then it exits with 1
      And it says "✓ now holds: 0   ✗ still failing: 1   ? inconclusive: 0"
      When the Swift file is changed to:
        """swift
        public struct ZigZag {
          public static func encode(_ value: Int) -> UInt { UInt(bitPattern: value) }
          public static func decode(_ raw: UInt) -> Int { Int(bitPattern: raw) }
        }
        """
      And I run "swift-infer verify --replay-only"
      Then it exits with 0
      And it says "✓ now holds: 1   ✗ still failing: 0   ? inconclusive: 0"

    # The same code in an enum with no cases, and the bug is still there. `verify --suggestion` finds it, but today
    # --replay-only says "inconclusive: 1" and ends with 0, so a build server that runs it stays green.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/880
    @builds @wip
    Scenario: The run fails for a pair of functions kept in an enum with no cases
      Given the Swift file:
        """swift
        public enum ZigZag {
          public static func encode(_ value: Int) -> UInt { value.magnitude }
          public static func decode(_ raw: UInt) -> Int { Int(truncatingIfNeeded: raw) }
        }
        """
      When I run "swift-infer verify --suggestion 0xAC62B43C7E943E95"
      And I run "swift-infer verify --replay-only"
      Then it exits with 1

    Scenario: With nothing recorded there is nothing to fail
      Given the Swift file:
        """swift
        public enum Slug {
          public static func normalize(_ title: String) -> String { title.lowercased() }
        }
        """
      When I run "swift-infer verify --replay-only"
      Then it exits with 0
      And it says "no recorded counterexamples"

  Rule: A broken rule is news and not an error, unless you ask for one

    # The first run finds the same broken rule as the second.
    @builds
    Scenario: verify ends with 0 for a broken rule, and with 1 when told to fail
      Given the Swift file:
        """swift
        public struct ZigZag {
          public static func encode(_ value: Int) -> UInt { value.magnitude }
          public static func decode(_ raw: UInt) -> Int { Int(truncatingIfNeeded: raw) }
        }
        """
      When I run "swift-infer verify --suggestion 0xAC62B43C7E943E95"
      Then it exits with 0
      And it says "✗ verify fails"
      When I run "swift-infer verify --suggestion 0xAC62B43C7E943E95 --fail-on-refutation"
      Then it exits with 1
      And it says "✗ verify fails"

    # The table of exit codes says nothing about accept-check, and no option makes it fail. verify-interaction and
    # accept-check-interaction are the same. A build server would have to search the text for "now-fails". Should they
    # have a --fail-on-refutation too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/882
    @builds @undecided
    Scenario: accept-check ends with 0 though an accepted rule no longer holds
      Given the Swift file:
        """swift
        public enum Slug {
          public static func trim(_ title: String) -> String { String(title.drop { $0 == " " }) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      And the Swift file is changed to:
        """swift
        public enum Slug {
          public static func trim(_ title: String) -> String { String(title.dropFirst()) }
        }
        """
      And I run "swift-infer accept-check"
      Then it says "9EE9020F34B5BF22  idempotence  now-fails"
      And it exits with 0
