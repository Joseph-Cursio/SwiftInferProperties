import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// #847: one entry of `vocabulary.json` or `config.toml` that can't be read is left out and named in a
/// warning, and the others count. A file whose structure can't be made out is still ignored as a whole.
@Suite("One bad entry doesn't discard a settings file")
struct BadSettingsEntryTests {

    private struct OneFile: FileSystemReader {
        let text: String

        func fileExists(atPath _: String) -> Bool { true }
        func contents(of _: URL) -> Data { Data(text.utf8) }
    }

    private func vocabulary(_ json: String) -> VocabularyLoader.Result {
        let path = URL(fileURLWithPath: "/demo/vocabulary.json")
        return VocabularyLoader.load(startingFrom: path, explicitPath: path, fileSystem: OneFile(text: json))
    }

    private func config(_ toml: String) -> ConfigLoader.Result {
        let path = URL(fileURLWithPath: "/demo/config.toml")
        return ConfigLoader.load(startingFrom: path, explicitPath: path, fileSystem: OneFile(text: toml))
    }

    // MARK: - vocabulary.json

    @Test("the example in the docs loads whole", arguments: ["guide.md", "reference.md"])
    func documentedExample(page: String) throws {
        let docs = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("docs/user")
        let text = try String(contentsOf: docs.appendingPathComponent(page), encoding: .utf8)
        let blocks = text.components(separatedBy: "```")
        let example = try #require(blocks.first { $0.hasPrefix("json\n") && $0.contains("\"inversePairs\"") })
            .dropFirst("json".count)
        let (found, warnings) = (vocabulary(String(example)).vocabulary, vocabulary(String(example)).warnings)
        #expect(warnings.isEmpty)
        #expect(found.inversePairs.count == 2)
        #expect(found.markerPairs == [MarkerPair(positive: "Pass", negative: "Fail")])
        #expect(found.markerSets == [MarkerSet(name: "tristate", markers: ["Allowed", "Denied", "Pending"])])
    }

