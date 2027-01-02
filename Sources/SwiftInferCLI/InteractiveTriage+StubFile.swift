import Foundation
import PropertyLawCore
import SwiftInferCore

extension InteractiveTriage {

    /// Wrap the bare `@Test func` block from `LiftedTestEmitter` with
    /// the file-level imports + provenance header for the
    /// `Tests/Generated/SwiftInfer/` writeout. Lifted-origin suggestions
    /// get an extra "Lifted from" line (TestLifter M3.3) distinct from
    /// the `// Source:` assertion-site pointer.
    ///
    /// The stub is placed inside a suite type named from `fileName` (`namespaced(_:suiteName:)`),
    /// so two stubs whose emitters chose the same test function name do not redeclare it (#467).
    /// Everything the carrier-import resolver needs, bundled into one argument so the writer
    /// stays inside SwiftLint's five-parameter cap.
    ///
    /// `nil` for every caller that has no package to resolve against — the unit fixtures, and
    /// `convert-counterexample` — which then emit exactly the imports they did before.
    public struct CarrierImports: Sendable {
        public let typeShapesByName: [String: TypeShape]
        public let sourceFileByTypeName: [String: String]
        public let packageRoot: URL
        /// Every copied receiver construction with its test file's imports, so a stub that uses one
        /// can import what it names.
        let receiverConstructions: [ReceiverConstructionHarvester.Harvested]
        /// `ScannedCorpus.qualifiedAliases`: a generator builds what a member's alias stands for.
        let aliases: [String: String]

        public init(
            typeShapesByName: [String: TypeShape],
            sourceFileByTypeName: [String: String],
            packageRoot: URL
        ) {
            self.init(
                typeShapesByName: typeShapesByName,
                sourceFileByTypeName: sourceFileByTypeName,
                packageRoot: packageRoot,
                receiverConstructions: []
            )
        }

        init(
            typeShapesByName: [String: TypeShape],
            sourceFileByTypeName: [String: String],
            packageRoot: URL,
            receiverConstructions: [ReceiverConstructionHarvester.Harvested],
            aliases: [String: String] = [:]
        ) {
            self.aliases = aliases
            self.typeShapesByName = typeShapesByName
            self.sourceFileByTypeName = sourceFileByTypeName
            self.packageRoot = packageRoot
            self.receiverConstructions = receiverConstructions
        }
    }

