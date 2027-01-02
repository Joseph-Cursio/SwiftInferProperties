import Foundation
import SwiftEffectInference
import Testing

@testable import SwiftInferCore
@testable import SwiftInferTemplates

/// **Marking a function `throws` doesn't turn the impure-subject veto off** (#841).
///
/// Until 2027-01-01 the veto passed over a throwing function whatever refuted it, so that a `try` it can't
/// follow would not cost `encode(to:)` its `codable-round-trip` row. That let through a throwing function that
/// deletes a file, and an accepted `input-totality` test ran it. Only the propagated `try` is spared now.
///
/// Every arm runs the real scanner over real source, so what the scanner records is under test too. The
/// controls are the rows the old exception was for.
@Suite("Veto — a throwing subject is withheld for everything but a `try` that can't be followed")
struct ThrowingSubjectVetoTests {

    /// `source`'s functions, and the veto's answer for one law of `template` over the one named `name`.
    static func law(over name: String, in source: String, template: String = "idempotence") throws -> Suggestion {
        let summaries = FunctionScanner.scan(source: source, file: "Subject.swift")
        let subject = try #require(summaries.first { $0.name == name })
        let proposed = Suggestion(
            templateName: template,
            evidence: [Evidence(displayName: name, signature: "", location: subject.location)],
            score: Score(signals: [Signal(kind: .predicateSignature, weight: 30, detail: "shape")]),
            generator: GeneratorMetadata(source: .derivedComposite, confidence: .high, sampling: .notRun),
            explainability: ExplainabilityBlock(whySuggested: ["shape (+30)"], whyMightBeWrong: []),
            identity: SuggestionIdentity(canonicalInput: "\(template)::\(name)")
        )
        return TemplateRegistry.applyImpureSubjectVeto(to: [proposed], summaries: summaries)[0]
    }

    static func isVetoed(_ suggestion: Suggestion) -> Bool {
        suggestion.score.signals.contains { $0.kind == .impureSubject && $0.isVeto }
    }

    private static func normalize(_ code: String, effects: String) -> String {
        """
        enum Text {
            static var calls = 0
            static func normalize(_ text: String) \(effects) -> String {
                \(code)
                return text.lowercased()
            }
        }
        """
    }

    @Test(
        "the same call withholds the law with `throws` and without it",
        arguments: [
            "_ = FileManager.default.contents(atPath: text)",
            "FileHandle.standardError.write(Data(text.utf8))",
            "_ = try? String(contentsOf: URL(fileURLWithPath: text))",
            "UserDefaults.standard.set(text, forKey: \"last\")",
            "URLSession.shared.dataTask(with: URL(string: text)!).resume()",
            "print(text)",
            "NSLog(text)",
            "if Date.now > .distantFuture { return text }",
            "if Calendar.current.firstWeekday == 1 { return text }",
            "Self.calls += 1",
            "precondition(!text.isEmpty)",
        ]
    )
    func throwsChangesNothing(code: String) throws {
        #expect(Self.isVetoed(try Self.law(over: "normalize", in: Self.normalize(code, effects: ""))), "control")
        #expect(Self.isVetoed(try Self.law(over: "normalize", in: Self.normalize(code, effects: "throws"))))
    }

    @Test("a `try` on a call that deletes a file is vetoed for the call")
    func deletingAFileWithTryIsVetoed() throws {
        let source = Self.normalize("try FileManager.default.removeItem(atPath: text)", effects: "throws")
        #expect(Self.isVetoed(try Self.law(over: "normalize", in: source)))
    }

    @Test(
        "a throwing function that touches nothing keeps its law",
        arguments: ["", "if text.isEmpty { throw Failure.empty }", "try check(text)"]
    )
    func nothingButThrowingIsKept(code: String) throws {
        #expect(!Self.isVetoed(try Self.law(over: "normalize", in: Self.normalize(code, effects: "throws"))))
    }

    /// `Process` is only in the signature, so the `.run` token is all that refutes the spawn.
    @Test("a process that arrives as a parameter and is run is vetoed by `.run` alone")
    func runningAProcessIsVetoed() throws {
        let source = "func launch(_ process: Process) throws -> Int { try process.run(); return 0 }"
        #expect(Self.isVetoed(try Self.law(over: "launch", in: source)))
    }

    /// Without `throws` the join retracts the verdict. It retracts only `.pure`, so the veto looks itself.
    @Test("a function that raises only its own errors is vetoed for an impure function it calls")
    func impureCalleeOfAPartialFunctionIsVetoed() throws {
        let source = """
        func wipe(_ path: String) { try? FileManager.default.removeItem(atPath: path) }
        func normalize(_ text: String) throws -> String {
            guard !text.isEmpty else { throw Failure.empty }
            wipe(text)
            return text
        }
        """
        #expect(Self.isVetoed(try Self.law(over: "normalize", in: source)))
    }

