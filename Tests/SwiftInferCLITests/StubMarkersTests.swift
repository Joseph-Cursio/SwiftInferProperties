import Foundation
@testable import SwiftInferCLI
import Testing

/// The function under test may print without ending its line, right before the stub prints a result.
@Suite("Verify — result markers start their own line")
struct StubMarkersTests {

    @Test("every marker that opens a result after the function has run gets a line of its own", arguments: [
        "VERIFY_DEFAULT_RESULT: PASS", "VERIFY_DEFAULT_RESULT: FAIL",
        "VERIFY_EDGE_RESULT: PASS", "VERIFY_EDGE_RESULT: FAIL",
        "VERIFY_DEFAULT_LAW_C1_BEGIN", "VERIFY_DEFAULT_LAW_C2_RESULT: FAIL",
        "VERIFY_NOT_EXERCISED: nothing was checked", "INTERACTION-VERIFY-OUTCOME: bothPass totalRuns=1 clean=1",
    ])
    func resultMarkers(marker: String) {
        #expect(StubMarkers.onOwnLines(#"print("\#(marker)")"#) == #"print("\n\#(marker)")"#)
    }

    /// A newline before one of these would become part of the value printed before it.
    @Test("a marker that follows a printed value is left alone", arguments: [
        "VERIFY_DEFAULT_TRIAL: 1", "VERIFY_DEFAULT_INPUT: 1", "VERIFY_DEFAULT_LAW_C1_OUTPUT: 1",
        "VERIFY_DEFAULT_SHRUNK: 1",
    ])
    func valueMarkers(marker: String) {
        let statement = #"print("\#(marker)")"#
        #expect(StubMarkers.onOwnLines(statement) == statement)
    }

    @Test("a marker that already starts a line isn't given another")
    func isIdempotent() {
        let once = StubMarkers.onOwnLines(#"print("VERIFY_DEFAULT_RESULT: PASS")"#)
        #expect(StubMarkers.onOwnLines(once) == once)
    }

    /// The writer that builds one package per law. `SharedVerifierPackageTests` has the survey's.
    @Test("stubs are written to disk that way")
    func writtenStubs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StubMarkers-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let stub = #"print("VERIFY_DEFAULT_RESULT: PASS")"#
        let single = try VerifierWorkdir.synthesize(VerifierWorkdir.Inputs(
            workdir: root.appendingPathComponent("single"), userPackage: nil, stubSource: stub
        ))
        #expect(try String(contentsOf: single, encoding: .utf8).contains(#""\nVERIFY_DEFAULT_RESULT"#))
    }

    /// Every composer that shrinks. The hard-coded emitters' own suites make the same check.
    @Test("a shrink phase marks where it starts, and its result starts a line", arguments: [
        ("idempotence", ["f"]), ("involution", ["f"]), ("binary-idempotence", ["f"]),
        ("commutativity", ["f"]), ("associativity", ["f"]), ("monotonicity", ["f"]),
        ("round-trip", ["f", "g"]), ("differential-equivalence", ["f", "g"]),
    ])
    func strategistShrinkPhases(template: String, functionCalls: [String]) throws {
        let source = try StrategistDispatchEmitter.emit(StrategistDispatchEmitter.Inputs(
            carrier: "Int", typeShape: nil, template: template, functionCalls: functionCalls,
            seedHex: RoundTripStubEmitter.SeedHex(stateA: 1, stateB: 2, stateC: 3, stateD: 4),
            trialBudget: .small, extraImports: []
        ))
        #expect(Self.shrinkPhaseIsMarked(source))
    }

    /// `VERIFY_SHRINK_BEGIN` ends the last value printed, and the function may leave a line open
    /// before the result.
    static func shrinkPhaseIsMarked(_ source: String) -> Bool {
        source.contains(#"print("VERIFY_SHRINK_BEGIN")"#) && source.contains(#"print("\nVERIFY_DEFAULT_SHRUNK:"#)
            && !source.contains(#"print("VERIFY_DEFAULT_SHRUNK:"#)
    }
}