    /// - Parameter packageRoot: the package the subject belongs to. A `// Source:` or
    ///   `// Lifted from` path inside it is written relative to it, so the header line stays
    ///   within SwiftLint's `line_length` and reads the same on every checkout of the package.
    static func wrappedFileContents(
        stub: String,
        suggestion: Suggestion,
        moduleUnderTest: String? = nil,
        fileName: String? = nil,
        carrierImports: CarrierImports? = nil,
        sourceModules: SourceModuleResolver? = nil,
        packageRoot: URL? = nil,
        recursiveHelpers: String = ""
    ) -> String {
        let location = suggestion.evidence.first?.location
        // Import the module under test so the generated file compiles drop-in.
        // `@testable` reaches internal functions (the common case for the free /
        // internal helpers seeds point at).
        //
        // **Two sources, and the second one is why any of this compiles for an app.** The
        // per-file `Sources/<Module>/` layout answers for a conventional package. It cannot
        // answer for `SwiftMarkdownWiki/Editor/EditorFormatter.swift`, which has no `Sources/`
        // component — and that is the layout `--sources` exists to serve, not a synthetic
        // fixture. The run's manifest-resolved module is consulted next.
        //
        // When neither answers, the file says so on the line that will fail. Emitting nothing
        // was the defect: 0 of 19 stubs named the module under test and nothing reported it, so
        // the failure arrived as an unresolved-symbol error in code the reader did not write
        // (#415).
        // The manifest answers first (`SourceModuleResolver`): the path's `Sources/<Module>/` is a
        // convention a target with its own `path:` breaks — Harbeth's `Sources/Basic/` is target
        // `Harbeth`, and importing `Basic` compiled 0 of 230 stubs.
        let resolvedModule = location.flatMap { loc in
            sourceModules?.module(forSourceFile: loc.file) ?? Self.moduleName(fromSourceFile: loc.file)
        } ?? moduleUnderTest
        let moduleImport = resolvedModule.map { "@testable import \($0)\n" } ?? ""
        // Below the imports rather than among them: a comment between two imports splits them
        // into groups `sorted_imports` checks separately.
        let unresolvedModuleNote = resolvedModule == nil
            ? "// TODO: no module resolved for this subject — add `@testable import <YourModule>`"
                + " (this file will not compile until you do)\n"
            : ""
        // The access caveat the reader was shown at triage, carried into the file that cannot
        // compile without it.
        //
        // A `private` subject surfaces ON PURPOSE — `SeededPrivateFunctionTests` records the
        // decision and the reasoning: *"purity, shape and role decide whether a law is worth
        // proposing; access level decides what must happen before it can be verified. Access
        // belongs in the advice, never in the gate."* The advice was shown, was correct, and was
        // then dropped at exactly the moment it became actionable — accept wrote a file whose
        // only diagnostic is `'trimmed' is inaccessible due to 'private' protection level`, in
        // code the reader did not write (#428).
        //
        // Read from the `.subjectNotVisibleToTests` signal rather than re-derived, so the remedy
        // has one author: `AccessRestriction.remedy`, the same sentence triage printed.
        let accessLine = Self.accessCaveat(for: suggestion)
        // #665 4b: the header names a reach test when the stub carries one.
        let reachLines = Self.reachLines(for: stub)

        // Foundation, unconditionally. It used to be added only for the Codable round-trip
        // generator scaffold, which needs `JSONEncoder`. That is not the only thing that
        // needs it: a package enabling the `MemberImportVisibility` upcoming feature — this
        // one does — requires every file touching a Foundation member to import it, and a
        // subject like `mimeType` or `bucketURL` reaches Foundation through its own types.
        // An unused import is a no-op; a missing one is a build failure in generated code.
        let foundationImport = "import Foundation\n"
        // A stub drawing from the syntax corpus names SwiftSyntax node types in its closure
        // annotations; imports are per file, so the corpus file's own import does not reach here.
        let syntaxImport = stub.contains("\(SyntaxCorpusSource.typeName).") ? "import SwiftSyntax\n" : ""
        let carrierImportLines = Self.namedTypeImportLines(
            for: suggestion, stub: stub, entryModule: resolvedModule,
            carrierImports: carrierImports, beside: syntaxImport + moduleImport
        )
        let imports = Self.sortedImports(
            foundationImport + "import Testing\nimport PropertyBased\nimport PropertyLawKit\n"
                + syntaxImport + moduleImport + carrierImportLines
        )
        let suiteKey = fileName ?? stubFileName(for: suggestion) ?? fallbackStubFileName(for: suggestion)
        let namespacedStub = Self.namespaced(
            stub,
            suiteName: Self.suiteName(forStubFileName: suiteKey)
        )
        // Above the suite and outside it: the generators the suite holds as statics call them.
        let helpers = recursiveHelpers.isEmpty ? "" : "\n\(recursiveHelpers)\n\n"
        let header = Self.provenanceLines(for: suggestion, stub: stub, packageRoot: packageRoot).joined(separator: "\n")
        return GeneratedFileLayout.laidOut("""
        \(header)
        \(Self.lawClassLine(for: suggestion, isScaffold: Self.isScaffold(stub)))\(reachLines)\(accessLine)
        \(imports)\(unresolvedModuleNote)\(helpers)\(Self.suiteTraitLine(for: stub))\(namespacedStub)
        """)
    }

