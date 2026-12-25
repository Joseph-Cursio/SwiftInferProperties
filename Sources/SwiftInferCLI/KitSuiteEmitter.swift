import Foundation
import PropertyLawCore
import SwiftInferCore

/// **Codegen for the laws PropertyLawKit covers but nothing writes.**
///
/// Measured on this repo: the kit's suites cover **996 laws over 299 carriers**, of which
/// **5 execute**. The gap was never a missing capability — `ProtocolCoverageMap`'s veto
/// suppresses each of those laws with a message that *names* the call
/// (`"checked by PropertyLawKit's check<Protocol>PropertyLaws"`) and generates nothing. It
/// tells you the test exists and leaves you to type ~299 call sites.
///
/// Seeing the tests is worth something on its own, separately from running them: a law you
/// can read is a claim you can disagree with, and `Equatable`'s laws passing on a *broken*
/// type is exactly the case `fixtures/equatable-signal` measured. So this emits source, for
/// a human to read and keep or discard — never applied, per the standing posture.
///
/// ## Derivability is the constraint, and it was measured before this was built
///
/// `check<Protocol>PropertyLaws` takes `using generator:` with **no default**, so every
/// emitted suite needs a `Generator<Value, _>`. `DerivationStrategist` derives one for
/// **180 of 351** covered carriers (51%), covering **598 of 1,153** laws.
///
/// The other half emit too, **commented out**, carrying the kit's own `.todo` reason — which
/// already ends with the exact signature to provide. Emitting them live would produce a file
/// that does not compile; omitting them silently would report half the work as all of it,
/// the "no silent caps" failure. Commented-out is the only option that is both honest and
/// compilable.
///
/// ## What this does not guarantee
///
/// That the live half compiles. `check<Protocol>PropertyLaws` requires `Value: Sendable`,
/// which a `TypeShape` cannot always tell us, and a carrier may be `private` or nested
/// beyond `@testable`'s reach. The output is a **draft for review**, which is why nothing
/// writes it into a build without the author asking.
public enum KitSuiteEmitter {

    /// The four numbers the header reports, bundled so `assemble` stays within the
    /// five-parameter cap.
    struct Counts {
        let liveCarriers: Int
        let blockedCarriers: Int
        let liveLaws: Int
        let blockedLaws: Int
    }

    public struct Emission: Equatable {
        public let source: String
        /// Carriers whose generator derived — emitted as live code.
        public let liveCarriers: Int
        /// Carriers needing a hand-written `gen()` — emitted commented out.
        public let blockedCarriers: Int
        public let liveLaws: Int
        public let blockedLaws: Int
    }

    /// Emit one Swift test file covering every carrier the kit's suites reach.
    ///
    /// - Parameter moduleName: the module under test, for `@testable import`. Carriers are
    ///   frequently `internal`, so a plain `import` would not see them.
    /// - Parameter defaultIsolation: the scanned target's `.defaultIsolation(_:)` setting as
    ///   `TargetIsolation` read it, or `nil` when there is none or the manifest could not be
    ///   read. Non-nil blocks every carrier — see `isolationBlocked`.
    public static func emit(
        findings: [ProtocolCoverageAudit.Finding],
        shapes: [String: PropertyLawCore.TypeShape],
        moduleName: String,
        genericParametersByName: [String: [TypeDecl.GenericParameter]] = [:],
        defaultIsolation: String? = nil,
        visibleToTestableImport: [String: Bool] = [:]
    ) -> Emission {
        // **The whole-module resolver, and leaving it out was the single biggest cost.**
        //
        // `DerivationStrategist.strategy(for:)` defaults `resolve` to `{ _ in nil }`, which
        // means a member typed as another type IN THE SAME CORPUS does not resolve — the
        // strategist can see `Money` but not that `Money.currency: Currency` is itself
        // derivable. The first version of this emitter took that default and measured 51%
        // derivable; `scaffold` had been passing a resolver since WS-6.
        let resolver = GeneratorResolver(types: Array(shapes.values))
        let resolve = resolver.customTypeGenerator
        var live: [String] = []
        var blocked: [String] = []
        var liveCarriers = 0, blockedCarriers = 0, liveLaws = 0, blockedLaws = 0
        // Every live block goes into ONE `@Suite` struct, so its test functions share a scope
        // and take their names from one table (#715). See `FunctionNameTable`.
        var functionNames = FunctionNameTable()
        let issueFunctionName = { (base: String) in functionNames.issue(base) }

        for finding in findings.sorted(by: { $0.typeName < $1.typeName }) {
            guard let shape = shapes[finding.typeName] else { continue }
            let suites = suiteConformances(for: finding)
            guard !suites.isEmpty else { continue }
            switch classify(
                finding: finding, shape: shape, suites: suites, resolve: resolve,
                genericParametersByName: genericParametersByName,
                visibleToTestableImport: visibleToTestableImport,
                defaultIsolation: defaultIsolation,
                issueFunctionName: issueFunctionName
            ) {
            case .live(let text):
                liveCarriers += 1
                liveLaws += finding.coveredLaws.count
                live.append(text)

            case .blocked(let text):
                blockedCarriers += 1
                blockedLaws += finding.coveredLaws.count
                blocked.append(text)
            }
        }

        return Emission(
            source: assemble(
                live: live,
                blocked: blocked,
                moduleName: moduleName,
                counts: Counts(
                    liveCarriers: liveCarriers, blockedCarriers: blockedCarriers,
                    liveLaws: liveLaws, blockedLaws: blockedLaws
                ),
                // Asked AFTER the loop, because the resolver accumulates a helper the
                // first time any carrier needs one and the expressions that call them
                // are produced during `classify`. Reading it earlier returns nothing.
                //
                // Emitted only when a live block references the helper's name: a blocked
                // carrier's expression is inside a comment, and a `func` emitted for it
                // alone would be unused code in a file the reader is asked to paste.
                supportingDeclarations: resolver.supportingDeclarations.filter { declaration in
                    live.contains { $0.contains(helperName(in: declaration)) }
                }
            ),
            liveCarriers: liveCarriers,
            blockedCarriers: blockedCarriers,
            liveLaws: liveLaws,
            blockedLaws: blockedLaws
        )
    }

