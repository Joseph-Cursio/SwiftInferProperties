import Foundation
import Gherkin

/// The `swift-infer` built with the specs, run as a program of its own, as a user runs it.
enum BuiltTool {
    static let name = "swift-infer"

    /// The tool in the folder this test bundle was built in. A failure when it isn't there: one installed elsewhere
    /// would be another build.
    static func url() throws -> URL {
        var folder = bundle().deletingLastPathComponent()
        // Next to the bundle, or, with some build systems, a folder or two above it.
        for _ in 0..<3 {
            let tool = folder.appendingPathComponent(name)
            if FileManager.default.isExecutableFile(atPath: tool.path) { return tool }
            folder.deleteLastPathComponent()
        }
        throw StepFailure("\(name) isn't built with the specs: it isn't beside \(bundle().path).")
    }

    /// The test bundle, or on Linux the program that runs the tests, which the build puts in the same folder.
    private static func bundle() -> URL {
        #if canImport(Darwin)
        var info = Dl_info()
        _ = dladdr(#dsohandle, &info)
        var bundle = URL(fileURLWithPath: info.dli_fname.map { String(cString: $0) } ?? "/")
        while bundle.pathExtension != "xctest", bundle.path != "/" {
            bundle = bundle.deletingLastPathComponent()
        }
        return bundle
        #else
        // Foundation doesn't give `dladdr` there.
        return URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath()
        #endif
    }

    /// Runs the tool in `package`, with `input` to read, and waits for it to end. What it prints goes to files, since a
    /// pipe nobody reads could fill up. A crash fails, as no one chose the status it leaves.
    static func run(_ arguments: [String], in package: DemoPackage, input: String) throws -> CommandRun {
        let logs = FileManager.default.temporaryDirectory.appendingPathComponent("InferSpecs-run-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: logs) }
        let (typed, output, errors) = (
            logs.appendingPathComponent("input"),
            logs.appendingPathComponent("output"),
            logs.appendingPathComponent("errors")
        )
        try Data(input.utf8).write(to: typed)
        try Data().write(to: output)
        try Data().write(to: errors)
        let temporary = logs.appendingPathComponent("temporary")
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)

        let before = try package.files()
        let process = Process()
        process.executableURL = try url()
        process.arguments = arguments
        process.currentDirectoryURL = package.root
        // A folder of its own, so that what it leaves behind can be told from what others do.
        var environment = ProcessInfo.processInfo.environment
        environment["TMPDIR"] = temporary.path
        // `swift test` sets this when it doesn't print to a terminal. A user's shell seldom has it, and it changes the
        // messages of the builds that `verify` starts.
        environment["NO_COLOR"] = nil
        process.environment = environment
        process.standardInput = try FileHandle(forReadingFrom: typed)
        process.standardOutput = try FileHandle(forWritingTo: output)
        process.standardError = try FileHandle(forWritingTo: errors)
        try process.run()
        process.waitUntilExit()
        let said = package.withoutRoot(try String(contentsOf: errors, encoding: .utf8))
        try expect(
            process.terminationReason == .exit,
            "\(name) crashed, with signal \(process.terminationStatus). It said:\n\(said)"
        )
        return CommandRun(
            arguments: arguments,
            input: input,
            exitCode: Int(process.terminationStatus),
            output: package.withoutRoot(try String(contentsOf: output, encoding: .utf8)),
            errors: said,
            before: before,
            after: try package.files(),
            temporaryFiles: try FileManager.default.contentsOfDirectory(atPath: temporary.path).sorted()
        )
    }
}
