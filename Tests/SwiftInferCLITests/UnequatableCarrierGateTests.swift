import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// **A law comparing results with `==` cannot be written over a carrier with no `==`.**
///
/// The exhibit is real: `DagreLayoutEngine.fallbackLayout(_ graph: LayoutGraph) -> LayoutGraph` on
/// `SwiftUMLStudio`, whose `idempotence` stub failed with `referencing operator function '==' on
/// 'Equatable' requires that 'LayoutGraph' conform to 'Equatable'`. `carrierNotEquatable` has
/// existed in the VERIFY path all along; the accept path, which writes the stub, had no equivalent.
@Suite("Unequatable carriers — withdrawn, not emitted")
struct UnequatableCarrierGateTests {

    private func suggestion(template: String, carrier: String) -> Suggestion {
        Suggestion(
            templateName: template,
            evidence: [
                Evidence(
                    displayName: "fallbackLayout(_:)",
                    signature: "(\(carrier)) -> \(carrier)",
                    location: SourceLocation(file: "DagreLayoutEngine.swift", line: 120, column: 5),
                    parameterTypeNames: [carrier],
                    qualifiedTypeName: "DagreLayoutEngine"
                ),
            ],
            score: Score(signals: [Signal(kind: .exactNameMatch, weight: 50, detail: "w")]),
            generator: GeneratorMetadata(source: .todo, confidence: nil, sampling: .notRun),
            explainability: ExplainabilityBlock(whySuggested: [], whyMightBeWrong: []),
            identity: SuggestionIdentity(canonicalInput: "\(template)|\(carrier)"),
            carrier: "DagreLayoutEngine"
        )
    }

    private static func names(_ clauses: [String: Set<String>]) -> ScannedTypeNames {
        ScannedTypeNames(typeDecls: clauses.map { name, clause in
            TypeDecl(
                name: name, kind: .struct, inheritedTypes: clause.sorted(),
                location: SourceLocation(file: "F.swift", line: 1, column: 1)
            )
        })
    }

