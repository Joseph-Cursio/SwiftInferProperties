import Foundation
@testable import SwiftInferCLI
import Testing

/// Functions that only share a name with the one a law is about, or with one it calls.
extension DoccSourceRootTests {

    private static let encode = "public func encode(_ s: String) -> [UInt8] { Array(s.utf8) }\n"

    private static func decode(_ body: String = "String(decoding: b, as: UTF8.self)", returning type: String = "String")
        -> String {
        "public func decode(_ b: [UInt8]) -> \(type) { \(body) }\n"
    }

    private static func helper(_ body: String) -> String {
        "import Foundation\nfunc squeeze(_ text: String) -> String { \(body) }\n"
    }

    @Test("one half of a pair edited where it is isn't replaced by another target's", arguments: [
        encode + decode("UUID().uuidString"),
        encode + decode("String(bytes: b, encoding: .ascii)", returning: "String?"),
        encode.replacingOccurrences(of: "s.utf8", with: "(s + UUID().uuidString).utf8") + decode(),
    ])
    func editedHalf(edited: String) throws {
        let source = "import Foundation\n" + Self.encode + Self.decode()
        try Self.withPackage(
            ["Sources/App/Codec.swift": source, "Sources/Lib/Codec.swift": source], indexing: "Sources/App",
            template: "round-trip"
        ) { root in
            try Self.expectPages(["VerifiedProperties.md"], ["--directory", root.path])
            try Self.write("import Foundation\n" + edited, to: root.appendingPathComponent("Sources/App/Codec.swift"))
            try Self.expectPages([], ["--directory", root.path])
        }
    }

    @Test("a type that moves is found though its old file has another with a method of that name")
    func movedType() throws {
        func type(_ name: String, _ body: String) -> String {
            "enum \(name) { static func normalize(_ text: String) -> String { \(body) } }\n"
        }
        let (moves, stays) = (type("Moves", "text.lowercased()"), type("Stays", "text.uppercased()"))
        try Self.withPackage(
            ["Sources/App/Types.swift": "import Foundation\n" + moves], indexing: "Sources/App"
        ) { root in
            let app = root.appendingPathComponent("Sources/App")
            try Self.write("import Foundation\n" + stays, to: app.appendingPathComponent("Types.swift"))
            try Self.expectPages([], ["--directory", root.path], "gone")
            try Self.write("import Foundation\n" + moves, to: app.appendingPathComponent("Moves.swift"))
            try Self.expectPages(["Moves.md"], ["--directory", root.path])
        }
    }

    /// `App` has a pure `squeeze` of its own, which `decode` stops calling when it moves.
    @Test("the second function of a law is judged by its own target too")
    func secondHalf() throws {
        let decode = "import Foundation\n" + Self.decode("squeeze(String(decoding: b, as: UTF8.self))")
        try Self.withPackage(
            [
                "Sources/App/Encode.swift": "import Foundation\n" + Self.encode, "Sources/App/Decode.swift": decode,
                "Sources/App/Squeeze.swift": Self.helper("text"), "Sources/Core/Squeeze.swift": Self.helper("text"),
            ],
            indexing: "Sources/App",
            manifest: ".target(name: \"App\", dependencies: [\"Core\"]), .target(name: \"Core\")",
            template: "round-trip"
        ) { root in
            let sources = root.appendingPathComponent("Sources")
            try FileManager.default.removeItem(at: sources.appendingPathComponent("App/Decode.swift"))
            try Self.write(decode, to: sources.appendingPathComponent("Core/Decode.swift"))
            try Self.expectPages(["VerifiedProperties.md"], ["--directory", root.path])
            try Self.write(
                Self.helper("text + UUID().uuidString"), to: sources.appendingPathComponent("Core/Squeeze.swift")
            )
            try Self.expectPages([], ["--directory", root.path])
        }
    }

    @Test("a target outside Sources is still judged by its own code when the manifest can't be read")
    func unreadableManifest() throws {
        try Self.withPackage(
            ["Core/TextTools.swift": "squeeze(text)"], indexing: "Core",
            manifest: ".target(name: \"Core\", path: \"Core\")"
        ) { root in
            let (core, manifest) = (root.appendingPathComponent("Core"), root.appendingPathComponent("Package.swift"))
            try Self.write(Self.helper("text"), to: core.appendingPathComponent("Squeeze.swift"))
            try Self.write(Self.helper("text"), to: root.appendingPathComponent("Examples/Squeeze.swift"))
            try Self.write("// swift-tools-version: 99.0\nlet x =", to: manifest)
            try FileManager.default.moveItem(
                at: core.appendingPathComponent("TextTools.swift"), to: core.appendingPathComponent("Text.swift")
            )
            try Self.expectPages(["TextTools.md"], ["--directory", root.path], "renamed")
            try Self.write(Self.helper("text + UUID().uuidString"), to: core.appendingPathComponent("Squeeze.swift"))
            try Self.expectPages([], ["--directory", root.path], "impure")
        }
    }

