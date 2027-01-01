import Testing

/// What the tool leaves in the temporary folder. No feature says it, as nobody using the tool sees it.
@Suite("Temporary files")
struct TemporaryFilesTests {
    /// `scaffold-kit-suites` has SwiftPM read the manifest, and gives it a folder of this run's own in `TMPDIR` to work
    /// in. The tool removes that when it ends, also when it ends in an error.
    @Test(arguments: [(target: "Demo", exitCode: 0), (target: "Missing", exitCode: 64)])
    func theFolderAManifestIsReadWithIsRemoved(target: String, exitCode: Int) throws {
        let package = try DemoPackage()
        try package.writeSource("public struct Badge: Equatable { let level: Int }")
        let run = try BuiltTool.run(["scaffold-kit-suites", "--target", target], in: package, input: "")
        #expect(run.exitCode == exitCode, "\(run.errors)")
        // SwiftPM's lock file is named after the folder, and stays: it says that the folder was there.
        let folder = "swift-infer-manifest-scratch-"
        #expect(run.temporaryFiles.contains { $0.contains(folder) && $0.hasSuffix(".lock") }, "\(run.temporaryFiles)")
        #expect(!run.temporaryFiles.contains { $0.hasPrefix(folder) }, "\(run.temporaryFiles)")
    }
}
