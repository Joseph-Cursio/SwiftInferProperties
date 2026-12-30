import GherkinTesting
import Testing

/// Runs the scenarios tagged `@builds`, which have `swift-infer` build and run a check of its own: some 20 seconds
/// each, so `make test-fast` leaves this suite out, by its name, and one of the Makefile's batches runs it.
@Suite(.serialized)
struct BuildingFeatureMeasuredTests {
    @Test(arguments: FeatureFiles.shared.scenarios.filter(\.buildsPackage))
    func scenario(_ scenario: FeatureScenario) async throws {
        try await scenario.runAndRecord()
    }
}
