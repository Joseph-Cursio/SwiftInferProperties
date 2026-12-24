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

    /// What a run over `candidate` could drive.
    ///
    /// TCA discovery reads the cases itself. For any other reducer they come from `alphabet`, and
    /// the run draws from `allCases`. Swift synthesizes that only for an enum without payloads, so
    /// a payload means a hand-written list, and nothing says the list holds every form. Cases that
    /// weren't found (behind a typealias, or in another module) are no evidence of full coverage.
    ///
    /// `unknown-action-is-no-op` sends none of the reducer's actions and claims nothing about them.
    init(of candidate: ReducerCandidate, family: InteractionInvariantFamily?, alphabet: [ActionCaseSpec]) {
        guard candidate.carrierKind != .tca else {
            self.init(
                total: candidate.actionCases.count,
                excluded: ActionSequenceStubEmitter.excludedCaseNames(candidate),
                partlyTried: ActionSequenceStubEmitter.partlyTriedCases(candidate)
            )
            return
        }
        guard family != .unknownActionIsNoOp else {
            self.init(total: 0, excluded: [])
            return
        }
        guard !alphabet.isEmpty else {
            self.init(total: 1, excluded: [], partlyTried: ["\(candidate.actionTypeName) (its cases weren't found)"])
            return
        }
        self.init(
            total: alphabet.count,
            excluded: [],
            partlyTried: alphabet.filter { !$0.isPayloadFree }.map { "\($0.name) (only the forms in allCases)" }
        )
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