    @Test("a scanned carrier with no Equatable conformance is withdrawn")
    func unequatableIsWithdrawn() throws {
        let reason = try #require(UnequatableCarrierGate.declineReason(
            for: suggestion(template: "idempotence", carrier: "LayoutGraph"),
            typeShapesByName: [:],
            typeNames: Self.names(["LayoutGraph": ["Sendable"]])
        ))
        #expect(reason.contains("LayoutGraph"))
        #expect(reason.contains("Equatable"))
    }

    /// `View` might refine `Equatable` for all the scan knows, and hardly any such protocol does. Only a nested
    /// type gets the benefit of the doubt.
    @Test("a top-level carrier that conforms to an unscanned protocol is withdrawn")
    func unscannedProtocolIsNoEvidence() {
        #expect(UnequatableCarrierGate.declineReason(
            for: suggestion(template: "idempotence", carrier: "LayoutGraph"),
            typeShapesByName: [:],
            typeNames: Self.names(["LayoutGraph": ["View"]])
        ) != nil)
    }

    /// **The gate must cost no laws.** A declared conformance is untouched, directly or through a
    /// protocol that refines `Equatable`.
    @Test("a carrier that reaches Equatable is not gated")
    func equatableIsUntouched() {
        for clause in ["Equatable", "Hashable", "Comparable"] {
            #expect(UnequatableCarrierGate.declineReason(
                for: suggestion(template: "idempotence", carrier: "LayoutGraph"),
                typeShapesByName: [:],
                typeNames: Self.names(["LayoutGraph": [clause]])
            ) == nil, "\(clause) refines Equatable")
        }
    }

    /// ⚠ **A type the scan never saw is left alone** — *not in the index* is not *not Equatable*,
    /// which is `EquatableResolver`'s `.unknown` posture and the reason it could not carry this.
    @Test("an unscanned carrier is left alone")
    func unscannedIsLeftAlone() {
        #expect(UnequatableCarrierGate.declineReason(
            for: suggestion(template: "idempotence", carrier: "CGRect"),
            typeShapesByName: [:],
            typeNames: Self.names(["LayoutGraph": []])
        ) == nil)
    }

    /// ⚠ **An arm comparing something other than the carrier must not be gated on it.**
    /// `predicate` returns `Bool` whatever it takes.
    @Test("an arm that does not compare the carrier is exempt")
    func nonComparingArmIsExempt() {
        #expect(UnequatableCarrierGate.declineReason(
            for: suggestion(template: "predicate", carrier: "LayoutGraph"),
            typeShapesByName: [:],
            typeNames: Self.names(["LayoutGraph": ["Sendable"]])
        ) == nil)
    }

    /// Swift makes an enum `Equatable` if no case carries a value. This was known of a nested one only.
    @Test("a top-level enum whose cases carry nothing is left alone")
    func plainEnumIsEquatable() throws {
        let accepted = try AcceptedFiles.accept(
            "public enum Side { case left, right }\npublic func normalize(_ side: Side) -> Side { side }"
        )
        #expect(accepted.files == ["NormalizeIdempotenceTests.swift"], "\(accepted)")
    }

    @Test("an array or an optional is judged by what it holds", arguments: ["[LayoutGraph]", "LayoutGraph?"])
    func wrappersAreLookedThrough(carrier: String) {
        func reason(_ clause: Set<String>) -> String? {
            UnequatableCarrierGate.declineReason(
                for: suggestion(template: "idempotence", carrier: carrier),
                typeShapesByName: [:], typeNames: Self.names(["LayoutGraph": clause])
            )
        }
        #expect(reason(["Sendable"])?.contains("takes \(carrier), and with it LayoutGraph, which no") == true)
        #expect(reason(["Hashable"]) == nil)
    }

    /// `discover` leaves out only what it is sure of, and so less than this gate does.
    @Test("on proof only, a protocol that the scan didn't read clears a top-level type too")
    func proofOnly() {
        for (clause, isSure) in [("View", false), ("Sendable", true)] {
            #expect((UnequatableCarrierGate.declineReason(
                for: suggestion(template: "idempotence", carrier: "LayoutGraph"),
                typeShapesByName: [:], typeNames: Self.names(["LayoutGraph": [clause], "DagreLayoutEngine": []]),
                proofOnly: true
            ) != nil) == isSure)
        }
    }

    /// A `==` alone doesn't say that a test can compare two values with it.
    @Test("a top-level carrier gets no test because of a function `==`", arguments: [
        "extension Item { static func == (one: Item, other: String) -> Bool { true } }",
        "func == (one: Item, other: Int) -> Bool { true }",
        "extension Item { fileprivate static func == (one: Item, other: Item) -> Bool { true } }",
    ])
    func equalityOfSomeKind(source: String) throws {
        let accepted = try AcceptedFiles.accept(
            "struct Item { let count: Int }\n\(source)\nfunc normalize(_ item: Item) -> Item { item }"
        )
        #expect(accepted.files.isEmpty && accepted.notes.contains("no stub written — normalize(_:) takes Item"))
    }

    @Test("nor if the `==` is for some of its arguments only")
    func equalityOfSomeArguments() throws {
        let accepted = try AcceptedFiles.accept("""
            struct Plain { let count: Int }; struct Item<Value> { let value: Value }
            extension Item where Value: Equatable { static func == (one: Item, other: Item) -> Bool { true } }
            func normalize(_ item: Item<Plain>) -> Item<Plain> { item }
            """)
        #expect(accepted.files.isEmpty && accepted.notes.contains("no stub written — normalize(_:) takes Item<Plain>"))
    }

    /// The test would say `Item`, which there is the one at file scope.
    @Test("nor for a name that means another type where the function is", arguments: [
        "extension Array where Item: Hashable { static func normalize(_ value: Item) -> Item { value } }",
        "struct Ring: Collection { static func normalize(_ value: Item) -> Item { value } }",
    ])
    func nameOfAnotherType(source: String) throws {
        let accepted = try AcceptedFiles.accept("struct Item { let count: Int }\n" + source)
        #expect(accepted.files.isEmpty, "\(accepted)")
    }

    /// The conformance may be declared in an extension anywhere, so the walk steps through
    /// scanned names rather than stopping at the declaration.
    @Test("a conformance reached through another scanned type counts")
    func transitiveConformanceCounts() {
        #expect(UnequatableCarrierGate.declineReason(
            for: suggestion(template: "idempotence", carrier: "LayoutGraph"),
            typeShapesByName: [:],
            typeNames: Self.names(["LayoutGraph": ["GraphProtocol"], "GraphProtocol": ["Hashable"]])
        ) == nil)
    }
}
