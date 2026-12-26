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

    /// `Broken` is reflexive, so only one of the two failures on record is still true.
    @Test("a failure that is fixed is cleared, though the check still fails another law")
    func fixedFailureIsCleared() async throws {
        let reflexivity = "Equatable.reflexivity"
        await runFailing([reflexivity, Self.symmetry])
        await #expect(throws: PropertyLawViolation.self) {
            try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
                try await checkEquatablePropertyLaws(
                    for: Broken.self,
                    using: Gen<Int>.int(in: 0...500).map { Broken(amount: $0) },
                    options: LawCheckOptions(budget: .sanity)
                )
            }
        }
        #expect(recorded()[reflexivity] == .passed)
        #expect(recorded()[Self.symmetry] == .failed)
    }

    /// `==` holds for neighbours, so it is not transitive, and `<` is not irreflexive. In a wide
    /// range no two draws are neighbours, so transitivity passes without having been tested.
    @Test("a law that passes untested beside a failure doesn't clear its earlier failure")
    func untestedPassBesideFailure() async {
        struct Near: Comparable {
            let amount: Int

            static func == (lhs: Self, rhs: Self) -> Bool { abs(lhs.amount - rhs.amount) <= 1 }
            static func < (lhs: Self, rhs: Self) -> Bool { lhs.amount <= rhs.amount }
        }
        let transitivity = "Equatable.transitivity"
        await runFailing([transitivity])
        await #expect(throws: PropertyLawViolation.self) {
            try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
                try await checkComparablePropertyLaws(
                    for: Near.self,
                    using: Gen<Int>.int(in: 0...1_000_000_000_000).map { Near(amount: $0) },
                    options: LawCheckOptions(budget: .sanity)
                )
            }
        }
        #expect(recorded()[transitivity] == .failed)
        #expect(recorded()["Equatable.reflexivity"] == .passed)
    }

    @Test("a law that only warned is recorded when another law throws")
    func warnedBesideThrown() async {
        let advisory = KitEvidenceRecorderTests.failing("Hashable.distribution", tier: .heuristic)
        let strict = KitEvidenceRecorderTests.failing(Self.symmetry)
        await #expect(throws: PropertyLawViolation.self) {
            try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
                throw PropertyLawViolation(results: [strict], allResults: [advisory, strict])
            }
        }
        #expect(recorded() == ["Hashable.distribution": .failed, Self.symmetry: .failed])
    }

    @Test("a pass over no cases is not recorded, and leaves the failure on record")
    func emptySpace() async throws {
        await runFailing([Self.symmetry])
        try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
            try await checkEveryCase(of: Every.elements("value", in: [Int]()), law: Self.symmetry) { _ in true }
        }
        #expect(recorded() == [Self.symmetry: .failed])
    }

    /// The first carrier's trials count towards the total of a law that the second one refused.
    @Test("a law refused for one carrier of a walk is not recorded as refuted")
    func refusedForOneCarrier() async {
        await #expect(throws: PropertyLawViolation.self) {
            try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
                try await checkEveryCarrier(of: Every.elements("trials", in: [100, 0])) { trials, options in
                    var budgeted = options
                    budgeted.budget = .custom(trials: trials)
                    return try await checkEquatablePropertyLaws(
                        for: Int.self, using: Gen<Int>.int(), options: budgeted
                    )
                }
            }
        }
        #expect(!recorded().values.contains(.failed))
    }

    @Test("a failure the author then documents as intentional is recorded as that")
    func intentionalViolation() async throws {
        await runFailing([Self.symmetry])
        try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
            try await checkEquatablePropertyLaws(
                for: Broken.self,
                using: Gen<Int>.int(in: 0...500).map { Broken(amount: $0) },
                options: LawCheckOptions(
                    budget: .sanity,
                    suppressions: [.intentionalViolation(.equatable(.symmetry), reason: "test")]
                )
            )
        }
        #expect(recorded()[Self.symmetry] == .expectedViolation)
    }

    @Test("a law the author skipped is recorded as skipped")
    func skippedLaw() async throws {
        try await runPassing([Self.symmetry])
        try await KitEvidenceRecorder.recording(for: "Money", packageRoot: root) {
            try await checkEquatablePropertyLaws(
                for: Int.self,
                using: Gen<Int>.int(),
                options: LawCheckOptions(
                    budget: .sanity, suppressions: [.skip(.equatable(.symmetry), reason: "test")]
                )
            )
        }
        #expect(recorded()[Self.symmetry] == .suppressed)
    }

    /// `checkEveryCarrier` leaves out a law that had passed when it stops early.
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

    @Test("an advisory failure stays when a violation doesn't list its law")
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
