import Foundation

/// Does what the header of a file `verify --emit-regression` writes tells its reader to do: moves it
/// into a test target and adds the import. Then runs the target.
enum WrittenRegressionTests {

    /// Every regression test under `root`'s generated directory, for the module `module`.
    static func adopt(in root: URL, module: String) throws -> [String: String] {
        let generated = root.appendingPathComponent("Tests/Generated/SwiftInfer")
        let tests = root.appendingPathComponent("Tests/\(module)Tests")
        try FileManager.default.createDirectory(at: tests, withIntermediateDirectories: true)
        var written: [String: String] = [:]
        for case let file as URL in FileManager.default.enumerator(at: generated, includingPropertiesForKeys: nil)
            ?? .init() where file.pathExtension == "swift" {
            let contents = try String(contentsOf: file, encoding: .utf8)
            written[file.lastPathComponent] = contents
            try "@testable import \(module)\n\(contents)\n".write(
                to: tests.appendingPathComponent(file.lastPathComponent), atomically: true, encoding: .utf8
            )
        }
        try """
        // swift-tools-version: 6.1
        import PackageDescription
        let package = Package(
            name: "\(module)", platforms: [.macOS(.v14)],
            products: [.library(name: "\(module)", targets: ["\(module)"])],
            targets: [
                .target(name: "\(module)"),
                .testTarget(name: "\(module)Tests", dependencies: ["\(module)"]),
            ]
        )
        """.write(to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8)
        return written
    }

    /// `swift test`'s output, both streams: the build's errors and the run's failures.
    static func run(_ root: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["swift", "test", "--package-path", root.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }
}
