Feature: Which two functions get a round-trip suggestion
  A round trip gives back what you started with: decoding what was encoded returns the same value, `decode(encode(x))
  == x`. `swift-infer discover` suggests that rule for two functions when each takes what the other returns. Their names
  then decide whether it is worth showing (docs/user/reference.md, Templates).

  # Suggestions marked Possible are guesses. `discover` hides them unless it is run with --include-possible. The other
  # rules that turn up here, normal-form and input-totality, are about reading any text without crashing.

  Rule: Names known to undo each other make a strong suggestion

    Scenario: encode and decode are a Strong round trip
      Given the Swift file:
        """swift
        struct Seat: Equatable {
          var row: Int
          var place: Int
        }

        enum SeatText {
          static func encode(_ seat: Seat) -> String { "\(seat.row)-\(seat.place)" }
          static func decode(_ text: String) -> Seat {
            let parts = text.split(separator: "-").compactMap { Int($0) }
            return Seat(row: parts.first ?? 0, place: parts.last ?? 0)
          }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule           | functions              | score | tier     |
        | round-trip     | encode(_:), decode(_:) | 75    | Strong   |
        | normal-form    | encode(_:), decode(_:) | 40    | Likely   |
        | input-totality | decode(_:)             | 30    | Possible |
      And the reasons for the round-trip of "encode(_:), decode(_:)" are:
        """
        Type-symmetry signature: Seat -> String ↔ String -> Seat (+30)
        Curated inverse name pair: encode/decode (+40)
        Value-semantic carrier (SeatText) — algebraic property is well-defined under aliasing (+5)
        """

    Scenario Outline: <there> and <back> are known to undo each other
      Given the Swift file:
        """swift
        enum Flags {
          static func <there>(_ flags: [Bool]) -> UInt8 { flags.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
          static func <back>(_ byte: UInt8) -> [Bool] { (0..<8).reversed().map { byte >> $0 & 1 == 1 } }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions               | score | tier   |
        | round-trip | <there>(_:), <back>(_:) | 75    | Strong |

      Examples: From the guide's list
        | there     | back        |
        | serialize | deserialize |
        | compress  | decompress  |
        | encrypt   | decrypt     |
        | marshal   | unmarshal   |
        | pack      | unpack      |
        | format    | parse       |

      Examples: Known too, though the guide doesn't list them
        | there  | back  |
        | render | parse |
        | write  | read  |
        | save   | load  |

    Scenario: Names that only contain a known pair leave a hidden guess
      Given the Swift file:
        """swift
        enum Flags {
          static func packFlags(_ flags: [Bool]) -> UInt8 { flags.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
          static func unpackFlags(_ byte: UInt8) -> [Bool] { (0..<8).reversed().map { byte >> $0 & 1 == 1 } }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule       | functions                      | score | tier     |
        | round-trip | packFlags(_:), unpackFlags(_:) | 35    | Possible |

    Scenario: A project can add a pair of its own
      Given the file ".swiftinfer/vocabulary.json":
        """json
        { "inversePairs": [["squeeze", "expand"]] }
        """
      And the Swift file:
        """swift
        enum Flags {
          static func squeeze(_ flags: [Bool]) -> UInt8 { flags.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
          static func expand(_ byte: UInt8) -> [Bool] { (0..<8).reversed().map { byte >> $0 & 1 == 1 } }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions               | score | tier   |
        | round-trip | squeeze(_:), expand(_:) | 75    | Strong |

    Scenario: Two functions in the same @Discoverable group are a pair, whatever their names
      Given the Swift file:
        """swift
        import PropertyLawMacro

        enum Flags {
          @Discoverable(group: "flags")
          static func squeeze(_ flags: [Bool]) -> UInt8 { flags.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
          @Discoverable(group: "flags")
          static func expand(_ byte: UInt8) -> [Bool] { (0..<8).reversed().map { byte >> $0 & 1 == 1 } }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions               | score | tier   |
        | round-trip | squeeze(_:), expand(_:) | 70    | Likely |

  Rule: Matching types without known names are a guess at most

    Scenario: Two functions from text to text aren't even a guess
      Almost any two such functions fit each other's types, and hardly any undo each other.

      Given the Swift file:
        """swift
        func shout(_ title: String) -> String { title.uppercased() }
        func whisper(_ title: String) -> String { title.lowercased() }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions   | score | tier     |
        | idempotence | whisper(_:) | 30    | Possible |
        | idempotence | shout(_:)   | 30    | Possible |

    # `yaw` turns about one axis only, so `Turn.yaw(turn.angle) == turn` is false for any other turn. Nothing but the
    # types says otherwise. It is hidden by default. Its doubts call it a conjecture "read off the shape and the name",
    # as they do for `pack` and `unpack`, and don't say that here the names gave no support. Should they, or should it be
    # left out?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/759
    @undecided
    Scenario: A property is offered as undoing a function that only happens to fit its type
      Given the Swift file:
        """swift
        struct Angle: Equatable { var degrees: Double }

        struct Turn: Equatable {
          var x = 0.0, y = 0.0, z = 0.0
          static func yaw(_ angle: Angle) -> Turn { Turn(z: angle.degrees) }
          var angle: Angle { Angle(degrees: max(x, y, z)) }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule       | functions        | score | tier     |
        | round-trip | yaw(_:), angle() | 35    | Possible |

  Rule: Two types can share a pair, and lose points unless their names say that they do

    Scenario: An encoder and a decoder can be two types
      Given the Swift file:
        """swift
        struct FlagsEncoder {
          func encode(_ flags: [Bool]) -> UInt8 { flags.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
        }

        struct FlagsDecoder {
          func decode(_ byte: UInt8) -> [Bool] { (0..<8).reversed().map { byte >> $0 & 1 == 1 } }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions              | score | tier   |
        | round-trip | encode(_:), decode(_:) | 75    | Strong |

    # The 25 points come off with the reason that the rule "cannot type-check across distinct containing types". It can:
    # `Dashboard.decode(Settings.encode(flags)) == flags` compiles. Should
    # being in two types count against them, and if so, for what reason?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/854
    @undecided
    Scenario: Two types whose names don't say they are a pair lose 25 points
      Given the Swift file:
        """swift
        enum Settings {
          static func encode(_ flags: [Bool]) -> UInt8 { flags.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
        }

        enum Dashboard {
          static func decode(_ byte: UInt8) -> [Bool] { (0..<8).reversed().map { byte >> $0 & 1 == 1 } }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions              | score | tier   |
        | round-trip | encode(_:), decode(_:) | 50    | Likely |
      And it says "property cannot type-check across distinct containing types"

    Scenario: Functions of two types that only match by type aren't a pair
      Given the Swift file:
        """swift
        enum Settings {
          static func squeeze(_ flags: [Bool]) -> UInt8 { flags.reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
          static func expand(_ byte: UInt8) -> [Bool] { (0..<8).reversed().map { byte >> $0 & 1 == 1 } }
        }

        enum Dashboard {
          static func lights(_ byte: UInt8) -> [Bool] { [byte > 0] }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule       | functions               | score | tier     |
        | round-trip | squeeze(_:), expand(_:) | 35    | Possible |
