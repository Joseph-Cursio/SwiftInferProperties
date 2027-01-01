import Foundation
import SwiftInferCore

/// Where the files that index rows name are now. A row records an absolute path, so in a package
/// that was moved, copied or renamed it still names the old one (`CurrentFingerprints.currentFile`).
struct IndexedLocations {
    let packageRoot: URL

    /// `nil` when the file is gone, and for a row that names none: a law read from a test can have
    /// only a placeholder for a location.
    func file(of location: String) -> String? {
        guard Self.namesFile(location),
              let file = CurrentFingerprints.currentFile(for: location, packageRoot: packageRoot),
              FileManager.default.fileExists(atPath: file) else { return nil }
        return file
    }

    func isGone(_ location: String) -> Bool {
        Self.namesFile(location) && file(of: location) == nil
    }

    /// The target whose directory the file is in. `nil` for a file in none, such as a test.
    func target(of location: String) -> String? {
        file(of: location).flatMap { VerifyTargetInference.moduleForIndexing(location: $0, packageRoot: packageRoot) }
    }

    /// Whether `target` still has the file. Where `target(of:)` doesn't know, as for a file in a
    /// test target, the target's own directory is asked, and so it is when that is a symlink: two
    /// targets can be one directory.
    func owns(_ target: String, _ location: String) -> Bool {
        let known = self.target(of: location)
        if known == target { return true }
        guard let file = file(of: location), let directory = directory(of: target),
              known == nil || CurrentFingerprints.isSymbolicLink(directory) else { return false }
        let written = URL(fileURLWithPath: file).standardizedFileURL.path
        return written.hasPrefix(directory.standardizedFileURL.path + "/")
            || CurrentFingerprints.resolved(file).hasPrefix(CurrentFingerprints.resolved(directory.path) + "/")
    }

    /// The directory of a target of any kind. The manifest is asked first when it places targets
    /// itself: `Sources/Old` can then be the directory of `New`, and `Tests/Core` hold the tests of a
    /// `Core` that is elsewhere. Otherwise last, since asking runs SwiftPM.
    func directory(of target: String) -> URL? {
        func declared() -> URL? { TargetDirectory.manifestDirectory(for: target, packageRoot: packageRoot) }
        guard placesTargets else { return conventionalDirectory(target) ?? declared() }
        if let directory = declared() { return directory }
        let targets = TargetIsolation.declaredTargetDirectories(packageRoot: packageRoot)
        return targets.isEmpty || targets.contains { $0.name == target } ? conventionalDirectory(target) : nil
    }

    /// Whether `name` is `target`'s own in the code at `location`, or to other targets if that is `nil`
    /// (`FunctionScanner.declares`).
    func declares(_ name: String, in target: String, seenFrom location: String?) -> Bool {
        guard let directory = directory(of: target) else { return false }
        let source = location.flatMap(file).map { URL(fileURLWithPath: $0) }
        return FunctionScanner.declares(name, in: directory, seenFrom: source)
    }

    /// The target that `name` stands for when it isn't a target's own: its module, as `my_core` is
    /// `my-core`'s, or its directory, as in `index --target System` for `Sources/System`.
    func targetName(_ name: String) -> String {
        let conventional = conventionalDirectory(name)
        guard placesTargets || conventional == nil else { return name }
        let targets = TargetIsolation.declaredTargetDirectories(packageRoot: packageRoot)
        guard !targets.contains(where: { $0.name == name }) else { return name }
        let found = targets.first { Self.module($0.name) == name } ?? targets.first { target in
            conventional.map { CurrentFingerprints.resolved($0.path) }
                == CurrentFingerprints.resolved(packageRoot.appendingPathComponent(target.path).path)
        }
        return found?.name ?? name
    }

    /// The name that code imports a target by.
    static func module(_ target: String) -> String {
        String(target.map { $0.isLetter || $0.isNumber ? $0 : "_" })
    }

    /// Whether `index --target` would find the law in `target`. `true` when its code can't be read,
    /// since a caller that hears `false` runs another target's row.
    func states(_ identityHash: String, in target: String) -> Bool {
        guard let directory = directory(of: target) else { return false }
        guard let found = try? SwiftInferCommand.Discover.collectVisibleSuggestions(
            directory: directory, diagnostics: Unheard(), includePossible: SettingOverride(true)
        ) else { return true }
        return found.suggestions.contains { law in
            law.identity.display == identityHash
                && law.evidence.first.map { owns(target, "\($0.location)") } == true
        }
    }

    /// The modules whose code `target` gives to those that import it: its own `@_exported import`s,
    /// and those modules' in turn.
    func exportedModules(of target: String) -> Set<String> {
        var found: Set<String> = []
        var unread = [target]
        while let next = unread.popLast() {
            guard let directory = directory(of: targetName(next)) else { continue }
            let folder = URL(fileURLWithPath: CurrentFingerprints.resolved(directory.path))
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
            for case let file as URL in files ?? .init() where file.pathExtension == "swift" {
                let code = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
                for line in code.matches(of: /(?m)^\s*@_exported\s+(?:public\s+)?import\s+(\w+)/) {
                    let module = String(line.output.1)
                    if found.insert(module).inserted { unread.append(module) }
                }
            }
        }
        return found
    }

    private var placesTargets: Bool { VerifyTargetInference.manifestMayRelocateTargets(packageRoot: packageRoot) }

    private func conventionalDirectory(_ target: String) -> URL? {
        ["Sources", "Tests"]
            .map { packageRoot.appendingPathComponent($0).appendingPathComponent(target) }
            .first(where: TargetDirectory.isDirectory)
    }

    private static func namesFile(_ location: String) -> Bool {
        VerifyTargetInference.sourcePath(from: location).hasSuffix(".swift")
    }

    /// `index` gives this scan's warnings when it is run.
    private struct Unheard: DiagnosticOutput {
        func writeDiagnostic(_: String) { /* see above */ }
    }
}
