import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// #833: one record that this version can't read, because a newer one wrote it or somebody made a slip in it,
/// leaves the others standing, and is still in the file after a write.
@Suite("Decisions with a record that this version can't read")
final class UnreadRecordTests {

    /// With values of every kind, and a decision of a later version.
    private static let postponed = """
        {
          "decision": "postponed", "identityHash": "0000000000000001", "until": null, "sure": false,
          "scoreAtDecision": 70, "weight": 0.1, "big": 12345678901234567890, "template": "idempotence",
          "tier": "likely", "timestamp": "2026-05-08T10:30:00Z",
          "signalWeights": [{ "kind": "a/b", "weight": -4 }, 2, "x", []]
        }
        """

    private let root: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("UnreadRecord-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: root.appendingPathComponent(".swiftinfer"), withIntermediateDirectories: true
        )
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func write(_ records: [String], to name: String = "decisions.json", version: Int = 3) throws {
        try Data("{ \"schemaVersion\": \(version), \"records\": [\(records.joined(separator: ","))] }".utf8)
            .write(to: root.appendingPathComponent(".swiftinfer/\(name)"))
    }

    private func writeManifest() throws {
        try Data("// swift-tools-version: 6.1\n".utf8).write(to: root.appendingPathComponent("Package.swift"))
    }

    private func records(in name: String = "decisions.json") throws -> [String: [String: Any]] {
        let data = try Data(contentsOf: root.appendingPathComponent(".swiftinfer/\(name)"))
        let file = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let records = try #require(file["records"] as? [[String: Any]])
        return Dictionary(uniqueKeysWithValues: records.map { ($0["identityHash"] as? String ?? "", $0) })
    }

    private func record(
        _ suggestion: Suggestion, _ decision: String, at time: String = "2026-05-07T10:30:00Z"
    ) -> String {
        """
        { "identityHash": "\(suggestion.identity.normalized)", "template": "idempotence", "scoreAtDecision": 70,
          "tier": "likely", "decision": "\(decision)", "timestamp": "\(time)", "signalWeights": [] }
        """
    }

    private func answer(_ lines: [String], about suggestions: [Suggestion]) throws -> (said: String, warned: [String]) {
        let output = TriageRecordingOutput()
        let diagnostics = TriageRecordingDiagnosticOutput()
        try SwiftInferCommand.Discover.runInteractive(
            suggestions: suggestions, packageRoot: root,
            context: makeTriageContext(
                prompt: TriageRecordingPromptInput(scriptedLines: lines), output: output,
                diagnostics: diagnostics, outputDirectory: root
            )
        )
        return (output.text, diagnostics.lines)
    }

    private let normalize = makeIdempotentSuggestion(funcName: "normalize", typeName: "String")
    private let trim = makeIdempotentSuggestion(funcName: "trim", typeName: "String")

