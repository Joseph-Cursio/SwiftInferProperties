/// Steps that say what the command printed, decided and wrote, each saying something false.
extension InferStepsTests {
    static let failingForFiles: [Case] = [
        Case(
            testDescription: "a doubt that isn't there",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then the doubts about the idempotence of "normalize(_:)" include "too slow"

                """#,
            failingStep: #"the doubts about the idempotence of "normalize(_:)" include "too slow""#,
            message: #"None does"#
        ),
        Case(
            testDescription: "a wrong identity",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then the identity of the idempotence of "normalize(_:)" is 0000

                """#,
            failingStep: #"the identity of the idempotence of "normalize(_:)" is 0000"#,
            message: #"expected: 0000"#
        ),
        Case(
            testDescription: "a wrong decision",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo --interactive" and answer "n"
                    Then the decisions in ".swiftinfer/decisions.json" are:
                      | rule | decision |
                      | idempotence | accepted |

                """#,
            failingStep: #"the decisions in ".swiftinfer/decisions.json" are:"#,
            message: #"rejected"#
        ),
        Case(
            testDescription: "the decisions of a file there isn't",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then the decisions in ".swiftinfer/decisions.json" are:
                      | rule | decision |
                      | idempotence | accepted |

                """#,
            failingStep: #"the decisions in ".swiftinfer/decisions.json" are:"#,
            message: #"There is no file .swiftinfer/decisions.json"#
        ),
        Case(
            testDescription: "words it doesn't say",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then it says "2 suggestions."

                """#,
            failingStep: #"it says "2 suggestions.""#,
            message: #"It doesn't. It said:"#
        ),
        Case(
            testDescription: "lines it doesn't say",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then it says:
                      """
                      2 suggestions.
                      """

                """#,
            failingStep: #"it says:"#,
            message: #"It doesn't. It said:"#
        ),
        Case(
            testDescription: "all it prints, but for some",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then it prints:
                      """
                      1 suggestion.
                      """

                """#,
            failingStep: #"it prints:"#,
            message: #"What it printed"#
        ),
        Case(
            testDescription: "words it does say",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then it doesn't say "1 suggestion."

                """#,
            failingStep: #"it doesn't say "1 suggestion.""#,
            message: #"It does. It said:"#
        ),
        Case(
            testDescription: "a change left out",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo --interactive" and answer "n"
                    Then it changes these files:
                      | file | change |
                      | a.txt | new |

                """#,
            failingStep: #"it changes these files:"#,
            message: #"+ | .swiftinfer/decisions.json"#
        ),
        Case(
            testDescription: "no change, where there is one",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo --interactive" and answer "n"
                    Then it changes no file

                """#,
            failingStep: #"it changes no file"#,
            message: #".swiftinfer/decisions.json is new"#
        ),
        Case(
            testDescription: "a file without the words",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo --interactive" and answer "n"
                    Then the file ".swiftinfer/decisions.json" has:
                      """
                      accepted
                      """

                """#,
            failingStep: #"the file ".swiftinfer/decisions.json" has:"#,
            message: #"It doesn't. It is:"#
        ),
        Case(
            testDescription: "a file with the words",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo --interactive" and answer "n"
                    Then the file ".swiftinfer/decisions.json" doesn't have "rejected"

                """#,
            failingStep: #"the file ".swiftinfer/decisions.json" doesn't have "rejected""#,
            message: #"It does. It is:"#
        ),
        Case(
            testDescription: "the words of a file there isn't",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo"
                    Then the file "a.txt" doesn't have "rejected"

                """#,
            failingStep: #"the file "a.txt" doesn't have "rejected""#,
            message: #"There is no file a.txt"#
        ),
        Case(
            testDescription: "a second run that prints something else",
            steps: #"""
                    Given the Swift file:
                      """
                      public enum Slug {
                          public static func normalize(_ text: String) -> String { text.lowercased() }
                      }
                      """
                    When I run "swift-infer discover --target Demo --interactive" and answer "n"
                    Then running it again prints the same

                """#,
            failingStep: #"running it again prints the same"#,
            message: #"The second output"#
        ),
    ]
}
