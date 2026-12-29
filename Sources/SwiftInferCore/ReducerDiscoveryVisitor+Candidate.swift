import SwiftEffectInference
import SwiftSyntax

extension ReducerDiscoveryVisitor {

    /// `.mobius` for an effect-bearing `Next<S, E>` return; `.elmStyle`
    /// for a free `(S, A) -> S`; `.generic` otherwise.
    func classifyCanonicalCarrier(
        shape: ReducerSignatureShape,
        returnType: String,
        stateType: String
    ) -> ReducerCarrierKind {
        if shape == .stateActionReturnsStateAndEffect,
            ReducerDiscoverer.looksLikeMobiusNext(returnType, expectedFirst: stateType) {
            return .mobius
        }
        if typeStack.last == nil, shape == .stateActionReturnsState {
            return .elmStyle
        }
        return .generic
    }

    /// Build a `ReducerCandidate`, qualifying nested State/Action names to
    /// `<Enclosing>.Name` (cycle-108 Blocker A). Shared by all match paths.
    func makeCandidate(
        node: FunctionDeclSyntax,
        stateType: String,
        actionType: String,
        shape: ReducerSignatureShape,
        carrierKind: ReducerCarrierKind
    ) -> ReducerCandidate {
        let position = node.funcKeyword.positionAfterSkippingLeadingTrivia
        let location = converter.location(for: position)
        let enclosingTypeName = typeStack.last
        let purity = ReducerPurityAnalyzer.analyze(node)
        let nested = nestedTypeNamesStack.last ?? []
        let parameters = ReducerDiscoverer.callParameters(of: node)
        let labels = parameters.map(node.callLabels) ?? []
        return ReducerCandidate(
            location: "\(file):\(location.line)",
            enclosingTypeName: enclosingTypeName,
            functionName: node.name.text,
            signatureShape: shape,
            stateTypeName: ReducerDiscoverer.qualifyIfNested(stateType, enclosing: enclosingTypeName, nested: nested),
            actionTypeName: ReducerDiscoverer.qualifyIfNested(actionType, enclosing: enclosingTypeName, nested: nested),
            carrierKind: carrierKind,
            purity: purity,
            isAsync: node.signature.effectSpecifiers?.asyncSpecifier != nil,
            // Third EffectAnnotationParser use (after FunctionSummary and
            // ViewModelAction) — the claim under which the pipeline admits
            // an async candidate instead of rejecting `.asyncReducer`.
            isClockDeterministic: EffectAnnotationParser.isClockDeterministic(declaration: node),
            isPublicWithoutInstance: node.isDeclaredPublic && node.isCalledWithoutInstance,
            defaultedArguments: parameters?.rest.compactMap { DefaultArgument($0, in: enclosingTypes) } ?? [],
            leadingLabels: labels == ["_", "_"] ? [] : labels,
            isInstanceMethod: !node.isCalledWithoutInstance,
            mayBePassedOver: node.mayBePassedOver
        )
    }
}
