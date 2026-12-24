import Foundation
@testable import SwiftInferCLI
import Testing

/// Which copy of a law counts, when a package has several or keeps its targets outside `Sources`.
extension DoccSourceRootTests {

    private static let coreAndModel = """
    .target(name: "Core", dependencies: ["Model"], path: "Core"), .target(name: "Model", path: "Model"),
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

    /// `text + "!"` is a body no template proposes the law for, so it leaves no copy to find.
    @Test("a law whose function was edited where it is isn't published from another target's copy", arguments: [
        ("Sources/App", "Sources/AA", ""), ("Core", "Model", coreAndModel),
    ])
    func editedInPlace(target: String, other: String, manifest: String) throws {
        let bodies = [target + "/TextTools.swift": Self.trims, other + "/TextTools.swift": Self.trims]
        for body in ["text + UUID().uuidString", "text.replacingOccurrences(of: \"a\", with: \"aa\")"] {
            try Self.withPackage(bodies, indexing: target, manifest: manifest) { root in
                try Self.expectPages(["TextTools.md"], ["--directory", root.path])
                let file = root.appendingPathComponent(target + "/TextTools.swift")
                let text = try String(contentsOf: file, encoding: .utf8)
                try Self.write(text.replacingOccurrences(of: Self.trims, with: body), to: file)
                try Self.expectPages([], ["--directory", root.path], "\(body)")
            }
        }
    }

    /// `Tools` has a pure `squeeze` of its own, which `App` can't call.
    @Test("a helper is judged by the targets the law's own target can call", arguments: ["Sources/App", "Core"])
    func helperNamesakes(home: String) throws {
        let manifest = """
        .target(name: "App", dependencies: ["Core"]), .target(name: "Core", path: "Core"), .target(name: "Tools")
        """
        let helper = { (body: String) in "import Foundation\nfunc squeeze(_ text: String) -> String { \(body) }" }
        try Self.withPackage(
            ["Sources/App/TextTools.swift": "squeeze(text)"], indexing: "Sources/App", manifest: manifest
        ) { root in
            let squeeze = root.appendingPathComponent(home + "/Squeeze.swift")
            try Self.write(helper("text.lowercased()"), to: root.appendingPathComponent("Sources/Tools/Squeeze.swift"))
            try Self.write(helper("text.lowercased()"), to: squeeze)
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
            try Self.write(helper("text + UUID().uuidString"), to: squeeze)
            try Self.expectPages([], ["--directory", root.path])
        }
    }

    @Test("a target that isn't a test target is found in Tests too")
    func targetInTests() throws {
        try Self.withPackage(
            ["Tests/Support/TextTools.swift": Self.trims], indexing: "Tests/Support",
            manifest: ".target(name: \"App\"), .target(name: \"Support\", path: \"Tests/Support\")"
        ) { root in
            try Self.write("struct App {}", to: root.appendingPathComponent("Sources/App/App.swift"))
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
        }
    }

    /// `Core/D.swift` sorts before the file the law was recorded in, `Model/D.swift` after it.
    @Test("a law about two functions is still found when one of them moves", arguments: ["Core", "Model"])
    func movedHalf(target: String) throws {
        let encode = "import Foundation\nstruct Tok { var v: String }\nfunc encode(_ t: Tok) -> String { t.v }\n"
        let decode = "func decode(_ s: String) -> Tok { Tok(v: s) }\n"
        try Self.withPackage(
            ["Core/E.swift": encode + decode], indexing: "Core", manifest: Self.coreAndModel, template: "round-trip"
        ) { root in
            try Self.write(encode, to: root.appendingPathComponent("Core/E.swift"))
            try Self.expectPages([], ["--directory", root.path], "only half of it is left")
            try Self.write(decode, to: root.appendingPathComponent(target + "/D.swift"))
            try Self.expectPages(["VerifiedProperties.md"], ["--directory", root.path])
        }
    }
}
