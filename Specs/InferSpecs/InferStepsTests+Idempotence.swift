/// What the steps of templates/idempotence.feature must fail on.
extension InferStepsTests {
    static let failingForIdempotence: [Case] = [
        Case(
            testDescription: "a file that is not Swift",
            steps: #"""
                    Given the Swift file:
                      """
                      func tidy( {
                      """

                """#,
            failingStep: #"the Swift file:"#,
            message: #"isn't valid Swift"#
        ),
        Case(
            testDescription: "a second Swift file",
            steps: #"""
                    Given the Swift file:
                      """
                      func tidy(_ text: String) -> String { text }
                      """
                    And the Swift file:
                      """
                      func tidy(_ text: String) -> String { text }
                      """

                """#,
            failingStep: #"the Swift file:"#,
            message: #"already has a Swift file"#
        ),
        Case(
            testDescription: "a wrong score and tier",
            steps: #"""
                    Given the Swift file:
                      """
                      func tidy(_ text: String) -> String { text }
                      """
                    Then these functions get an idempotence suggestion:
                      | function | score | tier |
                      | tidy(_:) | 70 | Likely |

                """#,
            failingStep: #"these functions get an idempotence suggestion:"#,
            message: #"+ | tidy(_:) | 30    | Possible |"#
        ),
        Case(
            testDescription: "a function left out",
            steps: #"""
                    Given the Swift file:
                      """
                      func tidy(_ text: String) -> String { text }
                      func neat(_ text: String) -> String { text }
                      """
                    Then these functions get an idempotence suggestion:
                      | function | score | tier |
                      | tidy(_:) | 30 | Possible |

                """#,
            failingStep: #"these functions get an idempotence suggestion:"#,
            message: #"the feature has 1 row, and the result has 2 rows"#
        ),
        Case(
            testDescription: "a verb the vocabulary doesn't have",
            steps: #"""
                    Given the project's vocabulary has the idempotence verb "neat"
                    Given the Swift file:
                      """
                      func tidy(_ text: String) -> String { text }
                      """
                    Then these functions get an idempotence suggestion:
                      | function | score | tier |
                      | tidy(_:) | 70 | Likely |

                """#,
            failingStep: #"these functions get an idempotence suggestion:"#,
            message: #"+ | tidy(_:) | 30    | Possible |"#
        ),
        Case(
            testDescription: "no suggestion where there is one",
            steps: #"""
                    Given the Swift file:
                      """
                      func tidy(_ text: String) -> String { text }
                      """
                    Then no function gets an idempotence suggestion

                """#,
            failingStep: #"no function gets an idempotence suggestion"#,
            message: #"These get one: tidy(_:), Possible"#
        ),
        Case(
            testDescription: "no suggestion for a file with no function",
            steps: #"""
                    Given the Swift file:
                      """
                      let text = 1
                      """
                    Then no function gets an idempotence suggestion

                """#,
            failingStep: #"no function gets an idempotence suggestion"#,
            message: #"has no function"#
        ),
        Case(
            testDescription: "no suggestion with no file",
            steps: #"""
                    Then no function gets an idempotence suggestion

                """#,
            failingStep: #"no function gets an idempotence suggestion"#,
            message: #"No Swift file yet"#
        ),
        Case(
            testDescription: "a wrong signal",
            steps: #"""
                    Given the Swift file:
                      """
                      func tidy(_ text: String) -> String { text }
                      """
                    Then the signals behind "tidy(_:)" are:
                      | signal | weight |
                      | exact name match | +40 |

                """#,
            failingStep: #"the signals behind "tidy(_:)" are:"#,
            message: #"+ | type symmetry signature | +30"#
        ),
        Case(
            testDescription: "the signals of a function with no suggestion",
            steps: #"""
                    Given the Swift file:
                      """
                      func tidy(_ text: String) -> String { text }
                      """
                    Then the signals behind "neat(_:)" are:
                      | signal | weight |
                      | exact name match | +40 |

                """#,
            failingStep: #"the signals behind "neat(_:)" are:"#,
            message: #"gets no idempotence suggestion. These do: tidy(_:)"#
        ),
        Case(
            testDescription: "the signals of one of two functions with a name",
            steps: #"""
                    Given the Swift file:
                      """
                      struct Path { func normalized() -> Path { self } }
                      struct Text { func normalized() -> Text { self } }
                      """
                    Then the signals behind "normalized()" are:
                      | signal | weight |
                      | exact name match | +40 |

                """#,
            failingStep: #"the signals behind "normalized()" are:"#,
            message: #"2 functions named"#
        ),
    ]
}
