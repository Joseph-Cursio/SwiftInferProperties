Feature: Starting the code that makes up values of a type
  A generated test needs values to try, and makes them up from a type's properties. When one property is of a type it
  knows nothing about, somebody has to help. `swift-infer scaffold` writes a start of that code, a function `gen()`, with
  a gap for each part to fill in.

  Rule: Only the parts the tool can't work out are left to fill in

    Scenario: A place on a map is left as a gap, and the name beside it isn't
      Given the Swift file:
        """swift
        import CoreLocation

        public struct Shop {
            let name: String
            let place: CLLocation
        }
        """
      When I run "swift-infer scaffold --target Demo"
      Then it changes these files:
        | file                                                 | change |
        | Tests/Generated/SwiftInfer/Scaffolds.generated.swift | new    |
      And the file "Tests/Generated/SwiftInfer/Scaffolds.generated.swift" has:
        """
        extension Shop {
            // Scaffolded — fill the <#...#> placeholder(s) to enable property-based testing.
            static func gen() -> Generator<Shop, some SendableSequenceType> {
                zip(Gen<Character>.letterOrNumber.string(of: 0...8), <#Generator<CLLocation>#>)
                .map { Shop(name: $0.0, place: $0.1) }
            }
        }
        """

    Scenario: A type it can make up by itself needs no such code
      Given the Swift file:
        """swift
        public struct Badge {
            let name: String
            let level: Int
        }
        """
      When I run "swift-infer scaffold --target Demo"
      Then it exits with 0
      And it says "scaffold: no partially-derivable types — nothing to write."
      And it changes no file

    # Its only way to be made can fail, so there is nothing to start from. `scaffold-kit-suites` gives the same reason.
    Scenario: A type it can't help with at all is named, with the reason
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
      When I run "swift-infer scaffold --target Demo"
      Then it exits with 0
      And it says:
        """
        scaffold: wrote nothing.
        scaffold: 1 type(s) need a gen() written by hand, as there is nothing to start one from:
          Cannot derive a generator for `Money`: the type's user `init(...)` declarations don't support derivation
        """
      And it doesn't say "no partially-derivable types"
      And it changes no file

    # An enum that only groups functions has no values, so nobody needs to write anything for it.
    Scenario: An enum without cases isn't named
      Given the Swift file:
        """swift
        public enum Slug {
            public static func normalize(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer scaffold --target Demo"
      Then it says "scaffold: no partially-derivable types — nothing to write."
      And it doesn't say "Slug"

  Rule: The file is written afresh each time

    # The file asks for its gaps to be filled in, and then moved to a test target. Whoever fills them in first, and runs
    # the command again for a new type, loses that work, and is told only "wrote 1 stub(s)". Should it keep a file that
    # has been changed, or at least warn?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/840
    @undecided
    Scenario: Running it again puts the gaps back over what was filled in
      Given the Swift file:
        """swift
        import CoreLocation

        public struct Visit {
            let place: CLLocation
        }
        """
      When I run "swift-infer scaffold --target Demo"
      And the file "Tests/Generated/SwiftInfer/Scaffolds.generated.swift" is changed to:
        """swift
        import CoreLocation
        import PropertyLawKit

        extension Visit {
            static func gen() -> Generator<Visit, some SendableSequenceType> {
                Gen<Int>.int(in: 0...89).map { Visit(place: CLLocation(latitude: Double($0), longitude: 0)) }
            }
        }
        """
      And I run "swift-infer scaffold --target Demo"
      Then it exits with 0
      And it changes these files:
        | file                                                 | change  |
        | Tests/Generated/SwiftInfer/Scaffolds.generated.swift | changed |
      And the file "Tests/Generated/SwiftInfer/Scaffolds.generated.swift" has:
        """
                <#Generator<CLLocation>#>.map { Visit(place: $0) }
        """
      And the file "Tests/Generated/SwiftInfer/Scaffolds.generated.swift" doesn't have "latitude"

  Rule: `--output` says where the file goes

    Scenario: With `--output`, the code goes where it is asked for
      Given the Swift file:
        """swift
        import CoreLocation

        public struct Visit {
            let place: CLLocation
        }
        """
      When I run "swift-infer scaffold --target Demo --output Tests/DemoTests/Generators.swift"
      Then it changes these files:
        | file                             | change |
        | Tests/DemoTests/Generators.swift | new    |
