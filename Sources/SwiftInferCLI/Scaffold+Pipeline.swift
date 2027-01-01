import ArgumentParser
import Foundation
import PropertyLawCore
import SwiftInferCore

/// Pure-function result of the scaffold pipeline — testable without IO.
public struct ScaffoldOutcome: Equatable {
    /// A type that `scaffold-kit-suites` needs a `gen()` for, and that got no stub.
    public struct Unscaffoldable: Equatable {
        public let typeName: String
        /// Why no generator derives, in the kit's words, which name the type.
        public let reason: String

        public init(typeName: String, reason: String) {
            self.typeName = typeName
            self.reason = reason
        }
    }

    /// The assembled scaffold file, or `nil` when nothing is scaffoldable.
    public let fileText: String?
    /// Names of the types that got a scaffold stub, sorted.
    public let scaffoldedTypeNames: [String]
    /// The types that got no stub because nothing says how to build them, sorted by name.
    public let unscaffoldable: [Unscaffoldable]

    public init(
        fileText: String?,
        scaffoldedTypeNames: [String],
        unscaffoldable: [Unscaffoldable] = []
    ) {
        self.fileText = fileText
        self.scaffoldedTypeNames = scaffoldedTypeNames
        self.unscaffoldable = unscaffoldable
    }
}

public extension SwiftInferCommand {

    /// `swift-infer scaffold` — emit best-effort `gen()` stubs for types that
    /// can't be fully auto-derived. Slots PropertyLawCore can derive
    /// (raw / composite / nested / known value / typealias) are filled; the
    /// rest are left as `<#Generator<T>#>` placeholders for the developer.
    /// Read-only over source; writes only the opt-in scaffold file.
    struct Scaffold: ParsableCommand {

        public static let configuration = CommandConfiguration(
            commandName: "scaffold",
            abstract: "Emit best-effort gen() stubs (with <#...#> placeholders) "
                + "for types that can't be fully auto-derived."
        )

        @Option(name: .long, help: "Name of the SwiftPM target to scan (Sources/<target>/).")
        public var target: String?

        @Option(
            name: .long,
            help: """
            Path to a source directory to scan directly, bypassing the \
            Sources/<target>/ convention. The Xcode escape hatch: an app has \
            no SwiftPM target, so point this at the folder your .swift files \
            live in. Mutually exclusive with --target; pass exactly one.
            """
        )
        public var sources: String?

        @Option(name: .long, help: "Override the test directory TestLifter scans.")
        public var testDir: String?

        @Option(name: .long, help: """
            Output path for the scaffold file. Defaults to \
            Tests/Generated/SwiftInfer/Scaffolds.generated.swift.
            """)
        public var output: String?

        public init() { /* no-op */ }

