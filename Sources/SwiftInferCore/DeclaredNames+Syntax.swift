import Foundation
import SwiftParser
import SwiftSyntax

// Reading `DeclaredNames` from source.

extension DeclaredNames {

    /// Those of `sources`, parsed on a large stack: a parse recurses as deep as the source nests.
    init(sources: [String]) {
        self = LargeStackWorkers.run {
            let collector = TypeCollector(viewMode: .sourceAccurate)
            for source in sources { collector.collect(Parser.parse(source: source)) }
            return Self(collector.found, aliases: collector.aliases)
        }
    }

    /// Those of every file under `directory`, or none when one can't be read: it might hold the overload.
    init(directory: URL) {
        let sources = try? SwiftSourceFiles.sorted(in: directory).map { try String(contentsOf: $0, encoding: .utf8) }
        self.init(sources: sources ?? [])
    }

    /// The names declared directly in `node`, a member block or a source file: in every `#if` branch, but
    /// not inside a nested type or a body.
    private static func counts(in node: some SyntaxProtocol) -> [String: Int] {
        let collector = Collector(viewMode: .sourceAccurate)
        collector.walk(node)
        return collector.counts
    }

    private final class TypeCollector: SyntaxVisitor {
        private(set) var found: [Declaration] = []
        private(set) var aliases: Set<String> = []

        func collect(_ file: SourceFileSyntax) {
            walk(file)
            found.append(Declaration(type: nil, kind: nil, inheritedTypes: [], counts: DeclaredNames.counts(in: file)))
        }

        private func record(
            _ node: some DeclGroupSyntax, _ type: String, _ kind: TypeDecl.Kind
        ) -> SyntaxVisitorContinueKind {
            found.append(Declaration(
                type: type, kind: kind,
                inheritedTypes: node.inheritanceClause?.inheritedTypes.map(\.type.trimmedDescription) ?? [],
                counts: DeclaredNames.counts(in: node.memberBlock)
            ))
            return .visitChildren
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
            record(node, node.name.text, .struct)
        }
        override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
            record(node, node.name.text, .class)
        }
        override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
            record(node, node.name.text, .enum)
        }
        override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
            record(node, node.name.text, .actor)
        }
        override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
            record(node, node.name.text, .protocol)
        }
        override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
            record(node, node.extendedType.trimmedDescription, .extension)
        }
        override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
            aliases.insert(DeclaredNames.withoutBackticks(node.name.text))
            return .skipChildren
        }
        override func visit(_: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: VariableDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: InitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    }

    private final class Collector: SyntaxVisitor {
        private(set) var counts: [String: Int] = [:]

        private func count(_ name: TokenSyntax) {
            counts[DeclaredNames.withoutBackticks(name.text), default: 0] += 1
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            count(node.name)
            return .skipChildren
        }

        override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
            for binding in node.bindings { count(binding.pattern) }
            return .skipChildren
        }

        private func count(_ pattern: PatternSyntax) {
            if let name = pattern.as(IdentifierPatternSyntax.self) { count(name.identifier) }
            for element in pattern.as(TuplePatternSyntax.self)?.elements ?? [] { count(element.pattern) }
        }

        override func visit(_ node: EnumCaseElementSyntax) -> SyntaxVisitorContinueKind {
            count(node.name)
            return .skipChildren
        }

        override func visit(_: StructDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: ClassDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: EnumDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: ActorDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: InitializerDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: CodeBlockSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    }
}
