import Foundation
import PropertyLawKit
import SwiftInferCore
@testable import SwiftInferKitEvidence
import Testing

/// What one `KitEvidenceRecorder.record` call may replace: only the laws it ran again. Each
/// check sees its own laws and no others, and a dropped row leaves a file that still looks valid.
@Suite("Kit evidence: recording keeps what it did not re-run")
struct KitEvidenceMergeTests {

    /// The laws on record, as `Type law`, sorted.
    private static func recorded(in root: URL) -> [String] {
        KitEvidenceStore.load(startingFrom: root).outcomes.map { "\($0.typeName) \($0.law)" }.sorted()
    }

    private static func withRoot(_ body: (URL) async throws -> Void) async throws {
        let root = try KitEvidenceRecorderTests.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try await body(root)
    }

    @Test("two suites for one type both stay on record", arguments: [
        ["Hashable.equalityConsistency", "Comparable.totalOrder"],
        // The kit checks these two in separate calls, under one protocol name.
        ["StrictWeakOrdering.discrimination", "StrictWeakOrdering.congruence"],
        // Two codecs are two laws.
        ["Codable.roundTripFidelity[JSON]", "Codable.roundTripFidelity[PropertyList(binary)]"],
    ])
    func suitesForOneType(laws: [String]) async throws {
        try await Self.withRoot { root in
            for law in laws {
                try KitEvidenceRecorder.record(
                    [KitEvidenceRecorderTests.passing(law)], for: "Money", packageRoot: root
                )
            }
            let expected = laws.map { "Money " + KitEvidenceRecorder.canonicalLawName($0) }.sorted()
            #expect(Self.recorded(in: root) == expected)
        }
    }

    @Test("a law that is run again has one row, and the type's other laws keep theirs")
    func onlyTheReRunLawIsReplaced() async throws {
        try await Self.withRoot { root in
            let both = ["Equatable.symmetry", "Codable.roundTripFidelity[JSON]"]
            try KitEvidenceRecorder.record(
                both.map(KitEvidenceRecorderTests.passing), for: "Money", packageRoot: root
            )
            for law in both {
                try KitEvidenceRecorder.record(
                    [KitEvidenceRecorderTests.passing(law)], for: "Money", packageRoot: root
                )
            }
            #expect(Self.recorded(in: root) == ["Money Codable.roundTripFidelity", "Money Equatable.symmetry"])
        }
    }

    /// Rows written before the codec was recorded don't say which one they ran.
    @Test("a row without a codec is replaced by a run with one")
    func rowWithoutCodec() {
        func row(_ codec: String?) -> KitLawOutcome {
            KitLawOutcome(
                typeName: "Money", law: "Codable.roundTripFidelity", outcome: .passed, tier: .strict, codec: codec
            )
        }
        let log = KitEvidenceLog(outcomes: [row(nil)])
        #expect(log.merging([row("JSON")]).outcomes == [row("JSON")])
    }

    /// Swift Testing runs tests in parallel by default, so suites record at the same time.
    @Test("recording in parallel loses nothing")
    func parallelRecording() async throws {
        try await Self.withRoot { root in
            let names = (0..<100).map { "Type\($0)" }
            try await withThrowingTaskGroup(of: Void.self) { group in
                for name in names {
                    group.addTask {
                        try KitEvidenceRecorder.record(
                            [KitEvidenceRecorderTests.passing("Equatable.symmetry")], for: name, packageRoot: root
                        )
                    }
                }
                try await group.waitForAll()
            }
            #expect(Self.recorded(in: root) == names.map { "\($0) Equatable.symmetry" }.sorted())
        }
    }

    @Test("a file that can't be read isn't replaced by the new results")
    func unreadableFile() async throws {
        try await Self.withRoot { root in
            let url = root.appendingPathComponent(KitEvidenceStore.conventionalRelativePath)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            let conflict = Data("<<<<<<< HEAD\n".utf8)
            try conflict.write(to: url)
            #expect(throws: (any Error).self) {
                try KitEvidenceRecorder.record(
                    [KitEvidenceRecorderTests.passing("Equatable.symmetry")], for: "Money", packageRoot: root
                )
            }
            #expect(try Data(contentsOf: url) == conflict)
        }
    }

    /// An Xcode project has no `Package.swift`, and no `.swiftinfer` before its first recording.
    @Test("evidence of a package further up is not copied into a project's own file")
    func evidenceFurtherUp() async throws {
        try await Self.withRoot { root in
            let law = KitEvidenceRecorderTests.passing("Equatable.symmetry")
            try KitEvidenceRecorder.record([law], for: "Outer", packageRoot: root)
            let project = root.appendingPathComponent("App")
            try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
            try KitEvidenceRecorder.record([law], for: "Inner", packageRoot: project)
            #expect(Self.recorded(in: project) == ["Inner Equatable.symmetry"])
        }
    }
}