    /// The conformances worth emitting a suite for, with subsumed ones dropped.
    ///
    /// **`Hashable`'s law set already contains `Equatable`'s** — `ProtocolCoverageMap` bakes
    /// transitive coverage in, so emitting both would run reflexivity, symmetry and
    /// transitivity twice and read as two findings where there is one. A conformance is
    /// dropped when its laws are a strict subset of another declared conformance's, which
    /// needs no model of Swift's protocol hierarchy — the sets already encode it.
    /// Conformances whose kit suite needs an argument this emitter cannot derive.
    ///
    /// `checkStrideablePropertyLaws` requires `strideGenerator: Generator<Value.Stride, _>`,
    /// and `Stride` is an associated type the scanner does not resolve — for `_HashSlot` it
    /// happens to be `Int`, but guessing would emit `missing argument for parameter
    /// 'strideGenerator'` wherever it is not. Measured: that error, plus
    /// `generic parameter 'StrideShrinker' could not be inferred`, in `HashTreeCollections`.
    ///
    /// **This is a codegen limit, not a coverage claim.** The kit does run
    /// `Strideable.distanceRoundTrip`, so `ProtocolCoverageMap`'s entry stays true and
    /// `discover` is right to defer; what is missing is our ability to write the call. A
    /// carrier reaching only this conformance is reported blocked, with the reason.
    static let conformancesNeedingUnderivableArguments: Set<String> = ["Strideable"]

    static func suiteConformances(for finding: ProtocolCoverageAudit.Finding) -> [String] {
        let declared = finding.declaredCoveringConformances
            .filter { !conformancesNeedingUnderivableArguments.contains($0) }
        let kept = declared.filter { candidate in
            guard let mine = ProtocolCoverageMap.protocolCoverage[candidate], !mine.isEmpty else {
                return false
            }
            return !declared.contains { other in
                guard other != candidate,
                      let theirs = ProtocolCoverageMap.protocolCoverage[other] else { return false }
                return mine.isStrictSubset(of: theirs)
            }
        }
        return kept.sorted()
    }

    /// One carrier's verdict: an emitted suite, or a commented-out block with the reason.
    enum CarrierBlock {
        case live(String)
        case blocked(String)
    }

