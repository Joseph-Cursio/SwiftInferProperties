import Foundation
import PropertyLawKit
import SwiftInferCore
@testable import SwiftInferKitEvidence
import Testing

/// A check that finds a Strict violation throws. `recording` keeps what it found.
@Suite("Kit evidence: a check that fails is recorded")
final class KitEvidenceFailureTests {

    /// `==` is not symmetric.
    struct Broken: Equatable {
        let amount: Int

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.amount <= rhs.amount }
    }

    private struct NotAViolation: Error {}

    private static let symmetry = "Equatable.symmetry"
    private static let ordering = "Comparable.antisymmetry"

    private let root: URL

    init() throws {
        root = try KitEvidenceRecorderTests.temporaryRoot()
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// The outcomes on record for `Money`, by law.
    private func recorded() -> [String: KitLawOutcome.Outcome] {
        let rows = KitEvidenceStore.load(startingFrom: root).outcomes.filter { $0.typeName == "Money" }
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.law, $0.outcome) })
    }

    /// Records a run of a check that failed the Strict laws `failing`.
    private func runFailing(_ failing: [String]) async {
        await #expect(throws: PropertyLawViolation.self) {
            try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
                throw PropertyLawViolation(results: failing.map(KitEvidenceRecorderTests.failing))
            }
        }
    }

    private func runPassing(_ laws: [String]) async throws {
        try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
            laws.map(KitEvidenceRecorderTests.passing)
        }
    }

    @Test("a real Strict failure reaches discover's reader, and still fails the test")
    func realFailure() async {
        await #expect(throws: PropertyLawViolation.self) {
            try await KitEvidenceRecorder.recording(for: "Broken", packageRoot: root) {
                try await checkEquatablePropertyLaws(
                    for: Broken.self,
                    using: Gen<Int>.int(in: 0...500).map { Broken(amount: $0) },
                    options: LawCheckOptions(budget: .sanity)
                )
            }
        }
        let refuted = KitEvidenceStore.load(startingFrom: root).refutedEqualityOracle(for: "Broken")
        #expect(refuted?.law == Self.symmetry)
        #expect(refuted?.counterexample != nil)
    }

    @Test("a failure replaces the pass from before the bug, and a green run clears it")
    func passThenFailureThenPass() async throws {
        try await runPassing([Self.symmetry, Self.ordering])
        await runFailing([Self.symmetry])
        #expect(recorded() == [Self.symmetry: .failed, Self.ordering: .passed])
        try await runPassing([Self.symmetry, Self.ordering])
        #expect(recorded() == [Self.symmetry: .passed, Self.ordering: .passed])
    }

    /// Nothing says whether the law missing from the second violation passed or never ran.
    @Test("a failure stays until its law passes, though a later violation doesn't name it")
    func unnamedFailureStays() async throws {
        await runFailing([Self.symmetry, Self.ordering])
        await runFailing([Self.ordering])
        #expect(recorded() == [Self.symmetry: .failed, Self.ordering: .failed])
        try await runPassing([Self.symmetry, Self.ordering])
        #expect(recorded() == [Self.symmetry: .passed, Self.ordering: .passed])
    }

    @Test("a law the kit refused to run is not recorded as refuted")
    func zeroTrials() async throws {
        try await runPassing([Self.symmetry])
        await #expect(throws: PropertyLawViolation.self) {
            try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
                try await checkEquatablePropertyLaws(
                    for: Int.self, using: Gen<Int>.int(), options: LawCheckOptions(budget: .custom(trials: 0))
                )
            }
        }
        #expect(recorded() == [Self.symmetry: .passed])
    }

    /// Under the default enforcement the kit only warns about these, so a violation leaves
    /// them out whether they passed or not.
    @Test("an advisory failure stays when the check later throws")
    func advisoryFailure() async throws {
        let advisory = "Hashable.distribution"
        try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
            [KitEvidenceRecorderTests.failing(advisory, tier: .heuristic)]
        }
        await runFailing([Self.ordering])
        #expect(recorded() == [advisory: .failed, Self.ordering: .failed])
    }

    @Test("an error that is no verdict about a law changes nothing on record")
    func otherErrors() async throws {
        try await runPassing([Self.symmetry])
        await #expect(throws: NotAViolation.self) {
            try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) { throw NotAViolation() }
        }
        #expect(recorded() == [Self.symmetry: .passed])
    }

    @Test("the broken law is what is thrown, even when it can't be recorded")
    func recordingFails() async {
        let file = root.appendingPathComponent("Package.swift")
        await #expect(throws: PropertyLawViolation.self) {
            try await KitEvidenceRecorder.recording(for: "Money", packageRoot: file) {
                throw PropertyLawViolation(results: [KitEvidenceRecorderTests.failing(Self.symmetry)])
            }
        }
    }

    @Test("a check on the main actor can be recorded")
    @MainActor
    func mainActorCheck() async throws {
        var runs = 0
        try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
            runs += 1
            return [KitEvidenceRecorderTests.passing(Self.symmetry)]
        }
        #expect(runs == 1)
    }
}
