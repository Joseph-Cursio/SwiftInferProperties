import Gherkin
import GherkinTesting

extension FeatureScenario {
    /// Whether it is tagged `@builds`: its command has a package built, which takes tens of seconds.
    var buildsPackage: Bool { pickle.tags.contains("@builds") }

    func runAndRecord() async throws {
        let runner = ScenarioRunner(registry: try InferSteps.registry()) { InferWorld() }
        record(
            await runner.run(pickle),
            addStepsTo: "Specs/InferSpecs/InferSteps.swift, and the phrase to Specs/STEPS.md"
        )
    }
}
