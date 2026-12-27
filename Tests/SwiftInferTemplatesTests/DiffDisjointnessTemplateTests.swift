import PropertyLawCore
import SwiftInferCore
@testable import SwiftInferTemplates
import Testing

/// The diff-disjointness template — a diff's added and removed lists never
/// overlap. Fires on a diff-named function whose return type carries a
/// complementary `[T]` pair (`ConfigDiff.addedRules` / `removedRules`).
@Suite("Diff-disjointness — added ∩ removed is empty")
struct DiffDisjointnessTemplateTests {

    private static let loc = SourceLocation(file: "Diff.swift", line: 1, column: 1)

    private func param(_ label: String?, _ type: String) -> Parameter {
        Parameter(label: label, internalName: label ?? "value", typeText: type, isInout: false)
    }

    private func summary(
        _ name: String,
        params: [Parameter],
        returns: String?,
        throws throwing: Bool = false
    ) -> FunctionSummary {
        FunctionSummary(
            name: name,
            parameters: params,
            returnTypeText: returns,
            isThrows: throwing,
            isAsync: false,
            isMutating: false,
            isStatic: false,
            location: Self.loc,
            containingTypeName: "Engine",
            bodySignals: .empty
        )
    }

    private var configDiffShapes: [String: TypeShape] {
        [
            "ConfigDiff": TypeShape(
            name: "ConfigDiff",
            kind: .struct,
            inheritedTypes: [],
            hasUserGen: false,
            storedMembers: [
                StoredMember(name: "addedRules", typeName: "[String]"),
                StoredMember(name: "removedRules", typeName: "[String]"),
                StoredMember(name: "modifiedRules", typeName: "[String]"),
            ],
            hasUserInit: false
            ),
        ]
    }

    // MARK: - Fires

    @Test("generateDiff -> ConfigDiff owes added/removed disjointness")
    func generateDiffFires() throws {
        let function = summary("generateDiff", params: [param("proposedConfig", "YAMLConfig")], returns: "ConfigDiff")
        let suggestion = try #require(DiffDisjointnessTemplate.suggest(for: function, shapesByName: configDiffShapes))
        #expect(suggestion.templateName == "diff-disjointness")
        let caveats = suggestion.explainability.whyMightBeWrong.joined(separator: "\n")
        #expect(caveats.contains("addedRules"))
        #expect(caveats.contains("removedRules"))
        #expect(caveats.contains("isDisjoint"))
    }

    @Test("a qualified return type (Engine.ConfigDiff) resolves via last component")
    func qualifiedReturnFires() {
        let function = summary(
            "diffConfigs",
            params: [param(nil, "YAMLConfig")],
            returns: "YAMLConfigurationEngine.ConfigDiff"
        )
        #expect(DiffDisjointnessTemplate.suggest(for: function, shapesByName: configDiffShapes) != nil)
    }

    // MARK: - Does not fire

    @Test("a non-diff name does not fire")
    func nonDiffNameRejected() {
        let function = summary("buildReport", params: [param(nil, "YAMLConfig")], returns: "ConfigDiff")
        #expect(DiffDisjointnessTemplate.suggest(for: function, shapesByName: configDiffShapes) == nil)
    }

    @Test("a return type with no complementary pair does not fire")
    func noComplementaryPairRejected() {
        let shapes = [
            "Plain": TypeShape(
            name: "Plain", kind: .struct, inheritedTypes: [], hasUserGen: false,
            storedMembers: [StoredMember(name: "items", typeName: "[String]")], hasUserInit: false
            ),
        ]
        let function = summary("diffThings", params: [param(nil, "X")], returns: "Plain")
        #expect(DiffDisjointnessTemplate.suggest(for: function, shapesByName: shapes) == nil)
    }

    @Test("a throwing diff does not fire (kept off the runnable-law surface)")
    func throwingRejected() {
        let function = summary(
            "diffBetween",
            params: [param(nil, "Backup"), param(nil, "Backup")],
            returns: "ConfigDiff",
            throws: true
        )
        #expect(DiffDisjointnessTemplate.suggest(for: function, shapesByName: configDiffShapes) == nil)
    }

    // MARK: - Which lists belong together

    private func pair(_ members: [(String, String)]) -> [String]? {
        let shape = TypeShape(
            name: "Diff", kind: .struct, inheritedTypes: [], hasUserGen: false,
            storedMembers: members.map { StoredMember(name: $0.0, typeName: $0.1) }, hasUserInit: false
        )
        return DiffDisjointnessTemplate.disjointPair(in: shape).map { [$0.memberA, $0.memberB] }
    }

    @Test("the pair is the two lists whose names match apart from the marker", arguments: [
        (["addedFiles", "addedRules", "removedRules"], ["addedRules", "removedRules"]),
        (["removedFiles", "removedRules", "addedRules"], ["addedRules", "removedRules"]),
        (["insertedSections", "insertedRows", "deletedRows"], ["insertedRows", "deletedRows"]),
        (["insertedRows", "removedRows"], ["insertedRows", "removedRows"]),
        (["rowsAdded", "rowsRemoved"], ["rowsAdded", "rowsRemoved"]),
        (["additions", "removals"], ["additions", "removals"]),
        (["onlyInFirst", "onlyInSecond"], ["onlyInFirst", "onlyInSecond"]),
    ])
    func pairsListsOfTheSameThing(names: [String], expected: [String]) {
        #expect(pair(names.map { ($0, "[String]") }) == expected)
    }

    /// Each could hold the same value twice in a correct diff. `newFolders` even contains `old`.
    @Test("lists of different things do not fire", arguments: [
        ["addedFiles", "removedRules"], ["addedFiles", "addedRules", "removed"],
        ["newFiles", "newFolders"], ["added", "addedThenRemoved"], ["addedRivers", "removedDrivers"],
    ])
    func unmatchedListsRejected(names: [String]) {
        #expect(pair(names.map { ($0, "[String]") }) == nil)
    }

    @Test("inserted and deleted index paths do not fire")
    func indexPathsRejected() {
        #expect(pair([("insertedRows", "[IndexPath]"), ("deletedRows", "[IndexPath]")]) == nil)
    }

    @Test("lists of different elements do not pair, and do not hide a pair")
    func elementsMustAgree() {
        #expect(pair([("addedRules", "[Rule]"), ("removedRules", "[String]")]) == nil)
        #expect(pair([("addedUsers", "[User]"), ("addedTags", "[String]"), ("removedUsers", "[String]")]) == nil)
        #expect(pair([("addedIDs", "[Int]"), ("addedNames", "[String]"), ("removedNames", "[String]")])
            == ["addedNames", "removedNames"])
    }
}
