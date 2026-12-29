import Foundation
import SwiftInferCore

/// Productionizes the measured pipeline into a runnable verifier. Discovers
/// **both** value-semantics candidates (structs, copy-mutate-compare) and
/// defensive-copy candidates (classes with a `copy()`/`clone()`, Ch. 9 §9.3),
/// verifies each against its kit law, and returns a unified per-candidate
/// outcome.
///
/// Two reachability modes:
/// - **Self-contained (5a)** — `verify(...)`: package the target's sources
///   standalone + plain `import` (`public`, dependency-free targets).
/// - **Path-dependency (5b)** — `verifyInPackage(...)`: `.package(path:)` the
///   user's real package + `@testable import` (reaches `internal` types + real
///   dependencies; the build passes `-enable-testing`).
///
/// Serial by design: one verifier workdir is reused across candidates (only
/// `main.swift` changes), so the path-dep + kit graph builds cold once.
public enum ValueSemanticVerifier {

    /// 5a — self-contained: package the target's sources standalone.
    public static func verify(
        targetDirectory: URL,
        moduleName: String,
        workParent: URL
    ) throws -> [ValueSemanticVerifyResult] {
        let jobs = try jobs(in: targetDirectory, moduleName: moduleName, testable: false)
        guard !jobs.isEmpty else { return [] }
        let corpusRoot = try CorpusPackager.package(
            moduleName: moduleName,
            fromSourcesDirectory: targetDirectory,
            into: workParent
        )
        let manifest = selfContainedManifest(corpusRoot: corpusRoot, moduleName: moduleName)
        return try run(jobs, manifest: manifest, workParent: workParent)
    }

    /// 5b — path-dependency: verify the target module inside the user's real
    /// package (`packagePath`), reaching `internal` types via `@testable`.
    public static func verifyInPackage(
        packagePath: URL,
        targetDirectory: URL,
        moduleName: String,
        workParent: URL
    ) throws -> [ValueSemanticVerifyResult] {
        let jobs = try jobs(in: targetDirectory, moduleName: moduleName, testable: true)
        guard !jobs.isEmpty else { return [] }
        let manifest = pathDependencyManifest(packagePath: packagePath, moduleName: moduleName)
        return try run(jobs, manifest: manifest, workParent: workParent)
    }

    // MARK: - Jobs

    /// A unit of verification work — a pre-emitted stub, or a skip reason.
    struct VerifyJob {
        let typeName: String
        let location: SourceLocation
        let stub: String?
        let notVerifiableReason: String?
        /// The calls in `stub` that pass a method's defaults (`append(more: [])`).
        let defaultedCalls: [String]
        /// `stub` without those calls; `nil` when they are all it has.
        let stubWithoutDefaults: String?
    }

    /// Discover value-semantics (struct) + defensive-copy (class) candidates and
    /// turn each into a job (an emitted stub, or a not-verifiable reason).
    private static func jobs(
        in targetDirectory: URL,
        moduleName: String,
        testable: Bool
    ) throws -> [VerifyJob] {
        // One project purity for the three scans of one directory: each scan would otherwise
        // parse the whole construction universe again. None when nothing is judged.
        guard let purity = PackagePurity.forJudging(directory: targetDirectory) else { return [] }
        let valueSemantic = try ValueSemanticDiscoverer.discover(directory: targetDirectory, purity: purity)
            .map { valueSemanticJob($0, moduleName: moduleName, testable: testable) }
        let defensiveCopy = try DefensiveCopyDiscoverer.discover(directory: targetDirectory, purity: purity)
            .map { defensiveCopyJob($0, moduleName: moduleName, testable: testable) }
        let stableIdentity = try StableIdentityDiscoverer.discover(directory: targetDirectory, purity: purity)
            .map { stableIdentityJob($0, moduleName: moduleName, testable: testable) }
        return valueSemantic + defensiveCopy + stableIdentity
    }

