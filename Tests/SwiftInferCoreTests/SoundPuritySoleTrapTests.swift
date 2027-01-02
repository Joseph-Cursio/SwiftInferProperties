import SwiftEffectInference
@testable import SwiftInferCore
import SwiftParser
import SwiftSyntax
import Testing

/// `SoundPurity.soleTrap(of:)` — the trap that is the ONLY refuter, which the impure-subject veto
/// reads to stop withholding `input-totality` from a parser that merely asserts.
///
/// Each `nil` arm is a refuter the single SEI witness could otherwise hide behind a trap; the
/// controls state that the refuter really fires, so a `nil` cannot come from nothing refuting.
@Suite("SoundPurity — a trap that is the only refuter")
struct SoundPuritySoleTrapTests {

    /// The first function declared anywhere in `source`, nested in a type or not.
    private func firstFunction(in source: String) -> FunctionDeclSyntax? {
        Parser.parse(source: source)
            .tokens(viewMode: .sourceAccurate)
            .lazy
            .compactMap { $0.parent?.as(FunctionDeclSyntax.self) }
            .first
    }

    @Test("an assert alone is the sole trap")
    func assertIsTheSoleTrap() throws {
        let function = try #require(firstFunction(in: "func f(_ s: String) -> Int { assert(!s.isEmpty); return 0 }"))
        #expect(SoundPurity.unconfigured.verdict(for: function) == .refuted, "control: the trap refutes")
        #expect(SoundPurity.unconfigured.soleTrap(of: function) == .trap("assert"))
    }

    @Test("a pure function has no sole trap")
    func pureFunctionHasNone() throws {
        let function = try #require(firstFunction(in: "func f(_ s: String) -> Int { s.count }"))
        #expect(SoundPurity.unconfigured.soleTrap(of: function) == nil)
    }

    @Test("a side effect beside the trap is the witness, so there is no sole trap")
    func sideEffectWins() throws {
        let source = "func f(_ s: String) -> Int { assert(true); print(s); return 0 }"
        let function = try #require(firstFunction(in: source))
        #expect(SoundPurity.unconfigured.soleTrap(of: function) == nil)
    }

    /// SEI checks defaults after the body, so the trap would be reported first.
    @Test("any parameter default withholds the answer")
    func defaultArgumentWithholds() throws {
        let source = "func f(_ s: String, n: Int = 1) -> Int { assert(n > 0); return 0 }"
        let function = try #require(firstFunction(in: source))
        #expect(SoundPurity.unconfigured.soleTrap(of: function) == nil)
    }

    /// `ReducerPurityAnalyzer` names no witness, so it must say `.pure` on its own.
    @Test("a hidden static write withholds the answer")
    func reducerRefuterWithholds() throws {
        let function = try #require(firstFunction(in: """
        struct Counter {
            static var calls = 0
            func f(_ s: String) -> Int { Self.calls += 1; assert(true); return 0 }
        }
        """))
        #expect(ReducerPurityAnalyzer.analyze(function) != .pure, "control: the reducer analyzer refutes")
        #expect(SoundPurity.unconfigured.soleTrap(of: function) == nil)
    }

    // MARK: - A throwing function's clauses are asked exactly

    @Test("a throwing function's trap is found past a default that refutes nothing, and a `try`")
    func throwingTrapIsFoundPastAHarmlessDefault() throws {
        let source = "func f(_ s: String, n: Int = 1) throws -> Int { assert(n > 0); return try g(s) }"
        let function = try #require(firstFunction(in: source))
        #expect(SoundPurity.unconfigured.soleTrap(of: function) == .trap("assert"))
    }

    @Test("a throwing function's trap is withheld beside a default that reads the clock")
    func throwingTrapBesideARefutingDefault() throws {
        let source = "func f(_ s: String, now: Date = Date()) throws -> Int { assert(true); return try g(s) }"
        let function = try #require(firstFunction(in: source))
        #expect(SoundPurity.unconfigured.soleTrap(of: function) == nil)
    }

    /// It doesn't depend on the input, so it is not the crash `input-totality` looks for.
    @Test("a trap in a default argument is no sole trap, able to throw or not", arguments: ["", "throws"])
    func trapInADefaultArgument(effects: String) throws {
        let source = #"func f(_ s: String, n: Int = Int("3")!) \#(effects) -> Int { s.count + n }"#
        let function = try #require(firstFunction(in: source))
        #expect(SoundPurity.unconfigured.verdict(for: function) == .refuted, "control: the default refutes")
        #expect(SoundPurity.unconfigured.soleTrap(of: function) == nil)
    }

    /// The reducer question is the one the verdict asked: no TCA in the package, so `Effect` is its own type.
    @Test("a throwing function's trap is found beside the package's own `Effect`")
    func throwingTrapBesideAnOwnEffectType() throws {
        let source = "func f(_ s: String) throws -> Int { let e: Effect = .pure; assert(e == .pure); return 0 }"
        let function = try #require(firstFunction(in: source))
        let withoutTCA = SoundPurity(constructionFacts: .empty, tcaNamesAreTCAs: false)
        #expect(withoutTCA.soleTrap(of: function) == .trap("assert"))
        #expect(SoundPurity.unconfigured.soleTrap(of: function) == nil, "control: TCA's `Effect` refutes")
    }

    // MARK: - A propagated `try` that is the only refuter

    @Test("a `try` that can't be followed is the only refuter of a throwing codec")
    func propagatedTryIsTheOnlyRefuter() throws {
        let source = "func encode(to e: any Encoder) throws { try e.singleValueContainer().encode(1) }"
        let function = try #require(firstFunction(in: source))
        #expect(SoundPurity.unconfigured.verdict(for: function) == .refuted, "control: the `try` refutes")
        #expect(SoundPurity.unconfigured.refutedOnlyByPropagatedTry(function))
    }

    @Test(
        "a `try` beside any other refuter is not the only one",
        arguments: [
            "func f(_ s: String) throws -> Int { print(s); return try g(s) }",
            "func f(_ s: String) throws -> Int { assert(true); return try g(s) }",
            "func f(_ s: String, now: Date = Date()) throws -> Int { try g(s) }",
            "func f(_ p: Process) throws -> Int { try p.run(); return 0 }",
            "func f(_ s: String) async throws -> Int { try g(s) }",
            "func f(_ s: String) throws -> Int { guard !s.isEmpty else { throw E.empty }; return 0 }",
        ]
    )
    func anotherRefuterWins(source: String) throws {
        let function = try #require(firstFunction(in: source))
        #expect(!SoundPurity.unconfigured.refutedOnlyByPropagatedTry(function))
    }
}
