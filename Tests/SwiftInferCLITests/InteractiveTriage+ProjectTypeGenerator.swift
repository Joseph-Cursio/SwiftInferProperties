import PropertyLawCore
@testable import SwiftInferCLI

extension InteractiveTriage {

    /// The expressions of `projectGenerators` alone, for a test that reads no declaration.
    static func projectTypeGenerator(
        types: [TypeShape],
        aliases: [String: String] = [:],
        syntaxNode: ((String) -> String?)? = nil
    ) -> (String) -> String? {
        projectGenerators(types: types, aliases: aliases, syntaxNode: syntaxNode).expression
    }
}
