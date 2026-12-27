import PropertyLawCore
import SwiftInferCore
@testable import SwiftInferTemplates
import Testing

/// The selection-subset template — `filter-subset` for a collection nested in a
/// container argument (`layerChain(URL, ConfigTree) -> [DiscoveredConfig]` owes
/// `result ⊆ ConfigTree.configs`). The name gates the shape; the corpus
/// `TypeShape` index supplies the container's `[T]` member.
@Suite("Selection-subset — container-member selection")
struct SelectionSubsetTemplateTests {

    private static let loc = SourceLocation(file: "Sel.swift", line: 1, column: 1)

    private func param(_ label: String?, _ type: String) -> Parameter {
        Parameter(label: label, internalName: label ?? "value", typeText: type, isInout: false)
    }

    private func summary(
        _ name: String,
        params: [Parameter],
        returns: String?,
        mutating: Bool = false,
        async: Bool = false,
        isStatic: Bool = false,
        qualifiedOwner: String? = nil
    ) -> FunctionSummary {
        FunctionSummary(
            name: name,
            parameters: params,
            returnTypeText: returns,
            isThrows: false,
            isAsync: async,
            isMutating: mutating,
            isStatic: isStatic,
            location: Self.loc,
            containingTypeName: "Engine",
            bodySignals: .empty,
            qualifiedContainingTypeName: qualifiedOwner
        )
    }

    /// A `ConfigTree`-like container with a `[DiscoveredConfig]` member.
    private var configTreeShapes: [String: TypeShape] {
        [
            "ConfigTree": TypeShape(
            name: "ConfigTree",
            kind: .struct,
            inheritedTypes: [],
            hasUserGen: false,
            storedMembers: [StoredMember(name: "configs", typeName: "[DiscoveredConfig]")],
            hasUserInit: false
            ),
        ]
    }

    // MARK: - Fires

    @Test("a layerChain-shaped selection owes the container-member subset law")
    func layerChainShapeFires() throws {
        let function = summary(
            "layerChain",
            params: [param("for", "URL"), param("in", "ConfigTree")],
            returns: "[DiscoveredConfig]"
        )
        let suggestion = try #require(SelectionSubsetTemplate.suggest(for: function, shapesByName: configTreeShapes))
        #expect(suggestion.templateName == "selection-subset")
        let caveats = suggestion.explainability.whyMightBeWrong.joined(separator: "\n")
        #expect(caveats.contains("ConfigTree.configs"))
        #expect(caveats.contains("⊆"))
    }

    // MARK: - Does not fire

    @Test("a non-selection name does not fire")
    func nonSelectionNameRejected() {
        let function = summary("computeConfigs", params: [param("in", "ConfigTree")], returns: "[DiscoveredConfig]")
        #expect(SelectionSubsetTemplate.suggest(for: function, shapesByName: configTreeShapes) == nil)
    }

    @Test("a container with no matching-element member does not fire")
    func noMatchingMemberRejected() {
        // ConfigTree has `[DiscoveredConfig]`, but this returns `[String]`.
        let function = summary("selectNames", params: [param("in", "ConfigTree")], returns: "[String]")
        #expect(SelectionSubsetTemplate.suggest(for: function, shapesByName: configTreeShapes) == nil)
    }

    @Test("a bare [T] argument is left to filter-subset (no double proposal)")
    func directHaystackDeferredToFilterSubset() {
        let function = summary(
            "selectConfigs",
            params: [param(nil, "[DiscoveredConfig]"), param("in", "ConfigTree")],
            returns: "[DiscoveredConfig]"
        )
        #expect(SelectionSubsetTemplate.suggest(for: function, shapesByName: configTreeShapes) == nil)
    }

    @Test("an unknown container type (not in the corpus) does not fire")
    func unknownContainerRejected() {
        let function = summary("layerChain", params: [param("in", "ConfigTree")], returns: "[DiscoveredConfig]")
        #expect(SelectionSubsetTemplate.suggest(for: function, shapesByName: [:]) == nil)
    }

    @Test("a mutating selection does not fire")
    func mutatingRejected() {
        let function = summary(
            "selectInPlace",
            params: [param("in", "ConfigTree")],
            returns: "[DiscoveredConfig]",
            mutating: true
        )
        #expect(SelectionSubsetTemplate.suggest(for: function, shapesByName: configTreeShapes) == nil)
    }

