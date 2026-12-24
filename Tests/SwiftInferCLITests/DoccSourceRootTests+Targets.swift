import Foundation
@testable import SwiftInferCLI
import Testing

/// Which copy of a law counts, when a package has several or keeps its targets outside `Sources`.
extension DoccSourceRootTests {

    private static let coreAndModel = """
    .target(name: "Core", path: "Core"), .target(name: "Model", path: "Model"),
    .testTarget(name: "CoreTests")
    """

    @Test("a law that moved between targets kept outside Sources, or was renamed there, is still found")
    func movedOutsideSources() throws {
        let bodies = ["Core/TextTools.swift": Self.trims]
        try Self.withPackage(bodies, indexing: "Core", manifest: Self.coreAndModel) { root in
            let old = root.appendingPathComponent("Core/TextTools.swift")
            for path in ["Core/Text.swift", "Model/Text.swift"] {
                let new = root.appendingPathComponent(path)
                try Self.write(try String(contentsOf: old, encoding: .utf8), to: new)
                try FileManager.default.moveItem(at: old, to: root.appendingPathComponent("moved.txt"))
                try Self.expectPages(["TextTools.md"], ["--directory", root.path], "moved to \(path)")
                try FileManager.default.removeItem(at: new)
                try FileManager.default.moveItem(at: root.appendingPathComponent("moved.txt"), to: old)
            }
        }
    }

    /// The same law about old code, where `discover` never looks.
    @Test("a deleted or impure law isn't published from an old copy the package doesn't build", arguments: [
        ("Core", coreAndModel, "Examples/Demo/TextTools.swift"),
        ("Core", coreAndModel, "Tests/CoreTests/Fixtures/TextTools.swift"),
        ("", ".target(name: \"P\", path: \".\", exclude: [\"Old\"])", "Old/TextTools.swift"),
    ])
    func oldCopies(target: String, manifest: String, copy: String) throws {
        let path = target.isEmpty ? "TextTools.swift" : target + "/TextTools.swift"
        try Self.withPackage([path: Self.trims], indexing: target, manifest: manifest) { root in
            let file = root.appendingPathComponent(path)
            let text = try String(contentsOf: file, encoding: .utf8)
            try Self.write(text, to: root.appendingPathComponent(copy))
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
            try Self.write(text.replacingOccurrences(of: Self.trims, with: "text + UUID().uuidString"), to: file)
            try Self.expectPages([], ["--directory", root.path], "impure")
            try FileManager.default.removeItem(at: file)
            try Self.expectPages([], ["--directory", root.path], "deleted")
        }
    }

    /// `AA` sorts first, so of the two laws with one identity it is the one `discover` keeps.
    @Test("another target's law of the same name neither hides nor stands in for the one measured")
    func otherTargetSortsFirst() throws {
        let bodies = ["Sources/App/Text/TextTools.swift": "squeeze(text)", "Sources/AA/TextTools.swift": "smash(text)"]
        func helper(_ name: String, _ result: String) -> String {
            "import Foundation\nfunc \(name)(_ text: String) -> String { \(result) }"
        }
        let impure = "text + UUID().uuidString"
        try Self.withPackage(bodies, indexing: "Sources/App") { root in
            let squeeze = root.appendingPathComponent("Sources/App/Support/Squeeze.swift")
            let smash = root.appendingPathComponent("Sources/AA/Smash.swift")
            try Self.write(helper("squeeze", "text.lowercased()"), to: squeeze)
            try Self.write(helper("smash", impure), to: smash)
            try Self.expectPages(["TextTools.md"], ["--directory", root.path], "only the other one is impure")
            try Self.write(helper("smash", "text.uppercased()"), to: smash)
            try Self.write(helper("squeeze", impure), to: squeeze)
            try Self.expectPages([], ["--directory", root.path], "only the other one is pure")
        }
    }

    @Test("a law in a target kept outside Sources is left out once something it calls in another is impure")
    func impureCalleeOutsideSources() throws {
        try Self.withPackage(
            ["Core/TextTools.swift": "squeeze(text)"], indexing: "Core", manifest: Self.coreAndModel
        ) { root in
            let callee = root.appendingPathComponent("Model/Squeeze.swift")
            try Self.write("func squeeze(_ text: String) -> String { text.lowercased() }", to: callee)
            // An old pure one that nothing builds doesn't make up for it.
            try Self.write(
                "func squeeze(_ text: String) -> String { text }", to: root.appendingPathComponent("Old/Squeeze.swift")
            )
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
            try Self.write(
                "import Foundation\nfunc squeeze(_ text: String) -> String { text + UUID().uuidString }", to: callee
            )
            try Self.expectPages([], ["--directory", root.path])
        }
    }
}
