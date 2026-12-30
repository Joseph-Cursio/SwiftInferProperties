Feature: Which constants get an identity-element suggestion
  A neutral value changes nothing: merging with an empty tally gives back the tally you had, on either side. `merge(x,
  .empty) == x` and `merge(.empty, x) == x`. `swift-infer discover` calls it the identity element, and looks for a
  function of two values and a constant of the same type (docs/user/reference.md, Templates).

  Rule: The constant's name says that it is neutral

    Scenario: merge and empty are a Strong suggestion
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          static let empty: Tally = Tally(coins: 0)
          static func merge(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions                | score | tier   |
        | identity-element | merge(_:_:), Tally.empty | 75    | Strong |
        | commutativity    | merge(_:_:)              | 70    | Likely |
        | associativity    | merge(_:_:)              | 70    | Likely |

    Scenario Outline: `<constant>` counts as a neutral value
      `larger` isn't a name the tool knows, so this is the only suggestion.

      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: UInt
          static let `<constant>`: Tally = Tally(coins: 0)
          static func larger(_ first: Tally, _ second: Tally) -> Tally { first.coins > second.coins ? first : second }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions                      | score | tier   |
        | identity-element | larger(_:_:), Tally.<constant> | 75    | Strong |

      Examples:
        | constant |
        | empty    |
        | identity |
        | none     |
        | default  |

    Scenario: A constant named `nothing` isn't taken for a neutral value
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: UInt
          static let nothing: Tally = Tally(coins: 0)
          static func larger(_ first: Tally, _ second: Tally) -> Tally { first.coins > second.coins ? first : second }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests nothing

    Scenario: `zero` counts for add
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          static let zero: Tally = Tally(coins: 0)
          static func add(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions             | score | tier   |
        | identity-element | add(_:_:), Tally.zero | 75    | Strong |
        | commutativity    | add(_:_:)             | 70    | Likely |
        | associativity    | add(_:_:)             | 70    | Likely |

    # docs/user/reference.md lists `zero` with the other names, and asks nothing of the function's name. The tool takes
    # `zero` to be about sums, so it needs `add`, `plus` or `+`. Should `merge` and `combine` count?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/860
    @undecided
    Scenario: `zero` doesn't count for merge
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          static let zero: Tally = Tally(coins: 0)
          static func merge(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions   | score | tier   |
        | commutativity | merge(_:_:) | 70    | Likely |
        | associativity | merge(_:_:) | 70    | Likely |

  Rule: Starting a reduce from the constant raises the score

    Scenario: A merge that reduce starts from empty scores 20 more
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          static let empty: Tally = Tally(coins: 0)
          static func merge(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
          static func total(_ tallies: [Tally]) -> Tally { tallies.reduce(.empty, merge) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions                | score | tier   |
        | identity-element | merge(_:_:), Tally.empty | 95    | Strong |
        | associativity    | merge(_:_:)              | 90    | Strong |
        | commutativity    | merge(_:_:)              | 70    | Likely |

  Rule: How the constant and the function are written makes no difference

    # The usual way to write it, without the type. Today it isn't seen, and only the other two suggestions are there.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/860
    @wip
    Scenario: A constant whose type isn't written counts
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          static let empty = Tally(coins: 0)
          static func merge(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions                | score | tier   |
        | identity-element | merge(_:_:), Tally.empty | 75    | Strong |
        | commutativity    | merge(_:_:)              | 70    | Likely |
        | associativity    | merge(_:_:)              | 70    | Likely |

    # `Self` is Tally here. Today the two aren't seen as one type, so the constant doesn't count.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/860
    @wip
    Scenario: A constant whose type is written as Self counts
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          static var empty: Self { Tally(coins: 0) }
          static func merge(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins + second.coins) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions                | score | tier   |
        | identity-element | merge(_:_:), Tally.empty | 75    | Strong |
        | commutativity    | merge(_:_:)              | 70    | Likely |
        | associativity    | merge(_:_:)              | 70    | Likely |

    # `a.merge(.empty) == a` says the same as `merge(a, .empty) == a`. The other two rules do see a method. Should this?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/860
    @undecided
    Scenario: A merge that is a method isn't offered with the empty constant
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          static let empty: Tally = Tally(coins: 0)
          func merge(_ other: Tally) -> Tally { Tally(coins: coins + other.coins) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions | score | tier   |
        | commutativity | merge(_:) | 70    | Likely |
        | associativity | merge(_:) | 70    | Likely |

    # Merging with `empty` in place leaves a tally as it was, and nothing suggests that. What is suggested is that
    # merging the same tally twice does no more than once, which is false for coins. Should `empty` count here?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/860
    @undecided
    Scenario: A merge that changes the value in place is offered as idempotent instead
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          static let empty: Tally = Tally(coins: 0)
          mutating func merge(_ other: Tally) { coins += other.coins }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions       | score | tier   |
        | idempotence | Tally.merge(_:) | 45    | Likely |

  Rule: `empty`, `identity`, `none` and `default` are offered for any function of two values, even one they can't fit

    # `subtract(.empty, x)` is x taken from nothing, not x. The name `subtract` rules out commutativity, but not this,
    # and a new Strong suggestion is one that `swift-infer drift` warns about. Should the name count here too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/851
    @undecided
    Scenario: subtract and empty are a Strong suggestion
      Given the Swift file:
        """swift
        struct Tally: Equatable {
          var coins: Int
          static let empty: Tally = Tally(coins: 0)
          static func subtract(_ first: Tally, _ second: Tally) -> Tally { Tally(coins: first.coins - second.coins) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions                   | score | tier   |
        | identity-element | subtract(_:_:), Tally.empty | 75    | Strong |

    # A function has one neutral value at most: `merge(.empty, .default)` would have to be both of them. So one of these
    # two is sure to be false. Should `default` count when there is an `empty`?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/851
    @undecided
    Scenario: Two different constants are both offered as neutral for one function
      Given the Swift file:
        """swift
        struct Order: Equatable {
          var toppings: Set<String>
          static let empty: Order = Order(toppings: [])
          static let `default`: Order = Order(toppings: ["cheese"])
          static func merge(_ first: Order, _ second: Order) -> Order {
            Order(toppings: first.toppings.union(second.toppings))
          }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions                  | score | tier   |
        | identity-element | merge(_:_:), Order.empty   | 75    | Strong |
        | identity-element | merge(_:_:), Order.default | 75    | Strong |
        | commutativity    | merge(_:_:)                | 70    | Likely |
        | associativity    | merge(_:_:)                | 70    | Likely |
