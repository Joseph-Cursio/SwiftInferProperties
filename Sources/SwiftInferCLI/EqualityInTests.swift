import Foundation
import SwiftInferCore

/// The types that the test target makes `Equatable` itself, or finds so in a target that it depends on. An
/// accepted test is written into that target, so it can compare them.
///
/// It takes as long as a scan, so it is read when a gate would turn a law down, and once.
final class EqualityInTests {

    private(set) lazy var names = UnequatableResultGate.equalityInTests(directories, typeNames: typeNames)

    private let packageRoot: URL
    private let generatedRoot: URL
    private let scannedDirectory: URL
    private let testDirectories: [URL]
    private let typeNames: ScannedTypeNames

    /// - Parameters:
    ///   - generatedRoot: where the tests are written.
    ///   - scannedDirectory: the sources that the gates know already.
    ///   - testDirectories: read when the manifest doesn't say which target the tests are written into.
    ///   - typeNames: tells what a protocol of the sources leads to.
    init(
        packageRoot: URL,
        generatedRoot: URL,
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
        let receiving = TestTargetScope.testTargetLocations(exercising: nil, packageRoot: packageRoot)
            .filter { Self.path(of: generatedRoot).hasPrefix(Self.path(of: $0.directory)) }
            .max { $0.directory.path.count < $1.directory.path.count }
        guard let receiving else {
            // An Xcode project has no manifest. `AppTests/Generated` is part of `AppTests` all the same.
            let around = generatedRoot.lastPathComponent == "Generated"
                ? generatedRoot.deletingLastPathComponent() : generatedRoot
            let isWhole = Self.path(of: packageRoot).hasPrefix(Self.path(of: around))
            return testDirectories + (isWhole ? [] : [around])
        }
        let dependencies = TestTargetScope.sourceTargets(reachedFrom: receiving.name, packageRoot: packageRoot)
            .filter { !Self.path(of: $0).hasPrefix(Self.path(of: scannedDirectory)) }
        return [receiving.directory] + dependencies
    }

    private static func path(of directory: URL) -> String {
        directory.standardizedFileURL.path + "/"
    }
}
