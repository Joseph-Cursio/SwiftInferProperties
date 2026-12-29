import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// `"."` has no absolute path once the working directory is deleted. Each command that looks for its package from
/// there climbed `..`, `../..` and so on, and never ended.
@Suite("A search from a deleted working directory ends")
struct DeletedWorkingDirectoryTests {

    /// A disk without files. A search that doesn't end is stopped: after 200 questions it finds everything.
    private final class EmptyDisk: FileSystemReader, @unchecked Sendable {
        private let lock = NSLock()
        private var asked = 0

        var isAskedTooOften: Bool { lock.withLock { asked > 200 } }

        func fileExists(atPath _: String) -> Bool {
            lock.withLock {
                asked += 1
                return asked > 200
            }
        }

        func contents(of _: URL) throws -> Data { throw CocoaError(.fileNoSuchFile) }
    }

    /// What `URL(fileURLWithPath:)` gives there. A test can't delete the directory that all tests share.
    private static let starts = [".", "..", "Sources/App", "../App"].compactMap(URL.init(string:))

    @Test("for the index, the config, the vocabulary and the stores", arguments: starts)
    func searches(start: URL) {
        let searches: [(EmptyDisk) -> URL?] = [
            { IndexStore.existingPath(startingFrom: start, fileSystem: $0) },
            { DirectoryAncestors.packageRoot(above: start, fileSystem: $0) },
            { ConfigLoader.load(startingFrom: start, fileSystem: $0).packageRoot },
            { PostAcceptanceOutcomesStore.load(startingFrom: start, fileSystem: $0).packageRoot },
            { DecisionsLoader.load(startingFrom: start, fileSystem: $0).packageRoot },
        ]
        for (index, search) in searches.enumerated() {
            let disk = EmptyDisk()
            #expect(search(disk) == nil, "search \(index) from \(start)")
            #expect(!disk.isAskedTooOften, "search \(index) from \(start)")
        }
        let disk = EmptyDisk()
        _ = VocabularyLoader.load(startingFrom: start, fileSystem: disk)
        #expect(!disk.isAskedTooOften, "vocabulary from \(start)")
    }

    @Test("the index is the one of the package around the folder")
    func index() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("index-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let sources = root.appendingPathComponent("Sources/App")
        let index = IndexStore.defaultPath(for: root)
        for directory in [sources, index.deletingLastPathComponent()] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data().write(to: index)
        #expect(IndexStore.existingPath(startingFrom: sources) == nil, "there is no manifest yet")
        try Data().write(to: root.appendingPathComponent("Package.swift"))
        let found = try #require(IndexStore.existingPath(startingFrom: sources))
        #expect(found.resolvingSymlinksInPath() == index.resolvingSymlinksInPath())
        try FileManager.default.removeItem(at: index)
        #expect(IndexStore.existingPath(startingFrom: sources) == nil, "there is no index any more")
    }

    @Test("the user is told that the working folder is gone")
    func warning() throws {
        #expect(SwiftInferCommand.workingFolderWarning(currentPath: "/tmp") == nil)
        let warning = try #require(SwiftInferCommand.workingFolderWarning(currentPath: ""))
        #expect(warning.hasPrefix("warning: the working folder was deleted"))
    }

    /// The index can name a file that is gone, by a path with `..` in it. If the old loop came back, this would hang.
    @Test("a recorded file that is gone, with `..` in its path, is looked for in the package")
    func recordedFile() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("recorded-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let here = root.appendingPathComponent("Here")
        let sources = here.appendingPathComponent("Sources/App")
        try FileManager.default.createDirectory(at: sources, withIntermediateDirectories: true)
        try Data().write(to: here.appendingPathComponent("Package.swift"))
        try Data().write(to: sources.appendingPathComponent("A.swift"))
        for recorded in ["/There/Old/../Sources/App/A.swift", "/Here/Old/../Sources/App/A.swift"] {
            let found = CurrentFingerprints.currentFile(for: root.path + recorded + ":1", packageRoot: here)
            #expect(found == sources.appendingPathComponent("A.swift").path, "\(recorded)")
        }
        let gone = root.path + "/Gone/../../B.swift"
        #expect(CurrentFingerprints.currentFile(for: gone + ":1", packageRoot: here) == gone)
    }
}
