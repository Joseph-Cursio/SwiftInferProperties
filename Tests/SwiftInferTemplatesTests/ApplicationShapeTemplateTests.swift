import SwiftInferCore
@testable import SwiftInferTemplates
import Testing

/// **Two overloads are two laws, and the identity has to say so** (#490).
///
/// Six templates keyed on the declaring type and the bare function name. Swift overloads on
/// argument labels, so `add(function:)` and `add(collation:)` on one type produced one key and
/// the surplus was folded away and reported as corroboration.
///
/// Measured over the 19 corpus-funnel repositories plus the 20 manifest corpora before the fix:
/// **22 rows of these templates collapsed into one another, hiding up to 43 more.** GRDB's
/// `Database` declares three add/remove pairs and yielded one row; `ChannelPipeline` declares one
/// `addHandler` against six `removeHandler` overloads and yielded one.
@Suite("Suggestion identity — overloads are distinct")
struct OverloadIdentityTests {

    private static let loc = SourceLocation(file: "Database.swift", line: 777, column: 5)

    private func move(_ name: String, label: String, type: String) -> FunctionSummary {
        FunctionSummary(
            name: name,
            parameters: [
                Parameter(label: label, internalName: label, typeText: type, isInout: false)
            ],
            returnTypeText: nil,
            isThrows: false,
            isAsync: false,
            isMutating: false,
            isStatic: false,
            location: Self.loc,
            containingTypeName: "Database",
            bodySignals: .empty,
            docComment: nil
        )
    }

    /// GRDB's `Database`: `add(function:)`/`remove(function:)` and
    /// `add(collation:)`/`remove(collation:)`, both spelled bare `add`/`remove`.
    @Test("two add/remove pairs on one type are two state-machine identities")
    func stateMachinePairsAreDistinct() {
        let pairs = InverseMutatorPairing.candidates(in: [
            move("add", label: "function", type: "DatabaseFunction"),
            move("remove", label: "function", type: "DatabaseFunction"),
            move("add", label: "collation", type: "DatabaseCollation"),
            move("remove", label: "collation", type: "DatabaseCollation"),
        ])
        #expect(pairs.count == 2)

        let identities = Set(pairs.compactMap { StateMachineTemplate.suggest(for: $0)?.identity })
        #expect(identities.count == 2, "one key for two pairs is the #490 collapse")
    }

    /// The single-function shape, on the template with the largest population (189 rows).
    @Test("two overloads differing only by label are two input-totality identities")
    func totalityOverloadsAreDistinct() throws {
        func decode(_ label: String) -> FunctionSummary {
            FunctionSummary(
                name: "decode",
                parameters: [
                    Parameter(label: label, internalName: "x", typeText: "String", isInout: false)
                ],
                returnTypeText: "Int",
                isThrows: true,
                isAsync: false,
                isMutating: false,
                isStatic: false,
                location: Self.loc,
                containingTypeName: "Row",
                bodySignals: .empty,
                docComment: nil
            )
        }
        let first = try #require(InputTotalityTemplate.suggest(for: decode("forColumn")))
        let second = try #require(InputTotalityTemplate.suggest(for: decode("atIndex")))
        #expect(first.identity != second.identity)
    }
}

/// The comparator, the predicate and the state machine — the other three shapes application code
/// actually has, and which an algebra-shaped catalogue could not name.
@Suite("Application shapes — comparator, predicate, state machine")
struct ApplicationShapeTemplateTests {

    private static let loc = SourceLocation(file: "FileListing.swift", line: 1, column: 1)

    private func member(
        _ name: String,
        _ parameters: [Parameter],
        returns: String?,
        type: String? = "FileListing",
        isStatic: Bool = false,
        docComment: String? = nil
    ) -> FunctionSummary {
        FunctionSummary(
            name: name,
            parameters: parameters,
            returnTypeText: returns,
            isThrows: false,
            isAsync: false,
            isMutating: false,
            isStatic: isStatic,
            location: Self.loc,
            containingTypeName: type,
            bodySignals: .empty,
            docComment: docComment
        )
    }

