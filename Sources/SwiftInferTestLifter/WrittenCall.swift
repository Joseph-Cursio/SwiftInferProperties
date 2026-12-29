import SwiftInferCore
import SwiftSyntax

/// How a test wrote a call: `Shop.blend(x, with: y)` is `blend` on the type `Shop`, with the labels `_`
/// and `with`.
///
/// The detectors match laws on the callee's bare name, which several functions can share. A stub needs
/// more: which type to write in front of the call, and which labels to put in it.
public struct WrittenCall: Equatable, Sendable {

    /// What stands in front of the name.
    public enum Base: Equatable, Sendable {
        /// `blend(x, y)`
        case nothing
        /// `Shop.blend(x, y)`, with the type that the test names, also through an alias of its own
        case type(String)
        /// `x.blend(y)` or `makeShop().blend(x, y)`
        case value(String)
        /// Something no scanned function can be told from: `self`, which is the test, a method of the test's own
        /// suite without it, an implicit `.member`, or a call with a trailing closure, whose label is missing.
        case unclear
    }

    public let base: Base

    /// `_` for an argument without a label.
    public let labels: [String]

    /// The type in front of the name when it is made there: `Shop` in `Shop().blend(x, y)`.
    public let receiverType: String?

    /// What is called, for a message: `Shop.blend`.
    public let text: String

    public init(base: Base, labels: [String], receiverType: String? = nil, text: String = "") {
        self.base = base
        self.labels = labels
        self.receiverType = receiverType
        self.text = text
    }

    init(_ call: FunctionCallExprSyntax) {
        let receiver = call.calledExpression.as(MemberAccessExprSyntax.self)?.base
        self.init(
            base: call.trailingClosure == nil ? Self.base(of: call.calledExpression) : .unclear,
            labels: call.arguments.map { $0.label?.text ?? "_" },
            receiverType: receiver?.constructedTypeText,
            text: call.calledExpression.trimmedDescription
        )
    }

    private static func base(of called: ExprSyntax) -> Base {
        if let name = called.as(DeclReferenceExprSyntax.self)?.baseName.text {
            return called.isLocalFunction(name) ? .unclear : .nothing
        }
        guard let written = called.as(MemberAccessExprSyntax.self)?.base else { return .unclear }
        let receiver = written.trimmedDescription
        guard receiver != "self", receiver != "Self" else { return .unclear }
        return written.namesAType ? .type(written.typeText) : .value(receiver)
    }
}

extension ExprSyntax {

    /// Whether this is a path such as `Outer.Item`. Swift tells a type from a value by its declaration;
    /// here only the capital letter does.
    var namesAType: Bool {
        if let name = self.as(DeclReferenceExprSyntax.self) {
            return name.baseName.text.first?.isUppercase == true
        }
        if let specialized = self.as(GenericSpecializationExprSyntax.self) { return specialized.expression.namesAType }
        guard let member = self.as(MemberAccessExprSyntax.self), let base = member.base else { return false }
        return base.namesAType && member.declName.baseName.text.first?.isUppercase == true
    }

    /// `Outer.Item` for `Outer.Item(n: 1)` and `Outer.Item.init(n: 1)`.
    var constructedTypeText: String? {
        guard let called = self.as(FunctionCallExprSyntax.self)?.calledExpression else { return nil }
        let member = called.as(MemberAccessExprSyntax.self)
        let type = member?.declName.baseName.text == "init" ? member?.base ?? called : called
        return type.namesAType ? type.typeText : nil
    }

    /// The type that this names, such as `Shop.Item` for `Item` beside `typealias Item = Shop.Item`.
    var typeText: String {
        let written = trimmedDescription
        let first = String(written.prefix { $0 != "." && $0 != "<" })
        return typeName(for: first) + written.dropFirst(first.count)
    }
}