    /// Decide a single carrier's fate. Extracted from `emit` on 2026-08-02, when the
    /// concrete-instantiation gate pushed that function past the 50-line body cap.
    ///
    /// **The order of the gates is the point.** Target isolation comes first, because it is
    /// the *binding* constraint — under `.defaultIsolation(MainActor.self)` no carrier
    /// compiles whatever its generator or its instantiation does (see `isolationBlocked`).
    /// Naming the carrier comes next, because a generic type that cannot be instantiated
    /// cannot produce a compiling call however good its generator is. `Deque.self` was emitted
    /// behind a derivable generator that nothing could reach, and the resulting compile error
    /// read as a generator problem. Each gate is the same mistake at a different altitude:
    /// reporting a cause the reader cannot act on while a broader one is what actually stopped
    /// the file compiling.
    static func classify(
        finding: ProtocolCoverageAudit.Finding,
        shape: PropertyLawCore.TypeShape,
        suites: [String],
        resolve: (String) -> DerivationStrategist.ComposedGenerator?,
        genericParametersByName: [String: [TypeDecl.GenericParameter]],
        visibleToTestableImport: [String: Bool] = [:],
        defaultIsolation: String? = nil,
        issueFunctionName: (String) -> String = \.self
    ) -> CarrierBlock {
        if let isolation = isolationBlocked(defaultIsolation) {
            return .blocked(blockedBlock(
                finding, suites: suites, reason: isolation, carrierName: finding.typeName
            ))
        }
        guard let carrierName = ConcreteInstantiation.rendered(
            qualifiedTypeName: finding.typeName,
            genericParametersByName: genericParametersByName
        ) else {
            return .blocked(blockedBlock(
                finding,
                suites: suites,
                reason: ConcreteInstantiation.declineReason(
                    qualifiedTypeName: finding.typeName,
                    genericParametersByName: genericParametersByName
                ) ?? "",
                carrierName: finding.typeName
            ))
        }
        // `@testable import` raises `internal` to public and leaves `private` / `fileprivate`
        // alone, so a file-scoped carrier cannot be NAMED by the emitted suite however good its
        // generator is. Blocked rather than omitted: the reader should still see that the type
        // owes laws and why it cannot have them, which is what the blocked section is for.
        //
        // The banner has warned about this since the command shipped — *a carrier may be
        // `private` or nested past what `@testable` reaches* — which put the check on the person
        // pasting the file when the emitter is the one that knows. Measured on `Euclid`: its
        // `private struct IndexPair` was worth all 40 of the subject's remaining compile errors.
        //
        // ABSENT means unknown, not private. A caller that passes no map — every existing one —
        // sees exactly the previous behaviour.
        if visibleToTestableImport[finding.typeName] == false {
            return .blocked(blockedBlock(
                finding, suites: suites,
                reason: "`\(carrierName)` is `private` or `fileprivate`, so `@testable import` "
                    + "cannot name it — `@testable` raises `internal` to public and leaves "
                    + "file-scoped declarations alone. Widen it to `internal` to run these laws.",
                carrierName: carrierName
            ))
        }
        let strategy = DerivationStrategist.strategy(for: shape, resolve: resolve)
        let generator = boundingNumerics(
            GeneratorExpressionEmitter.expression(
                typeName: finding.typeName, strategy: strategy
            )
        )
        if let overrun = typeCheckerOverrun(generator) {
            // Derives, but the composed expression is big enough to risk a compiler
            // type-check timeout. Blocked rather than emitted — see `typeCheckerOverrun`.
            return .blocked(blockedBlock(
                finding, suites: suites, reason: overrun, carrierName: carrierName
            ))
        }
        if case .todo(let reason) = strategy {
            return .blocked(blockedBlock(
                finding, suites: suites, reason: reason, carrierName: carrierName
            ))
        }
        // Names are issued only here, on the live path: a blocked carrier is a comment and
        // declares nothing, so it must not take a name a later live carrier would want.
        return .live(liveBlock(
            finding, suites: suites.map { ($0, issueFunctionName(functionName(finding.typeName, $0))) },
            generator: generator,
            isCaseIterable: strategy == .caseIterable, carrierName: carrierName
        ))
    }

    /// The `__genX` identifier a supporting declaration defines.
    ///
    /// Read off the declaration's own `func` line rather than reconstructed from a carrier
    /// name, because the two can disagree: `RecursiveGeneratorEmitter.helperName(for:)` owns
    /// the spelling and this emitter should not restate it. Returns a sentinel that matches
    /// nothing when the shape is unrecognised, so an unparseable declaration is DROPPED rather
    /// than emitted with a wrong guess — the failure then looks like today's missing symbol
    /// instead of a silently wrong generator.
    static func helperName(in declaration: String) -> String {
        guard let range = declaration.range(of: "func __gen") else { return "\u{0}" }
        let rest = declaration[range.lowerBound...].dropFirst("func ".count)
        let name = rest.prefix { $0.isLetter || $0.isNumber || $0 == "_" }
        return name.isEmpty ? "\u{0}" : String(name)
    }

    /// The column of `using:` in the suites `liveBlock` writes.
    static let usingColumn = 16

