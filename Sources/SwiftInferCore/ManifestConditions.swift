import SwiftParser
import SwiftSyntax

/// One `.define` or `-D` flag and what gates it.
private struct ManifestDefine {
    let name: String
    let branched: Bool
    let platforms: [String]?
    let configuration: String?
    let traits: [String]?

    func state(enabledTraits: Set<String>) -> ConditionState {
        if branched { return .undecided }
        if let platforms, !platforms.contains("macOS") { return .unset }
        if let configuration, configuration != "debug" { return .unset }
        if let traits, enabledTraits.isDisjoint(with: traits) { return .unset }
        return .set
    }
}

private final class ManifestCollector: SyntaxVisitor {
    var defines: [ManifestDefine] = []
    /// Whether some condition is set under a name that isn't written out: `.define(name)`.
    var hasUnreadableName = false
    var defaultTraits: Set<String> = []
    var traitImplications: [String: [String]] = [:]

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let member = node.calledExpression.as(MemberAccessExprSyntax.self) else { return .visitChildren }
        let arguments = node.arguments
        switch member.declName.baseName.text {
        case "define":
            if let name = arguments.first.flatMap({ Self.string($0.expression) }) {
                defines.append(Self.define(name, gatedBy: arguments.dropFirst().first?.expression, at: node))
            } else {
                hasUnreadableName = true
            }

        case "unsafeFlags":
            readFlags(arguments, at: node)

        case "default":
            defaultTraits.formUnion(readTraits(arguments))

        case "trait":
            if let name = Self.labeled("name", in: arguments).flatMap(Self.string) {
                traitImplications[name, default: []] += readTraits(arguments)
            }

        default:
            break
        }
        return .visitChildren
    }

    private func readTraits(_ arguments: LabeledExprListSyntax) -> [String] {
        guard let traits = Self.labeled("enabledTraits", in: arguments) else { return [] }
        let names = Self.strings(traits)
        if traits.as(ArrayExprSyntax.self)?.elements.count != names.count { hasUnreadableName = true }
        return names
    }

    private func readFlags(_ arguments: LabeledExprListSyntax, at node: some SyntaxProtocol) {
        let flags = arguments.first.map { Self.strings($0.expression) } ?? []
        let count = arguments.first?.expression.as(ArrayExprSyntax.self)?.elements.count
        if count != flags.count || flags.contains("-D") { hasUnreadableName = true }
        for flag in flags where flag.hasPrefix("-D") && flag.count > 2 {
            let gate = arguments.dropFirst().first?.expression
            defines.append(Self.define(String(flag.dropFirst(2)), gatedBy: gate, at: node))
        }
    }

    private static func define(_ name: String, gatedBy condition: ExprSyntax?, at node: some SyntaxProtocol)
        -> ManifestDefine {
        let when = condition?.as(FunctionCallExprSyntax.self)
        let whenArguments = when?.arguments
        return ManifestDefine(
            name: name,
            branched: isBranched(node),
            platforms: labeled("platforms", in: whenArguments).map(memberNames),
            configuration: labeled("configuration", in: whenArguments).flatMap { memberNames($0).first },
            traits: labeled("traits", in: whenArguments).map(strings)
        )
    }

    /// A define under an `if`, `guard`, `switch` or `#if` of the manifest runs only on some paths.
    private static func isBranched(_ node: some SyntaxProtocol) -> Bool {
        var current = node.parent
        while let parent = current {
            if parent.is(IfExprSyntax.self) || parent.is(GuardStmtSyntax.self)
                || parent.is(SwitchExprSyntax.self) || parent.is(IfConfigClauseSyntax.self) {
                return true
            }
            current = parent.parent
        }
        return false
    }

    private static func labeled(_ label: String, in arguments: LabeledExprListSyntax?) -> ExprSyntax? {
        arguments?.first { $0.label?.text == label }?.expression
    }

    private static func string(_ expr: ExprSyntax) -> String? {
        guard let literal = expr.as(StringLiteralExprSyntax.self),
              literal.segments.count == 1,
              let segment = literal.segments.first?.as(StringSegmentSyntax.self) else { return nil }
        return segment.content.text
    }

    private static func strings(_ expr: ExprSyntax) -> [String] {
        expr.as(ArrayExprSyntax.self)?.elements.compactMap { string($0.expression) } ?? []
    }

    /// `[.macOS, .iOS]` → `["macOS", "iOS"]`; `.debug` → `["debug"]`.
    private static func memberNames(_ expr: ExprSyntax) -> [String] {
        if let member = expr.as(MemberAccessExprSyntax.self) { return [member.declName.baseName.text] }
        return expr.as(ArrayExprSyntax.self)?.elements.flatMap { memberNames($0.expression) } ?? []
    }
}

/// The custom compilation conditions a package's `Package.swift` sets, read from its syntax.
///
/// Part of evaluating `#if` before scanning (`docs/plans/inactive-if-config-scope.md`). The reader follows
/// the manifest's literal structure, never its execution, and every imprecision leans towards KEEPING code:
/// a `.define` counts package-wide rather than per target, and one the reader cannot place — inside an
/// `if`, `guard` or `#if` of the manifest — is `unknown`, which keeps both branches of a `#if` on it.
/// Commented-out defines are trivia and never reach the tree, which is right: swift-collections turns
/// `COLLECTIONS_INTERNAL_CHECKS` on by uncommenting a line.
public struct ManifestConditions: Sendable, Equatable {

    /// Conditions the build sets.
    public let set: Set<String>
    /// Conditions the manifest may or may not set — a define under a manifest-level branch.
    public let unknown: Set<String>
    /// Whether the manifest writes out every name it sets. If not, any name may be one of the others.
    public let isComplete: Bool

    public init(set: Set<String>, unknown: Set<String> = [], isComplete: Bool = true) {
        self.set = set
        self.unknown = unknown
        self.isComplete = isComplete
    }

    /// `.set` / `.unset` when the manifest decides `name`, `.undecided` when it cannot.
    public func state(of name: String) -> ConditionState {
        if set.contains(name) { return .set }
        return unknown.contains(name) || !isComplete ? .undecided : .unset
    }

    /// Reads `source`, a `Package.swift`: top-level `.define("X")` and `-DX` in `unsafeFlags`, filtered by
    /// `.when(platforms:configuration:traits:)` for a macOS debug build, and the traits enabled by
    /// `.default(enabledTraits:)`, closed over each enabled trait's own `enabledTraits`.
    public static func read(manifest source: String) -> Self {
        let tree = Parser.parse(source: source)
        let collector = ManifestCollector(viewMode: .sourceAccurate)
        collector.walk(tree)
        var traits = collector.defaultTraits
        var grew = true
        while grew {
            let implied = traits.flatMap { collector.traitImplications[$0] ?? [] }
            grew = !Set(implied).isSubset(of: traits)
            traits.formUnion(implied)
        }
        var setNames = traits
        var undecidedNames: Set<String> = []
        for define in collector.defines {
            switch define.state(enabledTraits: traits) {
            case .set: setNames.insert(define.name)
            case .undecided: undecidedNames.insert(define.name)
            case .unset: break
            }
        }
        return Self(
            set: setNames, unknown: undecidedNames.subtracting(setNames), isComplete: !collector.hasUnreadableName
        )
    }
}
