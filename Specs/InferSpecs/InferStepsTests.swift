import Gherkin
import Testing

/// The step definitions themselves. Each scenario here says something false about the code, or says it wrongly, so the
/// step that checks it must fail: if it passed, a feature that said the same would pass too, and the documentation
/// would be wrong unnoticed. The scenarios that pass show the failures aren't just a step that always fails.
struct InferStepsTests {
    struct Case: Sendable, CustomTestStringConvertible {
        let testDescription: String
        /// The scenario's steps, indented as under `Scenario:`.
        let steps: String
        /// The text of the step that must stop it.
        let failingStep: String
        /// Words its failure must hold.
        let message: String
    }

    static let failing: [Case] = [
        Case(
            testDescription: "a wrong score",
            steps: """
                    Given a suggestion with these signals:
                      | signal              | weight |
                      | exact name match    | +40    |
                      | side effect penalty | -15    |
                    Then it scores 40

                """,
            failingStep: "it scores 40",
            message: "actual:   25"
        ),
        Case(
            testDescription: "a wrong tier",
            steps: """
                    Given a suggestion whose signals weigh 74 in all
                    Then its tier is Strong, shown by default: yes

                """,
            failingStep: "its tier is Strong, shown by default: yes",
            message: "+ | Likely | yes"
        ),
        Case(
            testDescription: "the right tier, wrongly shown",
            steps: """
                    Given a suggestion whose signals weigh 39 in all
                    Then its tier is Possible, shown by default: yes

                """,
            failingStep: "its tier is Possible, shown by default: yes",
            message: "+ | Possible | no"
        ),
        Case(
            testDescription: "a veto that changes nothing",
            steps: """
                    Given a suggestion with these signals:
                      | signal                 | weight |
                      | exact name match       | +90    |
                      | non deterministic body | veto   |
                    Then its tier is Strong, shown by default: yes

                """,
            failingStep: "its tier is Strong, shown by default: yes",
            message: "+ | Suppressed | no"
        ),
        Case(
            testDescription: "a tier left out",
            steps: """
                    Then these are all the tiers, in any order:
                      | tier       | shown by default |
                      | Verified   | yes              |
                      | Strong     | yes              |
                      | Likely     | yes              |
                      | Possible   | no               |
                      | Suppressed | no               |

                """,
            failingStep: "these are all the tiers, in any order:",
            message: "the feature has 5 rows, and the result has 6 rows"
        ),
        Case(
            testDescription: "tiers in a table with other columns",
            steps: """
                    Then these are all the tiers, in any order:
                      | tier   | shown |
                      | Strong | yes   |

                """,
            failingStep: "these are all the tiers, in any order:",
            message: "The table's columns are tier and shown by default"
        ),
        Case(
            testDescription: "a signal there isn't",
            steps: """
                    Given a suggestion with these signals:
                      | signal         | weight |
                      | lucky guessing | +40    |

                """,
            failingStep: "a suggestion with these signals:",
            message: "Signal.Kind has no case \"luckyGuessing\""
        ),
        Case(
            testDescription: "a weight that isn't a number",
            steps: """
                    Given a suggestion with these signals:
                      | signal           | weight |
                      | exact name match | Veto   |

                """,
            failingStep: "a suggestion with these signals:",
            message: "or veto, not \"Veto\""
        ),
        Case(
            testDescription: "a second suggestion",
            steps: """
                    Given a suggestion whose signals weigh 40 in all
                    And a suggestion whose signals weigh 35 in all

                """,
            failingStep: "a suggestion whose signals weigh 35 in all",
            message: "already has a suggestion"
        ),
        Case(
            testDescription: "a tier with no suggestion",
            steps: """
                    Then its tier is Strong, shown by default: yes

                """,
            failingStep: "its tier is Strong, shown by default: yes",
            message: "No suggestion yet"
        ),
    ]

    static let passing: [Case] = [
        Case(
            testDescription: "weights that add up, with and without a sign",
            steps: """
                    Given a suggestion with these signals:
                      | signal              | weight |
                      | exact name match    | 40     |
                      | cross validation    | +20    |
                      | side effect penalty | -15    |
                    Then it scores 45
                    And its tier is Likely, shown by default: yes

                """,
            failingStep: "",
            message: ""
        ),
        Case(
            testDescription: "the tiers, in another order",
            steps: """
                    Then these are all the tiers, in any order:
                      | tier       | shown by default |
                      | Advisory   | yes              |
                      | Suppressed | no               |
                      | Possible   | no               |
                      | Likely     | yes              |
                      | Strong     | yes              |
                      | Verified   | yes              |

                """,
            failingStep: "",
            message: ""
        ),
    ]

    @Test(arguments: failing + failingForIdempotence + failingForTestLifter + failingForDrift + failingForCommands)
    func theStepFails(_ glue: Case) async throws {
        let result = try await Self.run(glue.steps)
        let failure = try #require(result.failure, "It passed: \(result.steps.map(\.step.text))")
        #expect(failure.step.text == glue.failingStep)
        guard case let .failed(message) = failure.status else {
            Issue.record("Expected the step to fail, but it is \(failure.status).")
            return
        }
        #expect(message.contains(glue.message), "\(message)")
    }

    @Test(arguments: passing + passingForCommands)
    func theScenarioPasses(_ glue: Case) async throws {
        let result = try await Self.run(glue.steps)
        #expect(result.passed, "\(String(describing: result.failure))")
    }

    private static func run(_ steps: String) async throws -> ScenarioResult {
        let source = "Feature: F\n  Scenario: S\n" + steps
        let pickle = try #require(PickleCompiler.compile(GherkinParser.parse(source, uri: "glue.feature")).first)
        return await ScenarioRunner(registry: try InferSteps.registry()) { InferWorld() }.run(pickle)
    }
}
