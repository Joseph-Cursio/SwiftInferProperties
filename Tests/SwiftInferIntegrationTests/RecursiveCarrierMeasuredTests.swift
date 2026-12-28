import Foundation
import PropertyLawCore
@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// The recursive-carrier stub is **built and run**, not just string-matched.
///
/// `RecursiveCarrierStubTests` asserts the emitted text. That is necessary and
/// not sufficient: a string-emission test cannot tell a compiling stub from an
/// uncompilable one, and an uncompilable stub surfaces downstream as
/// `measured-error: build-failed` — which the report renders as an
/// *architectural* non-verdict, indistinguishable from "this carrier is out of
/// reach". That is exactly how the kit's `CaseIterable`-in-member-position bug
/// survived: every consumer that reached it emitted a stub that failed to
/// build, and the failure never pointed at codegen.
///
/// Two things are checked here that no string test can reach:
///
/// 1. **It compiles.** The depth-budgeted helper names a two-parameter generic
///    return type (`Generator<Node, AnySequence<Any>>`) and erases both arms;
///    get either wrong and there is no spellable return type.
/// 2. **It terminates.** `Gen.array(of:)` evaluates its element generator
///    eagerly, so a budget check written inside the expression rather than as
///    an early return recurses forever at generator-*construction* time. That
///    failure mode is a hang, not an error — a string test would pass while the
///    stub spun.
@Suite(.tags(.subprocess))
struct RecursiveCarrierMeasuredTests {

    private static let recursiveSubject = """
        struct Node: Equatable {
            var name: String
            var kids: [Node]
        }

        /// Idempotent by construction: sorting children by name is a fixpoint.
        func normalize(_ n: Node) -> Node {
            Node(name: n.name, kids: n.kids.map(normalize).sorted { $0.name < $1.name })
        }
        """

    private static func shape() -> IndexedTypeShape {
        IndexedTypeShape(
            name: "Node",
            kind: .struct,
            inheritedTypes: ["Equatable"],
            hasUserGen: false,
            storedMembers: [
                IndexedTypeShape.StoredMember(name: "name", typeName: "String"),
                IndexedTypeShape.StoredMember(name: "kids", typeName: "[Node]"),
            ]
        )
    }

