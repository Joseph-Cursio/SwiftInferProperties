Feature: The test that accepting a suggestion writes
  Accepting a suggestion in `swift-infer discover --interactive` writes a Swift Testing file that tries the rule on a
  hundred made-up values. It is a starting point: the file is yours to run, change and commit.

  # The file imports PropertyBased and PropertyLawKit, so the test target must depend on them
  # (docs/user/tutorial.md, step 1). Nothing here builds the test: these scenarios read the file.

  Rule: The test goes into a test target that Package.swift declares, and the run says which

    Scenario: The package's one test target gets it
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it says "generated files go to Tests/DemoTests/Generated — test target 'DemoTests', from Package.swift"
      And it changes these files:
        | file                                                                             | change |
        | .swiftinfer/decisions.json                                                       | new    |
        | Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift | new    |

    Scenario: Of two test targets, the one named after the target gets it, and the run names the other
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      And the file "Package.swift":
        """swift
        // swift-tools-version: 6.1
        import PackageDescription

        let package = Package(
            name: "Demo",
            targets: [
                .target(name: "Demo"),
                .testTarget(name: "AppTests", dependencies: ["Demo"]),
                .testTarget(name: "DemoTests", dependencies: ["Demo"]),
            ]
        )
        """
      And the file "Tests/AppTests/AppTests.swift":
        """swift
        import Testing

        @Test func launches() {}
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it says "1 other test target(s) could also have taken it (AppTests) — pass --output-dir to choose."
      And it changes these files:
        | file                                                                             | change |
        | .swiftinfer/decisions.json                                                       | new    |
        | Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift | new    |

    Scenario: A test target in a folder of its own gets it there
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      And the file "Package.swift":
        """swift
        // swift-tools-version: 6.1
        import PackageDescription

        let package = Package(
            name: "Demo",
            targets: [
                .target(name: "Demo"),
                .testTarget(name: "UnitTests", dependencies: ["Demo"], path: "Checks"),
            ]
        )
        """
      And the file "Checks/Checks.swift":
        """swift
        import Testing

        @Test func launches() {}
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it changes these files:
        | file                                                                    | change |
        | .swiftinfer/decisions.json                                              | new    |
        | Checks/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift | new    |

    Scenario: With no test target, the run warns that nothing will build the test
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      And the file "Package.swift":
        """swift
        // swift-tools-version: 6.1
        import PackageDescription

        let package = Package(name: "Demo", targets: [.target(name: "Demo")])
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it says "generated files go to Tests/Generated, which NO SwiftPM target builds"
      And it says "Move them into a test target, or pass --output-dir."
      And it changes these files:
        | file                                                                   | change |
        | .swiftinfer/decisions.json                                             | new    |
        | Tests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift | new    |

    Scenario: `--output-dir` decides instead
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive --output-dir Tests/DemoTests/Rules" and answer "a"
      Then it changes these files:
        | file                                                                         | change |
        | .swiftinfer/decisions.json                                                   | new    |
        | Tests/DemoTests/Rules/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift | new    |

  Rule: The file is named after the type, the function and the rule, so no test takes another's place

    Scenario: Two types with a function of the same name get a file each
      A test may only pass values of a type that is `Sendable`. The extra file says so for both types, in the test
      target alone.

      Given the Swift file:
        """swift
        struct Path: Equatable {
          var text: String
          func normalized() -> Path { Path(text: text.lowercased()) }
        }

        struct Tag: Equatable {
          var name: String
          func normalized() -> Tag { Tag(name: name.lowercased()) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, a"
      Then it changes these files:
        | file                                                                                  | change |
        | .swiftinfer/decisions.json                                                            | new    |
        | Tests/DemoTests/Generated/SwiftInfer/SwiftInferSendableShims.swift                    | new    |
        | Tests/DemoTests/Generated/SwiftInfer/idempotence/PathNormalizedIdempotenceTests.swift | new    |
        | Tests/DemoTests/Generated/SwiftInfer/idempotence/TagNormalizedIdempotenceTests.swift  | new    |
      And the file "Tests/DemoTests/Generated/SwiftInfer/SwiftInferSendableShims.swift" has:
        """swift
        extension Path: @unchecked Sendable {}
        extension Tag: @unchecked Sendable {}
        """

    Scenario: A file of your own with that name is left as it is
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      And the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift":
        """swift
        import Testing

        @Test func normalizingTwice() {}
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it changes these files:
        | file                                                                                     | change |
        | .swiftinfer/decisions.json                                                               | new    |
        | Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotence429B0098Tests.swift | new    |

  Rule: The test calls your function, and compares the results as the rule says

    Scenario: Decoding must give back what was encoded
      Given the Swift file:
        """swift
        enum Slug {
          static func encode(_ text: String) -> String { text.replacing(" ", with: "-") }
          static func decode(_ slug: String) -> String { slug.replacing("-", with: " ") }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then the file "Tests/DemoTests/Generated/SwiftInfer/round-trip/SlugEncodeDecodeRoundTripTests.swift" has:
        """swift
        @testable import Demo
        import Foundation
        import PropertyBased
        import PropertyLawKit
        import Testing
        struct SlugEncodeDecodeRoundTripTests {
        """
      And the file "Tests/DemoTests/Generated/SwiftInfer/round-trip/SlugEncodeDecodeRoundTripTests.swift" has:
        """swift
        property: { value in Slug.decode(Slug.encode(value)) == value }
        """

    Scenario: Doing it twice must be the same as doing it once
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift" has:
        """swift
        property: { (value: String) in normalize(normalize(value)) == normalize(value) }
        """

    Scenario: Neither the order nor the grouping of a merge must matter
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var votes: Int
          static func merge(_ first: Tally, _ second: Tally) -> Tally {
            Tally(votes: first.votes + second.votes)
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, a"
      Then the file "Tests/DemoTests/Generated/SwiftInfer/commutativity/TallyMergeCommutativityTests.swift" has:
        """swift
        property: { pair in Tally.merge(pair.0, pair.1) == Tally.merge(pair.1, pair.0) }
        """
      And the file "Tests/DemoTests/Generated/SwiftInfer/associativity/TallyMergeAssociativityTests.swift" has:
        """swift
                    property: { triple in
                        Tally.merge(Tally.merge(triple.0, triple.1), triple.2)
                            == Tally.merge(triple.0, Tally.merge(triple.1, triple.2))
                    }
        """

  Rule: The same suggestion always gives the same test, with the same hundred values

    Scenario: Accepting it again, with its decision gone, writes the very same file
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift" has:
        """swift
                let seed = Seed(
                    stateA: 0xD37F4BD426820F8C,
                    stateB: 0xBFE04EE64D5383E2,
                    stateC: 0x015CA9D95EE7EFA3,
                    stateD: 0x2DBF3AFBA143047D
                )
                let result = await backend.check(
                    trials: 100,
        """
      When the file ".swiftinfer/decisions.json" is changed to:
        """json
        { "schemaVersion": 2, "records": [] }
        """
      And I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it changes these files:
        | file                       | change  |
        | .swiftinfer/decisions.json | changed |

  Rule: You can edit the test, and later runs leave it alone

    Scenario: Accepting another suggestion doesn't touch a test you have edited
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      And the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift" is changed to:
        """swift
        @testable import Demo
        import Testing

        @Test func normalizingTwice() {
          #expect(normalize(normalize("ABC")) == normalize("ABC"))
        }
        """
      And the Swift file is changed to:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        func flatten(_ text: String) -> String { text.filter { $0 != "\n" } }
        """
      And I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it changes these files:
        | file                                                                           | change  |
        | .swiftinfer/decisions.json                                                     | changed |
        | Tests/DemoTests/Generated/SwiftInfer/idempotence/FlattenIdempotenceTests.swift | new     |

    # The guide says that you can edit the test freely, and that your edits survive because the decision is on record.
    # Without the record, which the guide says to delete when you want to be asked again, accepting writes over the
    # edited file and says only "Wrote". docs/user/reference.md allows that, since the tool wrote the file first.
    # Should an edited test be kept, or the run at least say that it replaced one?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/840
    @undecided
    Scenario: Accepting a suggestion with no decision on record replaces the test you edited
      The edit raises the number of values from 100 to 5000.

      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      And the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift":
        """swift
        // Suggestion identity: 0x429B009882E39F40
        // Template: idempotence

        @testable import Demo
        import PropertyBased
        import PropertyLawKit
        import Testing

        struct NormalizeIdempotenceTests {
          @Test func normalize_isIdempotent() async {
            let result = await SwiftPropertyBasedBackend().check(
              trials: 5000,
              seed: Seed(stateA: 1, stateB: 2, stateC: 3, stateD: 4),
              sample: { rng in Gen<Character>.letterOrNumber.string(of: 0...8).run(using: &rng) },
              property: { (value: String) in normalize(normalize(value)) == normalize(value) }
            )
            if case .failed = result { Issue.record("normalize(_:) changed something the second time") }
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it changes these files:
        | file                                                                             | change  |
        | .swiftinfer/decisions.json                                                       | new     |
        | Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift | changed |
      And the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift" has:
        """
        trials: 100,
        """

    Scenario: The test's first line says that it is yours to edit
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift" has:
        """
        // Written by `swift-infer discover --interactive`; yours to edit.
        // Source: Sources/Demo/Demo.swift:1
        // Suggestion identity: 0x429B009882E39F40
        // Template: idempotence
        """

  Rule: When the tool can't make values, or can't write the test, it says so

    # docs/SwiftInferProperties PRD v1.0.md, §16, wants this file not to compile until somebody finishes it, and the
    # file itself says that it won't. docs/user/guide.md says the opposite: "rather than a stub that won't compile".
    Scenario: A type the tool can't make values of leaves a gap to fill in
      Given the Swift file:
        """swift
        final class Session: Equatable {
          let token: String
          private init(token: String) { self.token = token }
          static func == (left: Session, right: Session) -> Bool { left.token == right.token }
        }

        func normalize(_ session: Session) -> Session { session }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it says "Generator: .todo"
      And the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift" has:
        """
        Session.gen() /* TODO: no generator derived
        """
      And the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/NormalizeIdempotenceTests.swift" has:
        """
        this will not compile */
        """

    Scenario: The question doesn't say that values can't be made when they can
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it doesn't say "Generator: not derived"
      And it says "Generator: .derivedComposite, confidence: .high"

    Scenario: The same for a method that takes nothing, whose values are of its own type
      Given the Swift file:
        """swift
        struct Path: Equatable {
          var text: String
          func normalized() -> Path { Path(text: text.lowercased()) }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it doesn't say "Generator: not derived"
      And it says "Generator: .derivedMemberwise, confidence: .medium"

    Scenario: The same for a type inside another, which the code calls by its last name
      Given the Swift file:
        """swift
        struct Library {
          struct Title: Equatable {
            var text: String
            func normalized() -> Title { Title(text: text.lowercased()) }
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it says "Generator: .derivedMemberwise, confidence: .medium"
      And the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/LibraryTitleNormalizedIdempotenceTests.swift" has:
        """
        Library.Title(text: $0)
        """

    Scenario: The question isn't about another type with the same last name
      Values of the outer Title could be made, but not of the one the test is about.

      Given the Swift file:
        """swift
        struct Title: Equatable { var text: String }

        struct Library {
          final class Title: Equatable {
            private let token: AnyObject
            private init(token: AnyObject) { self.token = token }
            static func == (first: Title, second: Title) -> Bool { first.token === second.token }
            func normalized() -> Title { self }
          }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it says "Generator: .todo"
      And the file "Tests/DemoTests/Generated/SwiftInfer/idempotence/LibraryTitleNormalizedIdempotenceTests.swift" has:
        """
        this will not compile */
        """

    # docs/user/guide.md says that `accepted` means "Property-test stub was written". Here nothing is written, and the
    # suggestion is never asked about again, as if there were a test. Should it be recorded in another way?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/838
    @undecided
    Scenario: A suggestion with no test to write is still recorded as accepted
      Given the Swift file:
        """swift
        func deduplicated<Item: Hashable>(_ items: [Item]) -> [Item] {
          var seen: Set<Item> = []
          return items.filter { seen.insert($0).inserted }
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it says "note: no stub written — deduplicated(_:) takes Item, which is a generic parameter"
      And it says "decision recorded without writing a file"
      And it changes these files:
        | file                       | change |
        | .swiftinfer/decisions.json | new    |
      And the decisions in ".swiftinfer/decisions.json" are:
        | rule               | decision |
        | idempotence        | accepted |
        | role-postcondition | skipped  |