    @Test("the shapes that loaded before still do")
    func earlierShapes() {
        let result = vocabulary("""
        {
          "markerPairs": [{ "positive": "Open", "negative": "Closed", "positiveSynonyms": ["Active"] }],
          "markerSets": [
            { "name": "sizes", "markers": ["S", "L"] },
            { "name": "both", "markers": ["S", "L"], "values": ["Small"] },
            { "name": "noted", "markers": ["S", "L"], "values": { "S": 1 } }
          ]
        }
        """)
        #expect(result.warnings.isEmpty)
        #expect(result.vocabulary.markerPairs == [
            MarkerPair(positive: "Open", negative: "Closed", positiveSynonyms: ["Active"])
        ])
        #expect(result.vocabulary.markerSets == ["sizes", "both", "noted"].map {
            MarkerSet(name: $0, markers: ["S", "L"])
        })
    }

    @Test("under every key, a bad entry is left out and named, and the good one beside it counts", arguments: [
        ("inversePairs", #"["a"]"#, #"["a", "b"]"#),
        ("idempotenceVerbs", "1", #""a""#),
        ("commutativityVerbs", "null", #""a""#),
        ("antiCommutativityVerbs", "[]", #""a""#),
        ("monotonicityVerbs", "{}", #""a""#),
        ("inverseElementVerbs", "true", #""a""#),
        ("markerPairs", #"["a", "b", "c"]"#, #"["a", "b"]"#),
        ("markerSets", #"{ "name": "a" }"#, #"{ "name": "a", "values": ["b"] }"#),
        ("dualStyleNamePairs", #""a""#, #"["a", "b"]"#),
        ("compositionVerbs", "1.5", #""a""#),
    ])
    func badEntry(key: String, bad: String, good: String) {
        let result = vocabulary("{ \"\(key)\": [\(good), \(bad), \(good)] }")
        #expect(result.vocabulary == vocabulary("{ \"\(key)\": [\(good), \(good)] }").vocabulary)
        #expect(result.vocabulary != .empty)
        #expect(result.warnings.count == 1)
        #expect(result.warnings.first?.hasPrefix(
            "vocabulary at /demo/vocabulary.json: ignoring entry 2 of \(key), which should look like "
        ) == true)
    }

    @Test("a generator that can't be read is named by its type, and the others count")
    func badGenerator() {
        let result = vocabulary("""
        { "registeredGenerators": { "Node": { "expression": "Node.gen()" }, "Bad": "Bad.gen()", "Awful": {} } }
        """)
        #expect(result.vocabulary.registeredGenerators == ["Node": RegisteredGenerator(expression: "Node.gen()")])
        #expect(result.warnings.count == 2)
        #expect(result.warnings.first?.contains("ignoring \"Awful\" of registeredGenerators") == true)
        #expect(result.warnings.last?.contains("ignoring \"Bad\" of registeredGenerators") == true)
    }

    @Test("a key whose value is of the wrong kind is named, and the other keys count")
    func badKey() {
        let result = vocabulary("""
        { "idempotenceVerbs": "tidy", "registeredGenerators": [], "monotonicityVerbs": null, "compositionVerbs": ["a"] }
        """)
        #expect(result.vocabulary == Vocabulary(compositionVerbs: ["a"]))
        #expect(result.warnings == [
            "vocabulary at /demo/vocabulary.json: ignoring idempotenceVerbs, which should be a list",
            "vocabulary at /demo/vocabulary.json: ignoring registeredGenerators, which should be an object",
        ])
    }

    @Test("a file that isn't a JSON object is ignored as a whole", arguments: [
        #"{ "idempotenceVerbs": ["tidy"], "inversePairs": [["a", "b"] }"#, #"["tidy"]"#, "",
    ])
    func brokenJSON(text: String) {
        let result = vocabulary(text)
        #expect(result.vocabulary == .empty)
        #expect(result.warnings.count == 1)
        #expect(result.warnings.first?.hasPrefix("could not parse vocabulary at /demo/vocabulary.json") == true)
    }

    // MARK: - config.toml

    @Test("an entry that can't be read is left out and named, with every line of it", arguments: [
        ("trials = 500", "trials"),
        ("since = 2026-12-01", "since"),
        ("includePossible = 1", "includePossible"),
        ("name = 'plain'", "name"),
        (#"name = "no end"#, "name"),
        (#"name = "a" "b""#, "name"),
        (#"name = "\q""#, "name"),
        ("retry.count = true", "retry.count"),
        ("size = { width = 1 }", "size"),
        ("size = {\n  width = 1, # }\n  name = \"}\", at = { x = [\n1] }\n}", "size"),
        ("sizes = [\n  { width = 1 },\n  { width = 2 },\n]", "sizes"),
        ("folders = [\"a\", \"b\"]", "folders"),
        ("folders = [ # two [\n  \"a]\",\n  [\"b\", ']'],\n] # done", "folders"),
        ("note = \"\"\"\ndocstringAdvice = true\n\"\"\"", "note"),
        ("note = '''one\n[discover]\ntwo = 2'''", "note"),
        (#"note = """ends in \""""""#, "note"),
        (#"size = { name = """a"b""" }"#, "size"),
        ("sizes = [ \"\"\"\n ]\n\"\"\" ]", "sizes"),
        ("size = { name = '''\n}\n\"''' }", "size"),
    ])
    func badTOMLEntry(entry: String, name: String) {
        let result = config("[discover]\ndocstringAdvice = false\n\(entry)\nvocabularyPath = \"names.json\"\n")
        #expect(result.config.vocabularyPath == "names.json")
        #expect(!result.config.docstringAdvice)
        #expect(!result.config.includePossible)
        #expect(result.warnings.count == 1)
        #expect(result.warnings.first?.hasPrefix("config at /demo/config.toml: line 3: ") == true)
        #expect(result.warnings.first?.contains("'\(name)'") == true)
        #expect(result.warnings.first?.hasSuffix(", ignoring it") == true)
    }

    @Test("of two entries with the same key, the first counts")
    func duplicateKey() {
        let result = config("[discover]\nincludePossible = true\nincludePossible = false\n")
        #expect(result.config.includePossible)
        #expect(result.warnings == [
            "config at /demo/config.toml: line 3: duplicate key 'includePossible' in section [discover], ignoring it",
        ])
    }

    @Test("a file whose structure can't be made out is ignored as a whole", arguments: [
        "[discover]\nincludePossible = true\n[other\n",
        "[discover]\nincludePossible = true\n[discover]\n",
        "[discover]\nincludePossible = true\njust words\n",
        "[discover]\nincludePossible = true\n<<<<<<< HEAD\ntrials = 1\n=======\n",
        "[discover]\nincludePossible = true\nfolders = [\n  \"a\",\n",
        "[discover]\nincludePossible = true\nsize = {\n  width = 1\n",
        "[discover]\nincludePossible = true\nnote = \"\"\"\nno end\n",
    ])
    func brokenTOML(text: String) {
        let result = config(text)
        #expect(result.config == .defaults)
        #expect(result.warnings.count == 1)
        #expect(result.warnings.first?.hasPrefix(
            "could not parse config at /demo/config.toml: TOML parse error at line"
        ) == true)
    }
}
