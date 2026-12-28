import PropertyLawCore
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// **A `monotonicity` stub over a project type nothing makes `Comparable` is withdrawn.**
///
/// Measured on the 2026-09-19 corpus funnel re-run: `area(_: Shape)`, `occurrenceTime(of:
/// CIRunResult)` and `lineSpan(of: CloneClass)` each emitted a stub that sorts its drawn pair with
/// `<` over a type with no ordering, and failed with `requires that 'Shape' conform to
/// 'Comparable'`. There is no law to state over an unordered domain.
@Suite("Discover stubs — monotonicity over an unordered project type")
struct UnorderedCarrierGateTests {

    private static func suggestion(signature: String, template: String = "monotonicity") -> Suggestion {
        Suggestion(
            templateName: template,
            evidence: [
                Evidence(
                    displayName: "area(_:)",
                    signature: signature,
                    location: SourceLocation(file: "F.swift", line: 1, column: 1)
                ),
            ],
            score: Score(signals: [Signal(kind: .exactNameMatch, weight: 50, detail: "w")]),
            generator: GeneratorMetadata(source: .todo, confidence: nil, sampling: .notRun),
            explainability: ExplainabilityBlock(whySuggested: [], whyMightBeWrong: []),
            identity: SuggestionIdentity(canonicalInput: "F.swift::area")
        )
    }

    private static func reason(
        signature: String,
        scanned: Set<String>,
        inherited: [String: Set<String>] = [:],
        template: String = "monotonicity"
    ) -> String? {
        UnorderedCarrierGate.declineReason(
            for: suggestion(signature: signature, template: template),
            typeNames: ScannedTypeNames(typeDecls: scanned.union(inherited.keys).map { name in
                TypeDecl(
                    name: name, kind: scanned.contains(name) ? .struct : .extension,
                    inheritedTypes: inherited[name, default: []].sorted(),
                    location: SourceLocation(file: "F.swift", line: 1, column: 1)
                )
            })
        )
    }

    @Test("a scanned type with no Comparable conformance is declined, and says why")
    func unorderedProjectType() throws {
        let why = try #require(Self.reason(
            signature: "(Shape) -> Double",
            scanned: ["Shape"],
            inherited: ["Shape": ["Equatable", "Sendable"]]
        ))
        #expect(why.contains("Shape"))
        #expect(why.contains("Comparable"))
    }

    @Test("a type declared Comparable is kept", arguments: ["Comparable", "InstantProtocol", "DurationProtocol"])
    func comparableProjectType(clause: String) {
        #expect(Self.reason(
            signature: "(Level) -> Int",
            scanned: ["Level"],
            inherited: ["Level": [clause]]
        ) == nil)
    }

    /// A conformance through a project protocol that refines `Comparable` counts — the index
    /// holds the protocol's own clause, and the walk follows it.
    @Test("Comparable reached through a project protocol is kept")
    func comparableThroughProtocol() {
        #expect(Self.reason(
            signature: "(Rank) -> Int",
            scanned: ["Rank"],
            inherited: ["Rank": ["Rankable"], "Rankable": ["Comparable"]]
        ) == nil)
    }

    /// ⚠ **A raw type is not a conformance.** `enum Level: Int` is not `Comparable`; the walk must
    /// not step into `Int`'s stdlib conformances and conclude it is.
    @Test("a raw-value enum does not inherit its raw type's ordering")
    func rawTypeIsNotAConformance() throws {
        let stdlibInt = ProtocolCoverageMap.stdlibConformances["Int"] ?? []
        #expect(stdlibInt.contains("Comparable"), "precondition: the index knows Int is Comparable")
        _ = try #require(Self.reason(
            signature: "(Level) -> Int",
            scanned: ["Level"],
            inherited: ["Level": ["Int"], "Int": stdlibInt]
        ))
    }

    /// The posture that keeps this from removing real laws: a type the scan never saw is
    /// *unknown*, not *unordered* — framework and dependency types pass through.
    @Test("an unscanned type is left alone", arguments: ["Date", "Decimal", "SomeFrameworkType"])
    func unscannedTypeIsKept(typeName: String) {
        #expect(Self.reason(signature: "(\(typeName)) -> Int", scanned: ["Shape"]) == nil)
    }

    /// 11 stubs in the 2026-09-24 census ordered a pair of syntax nodes with `<`.
    @Test("an unscanned SwiftSyntax node is declined", arguments: ["Syntax", "MemberBlockSyntax", "StructDeclSyntax"])
    func syntaxNodeIsDeclined(typeName: String) throws {
        let reason = try #require(Self.reason(signature: "(\(typeName)) -> Int", scanned: []))
        #expect(reason.contains("SwiftSyntax node"))
    }

    @Test("a scanned project type named like a node follows the conformance rule")
    func scannedSyntaxNamedTypeIsReadNormally() {
        #expect(Self.reason(
            signature: "(RankSyntax) -> Int", scanned: ["RankSyntax"], inherited: ["RankSyntax": ["Comparable"]]
        ) == nil)
    }

    @Test("other templates are untouched")
    func otherTemplates() {
        #expect(Self.reason(signature: "(Shape) -> Shape", scanned: ["Shape"], template: "idempotence") == nil)
    }
}
