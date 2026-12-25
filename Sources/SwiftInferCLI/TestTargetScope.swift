import Foundation

/// Which test targets could be exercising the production target being scanned.
///
/// ## The defect this closes
///
/// `discover --target X` resolves production code to `Sources/X/`, but TestLifter's
/// scan directory was `<package-root>/Tests/` **wholesale** — there was no
/// `Tests/<Target>Tests/` counterpart to the `Sources/<target>/` convention the
/// tool otherwise honours. So every lifted law was attributed to whichever target
/// you happened to name, and running `discover` once per target produced the *same*
/// lifted rows six times over.
///
/// The symptom is that it looks like signal: the same four rows appeared
/// byte-identical on all six targets, citing `render(suggestion)` and
/// `Set(declarations).count`, symbols that exist in neither. On
/// `SwiftInferKitEvidence` and `SwiftInferMacroImpl`, **4 of 4** suggestions were
/// about other targets' code — on targets whose conformance scan reports *zero
/// carriers*.
///
/// **Measured for THIS fix: Strong-tier rows 26 → 16**
/// (`docs/measurements/roadtest-self-dogfood-2026-08-08.md` §1.1; A/B with one binary,
/// since `--test-dir Tests` reproduces the pre-fix default exactly). All 10 removed
/// rows are lifted rows and no non-lifted row moved.
///
/// §1 of that document separately measured **26 → 7** by narrowing to
/// `Tests/<Target>Tests/`. That number is *too good* and this type deliberately does
/// not reach it — see below.
///
/// ## Why dependency, not name
///
/// The obvious fix — scope to `Tests/<Target>Tests/` — is a **bound, not a fix**.
/// `SwiftInferIntegrationTests` legitimately exercises `SwiftInferCLI`, and a
/// name rule cannot see that. The manifest can: a test target that (transitively)
/// depends on the scanned target may be testing it, and one that does not, cannot be.
///
/// ## Transitive, deliberately
///
/// SwiftPM makes you declare what you import, so *direct* dependencies are already
/// sufficient on most packages — but only by convention. A test target that imports
/// `SwiftInferCLI` and exercises `SwiftInferCore` code through it declares only the
/// former, and a direct-only rule would drop it. That is a false **negative**, the
/// direction this catalog treats as the bad one, so the closure is transitive.
///
/// It is not merely permissive-by-default: on this repo the transitive closure still
/// collapses the leaf targets to their own tests (`SwiftInferKitEvidence` and
/// `SwiftInferMacroImpl` are reached by exactly one test target each, because nothing
/// else depends on them, and both go 4 → 0), while `SwiftInferCore` stays reached by
/// all eight — which is *correct*, since everything genuinely does depend on Core, and
/// one of the rows it keeps (`merge(merge(log))`) really is about `Decisions.merge`,
/// which lives in Core. The fix lands precisely on the demonstrably-wrong cases and
/// leaves the broad-but-right one broad. That is why it stops at 16 rather than 7.
///
/// ## The honest limit
///
/// This is a sound **over-approximation, not an attribution**. It answers *could this
/// test target be exercising that module*, and for a base module the answer is
/// legitimately "all of them" — so a law lifted from a CLI test body still appears on
/// `SwiftInferCore` wherever the dependency graph permits, even when the symbol it
/// names is CLI's. Closing that needs the lifted law attributed to the target
/// **declaring the symbol it mentions**, which is symbol resolution and a different
/// feature. Recorded as the remaining gap rather than approximated with a name
/// heuristic — that is the thing measured and rejected above.
///
/// ## Degradation
///
/// Follows `PackageProductResolver`: any failure — no manifest, `dump-package`
/// errors, JSON shape drift — returns `nil`, and the caller falls back to today's
/// whole-`Tests/` behaviour. **An empty result is not a failure**: a target that no
/// test target reaches legitimately lifts nothing, and folding that into the fallback
/// would reintroduce exactly the bug this type exists to close.
public enum TestTargetScope {

    // MARK: - Manifest shape

