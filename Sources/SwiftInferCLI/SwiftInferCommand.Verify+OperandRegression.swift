import SwiftInferCore
import SwiftInferTemplates

/// What `emitRegressionTest` banks for a law with a second value, `a.merge(b).merge(b) == a.merge(b)`.
extension SwiftInferCommand.Verify {

    /// Why an operand-law refutation is not banked.
    enum OperandRegressionDecline: Error, Equatable {
        case valuesNotPrinted
        case notWritable(String)

        var reason: String {
            switch self {
            case .valuesNotPrinted:
                return "the verifier did not print its two values as source."

            case let .notWritable(value):
                return "its counterexample cannot be written as Swift source: "
                    + VerifyResultRenderer.displayValue(value)
            }
        }
    }

    /// `ConvertCounterexampleEngine`'s arguments for a refuted operand law, both values included.
    static func operandRegressionArgs(
        entry: SemanticIndexEntry,
        callee: String,
        detail: DefaultFailDetail,
        allShapes: [String: IndexedTypeShape]
    ) throws -> ConvertCounterexampleEngine.Args {
        guard let printed = detail.operandValues else { throw OperandRegressionDecline.valuesNotPrinted }
        let carrier = generatorCarrier(for: entry, allShapes: allShapes)
        var shapes = allShapes
        // An index from before `typeShapes` carries only the entry's own shape.
        if shapes[carrier] == nil { shapes[carrier] = entry.typeShape }
        let writer = CounterexampleSource(shapes: shapes)
        func source(_ value: String) throws -> String {
            guard let expression = writer.expression(for: value, ofType: carrier) else {
                throw OperandRegressionDecline.notWritable(value)
            }
            return expression
        }
        let labels = argumentLabels(from: entry.primaryFunctionName).map { "\($0):" }.joined()
        return ConvertCounterexampleEngine.Args(
            template: entry.templateName,
            callee: "\(callee)(\(labels))",
            type: carrier,
            counterexample: try source(printed.value),
            operand: try source(printed.operand)
        )
    }

    /// The type a stub generates and its law quantifies over.
    ///
    /// V1.149 — the generator carrier is `carrierTypeName` (param `T`), distinct from `typeName`
    /// (the call-site owner `resolveFunctionCalls` uses); `?? typeName` keeps pre-v1.149 entries
    /// bit-identical. The `selfType:` overload rebinds a bare `Self` carrier to the owning type;
    /// `Self.Index` / `Self.Element` keep their curated bindings.
    static func generatorCarrier(
        for entry: SemanticIndexEntry,
        allShapes: [String: IndexedTypeShape]
    ) -> String {
        let boundCarrier = GenericBindingResolver.bound(
            roundTripDomainCarrier(entry: entry)
                ?? monotonicityReceiverCarrier(entry: entry)
                ?? entry.carrierTypeName ?? entry.typeName ?? "(none)",
            selfType: entry.typeName
        )
        // Homomorphism quantifies over arrays `[T]`; its composer draws arrays by
        // wrapping an ELEMENT generator, so the generator carrier is the element
        // type — strip the array brackets (`[Int]` → `Int`).
        let elementCarrier = entry.templateName == "homomorphism"
            ? arrayElementType(of: boundCarrier)
            : boundCarrier
        return qualifyingNestedCarrier(elementCarrier, in: allShapes)
    }
}
