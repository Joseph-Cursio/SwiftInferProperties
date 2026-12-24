import SwiftInferCore

/// How much of a carrier's *discovered* action alphabet a verify run could drive.
///
/// A pass that never called `select(_ id: UUID)` says nothing about what `select` does, so a partial
/// pass has to say so. A method discovery didn't recognise as an action is in neither count.
/// `InteractionVerifyEvidenceScoring` lets a pass overrule the cardinality / biconditional
/// `.possible` pin, and `docc` publishes one, only when every action was fully tried.
public struct ActionCoverage: Equatable, Sendable {
    /// Every action discovered on the carrier, driven or not.
    public let total: Int
    /// The ones no trial could call, as the reader should see them.
    public let excluded: [String]
    /// The ones only ever sent in a fixed form, each with what was sent: `loaded (only .failure)`.
    /// Nothing is known about their other forms.
    public let partlyTried: [String]

    public init(total: Int, excluded: [String], partlyTried: [String] = []) {
        self.total = total
        self.excluded = excluded
        self.partlyTried = partlyTried
    }

    /// The actions some form of which was never sent. What `VerifyEvidence.excludedActionCount` records.
    public var notFullyTried: Int { excluded.count + partlyTried.count }

    /// `action` as a reader can tell it from its overloads: `select`, or `select(UUID)` when
    /// `actions` holds another `select`.
    static func displayName(of action: ViewModelAction, among actions: [ViewModelAction]) -> String {
        actions.filter { $0.name == action.name }.count > 1 ? action.signature : action.name
    }

    /// The disclosure a partial verdict owes, or `nil` at full coverage. One wording for reducers
    /// and view models.
    public var disclosure: String? {
        guard notFullyTried > 0 else { return nil }
        let gaps = [("excluded", excluded), ("partly tried", partlyTried)]
            .filter { !$0.1.isEmpty }
            .map { "\($0.0): \($0.1.joined(separator: ", "))" }
        return "partial exploration: explored \(total - excluded.count) of \(total) "
            + "action types (\(gaps.joined(separator: "; ")))"
    }
}
