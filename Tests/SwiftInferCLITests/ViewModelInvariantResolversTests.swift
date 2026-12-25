@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// PROTOTYPE — predicate resolvers for the cardinality / biconditional /
/// conservation state-invariant families.
@Suite("ViewModel invariant resolvers (prototype)")
struct ViewModelInvariantResolversTests {

    private func candidate(_ state: [(String, String)]) -> ViewModelCandidate {
        ViewModelCandidate(
            location: SourceLocation(file: "VM.swift", line: 1, column: 1),
            typeName: "VM",
            observability: .observableObject,
            stateFields: state.map { ViewModelStateField(name: $0.0, typeText: $0.1, isMutable: true) },
            actions: []
        )
    }

    @Test("cardinality: ≥2 presentation Optionals → mutual-exclusion predicate")
    func cardinality() {
        let predicate = ViewModelCardinalityResolver.resolve(
            candidate([("activeSheet", "Int?"), ("activeAlert", "Int?"), ("title", "String")])
        )
        #expect(predicate == "[(probe.activeSheet != nil), (probe.activeAlert != nil)].filter { $0 }.count <= 1")
        // A single presentation route does not fire.
        #expect(ViewModelCardinalityResolver.resolve(candidate([("activeSheet", "Int?")])) == nil)
    }

    @Test("biconditional: Bool flag + Optional sharing a stem → iff predicate")
    func biconditional() {
        let predicate = ViewModelBiconditionalResolver.resolve(
            candidate([("isActive", "Bool"), ("activeToken", "String?")])
        )
        #expect(predicate == "probe.isActive == (probe.activeToken != nil)")
        // No shared stem → no pairing.
        #expect(ViewModelBiconditionalResolver.resolve(
            candidate([("isActive", "Bool"), ("workspace", "Workspace?")])
        ) == nil)
    }

    @Test("conservation: *count* Int + collection → equality predicate")
    func conservation() {
        let predicate = ViewModelConservationResolver.resolve(
            candidate([("items", "[Int]"), ("itemCount", "Int")])
        )
        #expect(predicate == "probe.itemCount == probe.items.count")
        // No count field → no pairing.
        #expect(ViewModelConservationResolver.resolve(
            candidate([("items", "[Int]"), ("title", "String")])
        ) == nil)
    }

    @Test("conservation: each count is matched to the list it names, or declined", arguments: [
        ("itemCount", "probe.itemCount == probe.items.count"),
        ("countOfItems", "probe.countOfItems == probe.items.count"),
        ("countItems", "probe.countItems == probe.items.count"),
        ("countOffers", "probe.countOffers == probe.offers.count"),
        ("accountCount", "probe.accountCount == probe.accounts.count"),
        ("categoryCount", "probe.categoryCount == probe.categories.count"),
        ("selectedItemCount", "probe.selectedItemCount == probe.selectedItems.count"),
        ("retryCount", nil),
        ("count", nil),
    ] as [(String, String?)])
    func conservationByName(counter: String, predicate: String?) {
        let checks = ViewModelConservationResolver.checks(candidate([
            ("items", "[Int]"), ("categories", "[String]"), ("selectedItems", "Set<Int>"),
            ("accounts", "[Int]"), ("offers", "[Int]"), (counter, "Int"),
        ]))
        #expect(checks.map(\.counter) == [counter])
        #expect(checks.map(\.predicate) == [predicate])
    }

    @Test("conservation: with one list, any count is checked against it")
    func conservationSingleList() {
        let checks = ViewModelConservationResolver.checks(
            candidate([("messages", "[Int]"), ("unreadCount", "Int"), ("total", "Int")])
        )
        #expect(checks.map(\.predicate) == ["probe.unreadCount == probe.messages.count"])
        let twice = ViewModelConservationResolver.checks(
            candidate([("tracks", "[Int]"), ("tracks", "Set<Int>"), ("total", "Int"), ("totalCount", "Int")])
        )
        #expect(twice.map(\.predicate) == ["probe.totalCount == probe.tracks.count"], "one list, in two `#if` branches")
    }

    @Test("biconditional: every flag that pairs gets its own check")
    func everyFlag() {
        let checks = ViewModelBiconditionalResolver.checks(candidate([
            ("isLoading", "Bool"), ("loadingTask", "Task?"), ("isReady", "Bool"),
            ("isSaving", "Bool"), ("savingTask", "Task?"),
        ]))
        #expect(checks.map(\.flag) == ["isLoading", "isSaving"])
        #expect(checks.last?.predicate == "probe.isSaving == (probe.savingTask != nil)")
    }
}
