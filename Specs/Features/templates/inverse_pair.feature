Feature: Which pairs that undo each other get an inverse-pair suggestion
  Adding a book and then removing it should leave the shelf as it was. `swift-infer discover` calls that rule an inverse
  pair. It says the same as a round trip, for functions that change a value in place and for values that can't be
  compared with `==`. round_trip.feature shows the ordinary case.

  Rule: Two methods that change a value in place are paired by their names

    # docs/user/reference.md says an inverse pair scores 35 at most, which is hidden by default, and is for names such as
    # `mirror`, not for everyday ones. Which is right?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/854
    @undecided
    Scenario: insert and remove are shown by default
      Given the Swift file:
        """swift
        struct Shelf: Equatable {
          var books: [String] = []
          mutating func insert(_ book: String) { books.append(book) }
          mutating func remove(_ book: String) { books.removeAll { $0 == book } }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule         | functions                          | score | tier   |
        | inverse-pair | Shelf.insert(_:), Shelf.remove(_:) | 50    | Likely |

    # `push`/`pop`, `open`/`close` and `lock`/`unlock` are on the guide's list of names that undo each other. A `pop`
    # usually takes nothing and returns the item, and `open` and `lock` take nothing, so written that way none of them pairs. Should
    # they, or should the guide say that these names only help when both methods take the same argument?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/861
    @undecided
    Scenario: A stack's push and pop aren't paired
      Given the Swift file:
        """swift
        struct Stack: Equatable {
          var items: [Int] = []
          mutating func push(_ item: Int) { items.append(item) }
          mutating func pop() -> Int? { items.popLast() }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests nothing

  Rule: A type that isn't Equatable gets the rule as an inverse pair

    # Both say that `unpack(pack(x))` is `x`. The round trip can't be tested until Seat is Equatable, which only its
    # doubts mention, yet it comes first, as Strong. docs/user/reference.md has inverse-pair for names such as `mirror`,
    # "distinct from codec naming". Should there be one suggestion here, and which?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/854
    @undecided
    Scenario: Values that can't be compared get the same rule twice
      Given the Swift file:
        """swift
        struct Seat { var row: UInt8 }

        enum SeatNumber {
          static func pack(_ seat: Seat) -> UInt8 { seat.row }
          static func unpack(_ number: UInt8) -> Seat { Seat(row: number) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule         | functions            | score | tier   |
        | round-trip   | pack(_:), unpack(_:) | 75    | Strong |
        | inverse-pair | pack(_:), unpack(_:) | 40    | Likely |

    Scenario: Values that can be compared get the round trip only
      Given the Swift file:
        """swift
        struct Seat: Equatable { var row: UInt8 }

        enum SeatNumber {
          static func pack(_ seat: Seat) -> UInt8 { seat.row }
          static func unpack(_ number: UInt8) -> Seat { Seat(row: number) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions            | score | tier   |
        | round-trip | pack(_:), unpack(_:) | 75    | Strong |

  Rule: A project can name inverse pairs of its own

    # docs/user/reference.md says that these verbs raise the score. The pair stays a hidden guess at 25, as it is without
    # the file. To count, the two names have to be given as a pair, under `inversePairs`. Should the verbs count too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/847
    @undecided
    Scenario: The project's inverse verbs don't raise the score
      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "inverseElementVerbs": ["mirror", "antipodal"] }
        """
      And the Swift file:
        """swift
        struct Vector { var x = 0.0, y = 0.0 }

        func mirror(_ vector: Vector) -> Vector { Vector(x: -vector.x, y: vector.y) }
        func antipodal(_ vector: Vector) -> Vector { Vector(x: -vector.x, y: -vector.y) }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule         | functions                 | score | tier     |
        | idempotence  | mirror(_:)                | 30    | Possible |
        | idempotence  | antipodal(_:)             | 30    | Possible |
        | inverse-pair | mirror(_:), antipodal(_:) | 25    | Possible |