    @Test("the others count, and it is written back with every value it had")
    func survives() throws {
        try writeManifest()
        try write([record(normalize, "rejected"), Self.postponed])
        let run = try answer(["n"], about: [normalize, trim])
        #expect(run.said.contains("[1/1]"))
        #expect(run.warned.contains { $0.contains("0000000000000001") && $0.contains("postponed") })
        let after = try records()
        #expect(after.count == 3)
        #expect(after[normalize.identity.normalized]?["decision"] as? String == "rejected")
        #expect(after[trim.identity.normalized]?["decision"] as? String == "rejected")
        let before = try #require(
            JSONSerialization.jsonObject(with: Data(Self.postponed.utf8)) as? [String: Any]
        )
        let kept = try #require(after["0000000000000001"])
        #expect(
            try JSONSerialization.data(withJSONObject: kept, options: .sortedKeys)
                == JSONSerialization.data(withJSONObject: before, options: .sortedKeys)
        )
        let text = try String(contentsOf: root.appendingPathComponent(".swiftinfer/decisions.json"), encoding: .utf8)
        #expect(text.contains("12345678901234567890"))
        #expect(text.contains("\"schemaVersion\" : 3"))
    }

    @Test("its suggestion isn't asked about, as a skip would take its place", arguments: [
        ["reject", "2026-05-07T10:30:00Z"], ["rejected", "2026-05-07"],
    ])
    func slipsAreKept(slip: [String]) throws {
        try writeManifest()
        try write([record(normalize, slip[0], at: slip[1])], version: 2)
        let run = try answer(["s", "s"], about: [normalize, trim])
        #expect(run.said.contains("[1/1]"))
        let kept = try records()[normalize.identity.normalized]
        #expect(kept?["decision"] as? String == slip[0])
        #expect(kept?["timestamp"] as? String == slip[1])
    }

    @Test("a decision about the same suggestion takes its place, when somebody asks for that")
    func replacedByName() throws {
        try write([record(normalize, "reject")])
        let loaded = DecisionsLoader.load(startingFrom: root)
        let updated = loaded.decisions.upserting(DecisionRecord(
            identityHash: normalize.identity.normalized, template: "idempotence", scoreAtDecision: 70,
            tier: .likely, decision: .accepted, timestamp: Date(timeIntervalSince1970: 0)
        ))
        #expect(updated.records.count == 1)
        #expect(updated.unreadRecords.isEmpty)
    }

    @Test("decisions about app state are kept in the same way")
    func interactionDecisions() throws {
        try writeManifest()
        try write([Self.postponed], to: "interaction-decisions.json", version: 1)
        try InteractionInteractiveTriage.run(
            suggestions: [invariant("p")], packageRoot: root,
            inputs: InteractionInteractiveTriage.Inputs(
                prompt: TriageRecordingPromptInput(scriptedLines: ["n"]), output: TriageRecordingOutput(),
                diagnostics: TriageRecordingDiagnosticOutput(), dryRun: false
            )
        )
        let after = try records(in: "interaction-decisions.json")
        #expect(after.count == 2)
        #expect(after["0000000000000001"]?["decision"] as? String == "postponed")
    }

    @Test("a rule about app state whose record can't be read isn't asked about, alone or in a bridge", arguments: [
        true, false
    ])
    func interactionSlipsAreKept(inBridge: Bool) throws {
        try writeManifest()
        let (slipped, other) = (invariant("p"), invariant("q"))
        try write(
            [
                """
                { "identityHash": "\(slipped.identity.normalized)", "family": "conservation", "scoreAtDecision": 30,
                  "tier": "possible", "reducerQualifiedName": "Inbox.reduce", "decision": "reject",
                  "timestamp": "2026-05-07T10:30:00Z" }
                """,
            ],
            to: "interaction-decisions.json", version: 1
        )
        let output = TriageRecordingOutput()
        for rules in [[slipped, other], [slipped]] {
            let prompt = TriageRecordingPromptInput(scriptedLines: ["a", "a"])
            if inBridge {
                try InteractionBridgeInteractiveTriage.run(
                    bridges: rules.map(bridge), packageRoot: root,
                    inputs: InteractionBridgeInteractiveTriage.Inputs(
                        prompt: prompt, output: output, diagnostics: TriageRecordingDiagnosticOutput(), dryRun: false
                    )
                )
            } else {
                try InteractionInteractiveTriage.run(
                    suggestions: rules, packageRoot: root,
                    inputs: InteractionInteractiveTriage.Inputs(
                        prompt: prompt, output: output, diagnostics: TriageRecordingDiagnosticOutput(), dryRun: false
                    )
                )
            }
        }
        #expect(output.text.contains("[1/1]") && !output.text.contains("/2]"))
        #expect(output.text.contains("No new \(inBridge ? "bridges" : "suggestions") to triage."))
        let after = try records(in: "interaction-decisions.json")
        #expect(after[slipped.identity.normalized]?["decision"] as? String == "reject")
        let accepted = inBridge ? "accepted-as-conformance" : "accepted"
        #expect(after[other.identity.normalized]?["decision"] as? String == accepted)
    }

    private func invariant(_ predicate: String) -> InteractionInvariantSuggestion {
        InteractionInvariantSuggestion(
            identity: SuggestionIdentity(canonicalInput: predicate), family: .conservation,
            reducerQualifiedName: "Inbox.reduce", reducerLocation: "F.swift:1", stateTypeName: "State",
            actionTypeName: "Action", predicate: predicate, score: 30, tier: .possible,
            whySuggested: [], whyMightBeWrong: [], firstSeenAt: Date(timeIntervalSince1970: 0)
        )
    }

    private func bridge(_ rule: InteractionInvariantSuggestion) -> BridgeSuggestion {
        BridgeSuggestion(
            identity: SuggestionIdentity(canonicalInput: "bridge \(rule.predicate)"),
            reducerQualifiedName: "Inbox.reduce", stateTypeName: "State",
            peers: [PeerProposal(family: .conservation, kitProtocolName: "P", invariants: [rule])],
            firstSeenAt: Date(timeIntervalSince1970: 0)
        )
    }

    @Test("without a Package.swift, earlier decisions are read and kept")
    func noManifest() throws {
        try write([record(normalize, "rejected")], version: 2)
        let run = try answer(["n"], about: [normalize, trim])
        #expect(run.said.contains("[1/1]"))
        #expect(try records().count == 2)
    }

    /// As after a merge that kept both sides. The unread record is no reason to take the file for empty.
    @Test("index takes the newest of two records for one rule, wherever it is in the file", arguments: [false, true])
    func indexWithTwoRecords(newestFirst: Bool) throws {
        let source = """
        struct CounterState: Equatable { var count: Int = 0; var isOpen: Bool = false }
        enum CounterAction { case dismiss, increment }
        func reduce(state: CounterState, action: CounterAction) -> CounterState {
            var next = state
            switch action {
            case .dismiss: next.isOpen = false
            case .increment: next.count += 1
            }
            return next
        }
        func normalize(_ text: String) -> String { text.lowercased() }

        """
        let package = try IndexTargetPackage(["Demo": ["Demo.swift": source]])
        let first = try package.index("Demo").index
        let function = try #require(first.entries.first { $0.templateName == "idempotence" }).identityHash
        let state = try #require(first.interactionEntries.first).identityHash
        func write(_ hash: String, _ fields: String, to name: String) throws {
            let records = [("accepted", "2026-05-01"), ("rejected", "2026-06-01")].map { decision, day in
                """
                { "identityHash": "\(hash.dropFirst(2))", "scoreAtDecision": 70, "tier": "likely", \(fields),
                  "decision": "\(decision)", "timestamp": "\(day)T10:30:00Z", "signalWeights": [] }
                """
            }
            let list = (newestFirst ? records.reversed() : records) + [Self.postponed]
            try Data("{ \"schemaVersion\": 1, \"records\": [\(list.joined(separator: ","))] }".utf8)
                .write(to: package.root.appendingPathComponent(".swiftinfer/\(name)"))
        }
        try write(function, "\"template\": \"idempotence\"", to: "decisions.json")
        try write(
            state, "\"family\": \"idempotence\", \"reducerQualifiedName\": \"reduce\"", to: "interaction-decisions.json"
        )
        let second = try package.index("Demo").index
        #expect(second.entries.first { $0.identityHash == function }?.decision == "rejected")
        #expect(second.interactionEntries.first { $0.identityHash == state }?.decision == "rejected")
    }

    @Test("merging two files keeps the unread records of both, each once, in either order")
    func merge() throws {
        try write([record(normalize, "reject"), Self.postponed])
        let path = root.appendingPathComponent(".swiftinfer/decisions.json")
        let both = DecisionsLoader.load(startingFrom: root, explicitPath: path).decisions
        try write([Self.postponed])
        let one = DecisionsLoader.load(startingFrom: root, explicitPath: path).decisions
        #expect(both.unreadRecords.count == 2)
        #expect(both.merge(one).unreadRecords.count == 2)
        #expect(both.merge(one) == one.merge(both))
    }
}
