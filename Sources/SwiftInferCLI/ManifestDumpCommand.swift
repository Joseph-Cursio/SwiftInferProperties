import Foundation

/// The argv for reading a package's manifest, in one place — because the interesting part is
/// not the subcommand, it is where SwiftPM is allowed to put its scratch directory.
///
/// ## The defect this closes
///
/// `swift package dump-package` creates `.build/` in the package it is pointed at —
/// `CACHEDIR.TAG`, `.lock`, `.buildSystem_debug` on the toolchain measured here. That is a
/// side effect nobody asked for: `discover` reads code and writes inside a documented
/// allowlist (PRD §16 #1), and three files appearing in the user's package because the tool
/// wanted to *read a manifest* is outside it.
///
/// It surfaced when #414's destination resolution made the accept path consult the manifest
/// on packages it previously never dumped, and `HardGuaranteeAllowlistTests` — whose whole
/// job is to catch a writeout escaping the allowlist — caught it immediately, in three
/// separate arms. It was already happening before that change on at least one path:
/// `LiftedDecisionsHardGuaranteeTests` had been failing on `.build/CACHEDIR.TAG` and
/// `.build/.buildSystem_debug`, and the guard was read as flaky rather than as right.
///
/// `--scratch-path` sends all of it somewhere else, verified: the fixture package keeps
/// exactly `Package.swift` and `Sources/`, and the scaffolding lands in the scratch directory
/// instead. The manifest JSON is unaffected — scratch is where build products go, and a dump
/// builds none.
enum ManifestDumpCommand {

    /// One directory per process, reused by each of its manifest reads, and removed when the process
    /// exits. SwiftPM locks the directory while it reads, so processes that shared one waited for each
    /// other, in unrelated packages too (#744).
    ///
    /// The UUID makes the name one nobody else has used, so removing it can't take anything this
    /// process didn't put there. A process that is killed leaves its directory to `make clean-temp`.
    ///
    /// SwiftPM also leaves an empty lock file named after the directory in `TMPDIR`, beside it. Giving
    /// SwiftPM the directory as its `TMPDIR` would catch that too, but its manifest cache is keyed on
    /// the variable: each run then compiled the manifest again, for half a second more, and added a
    /// row to the user's cache.
    static let scratchDirectory: URL = {
        let directory = temporaryDirectory(environment: ProcessInfo.processInfo.environment)
            .appendingPathComponent(
                "swift-infer-manifest-scratch-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)"
            )
        atexit { try? FileManager.default.removeItem(at: Self.scratchDirectory) }
        return directory
    }()

    /// `TMPDIR` where it is set, so that a caller can choose where a run puts its files. On macOS
    /// `FileManager.temporaryDirectory` doesn't read it.
    static func temporaryDirectory(environment: [String: String]) -> URL {
        guard let path = environment["TMPDIR"], !path.isEmpty else { return FileManager.default.temporaryDirectory }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }

    /// `swift package dump-package`, pointed at `packageRoot`, scratching elsewhere.
    static func argv(packageRoot: URL) -> [String] {
        [
            "swift", "package", "dump-package",
            "--package-path", packageRoot.path,
            "--scratch-path", scratchDirectory.path,
        ]
    }
}
