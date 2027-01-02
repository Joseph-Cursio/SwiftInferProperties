import SwiftInferCore

extension SwiftInferCommand.Discover {

    /// Whether the law that a seed gives `function` needs a `==` for `type`, a full name. A mutator's two laws compare
    /// the value that it changes, and `f(x) == f(x)` what the function gives back.
    static func seedLaw(of function: FunctionSummary, compares type: String, typeNames: ScannedTypeNames) -> Bool {
        let changed = mutatedType(of: function).map {
            function.isMutating ? function.qualifiedContainingTypeName ?? $0 : $0
        }
        guard let compared = changed ?? function.returnTypeText else { return false }
        let name = typeNames.fullName(of: compared, in: .init(of: function.inferenceEvidence))
        return UnequatableCarrierGate.comparedNames(in: name).contains(type)
    }

    /// Withholds the law of a seeded function that is impure, or that needs a missing `==` for it, and says so once.
    ///
    /// Keyed by COORDINATE: a pure namesake in the same file is a different function, and a restricted
    /// function met twice is noted once.
    struct SeedGate {
        let refutingNames: Set<String>
        let diagnostics: any DiagnosticOutput
        /// What the notes call the law.
        let law: String
        /// See `vetoingIncomparableResults(_:artifacts:setup:)`.
        let incomparable: [SourceLocation: String]
        private var noted: Set<String> = []

        init(
            refutingNames: Set<String>,
            diagnostics: any DiagnosticOutput,
            law: String,
            incomparable: [SourceLocation: String]
        ) {
            self.refutingNames = refutingNames
            self.diagnostics = diagnostics
            self.law = law
            self.incomparable = incomparable
        }

        /// - Parameter requirement: what the seed says to declare `Equatable` first. Its law says so too, and is kept.
        mutating func withholds(_ summary: FunctionSummary, requirement: SeedRequirement?) -> Bool {
            guard let note = note(for: summary, requirement: requirement) else { return false }
            if noted.insert(SwiftInferCommand.Discover.coordinate(of: summary.location)).inserted {
                diagnostics.writeDiagnostic(note)
            }
            return true
        }

        private func note(for summary: FunctionSummary, requirement: SeedRequirement?) -> String? {
            if SwiftInferCommand.Discover.isWithheldAsImpure(summary, refutingNames: refutingNames) {
                return SwiftInferCommand.Discover.withheldNote(for: summary, law: law)
            }
            guard requirement == nil, let type = incomparable[summary.location] else { return nil }
            return "note: seeded function `\(summary.name)` (\(summary.location)): no \(law) law is synthesized, "
                + "because it needs a `==` for \(type), which no scanned declaration makes Equatable"
        }
    }
}