    struct DumpedPackage: Decodable {
        let targets: [DumpedTarget]
    }

    struct DumpedTarget: Decodable {
        let name: String
        let type: String
        let path: String?
        let sources: [String]?
        let exclude: [String]?
        let dependencies: [DumpedDependency]?

        var isTest: Bool { type == "test" }
    }

    /// A dependency edge. SwiftPM emits `byName`/`target` for in-package edges and
    /// `product` for cross-package ones; only the first two can name a target in
    /// this manifest, and a `product` entry is ignored rather than treated as a
    /// miss — `PropertyLawKit` is not a target here and never resolves to a path.
    ///
    /// Each value is an array whose first element is the name. The rest are nulls, or an
    /// object where the edge has a `condition:`, so only element 0 is read. Reading them
    /// all as strings made one conditional edge fail the whole manifest.
    struct DumpedDependency: Decodable {
        let byName: DumpedName?
        let target: DumpedName?
        let product: DumpedName?

        var targetName: String? { byName?.name ?? target?.name }
    }

    /// The first element of a dependency edge's array.
    struct DumpedName: Decodable {
        let name: String?

        init(from decoder: any Decoder) throws {
            var values = try decoder.unkeyedContainer()
            name = try values.decodeIfPresent(String.self)
        }
    }

    // MARK: - Resolution

    /// Directories of the test targets that could be exercising `module`.
    ///
    /// Returns `nil` when the manifest cannot be read — the caller must then fall
    /// back to the previous whole-`Tests/` behaviour rather than lifting nothing.
    /// Returns an **empty array** when the manifest is readable and no test target
    /// reaches `module`; that is an answer, not a failure.
    ///
    /// Only directories that exist on disk are returned, so a manifest naming a
    /// target whose sources have been moved away cannot produce a phantom scan root.
    public static func testDirectories(
        exercising module: String,
        packageRoot: URL
    ) -> [URL]? {
        guard let dumped = dump(packageRoot: packageRoot) else { return nil }

        let targetsByName = Dictionary(dumped.targets.map { ($0.name, $0) }) { first, _ in first }
        // An unknown module is "cannot answer", NOT "nothing tests it". `--sources`
        // can point at any directory inside a package — a folder that is not a
        // declared target, or a target whose manifest `path` moves it off the
        // `Sources/<name>` convention this call derives the name from. Returning
        // `[]` there would silently lift nothing; `nil` falls back to whole-`Tests/`,
        // which is the pre-fix behaviour and safe.
        guard targetsByName[module] != nil else { return nil }

        let fileManager = FileManager.default

        let reaching = dumped.targets
            .filter(\.isTest)
            .filter { reaches(module, from: $0.name, in: targetsByName) }

        return reaching
            .map { directory(of: $0, packageRoot: packageRoot) }
            .filter { fileManager.fileExists(atPath: $0.path) }
            .sorted { $0.path < $1.path }
    }

    /// One test target the manifest declares: its name, the directory it occupies, and
    /// whether it could be exercising a given module.
    ///
    /// Distinct from `testDirectories` above, which answers the *scanning* question and
    /// therefore returns only the reaching targets. A writeout destination needs the
    /// non-reaching ones too: a package whose test targets declare no dependency on the
    /// scanned module still has somewhere a generated file can legally live, and
    /// `Tests/Generated/` is not it.
    public struct TestTargetLocation: Equatable, Sendable {
        public let name: String
        public let directory: URL
        /// `false` when no module was supplied, so a caller must not read this as
        /// *cannot be testing it* — only as *not established*.
        public let reachesModule: Bool

        public init(name: String, directory: URL, reachesModule: Bool) {
            self.name = name
            self.directory = directory
            self.reachesModule = reachesModule
        }
    }