    private static func valueSemanticJob(
        _ candidate: ValueSemanticCandidate,
        moduleName: String,
        testable: Bool
    ) -> VerifyJob {
        let reason = candidate.equatability != .equatable
            ? "not Equatable (the copy-mutate-compare law compares instances with ==)" : nil
        return job(
            candidate.typeName, at: candidate.location, surface: candidate.mutationSurface, gateReason: reason,
            passesDefaults: testable
        ) { passingDefaults in
            ValueSemanticStubEmitter.inputs(
                for: candidate, moduleName: moduleName, testable: testable, passingDefaults: passingDefaults
            )
            .map(ValueSemanticStubEmitter.emit)
        }
    }

    private static func defensiveCopyJob(
        _ candidate: DefensiveCopyCandidate,
        moduleName: String,
        testable: Bool
    ) -> VerifyJob {
        let reason = candidate.equatability != .equatable
            ? "not Equatable (the defensive-copy law compares instances with ==)" : nil
        return job(
            candidate.typeName, at: candidate.location, surface: candidate.mutationSurface, gateReason: reason,
            passesDefaults: testable
        ) { passingDefaults in
            DefensiveCopyStubEmitter.inputs(
                for: candidate, moduleName: moduleName, testable: testable, passingDefaults: passingDefaults
            )
            .map(DefensiveCopyStubEmitter.emit)
        }
    }

    private static func stableIdentityJob(
        _ candidate: StableIdentityCandidate,
        moduleName: String,
        testable: Bool
    ) -> VerifyJob {
        job(
            candidate.typeName, at: candidate.location, surface: candidate.mutationSurface, gateReason: nil,
            passesDefaults: testable
        ) { passingDefaults in
            StableIdentityStubEmitter.inputs(
                for: candidate, moduleName: moduleName, testable: testable, passingDefaults: passingDefaults
            )
            .map(StableIdentityStubEmitter.emit)
        }
    }

    /// The job for one candidate. `emit` writes its stub, with or without the calls that pass defaults.
    /// `passesDefaults` is `false` where the verifier can't see `internal` methods: a call that passes
    /// defaults to one could run a `public` overload.
    static func job(
        _ typeName: String,
        at location: SourceLocation,
        surface: [MutationMethod],
        gateReason: String?,
        passesDefaults: Bool = true,
        emit: (_ passingDefaults: Bool) -> String?
    ) -> VerifyJob {
        let stub = emit(passesDefaults)
        let defaultedCalls = surface.calls(passingDefaults: passesDefaults)
            .filter { $0.parameterCount > 0 }
            .map { "\($0.name)(\(($0.arguments ?? []).map(\.text).joined(separator: ", ")))" }
        return VerifyJob(
            typeName: typeName,
            location: location,
            stub: stub,
            notVerifiableReason: stub == nil
                ? gateReason ?? "no mutation method the verifier can call with no arguments or its defaults" : nil,
            defaultedCalls: defaultedCalls,
            stubWithoutDefaults: defaultedCalls.isEmpty ? nil : emit(false)
        )
    }

    // MARK: - Shared verify loop

