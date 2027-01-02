/// What the steps of drift/warnings.feature must fail on.
extension InferStepsTests {
    static let failingForDrift: [Case] = [
        Case(
            testDescription: "a change to no file",
            steps: #"""
                    When the Swift file is changed to:
                      """
                      func tidy(_ text: String) -> String { text }
                      """

                """#,
            failingStep: #"the Swift file is changed to:"#,
            message: #"No Swift file yet"#
        ),
        Case(
            testDescription: "a warning that says something else",
            steps: #"""
                    Given the Swift file:
                      """
                      struct Path { func normalized() -> Path { self } }
                      func == (one: Path, other: Path) -> Bool { true }
                      """
                    Then `swift-infer drift` warns:
                      """
                      warning: drift: new Strong suggestion
                      """

                """#,
            failingStep: #"`swift-infer drift` warns:"#,
            message: #"0x0F72CD900ED8CEBC for normalized() at Sources/Demo/Demo.swift:1"#
        ),
        Case(
            testDescription: "a warning of what is in the baseline",
            steps: #"""
                    Given the Swift file:
                      """
                      struct Path { func normalized() -> Path { self } }
                      func == (one: Path, other: Path) -> Bool { true }
                      """
                    And `swift-infer discover --update-baseline` has run
                    Then `swift-infer drift` warns:
                      """
                      warning: drift: new Strong suggestion
                      """

                """#,
            failingStep: #"`swift-infer drift` warns:"#,
            message: #"The warnings"#
        ),
        Case(
            testDescription: "no warning where there is one",
            steps: #"""
                    Given the Swift file:
                      """
                      struct Path { func normalized() -> Path { self } }
                      func == (one: Path, other: Path) -> Bool { true }
                      """
                    Then `swift-infer drift` warns of nothing

                """#,
            failingStep: #"`swift-infer drift` warns of nothing"#,
            message: #"It warns:"#
        ),
        Case(
            testDescription: "a decision there isn't",
            steps: #"""
                    Given the Swift file:
                      """
                      struct Path { func normalized() -> Path { self } }
                      func == (one: Path, other: Path) -> Bool { true }
                      """
                    And the idempotence suggestion for "normalized()" was ignored

                """#,
            failingStep: #"the idempotence suggestion for "normalized()" was ignored"#,
            message: #"There is no decision "ignored""#
        ),
        Case(
            testDescription: "a decision on a suggestion there is not",
            steps: #"""
                    Given the Swift file:
                      """
                      struct Path { func normalized() -> Path { self } }
                      func == (one: Path, other: Path) -> Bool { true }
                      """
                    And the idempotence suggestion for "trimmed()" was skipped

                """#,
            failingStep: #"the idempotence suggestion for "trimmed()" was skipped"#,
            message: #"gets no idempotence suggestion"#
        ),
    ]
}
