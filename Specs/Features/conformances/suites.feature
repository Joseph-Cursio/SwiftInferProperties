Feature: Tests for the protocols a project's types already conform to
  A type that is `Comparable` or `Codable` promises to keep that protocol's rules, such as "if a is before b, then b
  isn't before a". The compiler doesn't check them. `swift-infer scaffold-kit-suites` writes tests that do, with the
  checks from the package SwiftPropertyLaws.

  Rule: Each protocol it knows rules for, such as Comparable, gets a test, and nothing is written until asked

    Scenario: The tests are printed, for a developer to look through
      Given the Swift file:
        """swift
        public struct Version: Hashable, Comparable {
            let major: Int
            let minor: Int
            public static func < (first: Version, second: Version) -> Bool { first.major < second.major }
        }
        """
      When I run "swift-infer scaffold-kit-suites --target Demo"
      Then it exits with 0
      And it says "note: 1 carrier(s) / 5 law(s) emitted live; 0 carrier(s) / 0 law(s) commented out"
      And it says:
        """
            @Test("Version — Comparable laws")
        """
      And it says:
        """
            @Test("Version — Hashable laws")
        """
      And it changes no file

    Scenario: A test makes up values from the type's own properties
      Given the Swift file:
        """swift
        public struct Badge: Codable, Equatable {
            let name: String
            let level: Int
        }
        """
      When I run "swift-infer scaffold-kit-suites --target Demo"
      Then it says:
        """
                    try await checkCodablePropertyLaws(
                        for: Badge.self,
                        using: zip(Gen<Character>.letterOrNumber.string(of: 0...8), Gen<Int>.int(in: -10_000...10_000))
                        .map { Badge(name: $0.0, level: $0.1) },
        """

    # Someone who forgets `level` among the `CodingKeys` loses it, and the kit would only warn about that.
    Scenario: The test of a Codable type fails if a property is lost, and says how to allow it
      Given the Swift file:
        """swift
        public struct Badge: Codable, Equatable, Sendable {
            public var name: String
            public var level: Int = 0
            public init(name: String, level: Int) { self.name = name; self.level = level }
            enum CodingKeys: String, CodingKey { case name }
        }
        """
      When I run "swift-infer scaffold-kit-suites --target Demo"
      Then it says "options: LawCheckOptions(enforcement: .strict)"
      And it says:
        """
                        // `.strict` fails this test when a value isn't the same after it is saved and loaded.
                        // The kit's default only warns. If this type drops a property on purpose, name the
                        // ones it keeps, in an argument before `options`:
                        //     config: CodableLawConfig(mode: .partial(fields: [\.name, \.date])),
                        // or delete `options` to be warned only.
        """

    # Money can be made only through an initializer that may give nil, so the tool can't tell which values to try.
    Scenario: A type whose values it can't make up is commented out, with the reason
      Given the Swift file:
        """swift
        public struct Money: Equatable {
            let cents: Int
            public init?(cents: Int) {
                guard cents >= 0 else { return nil }
                self.cents = cents
            }
        }
        """
      When I run "swift-infer scaffold-kit-suites --target Demo"
      Then it says "note: 0 carrier(s) / 0 law(s) emitted live; 1 carrier(s) / 3 law(s) commented out, each with its reason."
      And it says:
        """
            // Money — 3 law(s), BLOCKED.
            // Cannot derive a generator for `Money`: the type's user `init(...)` declarations don't support derivation
        """
      And it says:
        """
            //     _ = try await checkEquatablePropertyLaws(for: Money.self, using: Money.gen())
        """

    # docs/user/guide.md says that a project's tests need PropertyLawKit, and that swift-infer itself doesn't have to be
    # there. Today every file imports SwiftInferKitEvidence, which is part of swift-infer. Nothing says which package it
    # is in, and no released version that has it can be added by its version number: each pins another package to a
    # commit, which SwiftPM refuses. So the file compiles for nobody who follows the docs.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/848
    @wip
    Scenario: The tests need no more than the packages the guide says to add
      Given the Swift file:
        """swift
        public struct Badge: Codable, Equatable {
            let name: String
            let level: Int
        }
        """
      When I run "swift-infer scaffold-kit-suites --target Demo --output Tests/DemoTests/KitSuites.swift"
      Then it changes these files:
        | file                            | change |
        | Tests/DemoTests/KitSuites.swift | new    |
      And the file "Tests/DemoTests/KitSuites.swift" doesn't have "import SwiftInferKitEvidence"

    # SwiftPropertyLaws has checks for these two protocols as well. Should they be used, or should the output say that
    # they were passed over?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/901
    @undecided
    Scenario: A type that is CaseIterable or Identifiable gets no test for that, and nothing says so
      Given the Swift file:
        """swift
        public enum Suit: CaseIterable, Sendable { case hearts, spades }
        public struct Badge: Identifiable, Equatable { public let id: Int }
        """
      When I run "swift-infer scaffold-kit-suites --target Demo"
      Then it says "note: 1 carrier(s) / 3 law(s) emitted live; 0 carrier(s) / 0 law(s) commented out"
      And it says "Badge — Equatable laws"
      And it doesn't say "CaseIterable"
      And it doesn't say "Identifiable"

  Rule: `--output` writes the tests to a file

    Scenario: The file is written where it is asked for, folders and all
      Given the Swift file:
        """swift
        public struct Badge: Codable, Equatable {
            let name: String
            let level: Int
        }
        """
      When I run "swift-infer scaffold-kit-suites --target Demo --output Tests/DemoTests/Laws/KitSuites.swift"
      Then it changes these files:
        | file                                 | change |
        | Tests/DemoTests/Laws/KitSuites.swift | new    |

    # docs/user/reference.md says that the tool never edits an existing file, other than one it wrote. Today the file is
    # replaced without a warning, and there is no copy.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/840
    @wip
    Scenario: A file somebody wrote is kept
      Given the Swift file:
        """swift
        public struct Badge: Codable, Equatable {
            let name: String
            let level: Int
        }
        """
      And the test file:
        """swift
        import Testing
        @testable import Demo

        @Test func aBadgeKeepsItsName() {
            #expect(Badge(name: "Swimmer", level: 1).name == "Swimmer")
        }
        """
      When I run "swift-infer scaffold-kit-suites --target Demo --output Tests/DemoTests/DemoTests.swift"
      Then the file "Tests/DemoTests/DemoTests.swift" has:
        """
        @Test func aBadgeKeepsItsName() {
        """

    # That is said only of tests that are printed.
    Scenario: Writing into a test target isn't reported as having written nothing
      Given the Swift file:
        """swift
        public struct Badge: Codable, Equatable {
            let name: String
            let level: Int
        }
        """
      When I run "swift-infer scaffold-kit-suites --target Demo --output Tests/DemoTests/KitSuites.swift"
      Then it doesn't say "Nothing was written into your build."

  Rule: A folder can be read instead of a target, if the module is named

    Scenario: Without the module's name, the command is refused
      Given the Swift file:
        """swift
        public struct Badge: Codable, Equatable {
            let name: String
            let level: Int
        }
        """
      When I run "swift-infer scaffold-kit-suites --sources Sources/Demo"
      Then it exits with 64
      And it says "--module is required with --sources"

    Scenario: With the module's name, the tests import it
      Given the Swift file:
        """swift
        public struct Badge: Codable, Equatable {
            let name: String
            let level: Int
        }
        """
      When I run "swift-infer scaffold-kit-suites --sources Sources/Demo --module Club"
      Then it exits with 0
      And it says "@testable import Club"
      And it says:
        """
            @Test("Badge — Codable laws")
        """