    @Test("a target outside Sources is scanned only for a law in it, or one that can call it", arguments: [
        (".target(name: \"App\")", "Sources/App", "Sources"),
        (".target(name: \"App\", dependencies: [\"Core\"])", "Sources/App", ""),
        (".target(name: \"App\")", "Core", ""),
    ])
    func neededRoots(app: String, indexed: String, expected: String) throws {
        let targets = app + ", .target(name: \"Core\", path: \"Core\")"
        try Self.withPackage(
            ["Sources/App/TextTools.swift": Self.trims, "Core/TextTools.swift": Self.trims], indexing: indexed,
            manifest: targets + ", .plugin(name: \"Gen\", capability: .buildTool())"
        ) { root in
            try Self.write("import PackagePlugin", to: root.appendingPathComponent("Plugins/Gen/Gen.swift"))
            let package = root.resolvingSymlinksInPath()
            let file = package.appendingPathComponent(indexed + "/TextTools.swift").path
            let roots = CurrentFingerprints.SourceLayout(for: [file], packageRoot: root).roots
            #expect(roots.map { $0.resolvingSymlinksInPath().path } == [
                expected.isEmpty ? package.path : package.appendingPathComponent(expected).path,
            ])
        }
    }

    /// `dump-package` writes a condition as an object among strings, which failed the whole manifest.
    @Test("a helper in another folder is followed when the manifest has a conditional dependency, or is unreadable")
    func conditionalDependency() throws {
        let manifest = """
        .target(name: "Core", dependencies: ["Model", .target(name: "Lin", condition: .when(platforms: [.linux]))],
                path: "Core"),
        .target(name: "Model", path: "Model"), .target(name: "Lin", path: "Lin")
        """
        try Self.withPackage(
            ["Core/TextTools.swift": "squeeze(text)"], indexing: "Core", manifest: manifest
        ) { root in
            let helper = root.appendingPathComponent("Model/Squeeze.swift")
            try Self.write("struct Lin {}", to: root.appendingPathComponent("Lin/Lin.swift"))
            try Self.write(Self.helper("text"), to: helper)
            let core = try #require(TestTargetScope.sourceTargets(packageRoot: root)?.first { $0.name == "Core" })
            #expect(core.dependencies == ["Model", "Lin"])
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
            try Self.write(Self.helper("text + UUID().uuidString"), to: helper)
            try Self.expectPages([], ["--directory", root.path], "conditional")
            try Self.write("// swift-tools-version: 99.0\nlet x =", to: root.appendingPathComponent("Package.swift"))
            try Self.expectPages([], ["--directory", root.path], "unreadable")
        }
    }

    @Test("a law about two overloads in two files is found where both are")
    func overloads() throws {
        let back = "func convert(_ f: Fahrenheit) -> Celsius { Celsius(v: f.v) }\n"
        let types = "import Foundation\nstruct Celsius { var v: Double }\nstruct Fahrenheit { var v: Double }\n"
        try Self.withPackage(
            [
                "Sources/App/A.swift": types + "func convert(_ c: Celsius) -> Fahrenheit { Fahrenheit(v: c.v) }\n",
                "Sources/App/B.swift": "import Foundation\n" + back,
            ],
            indexing: "Sources/App", template: "round-trip"
        ) { root in
            try Self.expectPages(["VerifiedProperties.md"], ["--directory", root.path])
        }
    }

    @Test("an identical private overload in another file doesn't stand in for one edited where it is")
    func privateOverloads() throws {
        let there = "fileprivate func convert(_ c: [Int]) -> [String] { c.map(String.init) }\n"
        let back = "fileprivate func convert(_ s: [String]) -> [Int] { s.map { $0.count } }\n"
        let source = "import Foundation\n" + there + back
        try Self.withPackage(
            ["Sources/App/A.swift": source, "Sources/App/B.swift": source], indexing: "Sources/App",
            template: "round-trip"
        ) { root in
            try Self.expectPages(["VerifiedProperties.md"], ["--directory", root.path])
            let file = root.appendingPathComponent("Sources/App/A.swift")
            for (half, old, new) in [
                (there, "String.init", "{ _ in UUID().uuidString }"), (back, "$0.count", "_ in UUID().hashValue"),
            ] {
                let impure = half.replacingOccurrences(of: old, with: new)
                try Self.write(source.replacingOccurrences(of: half, with: impure), to: file)
                try Self.expectPages([], ["--directory", root.path], "\(impure)")
            }
        }
    }

    @Test("a law is found when its target's folder moves out of Sources, or is renamed", arguments: [
        ("Sources/Lib", ".target(name: \"Lib\")"), ("Lib", ".target(name: \"Lib\", path: \"Lib\")"),
    ])
    func movedFolder(from: String, manifest: String) throws {
        try Self.withPackage([from + "/TextTools.swift": Self.trims], indexing: from, manifest: manifest) { root in
            let new = root.appendingPathComponent("Modules/Lib")
            try FileManager.default.createDirectory(
                at: new.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try FileManager.default.moveItem(at: root.appendingPathComponent(from), to: new)
            let file = root.appendingPathComponent("Package.swift")
            let text = try String(contentsOf: file, encoding: .utf8)
            try Self.write(
                text.replacingOccurrences(of: manifest, with: ".target(name: \"Lib\", path: \"Modules/Lib\")"), to: file
            )
            try Self.expectPages(["TextTools.md"], ["--directory", root.path])
        }
    }
}
