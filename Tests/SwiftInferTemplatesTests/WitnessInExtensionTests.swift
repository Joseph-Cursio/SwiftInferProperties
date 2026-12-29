@testable import SwiftInferTemplates
import Testing

/// A type declared inside `extension Shop` is `Shop.Till`, which is how a reducer with a namesake spells it.
struct WitnessInExtensionTests {

    private static func source(_ extended: String) -> String {
        """
        extension \(extended) {
            enum Till {
                struct State { var isLoading = false; var error: String?; var alert: Int?; var sheet: Int? }
                enum Action { case reset }
            }
        }
        """
    }

    @Test(arguments: [
        ("Shop", "Shop.Till."), ("Mall.Shop", "Mall.Shop.Till."), ("`Shop`", "Shop.Till."),
        ("Mall<Int>.Shop", "Mall.Shop.Till."),
    ])
    func aPathThroughAnExtensionIsFound(extended: String, path: String) {
        let source = Self.source(extended)
        for prefix in ["", "Till.", path] {
            #expect(IdempotenceWitnessDetector.detect(actionTypeName: "\(prefix)Action", in: source).count == 1)
            #expect(!BiconditionalWitnessDetector.detect(stateTypeName: "\(prefix)State", in: source).isEmpty)
            #expect(!CardinalityWitnessDetector.detect(stateTypeName: "\(prefix)State", in: source).isEmpty)
        }
        #expect(IdempotenceWitnessDetector.detect(actionTypeName: "Desk.Till.Action", in: source).isEmpty)
    }

    /// `Shop.Till` is another type than the `Till` a reducer names.
    @Test
    func anExtensionOfANamesakeIsNotTheType() {
        let source = "enum Till { enum Action { case refresh } }\nextension Shop.Till { enum Action { case reset } }"
        #expect(IdempotenceWitnessDetector.detect(actionTypeName: "Till.Action", in: source).map(\.actionCaseName)
            == ["refresh"])
        #expect(IdempotenceWitnessDetector.detect(actionTypeName: "Shop.Till.Action", in: source).map(\.actionCaseName)
            == ["reset"])
    }

    /// What follows the extension isn't inside it.
    @Test
    func theExtensionEnds() {
        let source = Self.source("Mall.Shop") + "\nenum Desk { enum Action { case reset } }"
        #expect(IdempotenceWitnessDetector.detect(actionTypeName: "Desk.Action", in: source).count == 1)
        #expect(IdempotenceWitnessDetector.detect(actionTypeName: "Shop.Desk.Action", in: source).isEmpty)
    }
}
