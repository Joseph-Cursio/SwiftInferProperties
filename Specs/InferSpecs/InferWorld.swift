import Gherkin
import SwiftInferCore
import SwiftInferTestLifter
import SwiftParser

/// What one scenario has set up. Each scenario gets its own, and nothing in it is shared, so scenarios can run in
/// parallel.
final class InferWorld {
    /// The score of the suggestion a `Given` step describes, as `Score` works it out from the signals.
    private(set) var score: Score?

    /// The Swift file the scenario is about, as it stands.
    private(set) var source: String?

    /// The verbs the project's vocabulary adds to the curated ones.
    var idempotenceVerbs: [String] = []

    /// What TestLifter found in the scenario's test file, and the file itself.
    private(set) var tests: (source: String, artifacts: TestLifter.Artifacts)?

    /// The package the commands run on, made when a step first needs one.
    private var package: DemoPackage?

    /// The signals of the scenario's one suggestion. A second suggestion would silently replace the first, so it fails.
    func suggest(_ signals: [Signal]) throws {
        guard score == nil else {
            throw StepFailure("The scenario already has a suggestion: give all its signals in one step.")
        }
        score = Score(signals: signals)
    }

    func requireScore() throws -> Score {
        guard let score else {
            throw StepFailure("No suggestion yet: a Given step comes before this.")
        }
        return score
    }

    /// Gives the scenario its Swift file. A second would silently replace the first, so it fails.
    func write(_ text: String) throws {
        guard source == nil else {
            throw StepFailure("The scenario already has a Swift file: use \"the Swift file is changed to:\".")
        }
        source = try Self.parsing(text)
    }

    func change(to text: String) throws {
        _ = try requireSource()
        source = try Self.parsing(text)
    }

    func requireSource() throws -> String {
        guard let source else {
            throw StepFailure("No Swift file yet: \"Given the Swift file:\" comes before this.")
        }
        return source
    }

    /// Gives the scenario its test file, and lifts what it can from it. A file with no test in it would leave
    /// TestLifter nothing to read, and a step that expects nothing would pass, so it fails.
    func writeTests(_ text: String) throws {
        guard tests == nil else {
            throw StepFailure("The scenario already has a test file: put all its tests in one.")
        }
        let testSource = try Self.parsing(text)
        try expect(
            !TestSuiteParser.scan(source: testSource, file: "DemoTests.swift").isEmpty,
            "TestLifter sees no test in the file: a test is a test method of an XCTestCase, or a @Test."
        )
        let demo = try demoPackage()
        try demo.writeTests(testSource)
        tests = (testSource, try TestLifter.discover(in: demo.tests))
    }

    func requireTests() throws -> (source: String, artifacts: TestLifter.Artifacts) {
        guard let tests else {
            throw StepFailure("No test file yet: \"Given the test file:\" comes before this.")
        }
        return tests
    }

    /// The package, with the Swift file as it stands.
    func packageWithSource() throws -> DemoPackage {
        let demo = try demoPackage()
        try demo.writeSource(try requireSource())
        return demo
    }

    private func demoPackage() throws -> DemoPackage {
        if let package {
            return package
        }
        let made = try DemoPackage()
        package = made
        return made
    }

    /// Code that doesn't parse would be read as less than the scenario shows, so it fails.
    private static func parsing(_ text: String) throws -> String {
        guard !Parser.parse(source: text).hasError else {
            throw StepFailure("The file isn't valid Swift: it doesn't parse.")
        }
        return text
    }
}
