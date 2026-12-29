import SwiftInferCore

/// Finds the scanned function that a call in a test means.
public struct ScannedCallees: Sendable {

    /// What the scan knows about types.
    public struct Types: Sendable {
        let fullName: @Sendable (_ typeText: String, _ function: FunctionSummary?) -> String
        let isDeclared: @Sendable (_ name: String) -> Bool
        let inherits: @Sendable (_ name: String, _ other: String) -> Bool

        /// - Parameters:
        ///   - fullName: of a type as written in a signature, or in a test when there is no function.
        ///   - isDeclared: whether the scan read the declaration of a type, by its full name.
        ///   - inherits: whether one type is a subclass of the other or conforms to it.
        public init(
            fullName: @escaping @Sendable (_ typeText: String, _ function: FunctionSummary?) -> String = { text, _ in
                text
            },
            isDeclared: @escaping @Sendable (_ name: String) -> Bool = { _ in false },
            inherits: @escaping @Sendable (_ name: String, _ other: String) -> Bool = { _, _ in false }
        ) {
            self.fullName = fullName
            self.isDeclared = isDeclared
            self.inherits = inherits
        }
    }

    private let functions: [String: [FunctionSummary]]
    private let modules: Set<String>
    private let types: Types

    /// - Parameter modules: the names of the scanned modules, which a test may write in front of a call.
    public init(
        _ summaries: [FunctionSummary] = [],
        modules: Set<String> = [],
        types: Types = Types()
    ) {
        functions = Dictionary(grouping: summaries, by: \.name)
        self.modules = modules
        self.types = types
    }

    /// The one function that `call` can mean, or `nil` when none fits, or several do. A guess would state a
    /// law about a function that the test says nothing about.
    ///
    /// Parameters with a default value that the call leaves out are left out of the result too.
    ///
    /// - Parameters:
    ///   - operandType: the type the test gives the first value of the call, if it says one.
    ///   - receiverType: the type the test gives the value that the call is made on, if it says one.
    func function(
        named name: String, called call: WrittenCall?, operandType: String?, receiverType: String? = nil
    ) -> FunctionSummary? {
        let candidates = candidates(
            named: name, called: call, operandType: operandType, receiverType: receiverType
        )
        return candidates.count == 1 ? candidates.first : nil
    }

    /// The functions that `call` can mean, as far as the types that the test states tell. More than one if it
    /// can't be decided.
    func candidates(
        named name: String, called call: WrittenCall?, operandType: String?, receiverType: String?
    ) -> [FunctionSummary] {
        guard let call else { return [] }
        if case .value = call.base, receiverType == nil, operandType == nil, Self.standardMethods.contains(name) {
            return []
        }
        let named = (functions[name] ?? []).filter { !$0.isMutating && !$0.isComputedProperty }
        let whole = named.filter { Self.labels(of: $0) == call.labels }
        let shortened = named.compactMap { Self.leavingOutDefaults(of: $0, asIn: call) }
        for match in Match.allCases {
            for candidates in [whole, shortened] {
                let fitting = candidates.filter { function in
                    fits(function, call.base)
                        && takes(function, call, operandType: operandType, receiverType: receiverType, match)
                }
                guard !fitting.isEmpty else { continue }
                // Both branches of an `#if` declare the same function.
                return fitting.reduce(into: []) { different, function in
                    if !different.contains(where: { Self.declaresTheSame($0, function) }) { different.append(function) }
                }
            }
        }
        return []
    }

    /// Methods that values of standard types have too. When nothing says what `x` is, `x.overlaps(y)` is as
    /// likely to be about two ranges as about the one type in the sources that has an `overlaps`.
    private static let standardMethods: Set<String> = [
        "overlaps", "isDisjoint", "starts", "elementsEqual", "lexicographicallyPrecedes", "contains", "distance",
        "union", "intersection", "symmetricDifference", "subtracting", "isSubset", "isSuperset", "isStrictSubset",
        "isStrictSuperset", "hasPrefix", "hasSuffix", "commonPrefix", "compare", "isEqual", "isEquivalent",
        "lowercased", "uppercased", "capitalized", "trimmingCharacters", "reversed", "sorted", "shuffled", "merging",
        "advanced", "adding", "multiplied", "dividing", "appending", "standardized", "rounded",
        "negated", "clamped", "relative", "timeIntervalSince",
    ]

    /// How far a type that the test states may be from the function's, the closest first.
    private enum Match: CaseIterable {
        case exact
        /// For an argument only: a value of a subclass, or a name that the scan can't read.
        case notRuledOut
    }

    /// `call` without the name of a module in front. `utils.blend(x, y)` looks like a call on a value, as the
    /// name starts with a small letter.
    func withoutModule(_ call: WrittenCall) -> WrittenCall {
        let written: String
        switch call.base {
        case .type(let text), .value(let text): written = text
        case .nothing, .unclear: return call
        }
        let parts = written.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        guard modules.contains(parts[0]), !types.isDeclared(parts[0]),
              parts.dropFirst().allSatisfy({ $0.first?.isUppercase == true }) else { return call }
        let rest = parts.dropFirst().joined(separator: ".")
        return WrittenCall(base: rest.isEmpty ? .nothing : .type(rest), labels: call.labels, text: call.text)
    }

    /// The type of the value that `function` returns, by its full name.
    func resultType(of function: FunctionSummary) -> String? {
        function.returnTypeText.map { $0 == "Self" ? owner(of: function) ?? $0 : types.fullName($0, function) }
    }

    // MARK: - What stands in front of the call

