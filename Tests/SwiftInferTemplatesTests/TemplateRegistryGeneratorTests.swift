import Foundation
import SwiftInferCore
@testable import SwiftInferTemplates
import Testing

@Suite("TemplateRegistry — cross-validation seam (M3.5)")
struct TemplateRegistryCrossValidationTests {

    @Test("Cross-validation seam adds +20 signal to matching keys")
    func crossValidationLiftsScoreOnMatchingKey() throws {
        let normalize = makeRegistryIdempotentSummary(file: "A.swift", line: 1)
        let baseline = TemplateRegistry.discover(in: [normalize])
        let target = try #require(baseline.first { $0.templateName == "idempotence" })
        let baselineTotal = target.score.total

        let crossValidated = TemplateRegistry.discover(
            in: [normalize],
            crossValidationFromTestLifter: [target.crossValidationKey]
        )
        let lifted = try #require(crossValidated.first { $0.templateName == "idempotence" })
        #expect(lifted.score.total == baselineTotal + 20)
        #expect(lifted.score.signals.contains { $0.kind == .crossValidation && $0.weight == 20 })
        #expect(lifted.identity == target.identity)
        #expect(lifted.explainability.whySuggested.contains { $0.contains("Cross-validated by TestLifter") })
    }

    @Test("Cross-validation set with no matches leaves suggestions byte-stable")
    func crossValidationNoMatchIsByteStable() {
        let normalize = makeRegistryIdempotentSummary(file: "A.swift", line: 1)
        let baseline = TemplateRegistry.discover(in: [normalize])
        let unrelated = CrossValidationKey(templateName: "never-matches", calleeNames: ["x"])
        let withCrossValidation = TemplateRegistry.discover(
            in: [normalize],
            crossValidationFromTestLifter: [unrelated]
        )
        #expect(baseline == withCrossValidation)
    }

    @Test("Cross-validation does not resurrect a contradiction-dropped suggestion")
    func crossValidationDoesNotResurrectDroppedSuggestion() {
        // Commutativity over Any → dropped by the §5.6 #2 detector.
        // Even with the suggestion's identity in the cross-validation
        // set, it stays gone — drops happen before cross-validation.
        let merge = FunctionSummary(
            name: "merge",
            parameters: [
                Parameter(label: nil, internalName: "a", typeText: "Any", isInout: false),
                Parameter(label: nil, internalName: "b", typeText: "Any", isInout: false),
            ],
            returnTypeText: "Any",
            isThrows: false,
            isAsync: false,
            isMutating: false,
            isStatic: false,
            location: SourceLocation(file: "Mixer.swift", line: 1, column: 1),
            containingTypeName: nil,
            bodySignals: .empty
        )
        let droppedSuggestion = CommutativityTemplate.suggest(for: merge)
        let crossValidated = TemplateRegistry.discover(
            in: [merge],
            crossValidationFromTestLifter: droppedSuggestion.map { [$0.crossValidationKey] } ?? []
        )
        #expect(crossValidated.allSatisfy { $0.templateName != "commutativity" })
    }
}

@Suite("TemplateRegistry — GeneratorSelection (M4.2)")
struct TemplateRegistryGeneratorTests {

    @Test("a method that takes nothing gets a generator of the type it is on")
    func methodThatTakesNothing() {
        let corpus = FunctionScanner.scanCorpus(source: """
        struct Path: Equatable {
            var text: String
            func normalized() -> Path { Path(text: text.lowercased()) }
            func encoded() -> [UInt8] { Array(text.utf8) }
            static func decoded(_ bytes: [UInt8]) -> Path { Path(text: String(decoding: bytes, as: UTF8.self)) }
        }
        """, file: "Path.swift")
        let suggestions = TemplateRegistry.discover(in: corpus.summaries, typeDecls: corpus.typeDecls)
        let sources = suggestions.reduce(into: [String: GeneratorMetadata.Source]()) {
            $0[$1.templateName] = $1.generator.source
        }
        #expect(sources["idempotence"] == .derivedMemberwise)
        #expect(sources["round-trip"] == .derivedMemberwise)
    }

