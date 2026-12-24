import Foundation
import SwiftInferCore

/// What each indexed law's subject looks like in the source right now, for a reader of the index
/// that must not repeat a verdict about code that has changed.
///
/// The index can't answer this. Its fingerprints are as old as the last `swift-infer index`, and it
/// keeps rows for laws no later scan found, so a deleted function would still look unchanged.
enum CurrentFingerprints {

    /// Keyed by normalized identity. A law missing from the result can't be matched to any code.
    static func of(
        _ index: IndexStore.Index,
        checking identities: Set<String>,
        packageRoot: URL,
        diagnostics: any DiagnosticOutput
    ) throws -> [String: String] {
        var result: [String: String] = [:]
        for entry in index.interactionEntries {
            let identity = VerifyEvidenceRecorder.normalizedIdentityHash(entry.identityHash)
            guard identities.contains(identity),
                  let file = currentFile(for: entry.location, packageRoot: packageRoot) else { continue }
            result[identity] = InteractionSubjectFingerprint.of(location: file)
        }
        let locations = Dictionary(
            index.entries.map { (VerifyEvidenceRecorder.normalizedIdentityHash($0.identityHash), $0.location) }
        ) { first, _ in first }.filter { identities.contains($0.key) }
        var scans = Scans(diagnostics: diagnostics)
        let found = try currentLaws(locations, packageRoot: packageRoot, scans: &scans)
        for (identity, laws) in found {
            guard let location = locations[identity] else { continue }
            let own = try ownLaw(identity, at: location, among: laws, packageRoot: packageRoot, scans: &scans)
            result[identity] = (own ?? laws[0]).fingerprint
        }
        return result
    }

    // MARK: - Scans

    /// A law as a scan of the current source found it.
    private struct Law {
        let fingerprint: String
        /// The file its first subject is in, symlinks resolved.
        let file: String?
    }

    /// The scan and the rule `discover` checks its own evidence with. Nothing is written, and a
    /// directory is scanned once.
    private struct Scans {
        let diagnostics: any DiagnosticOutput
        private var done: [URL: [String: Law]] = [:]

        init(diagnostics: any DiagnosticOutput) { self.diagnostics = diagnostics }

