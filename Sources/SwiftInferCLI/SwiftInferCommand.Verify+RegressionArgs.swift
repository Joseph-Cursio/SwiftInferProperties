import SwiftInferCore
import SwiftInferTemplates

/// What `emitRegressionTest` banks: the law `verify` checked, over the values it failed on.
extension SwiftInferCommand.Verify {

    /// Why a refutation is not banked.
    enum RegressionDecline: Error, Equatable {
        case valuesNotPrinted
        case notWritable(String)
        case receiverNotPrinted

        var reason: String {
            switch self {
            case .valuesNotPrinted:
                return "the verifier did not print its two values as source."

            case let .notWritable(value):
                return "its counterexample cannot be written as Swift source: "
                    + VerifyResultRenderer.displayValue(value)

            case .receiverNotPrinted:
                return "the law was checked on indices of a collection the report does not show."
            }
        }
    }

    static func regressionArgs(
        entry: SemanticIndexEntry,
        calls: ResolvedCalls,
        detail: DefaultFailDetail,
        allShapes: [String: IndexedTypeShape]
    ) throws -> ConvertCounterexampleEngine.Args {
        // The question the emitter and the report ask, so the banked law is the one that was checked.
        if operandCallDescription(entry) != nil {
            return try operandRegressionArgs(
                entry: entry, callee: calls.rendererForwardName, detail: detail, allShapes: allShapes
            )
        }
        let carrier = regressionCarrier(for: entry, allShapes: allShapes)
        let isRoundTrip = entry.templateName == TemplateName.roundTrip.rawValue
        return ConvertCounterexampleEngine.Args(
            template: entry.templateName,
            callee: calls.rendererForwardName,
            type: carrier,
            counterexample: try regressionValue(entry: entry, carrier: carrier, detail: detail, allShapes: allShapes),
            // Each half of a round trip already arrives as something that can be applied.
            call: isRoundTrip ? nil : try lawCall(entry: entry, carrier: carrier, reference: calls.rendererForwardName),
            reverseCallee: isRoundTrip ? calls.rendererInverseName : nil
        )
    }

    /// The type the law QUANTIFIES OVER, which is what the stub generated and need not be the type
    /// that declares the function. Binding `value` to the declaring type wrote tests that could not
    /// compile (#249).
    private static func regressionCarrier(
        for entry: SemanticIndexEntry, allShapes: [String: IndexedTypeShape]
    ) -> String {
        let owner = GenericBindingResolver.bound(entry.typeName ?? "(none)")
        // `dispatch`'s Route 1, whose stubs generate the declaring type.
        let isHardcoded = v146HardcodedCarriers.contains(owner)
            && TemplateName.v146Hardcoded.rawValues.contains(entry.templateName)
        return isHardcoded ? owner : generatorCarrier(for: rebound(entry, toCarrier: owner), allShapes: allShapes)
    }

    /// The counterexample as Swift source, a pair or a triple as a tuple.
    private static func regressionValue(
        entry: SemanticIndexEntry,
        carrier: String,
        detail: DefaultFailDetail,
        allShapes: [String: IndexedTypeShape]
    ) throws -> String {
        // Prefer the minimal (shrunk) counterexample; fall back to the first
        // failing input when the carrier wasn't shrinkable.
        let printed = detail.shrink?.minimal ?? detail.inputSource ?? detail.input
        let arity: Int
        switch entry.templateName {
        case TemplateName.commutativity.rawValue, TemplateName.monotonicity.rawValue: arity = 2
        case TemplateName.associativity.rawValue: arity = 3
        default: arity = 1
        }
        let type = arity == 1 ? carrier : "(\(Array(repeating: carrier, count: arity).joined(separator: ", ")))"
        if let source = regressionWriter(entry: entry, carrier: carrier, allShapes: allShapes)
            .expression(for: printed, ofType: type) { return source }
        // A string shown without its quotes. `LiftedTestEmitter.literal` adds them.
        if type == "String", detail.inputSource == nil { return printed }
        throw RegressionDecline.notWritable(printed)
    }

    static func regressionWriter(
        entry: SemanticIndexEntry, carrier: String, allShapes: [String: IndexedTypeShape]
    ) -> CounterexampleSource {
        var shapes = allShapes
        // An index from before `typeShapes` carries only the entry's own shape.
        if shapes[carrier] == nil { shapes[carrier] = entry.typeShape }
        return CounterexampleSource(shapes: shapes)
    }

    /// The call each composer writes for `entry`. Its conditions are theirs, in their order.
    private static func lawCall(
        entry: SemanticIndexEntry, carrier: String, reference: String
    ) throws -> LiftedTestEmitter.LawCall {
        let bareName = RoundTripPairResolver.stripParameterLabels(entry.primaryFunctionName)
        let name = bareName.split(separator: ".").last.map(String.init) ?? bareName
        let labels = argumentLabels(from: entry.primaryFunctionName).map { $0 == "_" ? nil : $0 }
        // An operator's labels are its parameters' names, not part of a call.
        let function = LiftedTestEmitter.LawCall.function(
            reference, labels: CallExpressionShape.isOperatorName(bareName) ? [] : labels
        )
        let isMethod = entry.isInstanceMethod && !entry.isMutatingMethod
        switch entry.templateName {
        case TemplateName.idempotence.rawValue:
            // `composeIdempotencePass`.
            if entry.isInstanceMethod && entry.isMutatingMethod && entry.isNullary
                || StrategistDispatchEmitter.mutatingInstanceCarriers.contains(carrier) {
                return .mutatingMethod(name)
            }
            guard isMethod, entry.isNullary, entry.returnsSelfType else { return function }
            return entry.isComputedProperty ? .property(name) : .method(name)

        case TemplateName.commutativity.rawValue, TemplateName.associativity.rawValue:
            // `receiverCallExpression`.
            return isMethod ? .method(name, labels: labels) : function

        case TemplateName.monotonicity.rawValue:
            // `composeInstanceMethodMonotonicityPass` draws a collection and prints two of its indices.
            if StrategistDispatchEmitter.isMonotonicityInstanceCarrier(carrier) {
                throw RegressionDecline.receiverNotPrinted
            }
            return function

        default:
            return function
        }
    }
}
