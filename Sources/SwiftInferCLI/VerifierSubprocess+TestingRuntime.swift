import Foundation

/// V1.53.A — where the checker finds the swift-testing runtime it links.
extension VerifierSubprocess {

    /// Cached toolchain testing-library directory (e.g.
    /// `<toolchain>/usr/lib/swift/macosx/testing`). Computed once on
    /// first access via `swift -print-target-info`; nil if the
    /// invocation fails, the JSON lacks `paths.runtimeResourcePath`,
    /// or the `macosx/testing` subdirectory doesn't exist. The cache
    /// matters at survey scale — without it, a 109-pick survey
    /// would shell out to `swift` 109 times.
    static let cachedTestingLibraryDirectory: String? = computeTestingLibraryDirectory()

    /// Cycle 110 (Blocker B) — toolchain directory containing
    /// `Testing.framework`. swift-testing migrated from `libTesting.dylib`
    /// (resolved via `DYLD_LIBRARY_PATH`, see `cachedTestingLibraryDirectory`)
    /// to a framework bundle, so `cachedTestingLibraryDirectory` is now
    /// `nil` on current toolchains and the verifier links
    /// `@rpath/Testing.framework`. A framework is found via
    /// `DYLD_FRAMEWORK_PATH`, not `DYLD_LIBRARY_PATH`. Cached like its
    /// sibling so a survey doesn't shell out per pick.
    static let cachedTestingFrameworkDirectory: String? = computeTestingFrameworkDirectory()

    /// Build a fresh subprocess environment with the toolchain's
    /// swift-testing runtime on the dynamic-loader search paths. Sets
    /// `DYLD_LIBRARY_PATH` (the `libTesting.dylib` form, V1.53.A) and
    /// `DYLD_FRAMEWORK_PATH` (the `Testing.framework` form, cycle-110
    /// Blocker B) — whichever the active toolchain ships. Existing
    /// entries are preserved (our entry first so it resolves missing
    /// libraries; the user's value still wins via later position).
    ///
    /// Returns the parent's full environment unchanged if neither dir is
    /// detectable, preserving graceful degradation on machines without
    /// the expected toolchain layout.
    static func environmentWithTestingRuntimePaths() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        if let libDir = cachedTestingLibraryDirectory {
            env["DYLD_LIBRARY_PATH"] = prepend(libDir, onto: env["DYLD_LIBRARY_PATH"])
        }
        if let frameworkDir = cachedTestingFrameworkDirectory {
            env["DYLD_FRAMEWORK_PATH"] = prepend(frameworkDir, onto: env["DYLD_FRAMEWORK_PATH"])
        }
        return env
    }

    /// Prepend `dir` to a colon-separated DYLD path, preserving any
    /// existing entries after it.
    private static func prepend(_ dir: String, onto existing: String?) -> String {
        if let existing, !existing.isEmpty { return "\(dir):\(existing)" }
        return dir
    }

    /// Locate the active Swift toolchain's testing-library directory.
    /// Implementation: shell out to `swift -print-target-info` (via
    /// `/usr/bin/env`) and parse the JSON for `paths.runtimeResourcePath`,
    /// then append `macosx/testing`. **Why not `xcrun --find swift`**:
    /// xcrun returns Xcode's default toolchain, which is *not* the
    /// toolchain `swift build` actually uses when the user has a
    /// custom toolchain installed via `swiftly` or `TOOLCHAINS`. The
    /// `swift -print-target-info` path reports the real runtime
    /// location, matching what the verifier binary was built against.
    /// Returns `nil` on any failure — caller falls back to inherited
    /// environment.
    ///
    /// **Deliberately silent, and reviewed as part of the 2026-08-09 silent-swallow sweep.**
    /// Every guard here is a legitimate *this toolchain is shaped differently* — no
    /// `-print-target-info`, no `runtimeResourcePath`, no `macosx/testing` directory — not an
    /// error to report. The fallback is inheriting the environment, which is what a normal
    /// toolchain wants anyway.
    ///
    /// That makes it the opposite case from the sites the sweep changed: there, an empty
    /// result was indistinguishable from a real answer and the caller drew a conclusion from
    /// it. Here the caller draws no conclusion — it falls back — so a line on every run with
    /// an unfamiliar toolchain would be noise, and noise is how a real warning gets skipped.
    private static func computeTestingLibraryDirectory() -> String? {
        guard let data = DrainedProcess.standardOutputViaEnv(["swift", "-print-target-info"]) else {
            return nil
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let paths = json["paths"] as? [String: Any],
              let runtimeResourcePath = paths["runtimeResourcePath"] as? String,
              !runtimeResourcePath.isEmpty else { return nil }
        let testingDir = URL(fileURLWithPath: runtimeResourcePath)
            .appendingPathComponent("macosx")
            .appendingPathComponent("testing")
        guard FileManager.default.fileExists(atPath: testingDir.path) else { return nil }
        return testingDir.path
    }

    /// Cycle 110 (Blocker B) — locate the directory containing
    /// `Testing.framework` for the active developer dir. `xcode-select -p`
    /// → `<Xcode>/Contents/Developer`; the framework ships under the macOS
    /// platform's framework dir (canonical) with a `Contents/SharedFrameworks`
    /// fallback. Returns the first candidate that actually contains
    /// `Testing.framework`, or `nil` (caller degrades to the inherited
    /// environment). Same "ask the active toolchain, don't hard-code"
    /// posture as `computeTestingLibraryDirectory`, for the framework form
    /// swift-testing migrated to.
    private static func computeTestingFrameworkDirectory() -> String? {
        guard let data = DrainedProcess.standardOutputViaEnv(["xcode-select", "-p"]) else {
            return nil
        }
        guard let developerDir = String(data: data, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !developerDir.isEmpty else {
            return nil
        }
        let developerURL = URL(fileURLWithPath: developerDir)
        let candidates = [
            developerURL
                .appendingPathComponent("Platforms/MacOSX.platform/Developer/Library/Frameworks"),
            // `<Xcode>/Contents/Developer` → `<Xcode>/Contents/SharedFrameworks`
            developerURL.deletingLastPathComponent().appendingPathComponent("SharedFrameworks"),
        ]
        for dir in candidates
        where FileManager.default.fileExists(
            atPath: dir.appendingPathComponent("Testing.framework").path
        ) {
            return dir.path
        }
        return nil
    }
}
