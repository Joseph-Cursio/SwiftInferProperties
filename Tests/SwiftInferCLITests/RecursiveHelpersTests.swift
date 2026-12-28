import PropertyLawCore
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// Types that contain each other, such as a `Person` with teams and a `Team` with members.
///
/// After SwiftPropertyLaws 4.16.0 the resolver writes a function for each of them, and the
/// functions call each other. Through 4.16.0 it wrote one, with the others inlined. The
/// declarations here are written by hand, so that these tests mean the same with either.
@Suite("The functions that make recursive types")
struct RecursiveHelpersTests {

    private static func helper(
        _ type: String,
        calling other: String? = nil,
        leaf: String = "Gen<Bool>.bool()"
    ) -> String {
        let nested = other.map { "\($0)(budget - 1).array(of: 0...2)" } ?? "Gen<[\(type)]>.always([])"
        return """
            /// Depth-budgeted generator for the recursive type `\(type)`.
            func __gen\(type)(_ budget: Int) -> Generator<\(type), AnySequence<Any>> {
                return zip(\(leaf), \(nested)).map { \(type)($0.0, $0.1) }.eraseToAny()
            }
            """
    }

    private static let person = helper("Person", calling: "__genTeam")
    private static let team = helper("Team", calling: "__genPerson")

    // MARK: - Which functions a file needs

