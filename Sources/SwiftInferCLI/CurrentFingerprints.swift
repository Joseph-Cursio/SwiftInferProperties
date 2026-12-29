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
        // Evidence is kept per law, so of two targets' rows for one it is about the `current` one.
        for entry in IndexStore.onePerLaw(index.interactionEntries) {
            let identity = VerifyEvidenceRecorder.normalizedIdentityHash(entry.identityHash)
            guard identities.contains(identity),
                  let file = currentFile(for: entry.location, packageRoot: packageRoot) else { continue }
            result[identity] = InteractionSubjectFingerprint.of(location: file)
        }
        let entries = Dictionary(
            IndexStore.onePerLaw(index.entries).map {
                (VerifyEvidenceRecorder.normalizedIdentityHash($0.identityHash), $0)
            }
        ) { first, _ in first }.filter { identities.contains($0.key) }
        guard !entries.isEmpty else { return result }
        let files = entries.compactMapValues { entry in
            currentFile(for: entry.location, packageRoot: packageRoot).map(resolved)
        }
        // A law read from a test has no fingerprint, and the test's own directory nothing to scan for.
        let recorded = entries.filter { $0.value.evidenceFingerprint != nil }.compactMap { files[$0.key] }
        let layout = SourceLayout(for: recorded, packageRoot: packageRoot)
        let scan = try Scan(of: Set(entries.keys), in: layout, diagnostics: diagnostics)
        for (identity, entry) in entries {
            result[identity] = scan.fingerprint(of: identity, entry, recordedIn: files[identity])
        }
        return result
    }

    static func resolved(_ file: String) -> String {
        URL(fileURLWithPath: file).resolvingSymlinksInPath().path
    }

    // MARK: - Where things are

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
        let url = URL(fileURLWithPath: file)
        // As it is written if it exists, so that `spelling` decides what a `..` after a symlink means.
        if FileManager.default.fileExists(atPath: url.path) { return spelling(url).pathComponents }
        let chain = DirectoryAncestors.chain(from: url)
        let missing = chain.prefix { !FileManager.default.fileExists(atPath: $0.path) }
        guard chain.indices.contains(missing.count) else { return url.pathComponents }
        return spelling(chain[missing.count]).pathComponents + missing.reversed().map(\.lastPathComponent)
    }

    /// Not just any `Package.swift`: a target can have a source file of that name.
    private static func hasManifest(_ directory: URL) -> Bool {
        ConstructionUniverse.holdsManifest(directory)
    }

    static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false
    }
}
