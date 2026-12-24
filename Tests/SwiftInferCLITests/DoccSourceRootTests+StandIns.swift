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
}