        public func run() throws {
            let directory = try TargetDirectory.resolveScan(target: target, sources: sources)
            let outcome = try Self.scaffold(
                directory: directory,
                testDirectory: testDir.map { URL(fileURLWithPath: $0) },
                diagnostics: PrintDiagnosticOutput()
            )
            guard let fileText = outcome.fileText else {
                if outcome.unscaffoldable.isEmpty {
                    print("scaffold: no partially-derivable types — nothing to write.")
                } else {
                    print("scaffold: wrote nothing.")
                    printUnscaffoldable(outcome)
                }
                return
            }
            let outputURL = output.map { URL(fileURLWithPath: $0) }
                ?? Self.defaultOutputURL(packageRoot: nil)
            try FileManager.default.createDirectory(
                at: outputURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try fileText.write(to: outputURL, atomically: true, encoding: .utf8)
            print("scaffold: wrote \(outcome.scaffoldedTypeNames.count) stub(s) → \(outputURL.path)")
            printUnscaffoldable(outcome)
        }

        /// Names the types that got no stub, each with its reason. Without it, a type that needs help the
        /// command can't give reads the same as one that needs none (#888).
        private func printUnscaffoldable(_ outcome: ScaffoldOutcome) {
            guard !outcome.unscaffoldable.isEmpty else { return }
            print("scaffold: \(outcome.unscaffoldable.count) type(s) need a gen() written by hand, "
                + "as there is nothing to start one from:")
            for type in outcome.unscaffoldable {
                print("  \(type.reason)")
            }
            print("scaffold: a gen() that is already in your tests isn't seen here.")
        }

        /// Pure pipeline — discover the type universe, derive each type, and
        /// scaffold the `.todo` ones. Exposed for tests (no IO).
        public static func scaffold(
            directory: URL,
            testDirectory: URL? = nil,
            diagnostics: any DiagnosticOutput = PrintDiagnosticOutput()
        ) throws -> ScaffoldOutcome {
            let pipeline = try Discover.collectVisibleSuggestions(
                directory: directory,
                diagnostics: diagnostics,
                explicitTestDirectory: testDirectory
            )
            let shapesByName = pipeline.typeShapesByName
            let resolver = GeneratorResolver(types: Array(shapesByName.values))

            // Evidence fills: types SwiftInfer observed being constructed in
            // tests (mock-synthesized over the full construction record) can
            // fill holes that structure can't — e.g. a user-init type whose
            // construction shape is known only from the tests.
            let mockByType = pipeline.mockGeneratorsByType
            // Filling resolver: structural derivation first, then test evidence.
            let filling: DerivationStrategist.CustomTypeResolver = { name in
                if let structural = resolver.customTypeGenerator(forTypeName: name) {
                    return structural
                }
                if let mock = mockByType[name], let expression = evidenceGenerator(for: mock) {
                    return DerivationStrategist.ComposedGenerator(expression: expression)
                }
                return nil
            }

            var stubs: [String] = []
            var names: [String] = []
            var unscaffoldable: [ScaffoldOutcome.Unscaffoldable] = []
            let needed = typesNeedingGenerators(pipeline)
            for (name, shape) in shapesByName.sorted(by: { $0.key < $1.key }) {
                // Only scaffold types that don't fully derive structurally.
                guard case .todo(let reason) = DerivationStrategist.strategy(
                    for: shape, resolve: resolver.customTypeGenerator
                ) else { continue }
                let isNeeded = needed.contains(name)
                guard let stub = ScaffoldEmitter.stub(for: shape, resolve: filling)
                    ?? (isNeeded ? completeStub(for: shape, resolve: filling, mock: mockByType[name]) : nil) else {
                    // An enum without cases has no values, so nobody could write one.
                    if isNeeded, shape.kind != .enum || !shape.enumCases.isEmpty {
                        unscaffoldable.append(.init(typeName: name, reason: reason))
                    }
                    continue
                }
                stubs.append(stub)
                names.append(name)
            }
            guard !stubs.isEmpty else {
                return ScaffoldOutcome(fileText: nil, scaffoldedTypeNames: [], unscaffoldable: unscaffoldable)
            }
            // Asked after the loop: the resolver makes a function when a type is first asked for.
            let functions = RecursiveHelpers.needed(by: stubs, from: resolver.supportingDeclarations)
            return ScaffoldOutcome(
                fileText: wrap(
                    stubs: stubs,
                    typeCount: names.count,
                    recursiveHelpers: sendableNote(for: functions, pipeline: pipeline)
                        + RecursiveHelpers.fileScope(functions)
                ),
                scaffoldedTypeNames: names,
                unscaffoldable: unscaffoldable
            )
        }

        /// Says which types the functions draw that don't declare `Sendable`, with the extension each
        /// may need, or `""`.
        ///
        /// A comment, because a target that holds accepted tests may declare the same extension in
        /// `SwiftInferSendableShims.swift`, and declaring it twice is an error.
        static func sendableNote(for functions: [String], pipeline: Discover.PipelineResult) -> String {
            let types = RecursiveHelpers.drawnTypes(functions).reduce(into: Set<String>()) { result, name in
                result.formUnion(SendableShim.types(
                    in: name,
                    visible: pipeline.testVisibleTypeNames,
                    shapes: pipeline.typeShapesByName,
                    inheritedTypes: pipeline.inheritedTypesByName
                ))
            }
            guard !types.isEmpty else { return "" }
            let extensions = types.sorted().map { "// extension \($0): @unchecked Sendable {}\n" }
            return """
                // The functions below need these types to be `Sendable`. Swift works that out for most types
                // that aren't public. If the compiler says one isn't, uncomment its line.

                """ + extensions.joined() + "\n"
        }

        /// Render a mock-synthesized generator to a bare, comment-free
        /// expression suitable for inlining into a scaffold slot. Each
        /// argument uses its inferred precondition generator
        /// (`Gen.int(in: 1...10)`) when available, else the default for its
        /// type. Returns `nil` if the domain hint is vetoed or an argument
        /// can't be rendered.
        static func evidenceGenerator(for mock: MockGenerator) -> String? {
            // A domain hint (e.g. `Gen<T>.map(producer)`) is already a bare
            // expression and is the strongest evidence when unvetoed.
            if let hint = mock.domainHint, hint.producerVeto == nil {
                return hint.suggestedGenerator
            }
            let type = mock.typeName
            guard !mock.argumentSpec.isEmpty else {
                return "Gen<\(type)> { _ in \(type)() }"
            }
            let hintByPosition = Dictionary(
                mock.preconditionHints.map { ($0.position, $0) }
            ) { first, _ in first }
            var generators: [String] = []
            for (position, argument) in mock.argumentSpec.enumerated() {
                if let hint = hintByPosition[position] {
                    generators.append(hint.suggestedGenerator)
                } else if let raw = RawType(typeName: argument.swiftTypeName) {
                    generators.append(raw.generatorExpression)
                } else {
                    return nil
                }
            }
            if generators.count == 1 {
                let label = mock.argumentSpec[0].label.map { "\($0): " } ?? ""
                return "\(generators[0]).map { \(type)(\(label)$0) }"
            }
            let arguments = mock.argumentSpec.enumerated()
                .map { position, argument -> String in
                    let label = argument.label.map { "\($0): " } ?? ""
                    return "\(label)$0.\(position)"
                }
                .joined(separator: ", ")
            return "zip(\(generators.joined(separator: ", "))).map { \(type)(\(arguments)) }"
        }

        static func defaultOutputURL(packageRoot: URL?) -> URL {
            (packageRoot ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath))
                .appendingPathComponent("Tests/Generated/SwiftInfer/Scaffolds.generated.swift")
        }

        static func wrap(stubs: [String], typeCount: Int, recursiveHelpers: String = "") -> String {
            let blocks = recursiveHelpers.isEmpty ? stubs : [recursiveHelpers] + stubs
            return """
            // SCAFFOLDED GENERATORS (swift-infer) — review, complete each <#...#>
            // placeholder, then move these into your test target (types must be in scope).
            //
            // \(typeCount) type(s) partially derived — the rest needs your domain knowledge.

            import PropertyLawKit
            import Foundation

            \(blocks.joined(separator: "\n\n"))
            """
        }
    }
}