    /// The header's comment lines above the law class, with no blank line among them — an absent
    /// line used to leave an empty one, three in a row on a plain stub (`vertical_whitespace`). The first
    /// one says that the test may be edited: one with no generator derived has to be, before it compiles.
    static func provenanceLines(for suggestion: Suggestion, stub: String, packageRoot: URL?) -> [String] {
        var lines = ["// Written by `swift-infer discover --interactive`; yours to edit."]
        if let location = suggestion.evidence.first?.location {
            lines.append("// Source: \(displayPath(location.file, packageRoot: packageRoot)):\(location.line)")
        }
        if let origin = suggestion.liftedOrigin {
            let file = displayPath(origin.sourceLocation.file, packageRoot: packageRoot)
            lines.append("// Lifted from \(file):\(origin.sourceLocation.line) \(origin.testMethodName)()")
        }
        // TestLifter M4.4 — mock-inferred suggestions get a provenance
        // line surfacing construction-site count + .low confidence.
        if suggestion.generator.source == .inferredFromTests, let mock = suggestion.mockGenerator {
            lines.append(
                "// Mock-inferred from \(mock.siteCount) construction"
                    + " site\(mock.siteCount == 1 ? "" : "s") in test bodies — low confidence"
                    + " (verify the generator covers your domain)"
            )
        }
        // TestLifter M5.4 — Codable round-trip suggestions get a
        // provenance line surfacing the .medium confidence and the
        // user-action requirement (replacing the placeholder fixture
        // before the generator buys you a real round-trip property).
        let codableLine = Self.codableScaffoldLine(for: suggestion, stub: stub)
        if !codableLine.isEmpty { lines.append(codableLine) }
        lines.append("// Suggestion identity: \(suggestion.identity.display)")
        lines.append("// Template: \(suggestion.templateName)")
        return lines
    }

    /// `file` relative to `packageRoot` when it lies inside it, else as given.
    ///
    /// An absolute path made the `// Source:` line the longest in most stubs — 158 to 167
    /// characters on SwiftLintRuleStudio, past `line_length`'s 120 — and named the machine the
    /// stub was generated on. Relative to the package, it is the path a reader opens.
    static func displayPath(_ file: String, packageRoot: URL?) -> String {
        guard let packageRoot else { return file }
        let roots = [packageRoot.standardizedFileURL.path, packageRoot.resolvingSymlinksInPath().path]
        let files = [file, URL(fileURLWithPath: file).resolvingSymlinksInPath().path]
        for root in roots where !root.isEmpty {
            let prefix = root.hasSuffix("/") ? root : root + "/"
            if let inside = files.first(where: { $0.hasPrefix(prefix) }) {
                return String(inside.dropFirst(prefix.count))
            }
        }
        return file
    }

    /// `importLines` one per line, deduplicated, in the order `sorted_imports` checks: by module
    /// name, ignoring case and any `@testable`.
    static func sortedImports(_ importLines: String) -> String {
        var seen = Set<String>()
        let lines = importLines.split(separator: "\n").map(String.init).filter { seen.insert($0).inserted }
        return lines.sorted { lhs, rhs in
            let left = (importedModule(in: lhs) ?? lhs).lowercased()
            let right = (importedModule(in: rhs) ?? rhs).lowercased()
            return left == right ? lhs < rhs : left < right
        }
        .map { $0 + "\n" }
        .joined()
    }

