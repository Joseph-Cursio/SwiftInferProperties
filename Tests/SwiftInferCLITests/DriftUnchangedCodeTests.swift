import Foundation
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// A suggestion that `drift` grades as `discover --update-baseline` did hasn't become Strong since.
@Suite("drift says nothing about code that hasn't changed since the baseline")
struct DriftUnchangedCodeTests {

    private static let strong = "public struct Path: Equatable { public func normalized() -> Path { self } }"
    private static let likely = """
        public class Path: Equatable {
            public func normalized() -> Path { self }
            public static func == (one: Path, other: Path) -> Bool { true }
        }
        """

    /// The drift warnings about `target`, right after the baseline is written from a scan of `scanned`.
    private static func warnings(
        package: [String: String],
        links: [String: String] = [:],
        scanning scanned: String = "Sources/Demo",
        seeds: SeedManifest? = nil,
        of target: String = "Sources/Demo"
    ) throws -> (baseline: [Tier], warnings: [String]) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("unchanged-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let manifest = ["Package.swift": "// swift-tools-version:6.1\n"]
        for (path, text) in package.merging(manifest, uniquingKeysWith: { mine, _ in mine }) {
            let file = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        for (link, folder) in links {
            try FileManager.default.createSymbolicLink(
                at: root.appendingPathComponent(link), withDestinationURL: root.appendingPathComponent(folder)
            )
        }
        try SwiftInferCommand.Discover.run(
            directory: root.appendingPathComponent(scanned), output: DPRecordingOutput(), updateBaseline: true,
            seedManifest: seeds, diagnostics: DPRecordingDiagnosticOutput()
        )
        let diagnostics = DPRecordingDiagnosticOutput()
        try SwiftInferCommand.Drift.run(
            directory: root.appendingPathComponent(target),
            output: DPRecordingOutput(),
            diagnostics: diagnostics
        )
        return (
            BaselineLoader.load(startingFrom: root).baseline.entries.map(\.tier),
            diagnostics.lines.filter { $0.hasPrefix("warning: drift:") }
        )
    }

    /// PropertyLawKit found the type's `==` broken, which takes 45 points off the 95 that it has with a test.
    @Test("with a result of PropertyLawKit that lowers the score", arguments: ["Sources/Demo", "Sources"])
    func kitEvidence(scanned: String) throws {
        let failed = #"{"typeName":"Path","law":"Equatable.symmetry","outcome":"failed","tier":"strict"}"#
        let result = try Self.warnings(
            package: [
                "Sources/Demo/Path.swift":
                    "public struct Path: Equatable { public static func normalize(_ path: Path) -> Path { path } }",
                "Sources/Other/Other.swift": "public struct Other {}",
                "Tests/DemoTests/PathTests.swift": """
                    import Testing
                    @testable import Demo
                    @Test func idempotent() {
                        let path = Path()
                        #expect(Path.normalize(Path.normalize(path)) == Path.normalize(path))
                    }
                    """,
                ".swiftinfer/kit-evidence.json": #"{"outcomes":[\#(failed)]}"#,
            ],
            scanning: scanned
        )
        #expect(result.baseline == [.likely], "\(result)")
        #expect(result.warnings.isEmpty, "\(result)")
    }

    /// The two targets' laws share an identity, or only their types share a name. Each makes the one in `Demo` score
    /// lower in a scan of both than it does in a scan of `Demo`.
    @Test("with a namesake in another target", arguments: [
        ("Apart", likely), ("Later", likely), ("Apart", "public class Path {}"), ("Later", "public class Path {}"),
    ])
    func namesakeInAnotherTarget(other: String, source: String) throws {
        let result = try Self.warnings(
            package: ["Sources/Demo/Path.swift": Self.strong, "Sources/\(other)/Path.swift": source],
            scanning: "Sources"
        )
        #expect(result.baseline == [.strong], "\(result)")
        #expect(result.warnings.isEmpty, "\(result)")
    }

    /// `drift --target Demo` asks the manifest where the target is. First its law scores lower in a scan of both
    /// targets, then such a scan leaves it out.
    /// `discover` without a target takes `Sources/Feature` for one.
    @Test("with targets that are deeper in Sources", arguments: [
        (strong, "public class Path {}"), (printing, "public func record(_ count: Int) { print(count) }"),
    ], ["Sources", "Sources/Feature", "."])
    func deeperTargets(code: (source: String, other: String), scanned: String) throws {
        let manifest = """
            // swift-tools-version:6.1
            import PackageDescription
            let package = Package(name: "P", targets: [
                .target(name: "Helpers", path: "Sources/Feature/Helpers"),
                .target(name: "Demo", dependencies: ["Helpers"], path: "Sources/Feature/Demo"),
            ])
            """
        let result = try Self.warnings(
            package: [
                "Package.swift": manifest, "Sources/Feature/Demo/Path.swift": code.source,
                "Sources/Feature/Helpers/Other.swift": code.other,
            ],
            scanning: scanned, of: "Sources/Feature/Demo"
        )
        #expect(result.baseline == [.strong] && result.warnings.isEmpty, "\(result)")
    }

    /// The tests that are read depend on the name of the scanned folder, and only those of `Demo` are in `Checks`.
    @Test("with one target whose tests are elsewhere")
    func testsElsewhere() throws {
        let manifest = """
            // swift-tools-version:6.1
            import PackageDescription
            let package = Package(name: "P", targets: [
                .target(name: "Demo"), .testTarget(name: "DemoChecks", dependencies: ["Demo"], path: "Checks"),
            ])
            """
        let result = try Self.warnings(
            package: [
                "Package.swift": manifest,
                "Tests/Notes.swift": "",
                "Sources/Demo/Path.swift": """
                    public class Path: Equatable {
                        public static func normalize(_ path: Path) -> Path { path }
                        public static func == (one: Path, other: Path) -> Bool { true }
                    }
                    """,
                "Checks/PathTests.swift": """
                    import Testing
                    @testable import Demo
                    @Test func idempotent() {
                        let path = Path()
                        #expect(Path.normalize(Path.normalize(path)) == Path.normalize(path))
                    }
                    """,
            ],
            scanning: "Sources"
        )
        #expect(result.baseline == [.strong] && result.warnings.isEmpty, "\(result)")
    }

    /// `Sources/Demo` holds two targets, and `drift --target Demo` scans it all the same. Only that scan shows the
    /// round trip: one of everything knows what `record` does.
    @Test("with a target that isn't where its name says", arguments: ["Sources", "."])
    func folderNamedLikeTarget(scanned: String) throws {
        let manifest = """
            // swift-tools-version:6.1
            import PackageDescription
            let package = Package(name: "P", targets: [
                .target(name: "Helpers"), .target(name: "Types", path: "Sources/Demo/Types"),
                .target(name: "Demo", dependencies: ["Helpers", "Types"], path: "Sources/Demo/Core"),
                .testTarget(name: "DemoTests", dependencies: ["Demo", "Types"]),
            ])
            """
        let result = try Self.warnings(
            package: [
                "Package.swift": manifest,
                "Sources/Demo/Types/Item.swift": """
                    public struct Item: Equatable { public var n = 0 }
                    public struct Blob: Equatable { public var n = 0 }
                    public func decode(_ blob: Blob) -> Item { Item(n: blob.n) }
                    """,
                "Sources/Helpers/Log.swift": "public func record() { print(1) }",
                "Sources/Demo/Core/Encode.swift":
                    "public func encode(_ item: Item) -> Blob { record(); return Blob(n: item.n) }",
                "Tests/DemoTests/TripTests.swift": """
                    import Testing
                    @testable import Demo
                    @Test func trip() {
                        let item = Item()
                        #expect(decode(encode(item)) == item)
                    }
                    """,
            ],
            scanning: scanned
        )
        #expect(result.baseline.contains(.strong) && result.warnings.isEmpty, "\(result)")
    }

    @Test("with a manifest that can't be read, or a test target", arguments: [
        ("Sources/Demo", "Sources/Apart", "not Swift"),
        ("Tests/DemoTests", "Sources/Demo", """
            // swift-tools-version:6.1
            import PackageDescription
            let package = Package(name: "P", targets: [.target(name: "Demo"), .testTarget(name: "DemoTests")])
            """),
    ])
    func wholePackage(target: String, other: String, manifest: String) throws {
        let result = try Self.warnings(
            package: [
                "Package.swift": manifest, "\(target)/Path.swift": Self.strong,
                "\(other)/Path.swift": "public class Path {}",
            ],
            scanning: ".", of: target
        )
        #expect(result.baseline == [.strong] && result.warnings.isEmpty, "\(result)")
    }

    @Test("with a link to Sources")
    func linkToSources() throws {
        let result = try Self.warnings(
            package: ["Sources/Demo/Path.swift": Self.strong, "Sources/Apart/Path.swift": "public class Path {}"],
            links: ["Link": "Sources"], scanning: "Link"
        )
        #expect(result.baseline == [.strong] && result.warnings.isEmpty, "\(result)")
    }

    /// `record` writes to the console. A scan of `Demo` doesn't know that, and shows the law.
    private static let printing = """
        import Helpers
        public struct Path: Equatable { var n = 0; public func normalized() -> Path { record(n); return self } }
        """

    @Test("with a law that only a scan of its target shows", arguments: [
        "Sources/Helpers/Log.swift", "Sources/Log.swift",
    ])
    func shownByTarget(helper: String) throws {
        let package = [
            "Sources/Demo/Path.swift": Self.printing, helper: "public func record(_ count: Int) { print(count) }",
        ]
        let result = try Self.warnings(package: package, scanning: "Sources")
        #expect(result.baseline == [.strong] && result.warnings.isEmpty, "\(result)")
        // Nothing but the seeds' laws was asked for.
        let seed = SeedManifest.Seed(file: "Other.swift", line: 1, symbol: "other")
        let seeded = try Self.warnings(package: package, scanning: "Sources", seeds: SeedManifest(seeds: [seed]))
        #expect(seeded.baseline.isEmpty, "\(seeded)")
    }

    /// The one in `Demo` can be SwiftUI's, or the target's own.
    @Test("with a type in another target that can't be compared", arguments: [
        "import SwiftUI", "public enum Path { case left, right }",
    ])
    func incomparableNamesake(path: String) throws {
        let normalize = "\npublic enum Draw { public static func normalize(_ path: Path) -> Path { path } }"
        let result = try Self.warnings(
            package: ["Sources/Demo/Path.swift": path + normalize, "Sources/Apart/Path.swift": "struct Path {}"],
            scanning: "Sources"
        )
        #expect(result.baseline == [.strong] && result.warnings.isEmpty, "\(result)")
    }

    /// The manifest has one target, so no scan of a target shows the law, and it isn't written down. It is new once
    /// `Item` can be compared.
    @Test("with a type in another folder of the target")
    func otherFolder() throws {
        let result = try Self.warnings(
            package: [
                "Package.swift": """
                    // swift-tools-version:6.1
                    import PackageDescription
                    let package = Package(name: "P", targets: [.target(name: "All", path: "Sources")])
                    """,
                "Sources/Models/Item.swift": "public struct Item { var n = 0 }",
                "Sources/Demo/Draw.swift":
                    "public enum Draw { public static func normalize(_ item: Item) -> Item { item } }",
            ],
            scanning: "Sources", of: "Sources"
        )
        #expect(result.baseline.isEmpty && result.warnings.isEmpty, "\(result)")
    }

    @Test("and one that is Likely in every scan is written down as Likely")
    func likelyStaysLikely() throws {
        let result = try Self.warnings(
            package: ["Sources/Demo/Path.swift": Self.likely, "Sources/Apart/Other.swift": "public struct Other {}"],
            scanning: "Sources"
        )
        #expect(result.baseline == [.likely] && result.warnings.isEmpty, "\(result)")
    }
}
