/// Steps that run the command, each saying something false about what it did or suggested.
extension InferStepsTests {
    static let failingForCommands: [Case] = failingForRuns + failingForFiles

    private static let failingForRuns: [Case] = [
        Case(
            testDescription: "a file twice",
            steps: #"""
                    Given the file "a.txt":
                      """
                      one
                      """
                    And the file "a.txt":
                      """
                      two
                      """

                """#,
            failingStep: #"the file "a.txt":"#,
            message: #"already has a file a.txt"#
        ),
        Case(
            testDescription: "a file outside the package",
            steps: #"""
                    Given the file "../a.txt":
                      """
                      one
                      """

                """#,
            failingStep: #"the file "../a.txt":"#,
            message: #"isn't a path in the package"#
        ),
        Case(
            testDescription: "the Swift file, by its path",
            steps: #"""
                    Given the file "Sources/Demo/Demo.swift":
                      """
                      func one() {}
                      """

                """#,
            failingStep: #"the file "Sources/Demo/Demo.swift":"#,
            message: #"has a step of its own"#
        ),
        Case(
            testDescription: "a command that names a path outside the package after an equals sign",
            steps: #"""
                    Given the Swift file:
                      """
                      public func tidy(_ text: String) -> String { text }
                      """
                    When I run "swift-infer scaffold-kit-suites --target Demo --output=../Suites.swift"

                """#,
            failingStep: #"I run "swift-infer scaffold-kit-suites --target Demo --output=../Suites.swift""#,
            message: #"names a path outside the package"#
        ),
        Case(
            testDescription: "a command that names a path outside the package",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer scaffold-kit-suites --target Demo --output ../Suites.swift"

                """#,
            failingStep: #"I run "swift-infer scaffold-kit-suites --target Demo --output ../Suites.swift""#,
            message: #"names a path outside the package"#
        ),
        Case(
            testDescription: "a Swift file that doesn't parse",
            steps: #"""
                    Given the file "Sources/Demo/More.swift":
                      """
                      func {
                      """

                """#,
            failingStep: #"the file "Sources/Demo/More.swift":"#,
            message: #"parse"#
        ),
        Case(
            testDescription: "a change to a file there isn't",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When the file "a.txt" is changed to:
                      """
                      two
                      """

                """#,
            failingStep: #"the file "a.txt" is changed to:"#,
            message: #"There is no file a.txt to change"#
        ),
        Case(
            testDescription: "another program",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "ls Sources"

                """#,
            failingStep: #"I run "ls Sources""#,
            message: #"doesn't start with swift-infer"#
        ),
        Case(
            testDescription: "a command with no package",
            steps: #"""
                    When I run "swift-infer discover --target Demo"

                """#,
            failingStep: #"I run "swift-infer discover --target Demo""#,
            message: #"The package is empty"#
        ),
        Case(
            testDescription: "a result before any run",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    Then it exits with 0

                """#,
            failingStep: #"it exits with 0"#,
            message: #"Nothing has run yet"#
        ),
        Case(
            testDescription: "a wrong exit status",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then it exits with 1

                """#,
            failingStep: #"it exits with 1"#,
            message: #"actual:   0"#
        ),
        Case(
            testDescription: "a suggestion left out",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then it suggests:
                      | rule |
                      | round-trip |

                """#,
            failingStep: #"it suggests:"#,
            message: #"+ | idempotence"#
        ),
        Case(
            testDescription: "a wrong score",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then it suggests:
                      | rule | functions | score | tier |
                      | idempotence | normalize(_:) | 70 | Strong |

                """#,
            failingStep: #"it suggests:"#,
            message: #"+ | idempotence | normalize(_:) | 75"#
        ),
        Case(
            testDescription: "columns in another order",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then it suggests:
                      | rule | tier | score |
                      | idempotence | Strong | 75 |

                """#,
            failingStep: #"it suggests:"#,
            message: #"The table's columns are rule, functions, score, tier"#
        ),
        Case(
            testDescription: "nothing, where there is something",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then it suggests nothing

                """#,
            failingStep: #"it suggests nothing"#,
            message: #"It suggests idempotence of normalize(_:)"#
        ),
        Case(
            testDescription: "nothing, from a command that lists no suggestions",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo --stats-only"
                    Then it suggests nothing

                """#,
            failingStep: #"it suggests nothing"#,
            message: #"It doesn't say that there are none"#
        ),
        Case(
            testDescription: "a list without the rules about state",
            steps: #"""
                    Given the Swift file:
                      """
                      public struct Inbox: Equatable { public var unread = 0 }
                      public enum InboxAction { case clear }
                      public func reduce(_ state: Inbox, _ action: InboxAction) -> Inbox { Inbox(unread: 0) }
                      """
                    When I run "swift-infer discover-interaction --target Demo"
                    Then it suggests:
                      | rule |

                """#,
            failingStep: #"it suggests:"#,
            message: #"It suggests rules about state"#
        ),
        Case(
            testDescription: "nothing, where there are rules about state",
            steps: #"""
                    Given the Swift file:
                      """
                      public struct Inbox: Equatable { public var unread = 0 }
                      public enum InboxAction { case clear }
                      public func reduce(_ state: Inbox, _ action: InboxAction) -> Inbox { Inbox(unread: 0) }
                      """
                    When I run "swift-infer discover-interaction --target Demo"
                    Then it suggests nothing

                """#,
            failingStep: #"it suggests nothing"#,
            message: #"It suggests rules about state"#
        ),
        Case(
            testDescription: "a failure, where it succeeded",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then it fails

                """#,
            failingStep: #"it fails"#,
            message: #"It exited with 0"#
        ),
        Case(
            testDescription: "nothing, from a command that failed",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Nowhere"
                    Then it suggests nothing

                """#,
            failingStep: #"it suggests nothing"#,
            message: #"It exited with 64"#
        ),
        Case(
            testDescription: "reasons that aren't given",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then the reasons for the idempotence of "normalize(_:)" are:
                      """
                      It looks right
                      """

                """#,
            failingStep: #"the reasons for the idempotence of "normalize(_:)" are:"#,
            message: #"Type-symmetry signature"#
        ),
        Case(
            testDescription: "the reasons of a suggestion there isn't",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then the reasons for the idempotence of "tidy(_:)" are:
                      """
                      It looks right
                      """

                """#,
            failingStep: #"the reasons for the idempotence of "tidy(_:)" are:"#,
            message: #"No suggestion is the idempotence of tidy(_:)"#
        ),
    ]

    static let passingForCommands: [Case] = [
        Case(
            testDescription: "what an answer does, and the next run",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo --interactive" and answer "n"
                    Then it exits with 0
                    And it changes these files:
                      | file | change |
                      | .swiftinfer/decisions.json | new |
                    And the decisions in ".swiftinfer/decisions.json" are:
                      | rule | decision |
                      | idempotence | rejected |
                    When I run "swift-infer discover --target Demo"
                    Then it suggests:
                      | rule | functions |
                      | idempotence | normalize(_:) |
                    And it changes no file
                    And running it again prints the same
                    When I run "swift-infer discover --target Nowhere"
                    Then it fails

                """#,
            failingStep: #""#,
            message: #""#
        ),
    ]
}
