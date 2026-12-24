import Foundation
import SwiftInferCore
import SwiftInferTemplates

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
        guard !locations.isEmpty else { return result }
        let layout = SourceLayout(for: Array(locations.values), packageRoot: packageRoot)
        let copies = try copies(of: Set(locations.keys), in: layout, diagnostics: diagnostics)
        for (identity, location) in locations {
            let law = currentLaw(
                at: currentFile(for: location, packageRoot: packageRoot), among: copies[identity] ?? [], layout: layout
            )
            if let law { result[identity] = law.fingerprint }
        }
        return result
    }

    // MARK: - Scans

    /// One statement of a law in the current source. Two targets can each hold one, with one identity.
    private struct Copy {
        let fingerprint: String
        /// The file its first subject is in, symlinks resolved.
        let file: String
        /// Whether `discover` would still propose it. A subject that became impure isn't.
        let isProposed: Bool
    }

    /// Every copy of each law in `identities`, from the scan `discover` makes. Nothing is written.
    private static func copies(
        of identities: Set<String>, in layout: SourceLayout, diagnostics: any DiagnosticOutput
    ) throws -> [String: [Copy]] {
        var purity: PackagePurity?
        var scans: [SwiftInferCommand.Discover.PipelineResult] = []
        for root in layout.roots {
            // One table for the whole package, unless a root belongs to another one.
            if purity?.covers(root) != true { purity = PackagePurity.forJudging(directory: root) }
            scans.append(try SwiftInferCommand.Discover.collectVisibleSuggestions(
                directory: root, diagnostics: diagnostics, includePossible: SettingOverride(true), purity: purity
            ))
        }
        // Each scan knows which functions are impure in its own directory. Code in one target can
        // call into another, so the check is made again over all of them.
        let summaries = PackagePurityJoin.applied(
            to: scans.flatMap(\.summaries).filter { layout.builds(resolved($0.location.file)) }
        )
        var found: [String: [Copy]] = [:]
        for scan in scans {
            let byLocation = SubjectFingerprint.byLocation(scan.summaries)
            let laws = scan.everyCopy.filter { identities.contains($0.identity.normalized) }
            for law in TemplateRegistry.applyImpureSubjectVeto(to: laws, summaries: summaries) {
                guard let file = law.evidence.first?.location.file,
                      let fingerprint = SubjectFingerprint.forSuggestion(law, byLocation: byLocation) else { continue }
                found[law.identity.normalized, default: []].append(
                    Copy(fingerprint: fingerprint, file: resolved(file), isProposed: law.score.tier != .suppressed)
                )
            }
        }
        return found
    }

    /// The copy in the file the index recorded, else one that moved to another file the package
    /// builds. `nil` when there is neither, or when the copy in that file isn't proposed any more:
    /// a copy elsewhere says nothing about it.
    private static func currentLaw(at file: String?, among copies: [Copy], layout: SourceLayout) -> Copy? {
        let recorded = file.map(resolved)
        let own = copies.filter { $0.file == recorded }
        guard own.isEmpty else { return own.allSatisfy(\.isProposed) ? own.first : nil }
        return copies.first { $0.isProposed && layout.builds($0.file) }
    }

    private static func resolved(_ file: String) -> String {
        URL(fileURLWithPath: file).resolvingSymlinksInPath().path
    }

    // MARK: - Where things are

    /// The directory to scan for a law: `Sources`, the top-level directory a manifest's `path:`
    /// names, or the package root for a file directly in it. A law read from a test is about code
    /// in the sources.
    static func scanRoot(for location: String, packageRoot: URL) -> URL {
        let sources = packageRoot.appendingPathComponent("Sources")
        guard let file = InteractionSubjectFingerprint.filePath(fromLocation: location),
              let path = pathInPackage(of: file, packageRoot: packageRoot), path.first != "Tests"
        else { return sources }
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

    /// Not just any `Package.swift`: a target can have a source file of that name.
    private static func hasManifest(_ directory: URL) -> Bool {
        ConstructionUniverse.holdsManifest(directory)
    }

    static func isSymbolicLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false
    }
}
