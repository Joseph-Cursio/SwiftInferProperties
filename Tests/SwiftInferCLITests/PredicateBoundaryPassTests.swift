import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// The boundary pass of a `predicate` law with several inputs (#752).
///
/// It used to draw ordinary values again and report them as clean boundary trials.
/// `VerifyPipelinePredicateTests` builds and runs the same pass.
@Suite("Predicate totality — the boundary pass of a law with several inputs")
struct PredicateBoundaryPassTests {

    /// Each argument, the receiver included, draws from its own boundary set. `Bool` has none, so
    /// it keeps its ordinary generator.
    @Test("the boundary pass draws every argument from its own boundary set")
    func boundaryPassDrawsBoundaryValues() throws {
        let (ordinary, boundary) = try passes(types: ["Int", "Bool"], receiver: "UInt8")
        #expect(!ordinary.contains("Gen<Int?>.element(of:"), "got:\n\(ordinary)")
        #expect(boundary.contains("Gen<UInt8?>.element(of: [UInt8.max"), "got:\n\(boundary)")
        #expect(boundary.contains("Gen<Int?>.element(of: [Int.min"), "got:\n\(boundary)")
        #expect(boundary.contains("let generator2: Generator<Bool, some SendableSequenceType>"))
        #expect(boundary.contains("_ = subject(candidate0, candidate1, candidate2)"))
        #expect(boundary.contains(#"print("VERIFY_EDGE_TRIALS: \(trials)")"#))
    }

    /// Written out at every field of a large nested struct, the generator took the compiler past
    /// its type-checking limit, and the first pass's verdict was lost with the build.
    @Test("a boundary generator used by several arguments is written once and named")
    func boundaryGeneratorIsWrittenOnce() throws {
        let (_, boundary) = try passes(types: ["Int", "Int"])
        #expect(boundary.components(separatedBy: "Gen<Int?>.element(of:").count == 2, "got:\n\(boundary)")
        #expect(boundary.components(separatedBy: "__boundaryInt").count == 4)
    }

    @Test("with no boundary set for any argument, the output says no boundary pass ran")
    func noBoundarySetsMeansNoBoundaryPass() throws {
        let (_, boundary) = try passes(types: ["Bool", "Double"])
        #expect(boundary.contains("VERIFY_EDGE_TRIALS: 0"), "got:\n\(boundary)")
        #expect(!boundary.contains("subject("))
    }

    /// The whole stub, split where the second pass starts.
    private func passes(types: [String], receiver: String? = nil) throws -> (ordinary: String, boundary: String) {
        let source = try StrategistDispatchEmitter.emit(.init(
            carrier: types[0],
            typeShape: nil,
            template: TemplateName.predicate.rawValue,
            functionCalls: ["subject"],
            seedHex: .init(stateA: 1, stateB: 2, stateC: 3, stateD: 4),
            trialBudget: .small,
            parameterCount: types.count,
            parameterTypeNames: types,
            receiverTypeName: receiver
        ))
        let split = try #require(source.range(of: "// --- Pass 2"))
        return (String(source[..<split.lowerBound]), String(source[split.lowerBound...]))
    }
}