    private func parameter(_ label: String?, _ type: String) -> Parameter {
        Parameter(label: label, internalName: "value", typeText: type, isInout: false)
    }

    // MARK: - Comparator vs predicate: the same signature, told apart by its labels

    /// Both of these are `(T, T) -> Bool`. Only the **labels** separate them — and in Swift a label
    /// is part of the signature, so this stays a signature test rather than a name test.
    ///
    /// A comparator's operands are interchangeable in position, which is exactly why the ordering
    /// laws are stateable over them. `isImmediateChild(_ path:, of: parent)` gives its second operand
    /// a *role*, so no ordering law applies to it.
    @Test("positional operands make a comparator")
    func positionalOperandsAreAComparator() throws {
        let precedes = member(
            "precedes",
            [parameter(nil, "FileSortKey"), parameter(nil, "FileSortKey")],
            returns: "Bool",
            isStatic: true
        )

        #expect(ComparatorTemplate.isComparator(precedes))
        #expect(PredicateTemplate.isPredicate(precedes) == false)

        let suggestion = try #require(ComparatorTemplate.suggest(for: precedes))
        let caveats = suggestion.explainability.whyMightBeWrong.joined(separator: "\n")
        #expect(suggestion.templateName == "comparator")
        #expect(caveats.contains("STRICT WEAK ORDERING"))
        // The two comparators people actually write, and neither is catchable by example.
        #expect(caveats.contains("REFLEXIVE"))
        #expect(caveats.contains("TRANSITIVITY"))
    }

    @Test("a labelled second operand makes a predicate, not a comparator")
    func labelledOperandIsAPredicate() throws {
        // The road-test's bug site. `(String, String) -> Bool`, identical in shape to `precedes` —
        // but `of:` gives the second operand a role, so there is no ordering to state.
        let isImmediateChild = member(
            "isImmediateChild",
            [parameter(nil, "String"), parameter("of", "String")],
            returns: "Bool",
            isStatic: true
        )

        #expect(ComparatorTemplate.isComparator(isImmediateChild) == false)
        #expect(PredicateTemplate.isPredicate(isImmediateChild))

        let suggestion = try #require(PredicateTemplate.suggest(for: isImmediateChild))
        #expect(suggestion.templateName == "predicate")
    }

    @Test("an operator is neither — the kit already runs its laws")
    func operatorsAreExcluded() {
        // `==` is Equatable's law and `<` is Comparable's; both have executable law suites in the
        // kit. Re-reporting them here would teach the reader that the tools disagree.
        let equals = member("==", [parameter(nil, "Status"), parameter(nil, "Status")], returns: "Bool")

        #expect(ComparatorTemplate.isComparator(equals) == false)
        #expect(PredicateTemplate.isPredicate(equals) == false)
    }

    // MARK: - The predicate carries no free law, and says so

    @Test("the predicate template admits the interesting law is not free")
    func predicateAdmitsItsLimit() throws {
        // The honest boundary of "laws come from role". A comparator owes a strict weak ordering and
        // a partition owes a tiling BY VIRTUE OF BEING ONE. A bare predicate owes only what its
        // domain says it owes — and a tool that invented a law here would be making one up.
        let isValid = member("isValidFolderName", [parameter(nil, "String")], returns: "Bool")
        let suggestion = try #require(PredicateTemplate.suggest(for: isValid))
        let caveats = suggestion.explainability.whyMightBeWrong.joined(separator: "\n")

        // The one law that IS free.
        #expect(caveats.contains("TOTALITY"))
        // And the honest admission.
        #expect(caveats.contains("THE INTERESTING LAW IS NOT FREE"))
        #expect(caveats.contains("no tool can invent it for you"))
    }

    // MARK: - The state machine, and the false law it must not propose

