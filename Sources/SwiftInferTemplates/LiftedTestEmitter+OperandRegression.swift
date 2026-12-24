public extension LiftedTestEmitter {

    /// The two values an operand law was refuted on, as Swift source.
    struct OperandCounterexample: Sendable, Equatable {
        public let value: String
        public let operand: String

        public init(value: String, operand: String) {
            self.value = value
            self.operand = operand
        }

        /// What the regression file's hash is taken over. Both values: two refutations that share a
        /// receiver are two tests.
        public var hashSource: String { "\(value) | operand: \(operand)" }
    }

    /// Regression-stub for idempotence in the operand, the law `verify` checks on
    /// `a.merge(with: b)`: `a.merge(with: b).merge(with: b) == a.merge(with: b)`.
    ///
    /// `idempotentRegression` cannot state it. Its law has one value, and `Bag.merge(value)` is a
    /// curried method rather than a call.
    ///
    /// - Parameter operandCall: the call on the receiver, naming the second value `operand`:
    ///   `merge(with: operand)`.
    static func operandIdempotentRegression(
        funcName: String,
        operandCall: String,
        typeName: String,
        counterexample: OperandCounterexample
    ) -> String {
        let testFunctionName = "\(funcName)_isOperandIdempotent_regression_"
            + regressionFileHash(for: counterexample.hashSource)
        return """

        @Test func \(identifierSafe(testFunctionName))() {
            let value: \(typeName) = \(literal(counterexample.value, ofType: typeName))
            let operand: \(typeName) = \(literal(counterexample.operand, ofType: typeName))
            #expect(value.\(operandCall).\(operandCall) == value.\(operandCall))
        }
        """
    }
}