    /// What a **pass** of this test is allowed to mean.
    ///
    /// ## The two are byte-indistinguishable today, and one of them is a guess
    ///
    /// An emitted `idempotence` test and an emitted `input-totality` test differ only in the
    /// template name in the header. One is a law a correct implementation **cannot** fail; the
    /// other is read off a type shape and a verb, and a correct implementation can fail it. A
    /// green tick reports both identically.
    ///
    /// **Measured across two subjects: entailed laws 3 run, 0 false; conjectures 5 run, 3 false**
    /// (`roadtest-swiftmarkdownwiki.md`, `roadtest-swift-argument-parser.md`). The class
    /// predicted every outcome.
    ///
    /// The sharp case is #453. `mimeType_idempotence` was emitted, compiled, ran 100 trials and
    /// **passed**, and the law is false — its counterexamples are the three literals `css`, `js`
    /// and `woff2`, which the generator cannot produce. Nothing in the emitted file, and nothing
    /// in any count the pipeline reports, separates that from the three totality laws that
    /// genuinely passed beside it.
    ///
    /// ## Why the class and not the tier
    ///
    /// Carrying the **tier** was the obvious cheap fix and was measured not to work: `parse` and
    /// `parseQuery` are Possible 30 and true, `mimeType` is Possible 20 and false — the same tier
    /// with opposite verdicts. `Refutability.isRoleEntailed` is the distinction that separated
    /// every outcome, and it already reaches the CLI and gates `isWorthSurfacingBelowCut`. It
    /// simply never reached the test target.
    ///
    /// ## What this does not do
    ///
    /// It does not make a conjecture true, catch a false pass, or change which laws are emitted.
    /// It tells the reader which kind of claim a green tick is, which is the whole of the fix —
    /// #453's other two directions were measured and declined on population.
    ///
    /// ## Three classes, not two (#466)
    ///
    /// This was a two-way switch — entailed, else conjecture — so `determinism`, the one member of
    /// `Refutability.tautologicalTemplates`, was labelled the class it is least like: a
    /// CONJECTURE, "a CORRECT implementation can fail it", on `f(x) == f(x)`. The terminal
    /// renderer never made that mistake (`SuggestionRenderer` gates its conjecture caveat on
    /// `isRefutable && !isRoleEntailed`), so only the file a reader keeps said it.
    ///
    /// A passing determinism test is the weakest green in the target, and its failure is the
    /// informative outcome: both measured in the corpus funnel census were genuine hidden state —
    /// a process-wide counter bumped per call. **The line does not claim a failure proves
    /// impurity**, because it does not: a NaN is allowed for only where the result's spelling shows
    /// a floating-point number (`NumericResultShape`: a number, or one inside an array, optional,
    /// tuple or dictionary value). A pure function returning a struct that stores a NaN still
    /// fails, as does a result whose `==` compares identity. `mutator-determinism` compares what the
    /// subject leaves behind with a plain `==`, so its line still names any collection.
    ///
    /// ## A scaffold is not a law at all (#466)
    ///
    /// A `replay-idempotence` stub cannot build its own fixture, so it records an issue on
    /// purpose, naming the steps left to complete, and fails until a person completes them. It
    /// used to carry the CONJECTURE line — *"a pass means no counterexample was found"* — on a
    /// file that can never pass as written.
    /// Checked first and read from the stub rather than from the template name, so the line
    /// follows what the file does: `isScaffold(_:)`.
    static func lawClassLine(for suggestion: Suggestion, isScaffold: Bool = false) -> String {
        if isScaffold {
            return """
            // Law class: SCAFFOLD — not a law yet. It records an issue on purpose until you
            //            complete the steps it lists, so it fails by design: red here is work
            //            left to do, not a verdict about the code.

            """
        }
        if Refutability.isRefutable(suggestion) == false {
            let irreflexive = suggestion.templateName == "mutator-determinism"
                ? "collection"
                : "struct, enum, set, dictionary key or type alias"
            return """
            // Law class: TAUTOLOGY — true of any pure implementation, so a pass only means no hidden
            //            state showed up in the trials drawn. A failure means either the subject
            //            is not pure, or its result's `==` is not reflexive (a NaN inside a
            //            \(irreflexive), an identity comparison).

            """
        }
        // Checked BEFORE `isRoleEntailed`, which it is a subset of. A characterisation law is
        // entailed — and saying only that would tell the reader a pass is "a statement about the
        // code", when the code satisfies the law by construction and a pass says nothing about
        // today's behaviour. Same failure the TAUTOLOGY line exists to prevent (#466).
        if Refutability.isCharacterisation(suggestion) {
            return characterisationHeader(templateName: suggestion.templateName)
        }
        if Refutability.isRoleEntailed(suggestion) {
            return """
            // Law class: ENTAILED — a correct implementation cannot fail this, so a pass is a
            //            statement about the code.

            """
        }
        return """
        // Law class: CONJECTURE — read from the signature and the name, not entailed by either,
        //            so a CORRECT implementation can fail it. A pass means no counterexample was
        //            found in the trials drawn, NOT that the law holds: a law whose
        //            counterexamples lie outside the generator's reach passes while being false.

        """
    }

