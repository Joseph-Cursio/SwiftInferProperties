import Foundation
import SwiftInferCore

/// Which rows of the index belong to a survey of one target (#881). The index keeps the rows of every
/// target that was ever indexed, so without it `prove-then-show --target B` also tested A's.
///
/// A row belongs when it names the target, or when the run that has just indexed the target found it.
/// The second is for the rows that don't name it:
///   - a law read from a test belongs to no target, and is the target's when its scan reads that test;
///   - a directory that holds several targets can be surveyed by its name, and each row has its own's.
///
/// A target's folder can hold another target's too. The scan of the outer one finds the inner one's rows,
/// and they are left out because they name a target, and the one asked for is a target itself.
///
/// A row without a target that the run did **not** find is left out. In an index from before rows
/// recorded one, that is a row of another target, or of code that is gone: had the scan found it, the
/// merge would have given it its target.
struct SurveyScope {
    private let target: String
    /// Whether `target` is a target of the manifest, and not a folder that holds some.
    private let isDeclared: Bool
    private let found: Set<FoundRow>

    /// - Parameter found: what the run that indexed `target` found in it.
    init(target: String, found: [SemanticIndexEntry], packageRoot: URL) {
        let name = IndexedLocations(packageRoot: packageRoot).targetName(target)
        self.target = name
        self.isDeclared = TargetIsolation.declaredTargetDirectories(packageRoot: packageRoot)
            .contains { $0.name == name }
        self.found = Set(found.map(FoundRow.init))
    }

    func covers(_ row: SemanticIndexEntry) -> Bool {
        if row.target == target { return true }
        return (row.target == nil || !isDeclared) && found.contains(FoundRow(row))
    }

    /// A row by its law and place. By its law alone, it could be another target's copy; by its target,
    /// one that was found without a target and updated a row that has one wouldn't match.
    private struct FoundRow: Hashable {
        let identityHash: String
        let location: String

        init(_ row: SemanticIndexEntry) {
            identityHash = row.identityHash
            location = row.location
        }
    }
}
