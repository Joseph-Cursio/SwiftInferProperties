import ArgumentParser
import Foundation
import SwiftInferTemplates

extension ConvertCounterexampleEngine.Args {

    var operandCounterexample: LiftedTestEmitter.OperandCounterexample? {
        operand.map { .init(value: counterexample, operand: $0) }
    }

    /// `callee` for a file or test name. With an operand it may carry its label
    /// (`Bag.merge(with:)`), which the call needs and a name cannot hold. A round trip's first
    /// function can too, and keeps it without the colon: `Crate.pack(old:)` isn't `Crate.pack`.
    var calleeName: String {
        operand == nil
            ? callee.replacingOccurrences(of: ":", with: "")
            : RoundTripPairResolver.stripParameterLabels(callee)
    }
}

extension ConvertCounterexampleEngine {

    /// `f(f(value)) == f(value)`, or with an operand `value.f(operand).f(operand) == value.f(operand)`.
    static func renderIdempotence(_ args: Args) throws -> String {
        guard let values = args.operandCounterexample else {
            return LiftedTestEmitter.idempotentRegression(
                funcName: args.callee, typeName: args.type, inputSource: args.counterexample, call: args.call
            )
        }
        return LiftedTestEmitter.operandIdempotentRegression(
            funcName: args.calleeName,
            operandCall: try operandCall(callee: args.callee),
            typeName: args.type,
            counterexample: values
        )
    }

    /// `merge(with: operand)` for `Bag.merge(with:)`, and `merge(operand)` for `merge(_:)` or a bare
    /// `merge`.
    static func operandCall(callee: String) throws -> String {
        let labels = SwiftInferCommand.Verify.argumentLabels(from: callee)
        guard labels.count < 2 else {
            throw ValidationError("--operand needs a --callee with one parameter; '\(callee)' has \(labels.count)")
        }
        let name = RoundTripPairResolver.stripParameterLabels(callee)
        let method = name.split(separator: ".").last.map(String.init) ?? name
        let label = labels.first.flatMap { $0 == "_" ? nil : "\($0): " } ?? ""
        return "\(method)(\(label)operand)"
    }
}
