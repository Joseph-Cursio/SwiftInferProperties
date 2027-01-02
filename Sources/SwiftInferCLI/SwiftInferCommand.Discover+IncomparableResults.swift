import Foundation
import SwiftInferCore
import SwiftInferTemplates

extension SwiftInferCommand.Discover {

    /// The gate's laws that are left alone.
    ///
    /// `inverse-pair` is there for values that can't be compared, and whether `round-trip` should step aside for it
    /// is not decided (#854). `normal-form` compares two texts, whatever they are read into.
    private static let lawsLeftAlone: Set<String> = ["round-trip", "inverse-pair", "normal-form"]

    /// Vetoes the laws that compare results of a type that the scan declares and no file makes `Equatable`:
    /// `f(f(x)) == f(x)` can't be written for them (PRD §4.1).
    ///
    /// It asks `UnequatableCarrierGate`, which turns the same laws down when one is accepted, and only on proof. A
    /// type passes if the scan didn't read it, or read that it conforms to something it knows nothing of. So does one
    /// that another target declares, as it does in a scan of one target: the name may not mean that type.
    ///
    /// Also gives each function whose own `--seeds` law would need the same `==`, with the type that lacks it. A law
    /// that something else has ruled out already counts for that, and isn't vetoed again.
    /// One that its template never suggested isn't here to count, such as a pair whose other half calls `Int.random`.
    static func vetoingIncomparableResults(
        _ suggestions: [Suggestion],
        artifacts: TemplateRegistry.DiscoverArtifacts,
        setup: PipelineSetup
    ) -> (suggestions: [Suggestion], incomparable: [SourceLocation: String]) {
        let targets = TypesByTarget(artifacts, packageRoot: setup.packageRoot)
        let functions = Dictionary(artifacts.summaries.map { ($0.location, $0) }) { first, _ in first }
        var incomparable: [SourceLocation: String] = [:]
        let inSources = UnequatableResultGate.equalityOutsideInheritance(
            typeDecls: artifacts.typeDecls, summaries: artifacts.summaries
        )
        let inTests = equalityInTests(
            names: typeNames(of: artifacts, modules: modules(of: artifacts, setup: setup)), setup: setup
        )
        let judged = suggestions.map { suggestion in
            guard !lawsLeftAlone.contains(suggestion.templateName), let evidence = suggestion.evidence.first
            else { return suggestion }
            let (names, shapes) = targets.types(seenFrom: evidence.location.file)
            // A method that changes its value names its type without the one around it.
            var located = suggestion
            located.evidence[0].qualifiedTypeName = evidence.qualifiedTypeName
                ?? functions[evidence.location]?.qualifiedContainingTypeName
            guard !isAboutConformingTypes(located, names: names) else { return suggestion }
            let spelled = InteractiveTriage.spelledForTestFile(located, typeNames: names)
            func decline(_ equality: Set<String>) -> UnequatableCarrierGate.Decline? {
                UnequatableCarrierGate.decline(
                    for: spelled, typeShapesByName: shapes, typeNames: names,
                    equalityOutsideInheritance: equality, proofOnly: true
                )
            }
            // The tests are read for the first law that the sources would rule out, and not before.
            guard decline(inSources) != nil, let proof = decline(inSources.union(inTests.names)) else {
                return suggestion
            }
            for function in suggestion.evidence.compactMap({ functions[$0.location] })
            where seedLaw(of: function, compares: proof.type, typeNames: names) {
                incomparable[function.location] = proof.type
            }
            return suggestion.score.tier == .suppressed ? suggestion : vetoed(suggestion, reason: proof.reason)
        }
        // Two types of one name can share an identity, and only one copy of it is kept.
        let live = Set(judged.filter { $0.score.tier != .suppressed }.map(\.identity))
        let kept = zip(suggestions, judged).compactMap { before, after in
            before.score.tier != after.score.tier && live.contains(after.identity) ? nil : after
        }
        return (kept, incomparable)
    }

    /// Whether the law compares values of whatever type conforms to a protocol. Some of those types can be
    /// `Equatable`, as `TokenSyntax` is, which has `trimmed` from `SyntaxProtocol`.
    private static func isAboutConformingTypes(_ suggestion: Suggestion, names: ScannedTypeNames) -> Bool {
        let evidence = suggestion.evidence[0]
        guard let owner = evidence.qualifiedTypeName, names.isProtocol(owner) else { return false }
        return evidence.isMutatingMethod
            || evidence.signature.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.contains("Self")
    }

    /// The types that the tests make `Equatable`. An accepted test could be written beside any of them.
    /// An Xcode project has no manifest, so its tests are those that `--test-dir` names.
    private static func equalityInTests(names: ScannedTypeNames, setup: PipelineSetup) -> EqualityInTests {
        EqualityInTests(
            packageRoot: setup.packageRoot ?? setup.directory,
            generatedRoot: nil,
            scannedDirectory: setup.directory,
            testDirectories: setup.testDirectories,
            typeNames: names
        )
    }

    private static func vetoed(_ suggestion: Suggestion, reason: String) -> Suggestion {
        let signal = Signal(kind: .nonEquatableOutput, weight: Signal.vetoWeight, detail: reason)
        var updated = suggestion
        updated.score = Score(signals: suggestion.score.signals + [signal])
        updated.explainability = ExplainabilityBlock(
            whySuggested: suggestion.explainability.whySuggested,
            whyMightBeWrong: suggestion.explainability.whyMightBeWrong + [signal.formattedLine]
        )
        return updated
    }
}