    /// Every test target this package declares whose directory exists, each tagged with
    /// whether it can reach `module` over the in-package dependency graph.
    ///
    /// Empty — not nil — when the manifest cannot be read, because the one caller treats
    /// *no answer* and *no test target* the same way: both mean nothing here can be
    /// trusted to compile a generated file, which is the thing worth saying out loud.
    /// `testDirectories` keeps its nil/empty distinction because its caller genuinely
    /// needs it.
    ///
    /// Sorted by path so a package with several candidates picks the same one every run.
    public static func testTargetLocations(
        exercising module: String?,
        packageRoot: URL
    ) -> [TestTargetLocation] {
        guard let dumped = dump(packageRoot: packageRoot) else { return [] }
        let targetsByName = Dictionary(dumped.targets.map { ($0.name, $0) }) { first, _ in first }
        let fileManager = FileManager.default
        return dumped.targets
            .filter(\.isTest)
            .map { target in
                TestTargetLocation(
                    name: target.name,
                    directory: directory(of: target, packageRoot: packageRoot),
                    reachesModule: module.map {
                        Self.reaches($0, from: target.name, in: targetsByName)
                    } ?? false
                )
            }
            .filter { fileManager.fileExists(atPath: $0.directory.path) }
            .sorted { $0.directory.path < $1.directory.path }
    }

    /// Every module the package's own code builds with: each non-test target, and every product
    /// or by-name dependency those targets declare. `nil` when the manifest cannot be read.
    ///
    /// **What a test-only dependency is NOT.** A test file may import `ViewInspector`, the root
    /// package's `Core`, or `VaporTesting`; a module only a test target depends on is invisible
    /// to any other target, so a generated file importing it fails `no such module` wherever it
    /// lands. Measured: carrying test-file imports into stubs without this cut took one package
    /// from 230 compiles to 0.
    public static func buildModules(packageRoot: URL) -> Set<String>? {
        guard let dumped = dump(packageRoot: packageRoot) else { return nil }
        var modules: Set<String> = []
        for target in dumped.targets where !target.isTest {
            modules.insert(target.name)
            for dependency in target.dependencies ?? [] {
                if let name = dependency.targetName { modules.insert(name) }
                if let name = dependency.product?.name { modules.insert(name) }
            }
        }
        return modules
    }

    /// Transitive reachability from `origin` to `module` over in-package target
    /// dependency edges. Iterative with an explicit visited set: a manifest is
    /// user-authored input, and a dependency cycle must not become a stack
    /// overflow in a tool whose whole posture is "never crash on the user's code".
    static func reaches(
        _ module: String,
        from origin: String,
        in targetsByName: [String: DumpedTarget]
    ) -> Bool {
        var visited: Set<String> = [origin]
        var frontier = [origin]

        while let current = frontier.popLast() {
            let dependencies = targetsByName[current]?.dependencies ?? []
            for name in dependencies.compactMap(\.targetName) {
                if name == module { return true }
                // Only follow edges that name a target in THIS manifest; a
                // `.product` edge to another package cannot lead back here.
                guard targetsByName[name] != nil, visited.insert(name).inserted else {
                    continue
                }
                frontier.append(name)
            }
        }
        return false
    }

    /// A target's source directory: its explicit `path` when the manifest sets one,
    /// otherwise SwiftPM's `Tests/<name>` convention for test targets.
    ///
    /// An explicit `path` is resolved against the package root and may be relative
    /// or absolute, matching how SwiftPM itself reads it.
    private static func directory(of target: DumpedTarget, packageRoot: URL) -> URL {
        guard let path = target.path, !path.isEmpty else {
            return packageRoot
                .appendingPathComponent("Tests")
                .appendingPathComponent(target.name)
        }
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path)
        }
        return packageRoot.appendingPathComponent(path)
    }

    static func dump(packageRoot: URL) -> DumpedPackage? {
        // Via `DrainedProcess`, matching `PackageProductResolver`: the wait-then-read
        // shape deadlocks on a large manifest dump (see #170).
        guard let data = DrainedProcess.standardOutputViaEnv(
            ManifestDumpCommand.argv(packageRoot: packageRoot)
        ) else { return nil }
        return try? JSONDecoder().decode(DumpedPackage.self, from: data)
    }
}
