import Foundation
import SwiftInferCore
import SwiftParser
import SwiftSyntax

/// One parameter of an Action enum case — its (optional) argument label and
/// type text. Used by the trace-mining selector to emit a *labeled*,
/// type-correct generated argument when generalizing a payload-bearing mined
/// action (Slice 3b).
public struct ActionParam: Equatable, Sendable {
    let label: String?
    let type: String

    public init(label: String?, type: String) {
        self.label = label
        self.type = type
    }
}

/// One case of an Action enum — its name plus ordered parameters. The
/// trace-mining alphabet: `payloadFree` cases replay verbatim; payload-bearing
/// cases are generalized to `.case(label: <generated>, …)` when every
/// parameter type is cheaply defaultable, else the trace is dropped.
public struct ActionCaseSpec: Equatable, Sendable {
    let name: String
    let parameters: [ActionParam]
    var isPayloadFree: Bool { parameters.isEmpty }

    public init(name: String, parameters: [ActionParam]) {
        self.name = name
        self.parameters = parameters
    }

    /// The constructible call expression *without* a leading dot —
    /// `"dismiss"` (payload-free), `"select(0)"` / `"setColor(color: 0)"`
    /// (canned, label-correct literals via `defaultValueLiteral`). `nil` when
    /// any parameter type isn't cheaply defaultable. Shared by the trace-mining
    /// selector (payload generalization) and the idempotence-witness emitter
    /// (x-curried payload synthesis) so the two can't drift.
    func constructibleExpression() -> String? {
        guard !isPayloadFree else { return name }
        var args: [String] = []
        for param in parameters {
            guard let literal = ActionSequenceStubEmitter.defaultValueLiteral(for: param.type) else {
                return nil
            }
            args.append(param.label.map { "\($0): \(literal)" } ?? literal)
        }
        return "\(name)(\(args.joined(separator: ", ")))"
    }
}

/// Finds the target Action enum (by name, optionally qualified by an enclosing
/// type) and reads its cases, keeping the first match of each kind per file.
private final class ActionEnumVisitor: SyntaxVisitor {

    private let enumName: String
    /// Dotted, or empty for a bare name.
    private let enclosing: String
    private var typeStack: [String] = []
    /// The enum declared exactly where the name says.
    private(set) var exact: [ActionCaseSpec]?
    /// One nested deeper than the name says, or less deep because the name starts with a module:
    /// right only when nothing matches exactly.
    private(set) var nested: [ActionCaseSpec]?

    init(enumName: String, enclosing: String) {
        self.enumName = enumName
        self.enclosing = enclosing
        super.init(viewMode: .sourceAccurate)
    }

    private func enter(_ name: String) -> SyntaxVisitorContinueKind {
        typeStack.append(name)
        return .visitChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { enter(node.name.text) }
    override func visitPost(_: StructDeclSyntax) { typeStack.removeLast() }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { enter(node.name.text) }
    override func visitPost(_: ClassDeclSyntax) { typeStack.removeLast() }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind { enter(node.name.text) }
    override func visitPost(_: ActorDeclSyntax) { typeStack.removeLast() }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        enter(node.extendedType.trimmedDescription)
    }
    override func visitPost(_: ExtensionDeclSyntax) { typeStack.removeLast() }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        if node.name.text == enumName {
            let path = typeStack.joined(separator: ".")
            if path == enclosing {
                exact = exact ?? readCases(node)
            } else if enclosing.isEmpty || path.hasSuffix("." + enclosing) || enclosing.hasSuffix("." + path) {
                nested = nested ?? readCases(node)
            }
        }
        return enter(node.name.text)
    }
    override func visitPost(_: EnumDeclSyntax) { typeStack.removeLast() }

    private func readCases(_ node: EnumDeclSyntax) -> [ActionCaseSpec] {
        var specs: [ActionCaseSpec] = []
        for member in node.memberBlock.members {
            guard let caseDecl = member.decl.as(EnumCaseDeclSyntax.self) else { continue }
            for element in caseDecl.elements {
                let params = element.parameterClause?.parameters.map { param in
                    ActionParam(
                        label: param.firstName?.text,
                        type: param.type.trimmedDescription
                    )
                } ?? []
                specs.append(ActionCaseSpec(name: element.name.text, parameters: params))
            }
        }
        return specs
    }
}

/// TestStore Trace Mining (Slice 3a) — resolves an Action enum's cases +
/// parameter labels/types by scanning the target's sources, for *any* carrier
/// (`.tca`, `.elmStyle`, `.generic`). Discovery only captures `actionCases`
/// (name + payload types, no labels) for `.tca` nested Action enums, so this
/// scanner is the single alphabet source the selector uses — it works for a
/// top-level `enum AppAction` (generic/Elm) AND a nested `Feature.Action`
/// (`.tca`), and it carries the argument labels payload generalization needs.
///
/// Matching:
///   - bare name (`"AppAction"`) → a top-level enum of that name;
///   - dotted name (`"Feature.Action"`) → an enum named `Action` declared in
///     `Feature` or an extension of it;
///   - failing that in every file, the first one nested deeper than the name
///     says (`Checkout.Feature.Action`), or whose path the name ends with
///     (`"MyApp.Feature.Action"`, where `MyApp` is the module).
///
/// Best-effort + never throws: an unreadable / missing directory yields `[]`
/// (→ the selector mines nothing → byte-identical un-mined path).
enum ActionAlphabetScanner {

    /// - Parameter diagnostic: reports a source file that could not be read. Defaults to a
    ///   no-op, matching `SeedRestrictionResolver.resolve` and `KitEvidenceStore.load`.
    ///
    /// **The empty result is a designed fallback; an unreadable file is not.** Returning `[]`
    /// takes the un-mined path, which the type doc above says is byte-identical to not having
    /// the feature — so a genuine "this enum is not here" costs nothing and is correctly
    /// silent. A file that *cannot be read* is different: mining switches off for a reason
    /// nobody can see, which is the shape `TestTargetScope` records — *"a scoping bug
    /// returning empty silently switches lifting off and looks identical to having nothing to
    /// suggest."*
    ///
    /// The scan returns the cases of ONE enum and never accumulates across files, so a skipped
    /// file yields all-or-nothing, not a short alphabet. Outside TCA the result is also what a
    /// pass's coverage is counted from; `ActionCoverage.init(of:family:alphabet:)` reads an
    /// empty one as "cases not found", not as full coverage.
    static func scan(
        directory: URL,
        actionTypeName: String,
        diagnostic: (String) -> Void = { _ in /* no-op */ }
    ) -> [ActionCaseSpec] {
        let components = actionTypeName.split(separator: ".").map(String.init)
        guard let enumName = components.last else { return [] }
        let enclosing = components.dropLast().joined(separator: ".")  // empty for a bare name
        var nested: [ActionCaseSpec]?
        for fileURL in SwiftSourceFiles.sorted(in: directory) {
            let source: String
            do {
                source = try String(contentsOf: fileURL, encoding: .utf8)
            } catch {
                diagnostic(
                    "warning: could not read \(fileURL.lastPathComponent) while looking for "
                        + "`\(actionTypeName)` — \(error). If the enum is declared there, "
                        + "action mining is silently off for this run."
                )
                continue
            }
            let visitor = ActionEnumVisitor(enumName: enumName, enclosing: enclosing)
            visitor.walk(Parser.parse(source: source))
            if let found = visitor.exact {
                return found
            }
            nested = nested ?? visitor.nested
        }
        return nested ?? []
    }
}