    private static func run(
        _ jobs: [VerifyJob],
        manifest: String,
        workParent: URL
    ) throws -> [ValueSemanticVerifyResult] {
        let workdir = workParent.appendingPathComponent("verifier")
        let sources = workdir.appendingPathComponent("Sources/SwiftInferVerifier")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try manifest.write(to: workdir.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        let mainFile = sources.appendingPathComponent("main.swift")
        return jobs.map { job in
            classify(job) { measure($0, workdir: workdir, mainFile: mainFile) }
        }
    }

    /// Measures `job` through `measure`: first without the calls that pass defaults, then, if that finds
    /// nothing, with them. The first keeps every leak and failure the type had without such calls: they
    /// can hide a leak by making the sequence that shows it rarer. The second can only add a leak, since
    /// a failure there is the calls' own (an actor, a trap on an empty value).
    static func classify(
        _ job: VerifyJob,
        measure: (String) -> ValueSemanticVerifyResult.Status
    ) -> ValueSemanticVerifyResult {
        guard let stub = job.stub else {
            return result(job, .notVerifiable(reason: job.notVerifiableReason ?? "not verify-ready"))
        }
        guard !job.defaultedCalls.isEmpty else { return result(job, measure(stub)) }
        let calls = job.defaultedCalls.map { "`\($0)`" }.joined(separator: ", ")
        if let without = job.stubWithoutDefaults {
            let status = measure(without)
            guard status == .verifiedSafe else { return result(job, status) }
        }
        let status = measure(stub)
        switch status {
        case .confirmedLeak, .verifiedSafe, .notVerifiable:
            return result(job, status, note: "with default arguments only: \(calls)")

        case .buildFailed(let detail), .error(let detail):
            guard job.stubWithoutDefaults == nil else {
                return result(job, .verifiedSafe, note: "left out, because the check failed with them: \(calls)")
            }
            // A failed build's detail can be a whole compiler command.
            let cause = detail.count > 200 ? "\(detail.prefix(200))…" : detail
            let reason = "the check failed with its only mutation calls, \(calls): \(cause)"
            return result(job, .notVerifiable(reason: reason))
        }
    }

    private static func measure(_ stub: String, workdir: URL, mainFile: URL) -> ValueSemanticVerifyResult.Status {
        do {
            try StubMarkers.onOwnLines(stub).write(to: mainFile, atomically: true, encoding: .utf8)
            let build = try VerifierSubprocess.runSwiftBuild(workdir: workdir)
            guard build.exitCode == 0 else {
                return .buildFailed(detail: excerpt(build.stderr))
            }
            return status(from: VerifyResultParser.parse(try VerifierSubprocess.runVerifierBinary(workdir: workdir)))
        } catch {
            return .error(reason: "\(error)")
        }
    }

    private static func status(from outcome: VerifyOutcome) -> ValueSemanticVerifyResult.Status {
        switch outcome {
        case .bothPass, .edgeCaseAdvisory, .edgePassTrapped, .edgePassTimedOut:
            return .verifiedSafe

        case .defaultFails(let detail):
            return .confirmedLeak(repro: detail.input)

        case .error(let reason):
            return .error(reason: reason)
        }
    }

    private static func result(
        _ job: VerifyJob,
        _ status: ValueSemanticVerifyResult.Status,
        note: String? = nil
    ) -> ValueSemanticVerifyResult {
        ValueSemanticVerifyResult(typeName: job.typeName, location: job.location, status: status, note: note)
    }

    private static func excerpt(_ stderr: String) -> String {
        let lines = stderr.split(separator: "\n").map(String.init).filter { !$0.isEmpty }
        return lines.suffix(3).joined(separator: " / ")
    }

    // MARK: - Verifier manifests

    static func selfContainedManifest(corpusRoot: URL, moduleName: String) -> String {
        manifest(packagePath: corpusRoot.path, packageIdentity: moduleName, moduleName: moduleName)
    }

    static func pathDependencyManifest(packagePath: URL, moduleName: String) -> String {
        manifest(packagePath: packagePath.path, packageIdentity: packagePath.lastPathComponent, moduleName: moduleName)
    }

    private static func manifest(packagePath: String, packageIdentity: String, moduleName: String) -> String {
        """
        // swift-tools-version: 6.1
        import PackageDescription
        let package = Package(
            name: "SwiftInferVerifier",
            platforms: [.macOS(.v14)],
            dependencies: [
                .package(path: "\(packagePath)"),
                \(VerifierWorkdir.swiftPropertyBasedDependencyLine),
                \(VerifierWorkdir.swiftPropertyLawsDependencyLine)
            ],
            targets: [
                .executableTarget(
                    name: "SwiftInferVerifier",
                    dependencies: [
                        .product(name: "\(moduleName)", package: "\(packageIdentity)"),
                        .product(name: "PropertyBased", package: "swift-property-based"),
                        .product(name: "PropertyLawKit", package: "SwiftPropertyLaws")
                    ]
                )
            ]
        )
        """
    }
}
