import PropertyLawCore
import SwiftInferCore

extension SwiftInferCommand.Scaffold {

    /// The types `scaffold-kit-suites` writes tests for, as far as a test can name them: those with a
    /// conformance that the kit checks. For any other, nobody was asked for a `gen()` (#888).
    static func typesNeedingGenerators(_ pipeline: SwiftInferCommand.Discover.PipelineResult) -> Set<String> {
        let findings = ProtocolCoverageAudit.audit(
            inheritedTypesByName: pipeline.inheritedTypesByName, kitEvidence: KitEvidenceLog()
        )
        return Set(findings.map(\.typeName).filter { pipeline.visibleToTestableImportByName[$0] != false })
    }

    /// A whole `gen()` for a type that only the tests show how to build, or `nil` when they don't.
    ///
    /// `ScaffoldEmitter.stub` returns `nil` for such a type too, as its stub would have no gap to fill.
    /// But the type's own declaration gives no generator, so `scaffold-kit-suites` still asks for one.
    static func completeStub(
        for shape: TypeShape,
        resolve: DerivationStrategist.CustomTypeResolver,
        mock: MockGenerator?
    ) -> String? {
        let strategy = DerivationStrategist.strategy(for: shape, resolve: resolve)
        let body: String
        if case .todo = strategy {
            guard let evidence = mock.flatMap(evidenceGenerator(for:)) else { return nil }
            body = evidence
        } else {
            body = GeneratorExpressionEmitter.expression(typeName: shape.name, strategy: strategy)
        }
        let placed = ExpressionLayout.indentingContinuationLines(of: body, by: 8)
        return """
        extension \(shape.name) {
            // Scaffolded from the values that your tests build it with. Check that they are the ones it allows.
            static func gen() -> Generator<\(shape.name), some SendableSequenceType> {
                \(placed)
            }
        }
        """
    }
}
