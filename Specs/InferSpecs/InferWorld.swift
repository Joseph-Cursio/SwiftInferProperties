import Gherkin
import SwiftInferCore

/// What one scenario has set up. Each scenario gets its own, and nothing in it is shared, so scenarios can run in
/// parallel.
final class InferWorld {
    /// The score of the suggestion a `Given` step describes, as `Score` works it out from the signals.
    private(set) var score: Score?

    /// The signals of the scenario's one suggestion. A second suggestion would silently replace the first, so it fails.
    func suggest(_ signals: [Signal]) throws {
        guard score == nil else {
            throw StepFailure("The scenario already has a suggestion: give all its signals in one step.")
        }
        score = Score(signals: signals)
    }

    func requireScore() throws -> Score {
        guard let score else {
            throw StepFailure("No suggestion yet: a Given step comes before this.")
        }
        return score
    }
}