        mutating func laws(in root: URL) throws -> [String: Law] {
            if let laws = done[root] { return laws }
            guard FileManager.default.fileExists(atPath: root.path) else { return [:] }
            let pipeline = try SwiftInferCommand.Discover.collectVisibleSuggestions(
                directory: root, diagnostics: diagnostics, includePossible: SettingOverride(true)
            )
            let fingerprints = SwiftInferCommand.Discover.fingerprintsByIdentity(
                for: pipeline.suggestions, summaries: pipeline.summaries
            )
            var laws: [String: Law] = [:]
            for suggestion in pipeline.suggestions {
                guard let fingerprint = fingerprints[suggestion.identity.normalized] else { continue }
                let file = suggestion.evidence.first
                    .flatMap { InteractionSubjectFingerprint.filePath(fromLocation: "\($0.location)") }
                laws[suggestion.identity.normalized] = Law(
                    fingerprint: fingerprint,
                    file: file.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path }
                )
            }
            done[root] = laws
            return laws
        }
    }

    /// Every law of `locations` the source still has, from scans wide enough to see what its code
    /// calls: one that calls an impure function in another target isn't proposed any more.
    private static func currentLaws(
        _ locations: [String: String], packageRoot: URL, scans: inout Scans
    ) throws -> [String: [Law]] {
        guard !locations.isEmpty else { return [:] }
        var found: [String: [Law]] = [:]
        func look(in root: URL) throws {
            for (identity, law) in try scans.laws(in: root) where locations[identity] != nil {
                found[identity, default: []].append(law)
            }
        }
        let sources = packageRoot.appendingPathComponent("Sources")
        let roots = Set(locations.values.map { scanRoot(for: $0, packageRoot: packageRoot) } + [sources])
        for root in roots.sorted(by: { $0.path < $1.path }) { try look(in: root) }
        // Targets kept outside `Sources` have no common directory but the package's own.
        if found.count < locations.count, roots.count > 1, !roots.contains(packageRoot) {
            let known = found
            try look(in: packageRoot)
            found.merge(known) { _, known in known }
        }
        return found
    }

    /// Two targets can hold laws with one identity, and a wide scan keeps only the first. So when
    /// the law it kept is in another file, look again beside the one that was indexed. `nil` when
    /// the law isn't there: it moved, and wherever it is now will do.
    ///
    /// The narrow scan doesn't see what the code calls in other targets, so of two such laws, one
    /// that became impure that way can still look current.
    private static func ownLaw(
        _ identity: String, at location: String, among laws: [Law], packageRoot: URL, scans: inout Scans
    ) throws -> Law? {
        guard let file = currentFile(for: location, packageRoot: packageRoot),
              FileManager.default.fileExists(atPath: file) else { return nil }
        let resolved = URL(fileURLWithPath: file).resolvingSymlinksInPath().path
        if let own = laws.first(where: { $0.file == resolved }) { return own }
        let widest = scanRoot(for: location, packageRoot: packageRoot).standardizedFileURL
        // Upwards, since a law can name functions in two files.
        for directory in DirectoryAncestors.chain(from: URL(fileURLWithPath: file).deletingLastPathComponent()) {
            guard directory.path.hasPrefix(widest.path + "/") else { return nil }
            if let law = try scans.laws(in: directory)[identity], law.file == resolved { return law }
        }
        return nil
    }

    // MARK: - Where things are

    /// The directory to scan for a law: `Sources`, the top-level directory a manifest's `path:`
    /// names, or the package root for a file directly in it.
    static func scanRoot(for location: String, packageRoot: URL) -> URL {
        let sources = packageRoot.appendingPathComponent("Sources")
        guard let file = InteractionSubjectFingerprint.filePath(fromLocation: location),
              let path = pathInPackage(of: file, packageRoot: packageRoot) else { return sources }
        guard path.count > 1 else { return packageRoot }
        guard path[0] == "Sources" else { return packageRoot.appendingPathComponent(path[0]) }
        // A scan follows a symlink only where it starts.
        let target = sources.appendingPathComponent(path[1])
        return path.count > 2 && isSymbolicLink(target) ? target : sources
    }

    /// Where an indexed file is now. The index records absolute paths, so in a copied package they
    /// still name the original, whose code says nothing about the copy.
    ///
    /// `nil` when the file belonged to another package and this one has no such file. A file that
    /// belongs to no package, or an index that does, leaves only the recorded path to read.
    static func currentFile(for location: String, packageRoot: URL) -> String? {
        guard let file = InteractionSubjectFingerprint.filePath(fromLocation: location) else { return nil }
        if let path = pathInPackage(of: file, packageRoot: packageRoot) {
            return path.reduce(packageRoot) { $0.appendingPathComponent($1) }.path
        }
        let directory = URL(fileURLWithPath: file).deletingLastPathComponent()
        let belongsElsewhere = hasManifest(packageRoot)
            && SwiftInferCommand.Verify.findPackageRoot(startingFrom: directory) != nil
        return belongsElsewhere ? nil : file
    }

    /// The path components of `file` below the package root, there or in the package it was copied from.
    private static func pathInPackage(of file: String, packageRoot: URL) -> [String]? {
        func exists(_ path: [String]) -> Bool {
            let candidate = path.reduce(packageRoot) { $0.appendingPathComponent($1) }
            return FileManager.default.fileExists(atPath: candidate.path)
        }
        // As written first: a symlink below the root (`Sources` itself, say) would resolve out of it.
        let written = components(of: file) { $0.standardizedFileURL }
        let resolved = components(of: file) { $0.resolvingSymlinksInPath() }
        let spellings = [
            (written, packageRoot.standardizedFileURL.pathComponents),
            (resolved, packageRoot.resolvingSymlinksInPath().pathComponents),
        ]
        if let (path, prefix) = spellings.first(where: { $0.starts(with: $1) }) {
            let inside = Array(path.dropFirst(prefix.count))
            // An index copied up from a checkout kept inside this one names the checkout's files.
            let checkout = inside.indices.dropFirst().last { end in
                hasManifest(inside[..<end].reduce(packageRoot) { $0.appendingPathComponent($1) })
            }
            let below = checkout.map { Array(inside[$0...]) }
            return below.flatMap { exists($0) ? $0 : nil } ?? inside
        }
        return pathThroughSymlink(to: resolved, packageRoot: packageRoot)
            // Longest first, so `Sources/App/Model.swift` is tried before `Model.swift`.
            ?? written.indices.dropFirst().map { Array(written[$0...]) }.first(where: exists)
    }

    /// The path of a file whose target directory is a symlink out of the package.
    private static func pathThroughSymlink(to file: [String], packageRoot: URL) -> [String]? {
        for parent in [["Sources"], []] {
            let directory = parent.reduce(packageRoot) { $0.appendingPathComponent($1) }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names.sorted() {
                let child = directory.appendingPathComponent(name)
                guard isSymbolicLink(child) else { continue }
                let target = child.resolvingSymlinksInPath().pathComponents
                if file.starts(with: target) { return parent + [name] + file.dropFirst(target.count) }
            }
        }
        return nil
    }

    /// The components of `file` in one spelling. `spelling` reads the disk, so it is given the
    /// nearest directory that exists: `/private/tmp` loses its prefix only while the path is there.
    private static func components(of file: String, spelling: (URL) -> URL) -> [String] {
        var existing = URL(fileURLWithPath: file)
        var rest: [String] = []
        while existing.path != "/", !FileManager.default.fileExists(atPath: existing.path) {
            rest.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        return spelling(existing).pathComponents + rest
    }

    private static func hasManifest(_ directory: URL) -> Bool {
        FileManager.default.fileExists(atPath: directory.appendingPathComponent("Package.swift").path)
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false
    }
}
