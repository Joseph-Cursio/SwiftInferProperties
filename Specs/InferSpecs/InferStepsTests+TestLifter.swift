/// What the steps of the features in testlifter/ must fail on.
extension InferStepsTests {
    static let failingForTestLifter: [Case] = [
        Case(
            testDescription: "a test file with no test",
            steps: #"""
                    Given the test file:
                      """
                      func roundTrip() {}
                      """

                """#,
            failingStep: #"the test file:"#,
            message: #"TestLifter sees no test"#
        ),
        Case(
            testDescription: "a second test file",
            steps: #"""
                    Given the test file:
                      """
                      @Test func roundTrip() { #expect(decode(encode(value)) == value) }
                      """
                    And the test file:
                      """
                      @Test func roundTrip() { #expect(decode(encode(value)) == value) }
                      """

                """#,
            failingStep: #"the test file:"#,
            message: #"already has a test file"#
        ),
        Case(
            testDescription: "forward and backward the wrong way round",
            steps: #"""
                    Given the test file:
                      """
                      @Test func roundTrip() { #expect(decode(encode(value)) == value) }
                      """
                    Then TestLifter reads these round trips:
                      | test | forward | backward |
                      | roundTrip | decode | encode |

                """#,
            failingStep: #"TestLifter reads these round trips:"#,
            message: #"+ | roundTrip | encode  | decode"#
        ),
        Case(
            testDescription: "no round trip where there is one",
            steps: #"""
                    Given the test file:
                      """
                      @Test func roundTrip() { #expect(decode(encode(value)) == value) }
                      """
                    Then TestLifter reads no round trip

                """#,
            failingStep: #"TestLifter reads no round trip"#,
            message: #"It reads decode(encode(x)) in roundTrip"#
        ),
        Case(
            testDescription: "no round trip with no test file",
            steps: #"""
                    Then TestLifter reads no round trip

                """#,
            failingStep: #"TestLifter reads no round trip"#,
            message: #"No test file yet"#
        ),
        Case(
            testDescription: "a wrong range",
            steps: #"""
                    Given the test file:
                      """
                      @Test func retries() { check(Retry(count: 1), Retry(count: 3), Retry(count: 5)) }
                      """
                    Then TestLifter infers these preconditions of Retry:
                      | argument | precondition | sites | suggested generator |
                      | count | 1 to 9 | 3 | Gen.int(in: 1...9) |

                """#,
            failingStep: #"TestLifter infers these preconditions of Retry:"#,
            message: #"+ | count    | 1 to 5"#
        ),
        Case(
            testDescription: "no precondition where there is one",
            steps: #"""
                    Given the test file:
                      """
                      @Test func retries() { check(Retry(count: 1), Retry(count: 3), Retry(count: 5)) }
                      """
                    Then TestLifter infers no precondition of Retry

                """#,
            failingStep: #"TestLifter infers no precondition of Retry"#,
            message: #"It infers count: 1 to 5"#
        ),
        Case(
            testDescription: "a type no test constructs",
            steps: #"""
                    Given the test file:
                      """
                      @Test func retries() { check(Retry(count: 1), Retry(count: 3), Retry(count: 5)) }
                      """
                    Then TestLifter infers no precondition of Retries

                """#,
            failingStep: #"TestLifter infers no precondition of Retries"#,
            message: #"No test constructs a Retries"#
        ),
    ]
}