    @Test("a directional pair with an argument is a state machine")
    func navigationIsAStateMachine() throws {
        let pairs = InverseMutatorPairing.candidates(in: [
            member(
                "navigateToFolder",
                [parameter(nil, "MacCloudFile")],
                returns: nil,
                type: "MacCloudViewModel"
            ),
            member("navigateUp", [], returns: nil, type: "MacCloudViewModel"),
        ])

        let pair = try #require(pairs.first)
        #expect(pair.forward.name == "navigateToFolder")
        #expect(pair.backward.name == "navigateUp")

        let suggestion = try #require(StateMachineTemplate.suggest(for: pair))
        let caveats = suggestion.explainability.whyMightBeWrong.joined(separator: "\n")
        #expect(suggestion.templateName == "state-machine")
        // The invariant, not the round trip, is the law worth having.
        #expect(caveats.contains("THE INVARIANT IS THE ONE WORTH HAVING"))
        #expect(caveats.contains("MIND THE PRECONDITION"))
    }

    /// #767 — seen on SwiftFormatRuleStudio's `SwiftFormatConfig`, which was told about `currentPath`,
    /// separators and `navigateUp`. The labels matter: GRDB's `Database` spells three pairs `add`/`remove`.
    @Test("the advice names the subject's own functions, not a file browser's")
    func stateMachineAdviceNamesThePair() throws {
        let pairs = InverseMutatorPairing.candidates(in: [
            member("addOption", [parameter(nil, "String")], returns: nil, type: "SwiftFormatConfig"),
            member("removeOption", [parameter("named", "String")], returns: nil, type: "SwiftFormatConfig"),
        ])
        let pair = try #require(pairs.first)
        let suggestion = try #require(StateMachineTemplate.suggest(for: pair))
        let advice = suggestion.explainability.whyMightBeWrong
        for heading in ["THE ROUND TRIP", "THE INVARIANT", "MIND THE PRECONDITION"] {
            let caveat = try #require(advice.first { $0.hasPrefix(heading) })
            #expect(caveat.contains("`removeOption(named:)`"), "\(caveat)")
        }
        #expect(advice.contains { $0.contains("call `addOption(_:)`, then `removeOption(named:)`") })
        let text = advice.joined(separator: "\n").lowercased()
        for word in ["path", "separator", "root", "navigate", "folder"] {
            #expect(!text.contains(word), "a type with no path is told about a \(word)")
        }
    }

    @Test("selectAll/deselectAll is NOT an inverse pair — the law would be false")
    func absoluteSettersAreNotAnInversePair() {
        // The worst kind of false positive: the tool would propose a law that is WRONG.
        // `deselectAll ∘ selectAll == id` is not true — selectAll sets the selection to everything,
        // deselectAll clears it, and composing them gives the empty set, not the state you started
        // in. A reader who wrote that test would watch it fail for a reason that is not a bug.
        //
        // The gate: the forward move must take an argument — it has to say WHICH way it went, so the
        // backward has something specific to undo. An absolute setter names nothing, because it is
        // not a move at all.
        let pairs = InverseMutatorPairing.candidates(in: [
            member("selectAllFiles", [], returns: nil, type: "MacCloudViewModel"),
            member("deselectAllFiles", [], returns: nil, type: "MacCloudViewModel"),
        ])

        #expect(pairs.isEmpty)
    }

    @Test("a value-returning function is not a state-machine move")
    func nonVoidIsNotAMove() {
        let pairs = InverseMutatorPairing.candidates(in: [
            member("open", [parameter(nil, "URL")], returns: "Handle", type: "Store"),
            member("close", [], returns: "Bool", type: "Store"),
        ])
        #expect(pairs.isEmpty)
    }

    // MARK: - The involution, and the idempotence it must not be confused with