    /// The generator source of each idempotence suggestion, by the function's name.
    private func idempotenceSources(_ source: String) -> [String: GeneratorMetadata.Source] {
        let corpus = FunctionScanner.scanCorpus(source: source, file: "Library.swift")
        let suggestions = TemplateRegistry.discover(
            in: corpus.summaries, typeDecls: corpus.typeDecls,
            typeAliases: corpus.typeAliases, qualifiedAliases: corpus.qualifiedAliases
        )
        return suggestions.filter { $0.templateName == "idempotence" }
            .reduce(into: [:]) { $0[$1.evidence[0].displayName] = $1.generator.source }
    }

    @Test("a nested type is found by its last name, or as Self, as the accepted test finds it")
    func nestedType() {
        let sources = idempotenceSources("""
        struct Library {
            struct Title: Equatable {
                var text: String
                func normalized() -> Title { Title(text: text.lowercased()) }
                static func normalize(_ title: Title) -> Title { title }
                static func canonicalize(_ title: Self) -> Self { title }
            }
            static func sanitize(_ titles: [Title]) -> [Title] { titles }
        }
        """)
        #expect(sources == [
            "normalized()": .derivedMemberwise, "normalize(_:)": .derivedMemberwise,
            "canonicalize(_:)": .derivedMemberwise, "sanitize(_:)": .derivedComposite,
        ])
    }

    @Test("another type with the same last name doesn't lend a nested type its generator")
    func sameLastName() {
        let sources = idempotenceSources("""
        struct Title: Codable, Equatable { var text: String }
        struct Library {
            final class Title: Equatable {
                private let token: AnyObject
                private init(token: AnyObject) { self.token = token }
                static func == (lhs: Title, rhs: Title) -> Bool { lhs.token === rhs.token }
                func normalized() -> Title { self }
                static func normalize(_ title: Title) -> Title { title }
            }
        }
        """)
        #expect(sources == ["normalized()": .todo, "normalize(_:)": .notYetComputed])
    }

    @Test("an extension of a nested type doesn't see the types beside it, as in Swift and the accepted test")
    func extensionOfNestedType() {
        let opaque = """
        final class Item: Equatable {
            private let token: AnyObject
            private init(token: AnyObject) { self.token = token }
            static func == (lhs: Item, rhs: Item) -> Bool { lhs.token === rhs.token }
        }
        """
        let plain = "struct Item: Equatable { var number: Int }"
        func source(_ outer: String, _ nested: String) -> GeneratorMetadata.Source? {
            idempotenceSources("""
            \(outer)
            enum Shop { \(nested); struct Page {} }
            extension Shop.Page { static func normalize(_ item: Item) -> Item { item } }
            """)["normalize(_:)"]
        }
        #expect(source(opaque, plain) == .todo)
        #expect(source(plain, opaque) == .derivedMemberwise)
    }

    @Test("a type is found however the signature spells it", arguments: [
        ("[Self]", .derivedComposite), ("Self?", .derivedComposite), ("Shelf.Book", .derivedMemberwise),
        ("Name", .derivedComposite), ("Volume", .derivedMemberwise), ("Shelf.Label", .derivedMemberwise),
    ] as [(String, GeneratorMetadata.Source)])
    func spellings(spelling: String, expected: GeneratorMetadata.Source) {
        let sources = idempotenceSources("""
        typealias Name = String
        typealias Volume = Library.Shelf.Book
        struct Library: Equatable {
            typealias Code = Int
            struct Shelf {
                struct Book: Equatable { var title: String }
                struct Label: Equatable { var code: Code }
            }
            var number: Int
            static func normalize(_ value: \(spelling)) -> \(spelling) { value }
        }
        """)
        #expect(sources == ["normalize(_:)": expected])
    }

    /// The source decides what the accepted test has, so each keeps the one it had.
    @Test("only a function that takes a nested Codable type gets the JSON scaffold when nothing derives")
    func nestedCodableType() {
        let sources = idempotenceSources("""
        struct Library {
            final class Title: Codable, Equatable {
                private let token: Token
                private init(token: Token) { self.token = token }
                static func == (lhs: Title, rhs: Title) -> Bool { true }
                func normalized() -> Title { self }
                static func normalize(_ title: Title) -> Title { title }
                static func canonicalize(_ title: Self) -> Self { title }
            }
        }
        """)
        #expect(sources == [
            "normalized()": .todo, "normalize(_:)": .derivedCodableRoundTrip, "canonicalize(_:)": .todo,
        ])
    }

    @Test("a type declared elsewhere and Codable here gets the JSON scaffold, also where a method takes nothing")
    func codableTypeDeclaredElsewhere() {
        let sources = idempotenceSources("""
        extension Title: Codable {
            func normalized() -> Title { self }
            static func normalize(_ title: Title) -> Title { title }
        }
        """)
        #expect(sources == ["normalized()": .derivedCodableRoundTrip, "normalize(_:)": .derivedCodableRoundTrip])
    }

    @Test("GeneratorSelection populates derivedMemberwise from corpus TypeShapes")
    func generatorSelectionPopulatesDerivedMemberwise() throws {
        // End-to-end: discover sees a Money struct with stdlib members
        // plus a normalize idempotence candidate over Money. The
        // generator-selection pass calls DerivationStrategist on the
        // Money TypeShape and rebuilds the suggestion with
        // .derivedMemberwise / .medium.
        let directory = try writeRegistryFixture(named: "GenSelectMemberwise", contents: """
        struct Money {
            let amount: Int
            let currency: String
        }
        struct Sanitizer {
            func normalize(_ value: Money) -> Money {
                return normalize(normalize(value))
            }
        }
        """)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suggestions = try TemplateRegistry.discover(in: directory)
        let idempotence = try #require(suggestions.first { $0.templateName == "idempotence" })
        #expect(idempotence.generator.source == .derivedMemberwise)
        #expect(idempotence.generator.confidence == .medium)
        #expect(idempotence.generator.sampling == .notRun)
    }

    @Test("GeneratorSelection derives stdlib-typed carriers via the composite fallback")
    func generatorSelectionDerivesStdlibTypedProperties() throws {
        // `normalize(String) -> String` — String isn't a corpus TypeShape, but it is
        // trivially generatable. The old "open decision #2 (a) skip non-corpus types"
        // left it `.notYetComputed`; the road-test showed app kernels are
        // overwhelmingly stdlib/collection-typed, so selection now derives it
        // directly (`.derivedComposite`) rather than telling the reader "not derived".
        let directory = try writeRegistryFixture(named: "GenSelectStdlib", contents: """
        struct Sanitizer {
            func normalize(_ value: String) -> String {
                return normalize(normalize(value))
            }
        }
        """)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suggestions = try TemplateRegistry.discover(in: directory)
        let idempotence = try #require(suggestions.first { $0.templateName == "idempotence" })
        #expect(idempotence.generator.source == .derivedComposite)
        #expect(idempotence.generator.confidence == .high)
    }

    @Test("GeneratorSelection populates registered for static gen() corpus types")
    func generatorSelectionPopulatesRegisteredForUserGen() throws {
        // Widget declares a static gen() in its primary body — strategist
        // returns .userGen → .registered with .high confidence.
        let directory = try writeRegistryFixture(named: "GenSelectUserGen", contents: """
        struct Widget {
            let id: Int
            static func gen() -> Int { 0 }
        }
        struct Sanitizer {
            func normalize(_ value: Widget) -> Widget {
                return normalize(normalize(value))
            }
        }
        """)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suggestions = try TemplateRegistry.discover(in: directory)
        let idempotence = try #require(suggestions.first { $0.templateName == "idempotence" })
        #expect(idempotence.generator.source == .registered)
        #expect(idempotence.generator.confidence == .high)
    }
}