    /// The join follows one hop, and the veto reads its names afterwards. Following a second was declined.
    @Test("a function judged pure keeps its law, though what it calls calls an impure function")
    func secondHopOfAPureFunctionIsKept() throws {
        let source = """
        func wipe(_ path: String) { try? FileManager.default.removeItem(atPath: path) }
        func tidy(_ text: String) -> String { wipe(text); return text }
        func normalize(_ text: String) -> String { tidy(text) }
        """
        let summaries = PackagePurityJoin.applied(to: FunctionScanner.scan(source: source, file: "Subject.swift"))
        let refuting = PackagePurityJoin.refutingNames(in: summaries)
        let vetoed = summaries.filter { TemplateRegistry.isImpureWithWitness($0, refutingNames: refuting) }
        #expect(refuting == ["wipe", "tidy"])
        #expect(vetoed.map(\.name) == ["wipe", "tidy"])
    }

    @Test("a codec's `encode(to:)` keeps its round trip")
    func encodeToKeepsItsRoundTrip() throws {
        let source = """
        struct Version: Codable {
            func encode(to encoder: any Encoder) throws {
                var container = encoder.singleValueContainer()
                try container.encode(description)
            }
        }
        """
        #expect(!Self.isVetoed(try Self.law(over: "encode", in: source, template: "codable-round-trip")))
    }

    @Test("an `encode(to:)` that can trap keeps its round trip, and one that deletes a file doesn't")
    func onlyATrapIsSparedInEncodeTo() throws {
        func source(_ code: String) -> String {
            """
            struct Table: Codable {
                func encode(to encoder: any Encoder) throws {
                    var container = encoder.singleValueContainer()
                    \(code)
                }
            }
            """
        }
        let trapping = source("try container.encode(key as! String)")
        #expect(!Self.isVetoed(try Self.law(over: "encode", in: trapping, template: "codable-round-trip")))
        #expect(Self.isVetoed(try Self.law(over: "encode", in: trapping)), "another law keeps the veto on a trap")
        let deleting = source("try FileManager.default.removeItem(atPath: key as! String)")
        #expect(Self.isVetoed(try Self.law(over: "encode", in: deleting, template: "codable-round-trip")))
    }

    // MARK: - The templates the veto treats differently

    @Test(
        "a trap in a throwing parser keeps `input-totality`, which says so, and no other law",
        arguments: ["(_ text: String)", "(_ text: String, strict: Bool = false)"]
    )
    func trapInAThrowingParserKeepsTotality(parameters: String) throws {
        let source = "func parse\(parameters) throws -> Int { try check(text); return Int(text)! }"
        let totality = try Self.law(over: "parse", in: source, template: "input-totality")
        #expect(!Self.isVetoed(totality))
        #expect(totality.explainability.whySuggested.contains { $0.contains("`parse` can trap") })
        #expect(Self.isVetoed(try Self.law(over: "parse", in: source)))
    }

    @Test(
        "a throwing parser that deletes a file loses `input-totality`, whether or not it can also trap",
        arguments: ["", "precondition(!text.isEmpty)"]
    )
    func impureThrowingParserLosesTotality(trap: String) throws {
        let source = """
        func parse(_ text: String) throws -> Int {
            \(trap)
            try FileManager.default.removeItem(atPath: text)
            return 0
        }
        """
        #expect(Self.isVetoed(try Self.law(over: "parse", in: source, template: "input-totality")))
    }

    /// The law is about the effect, and its stub calls nothing until it is completed.
    @Test("a throwing handler keeps `replay-idempotence`, and loses a law that would run it")
    func handlerKeepsReplayIdempotence() throws {
        let source = """
        func download(_ id: String) async throws -> Bool {
            if try await store.find(id) != nil { return false }
            FileManager.default.createFile(atPath: id, contents: nil)
            return true
        }
        """
        #expect(!Self.isVetoed(try Self.law(over: "download", in: source, template: "replay-idempotence")))
        #expect(Self.isVetoed(try Self.law(over: "download", in: source)))
    }

    /// Until #841 nothing looked at what a function that raises only its own errors calls, so its
    /// `replay-idempotence` row stood. The effect is a call away here, and the law is still about it.
    @Test("a handler that raises only its own errors keeps `replay-idempotence` when a helper has the effect")
    func handlerWithAnImpureHelperKeepsReplayIdempotence() throws {
        let source = """
        func record(_ id: String) { UserDefaults.standard.set(true, forKey: id) }
        func charge(_ id: String) throws -> Bool {
            guard !id.isEmpty else { throw OrderError.empty }
            record(id)
            return true
        }
        """
        #expect(!Self.isVetoed(try Self.law(over: "charge", in: source, template: "replay-idempotence")))
        #expect(Self.isVetoed(try Self.law(over: "charge", in: source, template: "input-totality")))
        #expect(Self.isVetoed(try Self.law(over: "charge", in: source)))
    }

    /// Both were withheld before #841 too: the veto only gets stricter.
    @Test(
        "a handler gains no `replay-idempotence` row it didn't have",
        arguments: [
            "func charge(_ id: String) -> Bool { record(id); print(id); return true }",
            "func charge(_ id: String) throws -> Bool { record(id); return try check(id) }",
        ]
    )
    func handlerGainsNoReplayIdempotence(handler: String) throws {
        let source = """
        func record(_ id: String) { UserDefaults.standard.set(true, forKey: id) }
        \(handler)
        """
        #expect(Self.isVetoed(try Self.law(over: "charge", in: source, template: "replay-idempotence")))
    }
}
