Feature: What a function's doc comment says counts
  A doc comment can say that a rule holds, that it doesn't, or which values a function returns. discover reads it, and
  it can raise the score of a suggestion. The rule in most scenarios here is idempotence: doing it twice is the same
  as doing it once.

  Rule: A comment that says a rule holds adds 15 points

    Scenario: It brings a suggestion into view that would be hidden
      The two functions do the same. Without a comment the rule scores 30, and is hidden.

      Given the Swift file:
        """swift
        /// Makes the text lower case. Idempotent.
        public func tidy(_ text: String) -> String { text.lowercased() }

        /// Makes the text lower case.
        public func clean(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions | score | tier   |
        | idempotence | tidy(_:)  | 45    | Likely |

    Scenario: With a known name it makes the suggestion Strong
      Given the Swift file:
        """swift
        /// Turns black into white. It is its own inverse.
        public func inverted(_ shade: UInt8) -> UInt8 { 255 - shade }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule       | functions    | score | tier   |
        | involution | inverted(_:) | 85    | Strong |

    Scenario: A rule about two values can be in the comment too
      Given the Swift file:
        """swift
        public struct Paint: Equatable { public var red: Int }

        /// Mixes two paints. Commutative: the order of the paints makes no difference.
        public func mix(_ first: Paint, _ second: Paint) -> Paint { Paint(red: (first.red + second.red) / 2) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions | score | tier   |
        | commutativity | mix(_:_:) | 45    | Likely |

    Scenario: A comment alone doesn't make a suggestion, if the function can't have the rule
      `wordCount` gives back a number, so it can't be done again on its own result.

      Given the Swift file:
        """swift
        /// Idempotent.
        public func wordCount(_ text: String) -> Int { text.split(separator: " ").count }

        /// Idempotent.
        public func tidy(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions |
        | idempotence | tidy(_:)  |

    # The "not" belongs to another sentence, but it is near enough to be taken for a denial. The rule stays at 30, hidden.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/849
    @wip
    Scenario: A "not" in the sentence before doesn't take the points away
      Given the Swift file:
        """swift
        /// This is not slow. Idempotent.
        public func tidy(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions | score | tier   |
        | idempotence | tidy(_:)  | 45    | Likely |

  Rule: A comment that says a rule doesn't hold adds nothing

    Scenario Outline: "<comment>" isn't read as a claim that the rule holds
      Given the Swift file:
        """swift
        /// Takes off the first letter. <comment>
        public func shorten(_ word: String) -> String { String(word.dropFirst()) }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions   | score | tier     |
        | idempotence | shorten(_:) | 30    | Possible |

      Examples:
        | comment                 |
        | Not idempotent.         |
        | It isn't idempotent.    |
        | It is never idempotent. |

    # The comment is searched for `idempotent`, and then for a few words such as `not` and `isn't` just before it. Other
    # ways to deny it are read as a claim that the rule holds: the score is 45, which brings the suggestion into view,
    # with the comment as a reason for it. "Isn’t" with a curly apostrophe is one of them.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/849
    @wip
    Scenario Outline: "<comment>" doesn't say that the rule holds
      Given the Swift file:
        """swift
        /// Takes off the first letter. <comment>
        public func shorten(_ word: String) -> String { String(word.dropFirst()) }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions   | score | tier     |
        | idempotence | shorten(_:) | 30    | Possible |

      Examples:
        | comment                                              |
        | Neither idempotent nor fast.                         |
        | It fails to be idempotent.                           |
        | It isn’t idempotent.                                 |
        | Do not assume that calling this again is idempotent. |

    # Both suggestions are Strong today, at 85: the comment that denies the two rules adds 15 points to each.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/849
    @wip
    Scenario: A comment that denies two rules doesn't make them Strong
      Given the Swift file:
        """swift
        public struct Settings: Equatable { public var values: [String: String] }

        /// The second one wins. Neither commutative nor associative.
        public func combine(_ first: Settings, _ second: Settings) -> Settings { second }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule          | functions     | score | tier   |
        | commutativity | combine(_:_:) | 70    | Likely |
        | associativity | combine(_:_:) | 70    | Likely |

    # The design notes say that a denial leaves the score as it is (docs/design/docstring-corroboration.md). So a rule
    # that the author has said is false is still shown, as Likely. Should it lower the score, or drop the suggestion?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/849
    @undecided
    Scenario: Saying that the rule doesn't hold leaves the suggestion where it was
      Given the Swift file:
        """swift
        /// Takes off the first letter. Not idempotent.
        public func normalize(_ word: String) -> String { String(word.dropFirst()) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     | score | tier   |
        | idempotence | normalize(_:) | 70    | Likely |

  Rule: A @lint.effect line is taken at its word

    Scenario: non_idempotent drops the suggestion, and idempotent adds 15 points
      Given the Swift file:
        """swift
        /// @lint.effect non_idempotent
        public func normalize(_ word: String) -> String { String(word.dropFirst()) }

        /// @lint.effect idempotent
        public func sanitize(_ word: String) -> String { word.lowercased() }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions    | score | tier   |
        | idempotence | sanitize(_:) | 85    | Strong |

  Rule: A range in the comment is a rule about the result

    Scenario: A number said to be between 0 and 1 has to be
      This one isn't, when more is done than there was to do.

      Given the Swift file:
        """swift
        public struct Progress {
            public var done: Int
            public var total: Int

            /// The part that is done, between 0 and 1.
            public var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions  | score | tier   |
        | documented-range | fraction() | 60    | Likely |
      And the reasons for the documented-range of "fraction()" are:
        """
        The doc comment states the range: 0...1 (+40)
        Numeric result: fraction -> Double (+20)
        """

    Scenario: Two different ranges in one comment are not read, as either could be the result's
      Given the Swift file:
        """swift
        /// Turns a level (0 to 10) into a share (0 to 1).
        public func share(_ level: Double) -> Double { level / 10 }

        /// Turns a level into a share (0 to 1).
        public func portion(_ level: Double) -> Double { level / 10 }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions   |
        | documented-range | portion(_:) |

    # `between` and `from` are only read in lower case, so a comment that starts with the range gets no suggestion.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/850
    @wip
    Scenario: A comment that starts with "Between" gives a range too
      Given the Swift file:
        """swift
        public struct Progress {
            public var done: Int
            public var total: Int

            /// Between 0 and 1.
            public var fraction: Double { total == 0 ? 0 : Double(done) / Double(total) }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule             | functions  | score | tier   |
        | documented-range | fraction() | 60    | Likely |

    # The whole comment is searched, so the range of the argument is taken for the result's: documented-range is
    # suggested, as Likely, and says that the width lies between 0 and 1.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/850
    @wip
    Scenario: The range of an argument isn't a rule about the result
      Given the Swift file:
        """swift
        /// The width of the bar in points.
        /// - Parameter progress: how much is done, from 0 to 1.
        public func barWidth(progress: Double) -> Double { progress * 300 }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing

    # Any range in the comment counts, whatever is said of it. documented-range is suggested, as Likely, and says that
    # the result lies between 0 and 1.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/850
    @wip
    Scenario: A range that the comment says is not kept isn't a rule
      Given the Swift file:
        """swift
        /// How bright the light is. Not limited to 0...1.
        public func brightness(_ watts: Double) -> Double { watts / 100 }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests nothing