    @Test("a recursive carrier builds, runs, and reaches a verdict")
    func recursiveCarrierRunsEndToEnd() throws {
        let typeShape = Self.shape()
        let stub = try StrategistDispatchEmitter.emit(
            StrategistDispatchEmitter.Inputs(
                carrier: "Node",
                typeShape: typeShape,
                template: "idempotence",
                functionCalls: ["normalize"],
                seedHex: .init(stateA: 1, stateB: 2, stateC: 3, stateD: 4),
                trialBudget: .small,
                preamble: Self.recursiveSubject,
                allShapes: ["Node": typeShape]
            )
        )

        // The generator must actually be the helper, or this test would pass
        // while measuring the old dead end.
        #expect(stub.contains("func __genNode(_ budget: Int)"))

        let workdir = FileManager.default.temporaryDirectory
            .appendingPathComponent("recursive-carrier-measured/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workdir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workdir) }

        _ = try VerifierWorkdir.synthesize(
            VerifierWorkdir.Inputs(workdir: workdir, userPackage: nil, stubSource: stub)
        )

        let build = try VerifierSubprocess.runSwiftBuild(workdir: workdir)
        #expect(build.exitCode == 0, """
            The recursive stub did not compile — the whole point of this suite.
            stderr:
            \(build.stderr.suffix(2_000))
            """)
        guard build.exitCode == 0 else { return }

        let run = try VerifierSubprocess.runVerifierBinary(workdir: workdir)
        let outcome = VerifyResultParser.parse(run)

        // `normalize` genuinely is idempotent, so the expected verdict is a
        // pass. What is being measured is that a verdict was *reached at all*:
        // before this change the carrier could not be generated, and a hang or
        // a build failure would both land as a non-verdict here.
        #expect(run.stdout.contains("VERIFY_DEFAULT_RESULT"), """
            No verdict marker — the stub built but produced nothing, which is
            what a non-terminating generator looks like from outside.
            stdout: \(run.stdout.suffix(1_000))
            """)
        if case .error(let reason) = outcome {
            Issue.record("verify reported an error outcome: \(reason)")
        }
        // The boundary pass draws from a copy of the helper. It used to be left out.
        #expect(run.stdout.contains("VERIFY_EDGE_TRIALS: 100"))
    }

    // MARK: - The boundary pass

    /// `tidy` and `tidyTeams` are idempotent except for a node, or a team, whose size is `Int.min`.
    /// That value is out of reach of Pass 1. Pass 2 reaches it only through the copies of the
    /// helpers, because neither function changes the outermost value's own number.
    private static let subjects = """
        struct Node: Sendable, Equatable {
            var size: Int
            var kids: [Node]
        }

        struct Person: Sendable, Equatable {
            var age: Int
            var teams: [Team]
        }

        struct Team: Sendable, Equatable {
            var size: Int
            var members: [Person]
        }

        func raised(_ size: Int) -> Int { size < Int.min + 2 ? size + 1 : size }

        func tidy(_ node: Node) -> Node {
            Node(size: node.size, kids: node.kids.map { Node(size: raised($0.size), kids: $0.kids) })
        }

        func tidyTeams(_ person: Person) -> Person {
            Person(age: person.age, teams: person.teams.map { Team(size: raised($0.size), members: $0.members) })
        }

        func hasLargerKid(_ limit: Int, _ node: Node) -> Bool {
            node.kids.contains { $0.size > limit }
        }
        """

    private static let shapes: [String: IndexedTypeShape] = {
        let types = [
            ("Node", "size", "kids", "[Node]"),
            ("Person", "age", "teams", "[Team]"),
            ("Team", "size", "members", "[Person]"),
        ]
        return Dictionary(uniqueKeysWithValues: types.map { name, number, list, element in
            (name, IndexedTypeShape(
                name: name, kind: .struct, inheritedTypes: ["Sendable", "Equatable"], hasUserGen: false,
                storedMembers: [
                    IndexedTypeShape.StoredMember(name: number, typeName: "Int"),
                    IndexedTypeShape.StoredMember(name: list, typeName: element),
                ]
            ))
        })
    }()

    private static func run(
        carrier: String,
        template: String,
        call: String,
        parameters: [String] = []
    ) throws -> String {
        let stub = try StrategistDispatchEmitter.emit(StrategistDispatchEmitter.Inputs(
            carrier: carrier, typeShape: shapes[carrier], template: template, functionCalls: [call],
            seedHex: .init(stateA: 1, stateB: 2, stateC: 3, stateD: 4), trialBudget: .small,
            preamble: subjects, allShapes: shapes,
            parameterCount: parameters.count, parameterTypeNames: parameters
        ))
        let workdir = FileManager.default.temporaryDirectory
            .appendingPathComponent("recursive-carrier-measured/\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: workdir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: workdir) }
        _ = try VerifierWorkdir.synthesize(
            VerifierWorkdir.Inputs(workdir: workdir, userPackage: nil, stubSource: stub)
        )
        let build = try VerifierSubprocess.runSwiftBuild(workdir: workdir)
        try #require(build.exitCode == 0, "the stub did not compile: \(build.stderr.suffix(2_000))")
        return try VerifierSubprocess.runVerifierBinary(workdir: workdir).stdout
    }

    @Test("the boundary pass reaches a value inside a recursive one")
    func boundaryPassReachesInside() throws {
        let output = try Self.run(carrier: "Node", template: "idempotence", call: "tidy")
        #expect(output.contains("VERIFY_DEFAULT_RESULT: PASS"))
        #expect(output.contains("VERIFY_EDGE_RESULT: FAIL"))
    }

    @Test("a law whose second parameter is recursive builds and runs both passes")
    func recursiveSecondParameter() throws {
        let output = try Self.run(
            carrier: "Int", template: "predicate", call: "hasLargerKid", parameters: ["Int", "Node"]
        )
        #expect(output.contains("VERIFY_DEFAULT_TRIALS: 100"))
        #expect(output.contains("VERIFY_EDGE_TRIALS: 100"))
    }

    /// Through SwiftPropertyLaws 4.16.0 one `Person` could hold a million others, and Pass 1 did
    /// not finish. The next release writes a function for each type, with shorter lists.
    private static var groupsAreSmall: Bool {
        let resolver = GeneratorResolver(types: shapes.values.map { $0.toKitShape() })
        _ = resolver.customTypeGenerator(forTypeName: "Person")
        return resolver.isRecursive("Person") && resolver.isRecursive("Team")
    }

    @Test(
        "types that contain each other: the boundary pass reaches one inside the other",
        .enabled(if: groupsAreSmall, "SwiftPropertyLaws 4.16.0 makes values too large to check in time")
    )
    func boundaryPassReachesAcrossAGroup() throws {
        let output = try Self.run(carrier: "Person", template: "idempotence", call: "tidyTeams")
        #expect(output.contains("VERIFY_DEFAULT_RESULT: PASS"))
        #expect(output.contains("VERIFY_EDGE_RESULT: FAIL"))
    }
}