    /// `self -> Self`, named like a self-inverse: `x.transposed().transposed() == x`.
    @Test("an instance self -> Self named like an involution owes f(f(x)) == x")
    func instanceInvolution() throws {
        let transposed = member("transposed", [], returns: "Matrix", type: "Matrix")
        #expect(InvolutionTemplate.isInvolution(transposed))

        let suggestion = try #require(InvolutionTemplate.suggest(for: transposed))
        #expect(suggestion.templateName == "involution")
        // Name-required, so it always clears the visible tier — Likely (70), not Possible.
        #expect(suggestion.score.total == 70)
        #expect(suggestion.score.tier == .likely)
        let caveats = suggestion.explainability.whyMightBeWrong.joined(separator: "\n")
        // The one confusion that makes this template worth having.
        #expect(caveats.contains("self-inverse, NOT idempotent"))
    }

    /// Self-return: `func inverted() -> Self` — the literal `Self` return is
    /// canonicalized to the container, so an involution written against `Self`
    /// (the idiomatic spelling) surfaces just like `-> Matrix`.
    @Test("an instance self-form written `-> Self` is accepted as an involution")
    func instanceInvolutionWithSelfReturn() throws {
        let inverted = member("inverted", [], returns: "Self", type: "Matrix")
        #expect(InvolutionTemplate.isInvolution(inverted))
        let suggestion = try #require(InvolutionTemplate.suggest(for: inverted))
        #expect(suggestion.templateName == "involution")
    }

    /// The free / static form: `(T) -> T`, `func negate(_ x: Int) -> Int`.
    @Test("a free (T) -> T named like an involution is accepted")
    func freeFunctionInvolution() throws {
        let negate = member("negate", [parameter(nil, "Int")], returns: "Int", type: nil)
        #expect(InvolutionTemplate.isInvolution(negate))
        let suggestion = try #require(InvolutionTemplate.suggest(for: negate))
        #expect(suggestion.templateName == "involution")
    }

    /// The name is required. A `(T) -> T` with a name that is not an involution
    /// verb stays silent — the whole point, or it would flood on every
    /// endomorphism (the Daikon trap).
    @Test("the same shape without an involution name is NOT an involution")
    func shapeWithoutNameIsRejected() {
        let scaled = member("scaled", [], returns: "Matrix", type: "Matrix")
        #expect(InvolutionTemplate.isInvolution(scaled) == false)
        #expect(InvolutionTemplate.suggest(for: scaled) == nil)
    }

    /// An involution *name* on the wrong shape (return type ≠ operand type) is
    /// not an endomorphism, so no `f(f(x))` even type-checks.
    @Test("an involution name on a non-endomorphism shape is rejected")
    func involutionNameWrongShapeIsRejected() {
        let negated = member("negated", [parameter(nil, "Int")], returns: "String", type: nil)
        #expect(InvolutionTemplate.isInvolution(negated) == false)
        #expect(InvolutionTemplate.suggest(for: negated) == nil)
    }

    // MARK: - Docstring corroboration (+15, corroborate-only)

    /// A documented `self-inverse` on an already name+shape-matched involution
    /// raises Likely 70 -> Strong 85 (three-signal agreement).
    @Test("a docstring asserting self-inverse lifts an involution Likely 70 -> Strong 85")
    func docstringLiftsInvolutionToStrong() throws {
        let transposed = member(
            "transposed",
            [],
            returns: "Matrix",
            type: "Matrix",
            docComment: "Transposes the matrix. The operation is self-inverse."
        )
        let suggestion = try #require(InvolutionTemplate.suggest(for: transposed))
        #expect(suggestion.score.total == 85)
        #expect(suggestion.score.tier == .strong)
        let why = suggestion.explainability.whySuggested.joined(separator: "\n")
        #expect(why.contains("Docstring corroborates involution"))
    }

    /// Corroborate-only: prose never surfaces an involution the *name* didn't
    /// already gate (involution stays name-required).
    @Test("involution docstring on a non-involution name stays silent")
    func involutionDocstringNeedsTheName() {
        let scaled = member(
            "scaled",
            [],
            returns: "Matrix",
            type: "Matrix",
            docComment: "Scales the matrix. Self-inverse only for unit scale."
        )
        #expect(InvolutionTemplate.suggest(for: scaled) == nil)
    }
}
