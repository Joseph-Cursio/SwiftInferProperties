import SwiftInferCore
import SwiftInferTemplates

/// What `emitRegressionTest` banks for a law with a second value, `a.merge(b).merge(b) == a.merge(b)`.
extension SwiftInferCommand.Verify {

    /// `ConvertCounterexampleEngine`'s arguments for a refuted operand law, both values included.
    static func operandRegressionArgs(
        entry: SemanticIndexEntry,
        callee: String,
        detail: DefaultFailDetail,
        allShapes: [String: IndexedTypeShape]
    ) throws -> ConvertCounterexampleEngine.Args {
        guard let printed = detail.operandValues else { throw RegressionDecline.valuesNotPrinted }
        let carrier = generatorCarrier(for: entry, allShapes: allShapes)
        let writer = regressionWriter(entry: entry, carrier: carrier, allShapes: allShapes)
        func source(_ value: String) throws -> String {
            guard let expression = writer.expression(for: value, ofType: carrier) else {
                throw RegressionDecline.notWritable(value)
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