    private func fits(_ function: FunctionSummary, _ base: WrittenCall.Base) -> Bool {
        switch base {
        case .nothing:
            return function.containingTypeName == nil

        case .value:
            return function.containingTypeName != nil && !function.isStatic

        case .type(let written):
            if modules.contains(written), function.containingTypeName == nil { return true }
            return function.isStatic && isSame(owner(of: function), Self.withoutArguments(written))

        case .unclear:
            return false
        }
    }

    private func owner(of function: FunctionSummary) -> String? {
        function.qualifiedContainingTypeName.map { types.fullName($0, nil) }
    }

    // MARK: - Arguments

    private static func labels(of function: FunctionSummary) -> [String] {
        function.parameters.map { $0.label ?? "_" }
    }

    /// `function` with the parameters that `call` passes, if all the others have a default value.
    private static func leavingOutDefaults(of function: FunctionSummary, asIn call: WrittenCall) -> FunctionSummary? {
        var labels = call.labels[...]
        let passed = function.parameters.filter { parameter in
            guard labels.first == parameter.label ?? "_" else { return false }
            labels.removeFirst()
            return true
        }
        let required = function.parameters.filter { !$0.hasDefault }
        guard labels.isEmpty, required.allSatisfy(passed.contains) else { return nil }
        return function.withParameters(passed)
    }

    // MARK: - Types

    /// Whether the types that the test states are those of `function`.
    private func takes(
        _ function: FunctionSummary,
        _ call: WrittenCall,
        operandType stated: String?,
        receiverType: String?,
        _ match: Match
    ) -> Bool {
        if case .value = call.base, let receiverType,
           !isSame(owner(of: function), Self.withoutArguments(receiverType)) { return false }
        // `TimeInterval` is Foundation's name for `Double`.
        let isInterval = stated == "TimeInterval" && !types.isDeclared("TimeInterval")
        guard let operandType = isInterval ? "Double" : stated else { return true }
        // `x.packed()`: the value is what the call is made on.
        if case .value = call.base, call.labels.isEmpty {
            return isSame(owner(of: function), Self.withoutArguments(operandType))
        }
        guard let parameter = function.parameters.first?.typeText else { return true }
        if Self.isGeneric(parameter, in: function) { return true }
        if parameter == "Self" { return isSame(owner(of: function), operandType) }
        let declared = types.fullName(parameter, function)
        return isSame(declared, operandType)
            || match == .notRuledOut && !isRuledOut(operandType, asArgumentFor: declared)
    }

    /// Whether a value of type `written` is known not to fit a parameter of type `declared`.
    private func isRuledOut(_ written: String, asArgumentFor declared: String) -> Bool {
        let parameter = Self.withoutArguments(declared.hasSuffix("?") ? String(declared.dropLast()) : declared)
        let value = Self.withoutArguments(types.fullName(written, nil))
        guard value != parameter, !types.inherits(value, parameter) else { return false }
        return types.isDeclared(value) || isKnown(value) && isKnown(parameter)
    }

    /// Whether `name` is a type that the scan declares, or a standard one.
    private func isKnown(_ name: String) -> Bool {
        types.isDeclared(name) || Self.standardTypes.contains(name)
    }

    private static let standardTypes = Set(ProtocolCoverageMap.stdlibConformances.keys).union([
        "Character", "Data", "Date", "Decimal", "URL", "UUID", "Locale", "Calendar", "TimeZone", "Range",
        "ClosedRange", "Int8", "Int16", "Int32", "Int64", "UInt8", "UInt16", "UInt32", "UInt64",
    ])

    /// `Set` for `Set<Int>`, `Array` for `[Int]` and `Dictionary` for `[Int: String]`.
    private static func withoutArguments(_ typeText: String) -> String {
        guard typeText.hasPrefix("["), typeText.hasSuffix("]") else {
            return ProtocolCoverageMap.strippingGenericParameters(typeText)
        }
        var depth = 0
        for character in typeText {
            if "[(<".contains(character) { depth += 1 }
            if "])>".contains(character) { depth -= 1 }
            if character == ":", depth == 1 { return "Dictionary" }
        }
        return "Array"
    }

    /// An optional parameter takes a value that isn't.
    private func isSame(_ declared: String?, _ written: String) -> Bool {
        guard let declared else { return false }
        let one = withoutUnreadModule(ProtocolCoverageMap.strippingGenericParameters(declared))
        let other = withoutUnreadModule(ProtocolCoverageMap.strippingGenericParameters(types.fullName(written, nil)))
        return one == other || one.hasSuffix("?") && one.dropLast() == other
    }

    /// `Kit` for `Vendor.Kit` when the scan declares neither. Then `Vendor` is a module, which can be left out.
    private func withoutUnreadModule(_ name: String) -> String {
        guard let dot = name.firstIndex(of: "."), !types.isDeclared(name) else { return name }
        let rest = String(name[name.index(after: dot)...])
        return types.isDeclared(String(name[..<dot])) || types.isDeclared(rest) ? name : rest
    }

    /// Such a parameter takes values of many types, so the test's type says nothing against it.
    private static func isGeneric(_ typeText: String, in function: FunctionSummary) -> Bool {
        let names = typeText.split { !$0.isLetter && !$0.isNumber && $0 != "_" }.map(String.init)
        return names.contains("some") || names.contains("any")
            || function.genericParameters.contains { names.contains($0.name) }
    }

    private static func declaresTheSame(_ one: FunctionSummary, _ other: FunctionSummary) -> Bool {
        one.qualifiedContainingTypeName == other.qualifiedContainingTypeName
            && one.parameters.map(\.typeText) == other.parameters.map(\.typeText)
            && one.returnTypeText == other.returnTypeText
    }
}
