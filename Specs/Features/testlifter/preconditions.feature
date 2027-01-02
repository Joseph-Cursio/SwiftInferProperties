Feature: What TestLifter infers from the values tests build with
  TestLifter can write a generator for a type that tests build from literals in at least three places. It also looks at
  the values each argument was given, and where they show a pattern it writes that above the argument's generator:
  `// Inferred precondition: count — all observed values are in [1, 5] across 3 sites — consider Gen.int(in: 1...5)`.
  It is a note for whoever accepts the test, and changes no score and no generator
  (docs/SwiftInferProperties PRD v1.0.md, §7.8).

  # Arguments are listed by label. An argument with no label goes by its position, counting from 0.

  Rule: It takes three places and one way of building the type

    Scenario: Three places, in one test or several
      Given the test file:
        """swift
        @Test func one() { check(Retry(count: 1)) }
        @Test func more() { check(Retry(count: 3), Retry(count: 5)) }
        """
      Then TestLifter infers these preconditions of Retry:
        | argument | precondition | sites | suggested generator |
        | count    | 1 to 5       | 3     | Gen.int(in: 1...5)  |

    Scenario: Two places say too little
      Given the test file:
        """swift
        @Test func two() { check(Retry(count: 1), Retry(count: 5)) }
        """
      Then TestLifter infers no precondition of Retry

    Scenario: A type built with different arguments elsewhere gets none
      Given the test file:
        """swift
        @Test func four() {
          check(Retry(count: 1), Retry(count: 3), Retry(count: 5))
          check(Retry(delay: 2))
        }
        """
      Then TestLifter infers no precondition of Retry

  Rule: Different whole numbers give a range, and one number gives its sign

    Scenario: Two different numbers are enough for a range, though every number is positive
      Given the test file:
        """swift
        @Test func retries() { check(Retry(3, max: 7), Retry(3, max: 7), Retry(3, max: 1_000)) }
        """
      Then TestLifter infers these preconditions of Retry:
        | argument | precondition | sites | suggested generator   |
        | 0        | positive     | 3     | Gen.int(in: 1...)     |
        | max      | 7 to 1000    | 3     | Gen.int(in: 7...1000) |

    Scenario: Always 0 is not negative
      Given the test file:
        """swift
        @Test func retries() { check(Retry(count: 0), Retry(count: 0), Retry(count: 0)) }
        """
      Then TestLifter infers these preconditions of Retry:
        | argument | precondition | sites | suggested generator |
        | count    | not negative | 3     | Gen.int(in: 0...)   |

    # §7.8 says Float and Double are deferred. They were added since.
    Scenario: Numbers with a decimal point go the same way
      Given the test file:
        """swift
        @Test func ratios() { check(Zoom(by: 0.5, at: 1.0), Zoom(by: 2.0, at: 1.0), Zoom(by: 2.0, at: 1.0)) }
        """
      Then TestLifter infers these preconditions of Zoom:
        | argument | precondition | sites | suggested generator           |
        | at       | positive     | 3     | Gen.double(in: 0.0.nextUp...) |
        | by       | 0.5 to 2.0   | 3     | Gen.double(in: 0.5...2.0)     |

    Scenario: A negative number counts like any other
      Given the test file:
        """swift
        @Test func offsets() { check(Offset(by: 5), Offset(by: 5), Offset(by: 5), Offset(by: -5)) }
        """
      Then TestLifter infers these preconditions of Offset:
        | argument | precondition | sites | suggested generator |
        | by       | -5 to 5      | 4     | Gen.int(in: -5...5) |

    Scenario: Numbers that are all below zero
      Given the test file:
        """swift
        @Test func steps() { check(Step(-5, by: -0.5, at: -2), Step(-5, by: -1.5, at: -3), Step(-5, by: -0.5, at: -2)) }
        """
      Then TestLifter infers these preconditions of Step:
        | argument | precondition | sites | suggested generator          |
        | 0        | negative     | 3     | Gen.int(in: ...(-1))         |
        | at       | -3 to -2     | 3     | Gen.int(in: -3...(-2))       |
        | by       | -1.5 to -0.5 | 3     | Gen.double(in: -1.5...(-0.5)) |

  Rule: Strings give a range of lengths, or that none is empty

    Scenario: Different lengths, and one length
      Given the test file:
        """swift
        @Test func docs() { check(Doc("abc", id: "x1"), Doc("abc", id: "x2"), Doc("", id: "x3")) }
        """
      Then TestLifter infers these preconditions of Doc:
        | argument | precondition      | sites | suggested generator                                     |
        | 0        | 0 to 3 characters | 3     | Gen.string(of: 0...3)                                   |
        | id       | not empty         | 3     | Gen.string()  // verify empty-string case is acceptable |

    Scenario: Always empty shows nothing
      Given the test file:
        """swift
        @Test func docs() { check(Doc(""), Doc(""), Doc("")) }
        """
      Then TestLifter infers no precondition of Doc

  Rule: A Bool gives a precondition only if it was always the same

    Scenario: Always true, and both
      Given the test file:
        """swift
        @Test func flags() { check(Flag(true, on: true), Flag(false, on: true), Flag(true, on: true)) }
        """
      Then TestLifter infers these preconditions of Flag:
        | argument | precondition | sites | suggested generator                                                     |
        | on       | always true  | 3     | Gen.always(true)  // observed only true — opposite case may be untested |

  Rule: A call with anything but literals in it is left out

    # It may hold the one value that the precondition is wrong about. If it stopped the precondition, though, one test
    # that passes a variable would cost the type all of them.
    Scenario: A call that passes a variable says nothing, either way
      Given the test file:
        """swift
        @Test func offsets() { check(Offset(by: 5), Offset(by: 5), Offset(by: 5), Offset(by: step)) }
        """
      Then TestLifter infers these preconditions of Offset:
        | argument | precondition | sites | suggested generator |
        | by       | positive     | 3     | Gen.int(in: 1...)   |

  Rule: One literal that can't be read for certain leaves its argument with none

    Scenario: A number in hexadecimal, and a string with an escape
      The other argument still gets its own.

      Given the test file:
        """swift
        @Test func docs() {
          check(Doc(id: 1, size: 1, title: "a"), Doc(id: 2, size: 0x10, title: "b"), Doc(id: 3, size: 3, title: "a\tb"))
        }
        """
      Then TestLifter infers these preconditions of Doc:
        | argument | precondition | sites | suggested generator |
        | id       | 1 to 3       | 3     | Gen.int(in: 1...3)  |