    // MARK: - Which collection is meant

    private func shape(_ name: String, _ members: [(String, String)]) -> TypeShape {
        TypeShape(
            name: name, kind: .struct, inheritedTypes: [], hasUserGen: false,
            storedMembers: members.map { StoredMember(name: $0.0, typeName: $0.1) }, hasUserInit: false
        )
    }

    /// Any of these collections may hold the result, and nothing in the signature says which.
    /// Taking the first proposed `result ⊆ Tree.ignored` for a function that filters `Tree.configs`.
    @Test("more than one collection the result could come from does not fire", arguments: [
        ["Tree"], ["Solo", "Other"], ["Solo", "Solo"],
    ])
    func ambiguousCollectionRejected(containers: [String]) {
        let shapes = [
            "Tree": shape("Tree", [("ignored", "[Config]"), ("configs", "[Config]")]),
            "Solo": shape("Solo", [("configs", "[Config]")]),
            "Other": shape("Other", [("extras", "[Config]")]),
        ]
        let function = summary("selectApplicable", params: containers.map { param(nil, $0) }, returns: "[Config]")
        #expect(SelectionSubsetTemplate.suggest(for: function, shapesByName: shapes) == nil)
    }

    /// `rules.filter { … }` on the receiver, with a criteria argument that also holds rules. Shapes
    /// are keyed by the full name, so a nested type is looked up by that.
    @Test("a method whose own type holds a matching collection does not fire", arguments: ["Engine", "Lint.Engine"])
    func receiverCollectionRejected(owner: String) {
        let shapes = [
            owner: shape(owner, [("rules", "[Rule]")]),
            "Criteria": shape("Criteria", [("excluded", "[Rule]")]),
        ]
        let method = summary(
            "selectRules", params: [param(nil, "Criteria")], returns: "[Rule]", qualifiedOwner: owner
        )
        #expect(SelectionSubsetTemplate.suggest(for: method, shapesByName: shapes) == nil)

        // A static function has no receiver to select from.
        let function = summary(
            "selectRules", params: [param(nil, "Criteria")], returns: "[Rule]",
            isStatic: true, qualifiedOwner: owner
        )
        #expect(SelectionSubsetTemplate.suggest(for: function, shapesByName: shapes) != nil)
    }

    @Test("another kind of collection of the element makes the match ambiguous", arguments: [
        "[Config]?", "Set<Config>", "[String: Config]", "Page<Config>",
    ])
    func otherCollectionsRejected(type: String) {
        let member = ["Tree": shape("Tree", [("configs", "[Config]"), ("other", type)])]
        let one = summary("selectApplicable", params: [param(nil, "Tree")], returns: "[Config]")
        #expect(SelectionSubsetTemplate.suggest(for: one, shapesByName: member) == nil)

        let argument = ["Tree": shape("Tree", [("configs", "[Config]")])]
        let two = summary("selectApplicable", params: [param(nil, "Tree"), param(nil, type)], returns: "[Config]")
        #expect(SelectionSubsetTemplate.suggest(for: two, shapesByName: argument) == nil)
    }

    @Test("an existential element is recognised in another collection")
    func existentialElementRejected() {
        let shapes = ["Rules": shape("Rules", [("disabled", "[any Rule]"), ("all", "[String: any Rule]")])]
        let function = summary("selectRules", params: [param(nil, "Rules")], returns: "[any Rule]")
        #expect(SelectionSubsetTemplate.suggest(for: function, shapesByName: shapes) == nil)
    }

    @Test("a single element, a test on one and collections of other elements still fire", arguments: [
        "Config", "Config?", "Config!", "(Config) -> Bool", "KeyPath<Config, Bool>", "Predicate<Config>",
        "[ConfigPath]",
    ])
    func unrelatedTypesStillFire(type: String) throws {
        let shapes = [
            "Engine": shape("Engine", [("names", "[String]")]),
            "Tree": shape("Tree", [("other", type), ("configs", "[Config]")]),
        ]
        let function = summary(
            "selectApplicable", params: [param(nil, "Tree"), param(nil, type)], returns: "[Config]"
        )
        let match = try #require(SelectionSubsetTemplate.selectionMatch(for: function, shapesByName: shapes))
        #expect(match.collectionMember == "configs")
    }
}
