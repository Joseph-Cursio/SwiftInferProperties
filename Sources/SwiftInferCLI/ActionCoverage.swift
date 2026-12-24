import SwiftInferCore

/// How much of a carrier's *discovered* action alphabet a verify run could drive.
///
/// A pass that never called `select(_ id: UUID)` says nothing about what `select` does, so a partial
/// pass has to say so. A method discovery didn't recognise as an action is in neither count.
/// `InteractionVerifyEvidenceScoring` lets a pass overrule the cardinality / biconditional
/// `.possible` pin only when nothing was excluded.
public struct ActionCoverage: Equatable, Sendable {
    /// Every action discovered on the carrier, driven or not.
    public let total: Int
    /// The ones no trial could call, as the reader should see them.
    public let excluded: [String]

    public init(total: Int, excluded: [String]) {
        self.total = total
        self.excluded = excluded
    }

    /// `action` as a reader can tell it from its overloads: `select`, or `select(UUID)` when
    /// `actions` holds another `select`.
    static func displayName(of action: ViewModelAction, among actions: [ViewModelAction]) -> String {
        actions.filter { $0.name == action.name }.count > 1 ? action.signature : action.name
    }

    /// The disclosure a partial verdict owes, or `nil` at full coverage. One wording for reducers
    /// and view models.
    public var disclosure: String? {
        guard !excluded.isEmpty else { return nil }
        return "partial exploration: explored \(total - excluded.count) of \(total) "
            + "action types (excluded: \(excluded.joined(separator: ", ")))"
    }
}
