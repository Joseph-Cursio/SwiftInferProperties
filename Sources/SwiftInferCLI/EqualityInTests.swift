import Foundation
import SwiftInferCore

/// The types that the test target makes `Equatable` itself, or finds so in a target that it depends on. An
/// accepted test is written into that target, so it can compare them. `discover` doesn't know that target yet, and
/// asks about all of those that it reads tests from.
///
/// It takes as long as a scan, so it is read when a gate would turn a law down, and once.
final class EqualityInTests {

    private(set) lazy var names = UnequatableResultGate.equalityInTests(directories, typeNames: typeNames)

    private let packageRoot: URL
    private let generatedRoot: URL?
    private let scannedDirectory: URL
    private let testDirectories: [URL]
    private let typeNames: ScannedTypeNames

    /// - Parameters:
    ///   - generatedRoot: where the tests are written, or `nil` when that is not known.
    ///   - scannedDirectory: the sources that the gates know already.
    ///   - testDirectories: read when `generatedRoot` is `nil`, or the manifest doesn't say which target it is in.
    ///   - typeNames: tells what a protocol of the sources leads to.
    init(
        packageRoot: URL,
        generatedRoot: URL?,
        scannedDirectory: URL,
        testDirectories: [URL],
        typeNames: ScannedTypeNames
    ) {
        self.packageRoot = packageRoot
        self.generatedRoot = generatedRoot
        self.scannedDirectory = scannedDirectory
        self.testDirectories = testDirectories
        self.typeNames = typeNames
    }

    private var directories: [URL] {
        // A package without tests has the scanned sources for its test directory. Asking its manifest takes half a
        // second, and there is nothing to ask about.
        let tests = testDirectories.filter { Self.path(of: $0) != Self.path(of: scannedDirectory) }
        if generatedRoot == nil, tests.isEmpty { return [] }
        let targets = TestTargetScope.testTargetLocations(exercising: nil, packageRoot: packageRoot)
        guard let generatedRoot else {
            let read = targets.filter { target in
                tests.contains { Self.path(of: target.directory).hasPrefix(Self.path(of: $0)) }
            }
            return tests + dependencies(of: read.map(\.name))
        }
        let receiving = targets
            .filter { Self.path(of: generatedRoot).hasPrefix(Self.path(of: $0.directory)) }
            .max { $0.directory.path.count < $1.directory.path.count }
        guard let receiving else {
            // An Xcode project has no manifest. `AppTests/Generated` is part of `AppTests` all the same.
            let around = generatedRoot.lastPathComponent == "Generated"
                ? generatedRoot.deletingLastPathComponent() : generatedRoot
            let isWhole = Self.path(of: packageRoot).hasPrefix(Self.path(of: around))
            return testDirectories + (isWhole ? [] : [around])
        }
        return [receiving.directory] + dependencies(of: [receiving.name])
    }

    private func dependencies(of targets: [String]) -> [URL] {
        guard !targets.isEmpty else { return [] }
        return TestTargetScope.sourceTargets(reachedFrom: targets, packageRoot: packageRoot)
            .filter { !Self.path(of: $0).hasPrefix(Self.path(of: scannedDirectory)) }
    }

    private static func path(of directory: URL) -> String {
        directory.standardizedFileURL.path + "/"
    }
}