    /// `generator` with its continuation lines moved so its closing line sits at `usingColumn`,
    /// under the `using:` it follows in `liveBlock`.
    ///
    /// Swift's multi-line literal does not re-indent interpolated text, so a kit expression
    /// that spans lines lands wherever its own text puts it. Through SwiftPropertyLaws 4.11
    /// `MemberwiseEmitter` baked its `.map` at column 12, where `using:` was then, and the kit's
    /// `ExpressionLayout` rule then moved every continuation to columns relative to the
    /// expression's own first line, with its closing line at 0: placed unchanged, a `.map`
    /// would land at column 0 inside the suite. Anchoring on the closing line handles both,
    /// so this emitter does not depend on which kit resolves: under the old rule a memberwise
    /// generator moves 4, and under the new one everything moves 16. A `Gen.oneOf(` list's `)`
    /// sits at column 0 under both, so it moves 16 under both.
    ///
    /// One shape stays wrong under the old kit, as it was before this placement: a memberwise
    /// generator whose member is a multi-line `Gen.oneOf(`. Its closing `.map` is already at
    /// 12, so everything moves only 4, and the inner list's cases land at 8 and its `)` at 4,
    /// because that kit mixed its two conventions in one expression. Under the new kit it lands
    /// right.
    /// Once the package requires a kit with `ExpressionLayout`, this can become
    /// `ExpressionLayout.indentingContinuationLines(of: generator, by: usingColumn)`.
    static func placedUnderUsing(_ generator: String) -> String {
        var lines = generator.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let closing = lines.dropFirst().last(where: { !$0.isEmpty }) else { return generator }
        let shift = String(repeating: " ", count: max(0, usingColumn - closing.prefix { $0 == " " }.count))
        for index in lines.indices.dropFirst() where !lines[index].isEmpty {
            lines[index] = shift + lines[index]
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Blocks

    /// `carrierName` is the name to WRITE — `Deque<Int>` where `finding.typeName` is
    /// `Deque`. Kept separate from `typeName` on purpose: the display text, the test-function
    /// name and the `KitEvidenceRecorder` key all want the bare identifier, and only the
    /// two `.self` positions want the instantiation. Collapsing them would put angle brackets
    /// in a Swift function name.
    static func liveBlock(
        _ finding: ProtocolCoverageAudit.Finding,
        suites: [(conformance: String, functionName: String)],
        generator: String,
        isCaseIterable: Bool,
        carrierName: String
    ) -> String {
        suites.map { conformance, name in
            """
                /// `\(finding.typeName)` conforms to `\(conformance)`, so the kit checks \
            these laws.
                @Test("\(finding.typeName) — \(conformance) laws")
                func \(name)() async throws {
                    // Feeds the verdicts back to `discover`, which demotes `==`-shaped laws
                    // about a carrier whose equality the kit refuted. Records a failure too,
                    // and rethrows it.
                    let results = try await KitEvidenceRecorder.recording(
                        for: "\(finding.typeName)", packageRoot: Self.packageRoot
                    ) {
                        try await check\(conformance)PropertyLaws(
                            for: \(carrierName).self,
                            using: \(placedUnderUsing(generator))\(options(conformance, isCaseIterable: isCaseIterable))
                        )
                    }
                    // Strict-tier only, matching `EnforcementMode.default` — which the kit
                    // already enforces by throwing. A blanket `allSatisfy { .passed }` is
                    // STRICTER THAN THE KIT INTENDS and fails on advisory findings: measured
                    // here, `Hashable.distribution` (Heuristic) fails for every CaseIterable
                    // enum, because 25 cases cannot fill 1000 trials with unique hashes. No
                    // generator fixes that; the domain is the type.
                    #expect(results.allSatisfy { $0.tier != .strict || $0.outcome == .passed })
                }
            """
        }
        .joined(separator: "\n\n")
    }

    /// **The kit's own recipe is named here when it has one — see plan §4a.**
    /// `propertyLawCollectionsRecipe` is consulted from this function and no other: a blocked
    /// entry is inert text a reader acts on, so pointing at the generator that already exists
    /// costs no dependency and no live-path name-keying. `liveBlock` never sees the table.
    static func blockedBlock(
        _ finding: ProtocolCoverageAudit.Finding,
        suites: [String],
        reason: String,
        carrierName: String
    ) -> String {
        let recipe = propertyLawCollectionsRecipe(for: carrierName)
        let calls = suites.map { conformance in
            "    //     _ = try await check\(conformance)PropertyLaws("
                + "for: \(carrierName).self, using: \(recipe ?? "\(carrierName).gen()"))"
        }
        .joined(separator: "\n")
        let hint = recipe.map {
            "\n    // The kit already ships this generator: add the opt-in "
                + "`PropertyLawCollections`\n    // product and use `\($0)` — "
                + "no hand-written `gen()` needed."
        } ?? ""
        // "BLOCKED" without a cause, because the cause is the next line and only one of the
        // four gates is about the generator. This said "BLOCKED on a generator." for all of
        // them, so an isolation block — where writing a `gen()` changes nothing — announced
        // itself as a generator gap directly above a reason saying otherwise.
        return """
            // \(finding.typeName) — \(finding.coveredLaws.count) law(s), BLOCKED.
            // \(reason)\(hint)
        \(calls)
        """
    }
}
