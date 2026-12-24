public extension LiftedTestEmitter {

    /// How a regression test calls the function its law is about.
    ///
    /// The name alone does not say. `Bag.normalized` calls a static function, but for a method it is
    /// the curried `(Bag) -> () -> Bag`, so `Bag.normalized(value)` is a function and not a `Bag`.
    enum LawCall: Sendable, Equatable {
        /// `reference(a, label: b)`, for a free or static function.
        case function(String, labels: [String?] = [])
        /// `a.name(label: b)`: the law's first value is the receiver.
        case method(String, labels: [String?] = [])
        /// `a.name`.
        case property(String)
        /// `a.name()`, which changes `a`. It is a statement, so only idempotence can be stated with it.
        case mutatingMethod(String)

        /// The call on `arguments`, the receiver first when there is one. An argument with no label
        /// recorded is passed without one.
        func applied(to arguments: String...) -> String {
            switch self {
            case let .function(reference, labels):
                return "\(reference)(\(Self.list(arguments[...], labels: labels)))"

            case let .method(name, labels):
                return "\(arguments[0]).\(name)(\(Self.list(arguments.dropFirst(), labels: labels)))"

            case let .property(name):
                return "\(arguments[0]).\(name)"

            case let .mutatingMethod(name):
                return "\(arguments[0]).\(name)()"
            }
        }

        private static func list(_ arguments: ArraySlice<String>, labels: [String?]) -> String {
            let labelled = arguments.enumerated().map { index, argument in
                guard labels.indices.contains(index), let label = labels[index] else { return argument }
                return "\(label): \(argument)"
            }
            return labelled.joined(separator: ", ")
        }
    }

    /// Regression-stub for idempotence of a method that changes its receiver, as `verify` checks it:
    /// a second `value.sort()` changes nothing.
    internal static func mutatingIdempotentRegression(
        funcName: String, call: LawCall, typeName: String, inputSource: String
    ) -> String {
        let testFunctionName = "\(funcName)_isIdempotent_regression_" + regressionFileHash(for: inputSource)
        return """

        @Test func \(identifierSafe(testFunctionName))() {
            var once: \(typeName) = \(literal(inputSource, ofType: typeName))
            \(call.applied(to: "once"))
            var twice = once
            \(call.applied(to: "twice"))
            #expect(twice == once)
        }
        """
    }
}
