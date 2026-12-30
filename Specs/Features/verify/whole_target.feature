Feature: Finding out which of a target's suggested rules the code keeps
  `swift-infer prove-then-show` puts every suggestion of a target to the test, the unlikely ones that `discover` hides
  among them, and sorts them by what came of it (docs/reference/prove-then-show.md). verify/one_rule.feature shows how
  one rule is tested.

  Rule: The report keeps rules that held, rules that broke and rules nobody could test apart

    # `merge` keeps the higher level, so the order doesn't matter. `encode` loses the minus sign. A smaller number
    # doesn't always decode to a smaller one, but that was only an unlikely guess. No Session can be made to try.
    @builds
    Scenario: Of five suggestions two hold, one likely one and one unlikely one break, and one isn't tested
      Given the Swift file:
        """swift
        public struct Badge: Equatable, Sendable {
          public var level: Int

          public init(level: Int) { self.level = level }

          public static func merge(_ one: Badge, _ other: Badge) -> Badge {
            Badge(level: max(one.level, other.level))
          }
        }

        public struct ZigZag {
          public static func encode(_ value: Int) -> UInt { value.magnitude }
          public static func decode(_ raw: UInt) -> Int { Int(truncatingIfNeeded: raw) }
        }

        public final class Session: Equatable {
          public let user: String

          private init(user: String) { self.user = user }

          public static func == (one: Session, other: Session) -> Bool { one.user == other.user }
        }

        public func normalize(_ session: Session) -> Session { session }
        """
      When I run "swift-infer prove-then-show --target Demo"
      Then it exits with 0
      And it says "Proven 2 · Expected-to-hold 1 · Disproven 1 · Unverifiable 1 · Inconclusive 0"
      And it says:
        """
        PROVEN — surface these (verified by an executed property test)
          ✓ Badge  associativity  merge(_:_:)
          ✓ Badge  commutativity  merge(_:_:)

        EXPECTED TO HOLD, AND DOES NOT — read these first (a high-confidence pick that execution refuted)
          ! ZigZag  round-trip  encode(_:)   [counterexample: -1]
        """
      And it says "✗ ZigZag  monotonicity  decode(_:)   [counterexample: (0, 9223372036854775808)]"
      And it says:
        """
        UNVERIFIABLE — NOT tested, NOT a pass (the law never ran)
          ? (free)  idempotence  normalize(_:)   (unsupported-carrier: Session)
        """

    # The rule is false: 8080 becomes 8081, and doing it again gives 8082. A made-up number is hardly ever 8080, though
    # the function names it. The docs say only that a proven rule "held under an executed property test". Is "proven"
    # the word for that, and should the numbers and texts a function names be among the values tried?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/876
    @builds @undecided
    Scenario: A false rule is listed as proven when only two numbers break it
      Given the Swift file:
        """swift
        /// Moves on from a port that is taken.
        public func normalize(_ port: Int) -> Int {
          switch port {
          case 8080: 8081
          case 8081: 8082
          default: port
          }
        }
        """
      When I run "swift-infer prove-then-show --target Demo --template idempotence"
      Then it says:
        """
        PROVEN — surface these (verified by an executed property test)
          ✓ (free)  idempotence  normalize(_:)
        """

  Rule: Every suggestion is tested, if one by one it could be

    # `verify` tests this very pair and finds -1. Today prove-then-show leaves it out, as the enum has no values, though
    # the rule is about an Int. It counts the pair as "subject not visible to tests" and says to make it less private.
    # A struct in place of the enum is tested.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/880
    @builds @wip
    Scenario: An encoder and decoder kept in an enum with no cases are tested
      Given the Swift file:
        """swift
        public enum ZigZag {
          public static func encode(_ value: Int) -> UInt { value.magnitude }
          public static func decode(_ raw: UInt) -> Int { Int(truncatingIfNeeded: raw) }
        }
        """
      When I run "swift-infer prove-then-show --target Demo"
      Then it says "! ZigZag  round-trip  encode(_:)   [counterexample: -1]"

  # No scenario below here builds anything: none of these suggestions can be tested.

  Rule: The report says what stands in the way of a test, and what would help

    Scenario: A type that no value can be made of needs a function that makes one
      Given the Swift file:
        """swift
        public final class Session: Equatable {
          public let user: String

          private init(user: String) { self.user = user }

          public static func == (one: Session, other: Session) -> Bool { one.user == other.user }
        }

        public func normalize(_ session: Session) -> Session { session }
        """
      When I run "swift-infer prove-then-show --target Demo"
      Then it exits with 0
      And it says "Proven 0 · Expected-to-hold 0 · Disproven 0 · Unverifiable 1 · Inconclusive 0"
      And it says:
        """
        Unverifiable by cause: no generator for the carrier 1
          · 1 — add `static func gen() -> Generator<T, some SendableSequenceType>` for that carrier
        """

    # Today the first line says "1 pick(s) tested", and the list below it "NOT tested".
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/881
    @wip
    Scenario: The first line doesn't count a suggestion that couldn't be tested
      Given the Swift file:
        """swift
        public final class Session: Equatable {
          public let user: String

          private init(user: String) { self.user = user }

          public static func == (one: Session, other: Session) -> Bool { one.user == other.user }
        }

        public func normalize(_ session: Session) -> Session { session }
        """
      When I run "swift-infer prove-then-show --target Demo"
      Then it says "Prove-then-show — 0 of 1"

  Rule: Only the target that was asked for is tested

    # `--target` is the one "to index + verify". Today every suggestion in the index is tested, so Demo's is there too,
    # and nothing in a row says which target it is from.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/881
    @wip
    Scenario: The suggestions of a target that was looked at before are left out
      Given the file "Package.swift":
        """swift
        // swift-tools-version: 6.1
        import PackageDescription

        let package = Package(
            name: "Demo",
            platforms: [.macOS(.v14)],
            products: [.library(name: "Demo", targets: ["Demo", "Billing"])],
            targets: [.target(name: "Demo"), .target(name: "Billing")]
        )
        """
      And the Swift file:
        """swift
        public final class Session {
          private init() {}
        }

        public func normalize(_ session: Session) -> Session { session }
        """
      And the file "Sources/Billing/Billing.swift":
        """swift
        public final class Receipt {
          private init() {}
        }

        public func normalize(_ receipt: Receipt) -> Receipt { receipt }
        """
      When I run "swift-infer index --target Demo"
      And I run "swift-infer prove-then-show --target Billing"
      Then it says "unsupported-carrier: Receipt"
      And it doesn't say "unsupported-carrier: Session"

    # `discover` ends with 64 for the same slip, and lists the targets there are. Today this ends with 0 and says that
    # the folder Sources/Demmo exists but has no Swift files in it, which isn't so.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/881
    @wip
    Scenario: A target that isn't there is an error
      Given the Swift file:
        """swift
        public enum Slug {
          public static func normalize(_ title: String) -> String { title.lowercased() }
        }
        """
      When I run "swift-infer prove-then-show --target Demmo"
      Then it exits with 64
      And it says "Available target(s): Demo."