    /// The header's two `// Reach:` lines, for a stub that carries a reach test, else nothing.
    ///
    /// Read from the stub, as `isScaffold` is, so the lines follow what the file holds (#665 4b).
    /// Exactly two lines, the second indented under the first: #665 §9's crosscheck drops a
    /// `// Reach:` line and the indented comment lines after it, and nothing else.
    static func reachLines(for stub: String) -> String {
        guard stub.contains("_reachesBothOutcomes()") else { return "" }
        return """
        // Reach: a second test re-draws the law's inputs and warns, never fails, when none of them
        //        made the subject return true, or none false. It is a reach claim, not a law.

        """
    }

    /// `@Suite(.serialized)` on its own line, for a suite that carries a reach test, else nothing.
    ///
    /// The reach test reads the subject after the law's 100 calls, the census's `class_again`, and
    /// only a serialized suite runs it after the law. In parallel the two raced a stateful subject and
    /// crashed the test process (#724's amendment A2). #665 §9's crosscheck drops this exact line.
    static func suiteTraitLine(for stub: String) -> String {
        stub.contains("_reachesBothOutcomes()") ? "@Suite(.serialized)\n" : ""
    }

    /// Whether a stub body is a scaffold: a test that records an issue on purpose, its message
    /// opening with the to-do marker, until a person completes it.
    ///
    /// Read from the body rather than from the template name because the property belongs to the
    /// file, not the template — today four emitters write one (`LiftedTestEmitter.replayIdempotent`,
    /// `replayKeyBuilder`, `stateMachineScaffold`, `structuralRoundTripScaffold`), and a template
    /// that starts writing one tomorrow is labelled correctly without anyone remembering this
    /// function. `Refutability.scaffoldTemplates` is a different, narrower question: which
    /// suggestions owe no conjecture caveat in `discover`'s output, before any stub exists.
    static func isScaffold(_ stub: String) -> Bool {
        stub.contains("Issue.record(\"TODO")
    }

    /// The module under test, derived from a source file path laid out the SPM
    /// way (`.../Sources/<Module>/<File>.swift`). Returns `nil` for paths with no
    /// `Sources/` component (e.g. unit-test fixtures), so the `@testable import`
    /// is added only when it can be inferred — keeping generated tests drop-in
    /// compilable for real packages without guessing for synthetic ones.
    static func moduleName(fromSourceFile path: String) -> String? {
        let components = path.split(separator: "/").map(String.init)
        guard let sourcesIndex = components.lastIndex(of: "Sources"),
              sourcesIndex + 1 < components.count else {
            return nil
        }
        let candidate = components[sourcesIndex + 1]
        return candidate.hasSuffix(".swift") ? nil : moduleIdentifier(from: candidate)
    }

    /// The Swift module name SwiftPM synthesizes for a target directory. SwiftPM
    /// replaces every character that isn't valid in a Swift identifier with `_`,
    /// so the directory `swift-clone-detector` is imported as
    /// `swift_clone_detector`. Emitting the raw directory name produced
    /// `@testable import swift-clone-detector`, which is a syntax error and broke
    /// every generated stub for a hyphen- or dot-named target.
    static func moduleIdentifier(from targetDirectory: String) -> String {
        let allowed: Set<Character> = Set(
            "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_"
        )
        return String(targetDirectory.map { allowed.contains($0) ? $0 : "_" })
    }
}