    @Test("a function that is only called by another function is kept")
    func calledThroughAnother() {
        let club = Self.helper("Club")
        #expect(
            RecursiveHelpers.needed(by: ["using: __genTeam(4)"], from: [club, Self.person, Self.team])
                == [Self.person, Self.team]
        )
    }

    @Test("a chain of three is followed to its end")
    func chainOfThree() {
        let first = Self.helper("A", calling: "__genB")
        let second = Self.helper("B", calling: "__genC")
        let third = Self.helper("C", calling: "__genA")
        for start in ["__genA(4)", "__genB(4)", "__genC(4)"] {
            #expect(RecursiveHelpers.needed(by: [start], from: [first, second, third]) == [first, second, third])
        }
    }

    @Test("a function that nothing calls is left out")
    func uncalled() {
        #expect(RecursiveHelpers.needed(by: ["using: Gen<Int>.int()"], from: [Self.person, Self.team]).isEmpty)
        #expect(RecursiveHelpers.needed(by: [], from: [Self.person]).isEmpty)
    }

    @Test("a call to a longer name is not a call to a shorter one")
    func longerName() {
        let node = Self.helper("Node")
        let list = Self.helper("NodeList")
        #expect(RecursiveHelpers.needed(by: ["__genNodeList(4)"], from: [node, list]) == [list])
    }

    @Test("a name is read to its parenthesis, whatever it is made of")
    func unusualNames() {
        let tree = Self.helper("🌳")
        let leaf = Self.helper("Leaf")
        #expect(RecursiveHelpers.name(in: tree) == "__gen🌳")
        #expect(RecursiveHelpers.needed(by: ["__genLeaf(4)"], from: [leaf, tree]) == [leaf])
        #expect(RecursiveHelpers.name(in: "let person = 1") == nil)
    }

    // MARK: - The boundary pass

    private static func edgeRecipe(
        _ expression: String,
        _ declarations: [String]
    ) -> StrategistDispatchEmitter.GeneratorRecipe? {
        StrategistDispatchEmitter.edgeRecipe(from: StrategistDispatchEmitter.GeneratorRecipe(
            expression: expression, carrierTypeName: "Person", imports: ["PropertyBased"], declarations: declarations
        ))
    }

    /// `Team` holds no integer of its own here. Its function is copied all the same, because it
    /// calls `Person`'s, and the original calls the ordinary one.
    @Test("the boundary pass calls copies of the functions, and the copies call each other")
    func boundaryCopies() throws {
        let withAnInteger = Self.helper("Person", calling: "__genTeam", leaf: RawType.int.generatorExpression)
        let edge = try #require(Self.edgeRecipe("__genPerson(4)", [withAnInteger, Self.team]))
        let boundary = try #require(StrategistDispatchEmitter.edgeDomainGenerator(for: "Int"))

        #expect(edge.expression == "__boundaryGenPerson(4)")
        #expect(edge.declarations == [
            withAnInteger.replacingOccurrences(of: "__gen", with: "__boundaryGen")
                .replacingOccurrences(of: RawType.int.generatorExpression, with: boundary),
            Self.team.replacingOccurrences(of: "__gen", with: "__boundaryGen"),
        ])
    }

    @Test("functions without a value that has boundaries are not copied")
    func nothingToCopy() throws {
        let helpers = [Self.person, Self.team]
        #expect(Self.edgeRecipe("__genPerson(4)", helpers) == nil)

        let outer = "zip(\(RawType.int.generatorExpression), __genPerson(4)).map { Club($0.0, $0.1) }"
        let edge = try #require(Self.edgeRecipe(outer, helpers))
        #expect(edge.expression.contains("__genPerson(4)"))
        #expect(edge.declarations.isEmpty)
    }

    // MARK: - Whole files

    private static let groups: [[(name: String, members: [(String, String)])]] = [
        [("Person", [("age", "Int"), ("teams", "[Team]")]), ("Team", [("size", "Int"), ("members", "[Person]")])],
        [
            ("First", [("count", "Int"), ("next", "[Second]")]),
            ("Second", [("count", "Int"), ("next", "[Third]")]),
            ("Third", [("count", "Int"), ("next", "[First]")]),
        ],
        [("Node", [("count", "Int"), ("kids", "[Node]")])],
    ]

    /// `Flag` has no value with boundaries. `Club` holds one itself, beside a recursive type.
    private static let family: [(name: String, members: [(String, String)])] = groups[2] + [
        ("Flag", [("isOn", "Bool"), ("kids", "[Flag]")]),
        ("Club", [("size", "Int"), ("root", "Node")]),
        ("Holder", [("root", "Node"), ("other", "Unknown")]),
    ]

    private static func finding(_ typeName: String) -> ProtocolCoverageAudit.Finding {
        ProtocolCoverageAudit.Finding(
            typeName: typeName, coveringConformance: "Equatable", standing: .assumed,
            coveredLaws: [.equatableReflexive], declaredCoveringConformances: ["Equatable"]
        )
    }

    private static func indexed(
        _ group: [(name: String, members: [(String, String)])]
    ) -> [String: IndexedTypeShape] {
        Dictionary(uniqueKeysWithValues: group.map { type in
            (type.name, IndexedTypeShape(
                name: type.name, kind: .struct, inheritedTypes: ["Equatable", "Sendable"], hasUserGen: false,
                storedMembers: type.members.map { IndexedTypeShape.StoredMember(name: $0.0, typeName: $0.1) }
            ))
        })
    }

    /// The `__gen…` and `__boundaryGen…` functions that `source` calls but doesn't declare, and
    /// those it declares twice.
    private static func faults(in source: String) -> [String] {
        let code = source.split(separator: "\n")
            .filter { !$0.drop { $0 == " " }.hasPrefix("//") }
            .joined(separator: "\n")
        func names(after prefix: String) -> [String] {
            code.components(separatedBy: prefix).dropFirst().map { String($0.prefix { $0 != "(" }) }
        }
        return ["__gen", "__boundaryGen"].flatMap { marker in
            let declared = names(after: "func \(marker)")
            let twice = Dictionary(grouping: declared) { $0 }.filter { $0.value.count > 1 }.map { "twice: \($0.key)" }
            return Set(names(after: marker)).subtracting(declared).map { "undeclared: \($0)" } + twice
        }
    }

    @Test("a kit suite for one type of a group declares every function it calls")
    func kitSuites() {
        for group in Self.groups {
            for type in group {
                let source = KitSuiteEmitter.emit(
                    findings: [Self.finding(type.name)],
                    shapes: Self.indexed(group).mapValues { $0.toKitShape() },
                    moduleName: "M"
                ).source
                #expect(source.contains("func __gen"))
                #expect(!source.contains(RawType.int.generatorExpression))
                #expect(Self.faults(in: source).isEmpty)
            }
        }
    }

    /// `Holder` is blocked, because nothing makes an `Unknown`. The resolver has written `Node`'s
    /// function for it by then.
    @Test("a function that only a blocked type needs is not written")
    func blockedTypes() {
        let source = KitSuiteEmitter.emit(
            findings: [Self.finding("Flag"), Self.finding("Holder")],
            shapes: Self.indexed(Self.family).mapValues { $0.toKitShape() },
            moduleName: "M"
        )
        #expect(source.liveCarriers == 1)
        #expect(source.source.contains("func __genFlag("))
        #expect(!source.source.contains("func __genNode("))
    }

    private static func stub(
        for carrier: String,
        in group: [(name: String, members: [(String, String)])],
        template: String,
        parameters: [String] = []
    ) throws -> String {
        let shapes = indexed(group)
        return try StrategistDispatchEmitter.emit(StrategistDispatchEmitter.Inputs(
            carrier: carrier, typeShape: shapes[carrier], template: template, functionCalls: ["subject"],
            seedHex: .init(stateA: 1, stateB: 2, stateC: 3, stateD: 4), trialBudget: .small, allShapes: shapes,
            parameterCount: parameters.count, parameterTypeNames: parameters,
            documentedRange: template == "documented-range" ? DocumentedRange(lower: "0", upper: "1") : nil
        ))
    }

    @Test("verify runs the boundary pass for every type of a group")
    func boundaryPassRuns() throws {
        for group in Self.groups {
            for type in group {
                let stub = try Self.stub(for: type.name, in: group, template: "idempotence")
                #expect(!stub.contains("VERIFY_EDGE_TRIALS: 0"))
                #expect(stub.contains("func __boundaryGen"))
                #expect(Self.faults(in: stub).isEmpty)
            }
        }
    }

    @Test("the boundary pass draws a type's own number from the boundaries too")
    func ownNumberAndHelper() throws {
        let stub = try Self.stub(for: "Club", in: Self.family, template: "idempotence")
        let boundaryPass = try #require(stub.components(separatedBy: "// --- Pass 2: boundary").last)
        #expect(boundaryPass.contains("zip(__boundaryInt, __boundaryGenNode("))
    }

    @Test("a recipe carries only the functions it calls")
    func recipeWithoutACall() {
        let resolver = GeneratorResolver(types: Self.indexed(Self.family).values.map { $0.toKitShape() })
        _ = resolver.customTypeGenerator(forTypeName: "Node")
        #expect(!resolver.supportingDeclarations.isEmpty)
        let recipe = StrategistDispatchEmitter.GeneratorRecipe(
            expression: RawType.int.generatorExpression, carrierTypeName: "Int", imports: []
        )
        #expect(StrategistDispatchEmitter.withRecursiveHelpers(recipe, resolver: resolver, carrier: "Int") == recipe)
    }

    /// Each parameter's generator is resolved apart from the carrier's, and only the carrier's
    /// functions used to be declared.
    @Test(
        "a law declares the functions that each of its parameters needs",
        arguments: ["predicate", "documented-range"],
        [["Node"], ["Int", "Node"], ["Node", "Int"], ["Node", "Node"], ["[Node]", "Bool"], ["Flag", "Node"]]
    )
    func everyParameter(_ template: String, _ parameters: [String]) throws {
        let stub = try Self.stub(
            for: parameters[0], in: Self.family, template: template, parameters: parameters
        )
        #expect(stub.contains("func __genNode("))
        #expect(stub.contains("func __boundaryGenNode("))
        #expect(Self.faults(in: stub).isEmpty)
    }

    @Test("another law over two values draws both from the one generator")
    func otherLaws() throws {
        let stub = try Self.stub(
            for: "Node", in: Self.family, template: "commutativity", parameters: ["Node", "Node"]
        )
        #expect(stub.contains("func __boundaryGenNode("))
        #expect(Self.faults(in: stub).isEmpty)
    }

    @Test("a law with several parameters imports what each of them needs", arguments: ["Page", "Link"])
    func importsForEveryParameter(_ second: String) throws {
        let types = [("Page", [("link", "URL"), ("subpages", "[Page]")]), ("Link", [("target", "URL")])]
        let stub = try Self.stub(
            for: "Int", in: types.map { (name: $0.0, members: $0.1) }, template: "predicate",
            parameters: ["Int", second]
        )
        #expect(stub.contains("import PropertyLawKit"))
    }

    /// A made-up `Node` may be one that no code could build, so a crash on it isn't a counterexample.
    /// The parser tells by the type that the stub prints.
    @Test("a law with several parameters names the one whose values may be impossible", arguments: [
        (["Int", "Node"], "Node"), (["Node", "Int"], "Node"), (["Int", "String"], "Int"),
    ])
    func trialCarrier(_ parameters: [String], _ expected: String) throws {
        let stub = try Self.stub(for: parameters[0], in: Self.groups[2], template: "predicate", parameters: parameters)
        let printed = stub.components(separatedBy: "VERIFY_TRIAL_CARRIER: ").dropFirst()
        #expect(printed.count == 2)
        #expect(printed.allSatisfy { $0.hasPrefix("\(expected)\"") })
    }
}
