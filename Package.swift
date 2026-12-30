// swift-tools-version: 6.2
import CompilerPluginSupport
import PackageDescription

let package = Package(
    name: "SwiftInferProperties",
    platforms: [
        .macOS(.v26),
        .iOS(.v26),
        .tvOS(.v26),
        .watchOS(.v26),
        .visionOS(.v26)
    ],
    products: [
        .library(
            name: "SwiftInferCore",
            targets: ["SwiftInferCore"]
        ),
        .library(
            name: "SwiftInferTemplates",
            targets: ["SwiftInferTemplates"]
        ),
        // TestLifter M1.0: PRD §7 Contribution 2 — analyzes existing
        // XCTest + Swift Testing suites, slices test bodies into setup +
        // property regions (PRD §7.2), and emits LiftedSuggestions whose
        // identities feed TemplateEngine's `crossValidationFromTestLifter`
        // parameter for the +20 PRD §4.1 cross-validation signal. M1
        // ships parser + slicer + assert-after-transform → round-trip
        // detection only; M2+ add idempotence / commutativity / etc.
        .library(
            name: "SwiftInferTestLifter",
            targets: ["SwiftInferTestLifter"]
        ),
        .library(
            name: "SwiftInferCLI",
            targets: ["SwiftInferCLI"]
        ),
        // M5.2: user-facing macro library. Users import this in their
        // test target and write `@CheckProperty(.idempotent)` on the
        // function under test. The macro's expanded test stub references
        // `PropertyLawKit.SwiftPropertyBasedBackend` and `Seed`, so the
        // library re-exports `PropertyLawKit` to spare users a second
        // import. Test targets DO want `Testing.framework` (which the
        // kit transitively pulls), so the v0.4 §16 #6 Testing-framework
        // exclusion that holds for the `swift-infer` executable doesn't
        // bite here.
        .library(
            name: "SwiftInferMacro",
            targets: ["SwiftInferMacro"]
        ),
        // The write half of the kit feedback loop. Users import this in their TEST target,
        // after a `check<Protocol>PropertyLaws` call, to persist the kit's verdicts where
        // `discover` reads them (`.swiftinfer/kit-evidence.json`).
        //
        // A separate library rather than folding into `SwiftInferCore` because Core takes no
        // `PropertyLawKit` dependency by design — `KitLawOutcome` spells outcome and tier as
        // String-backed enums precisely to keep it kit-free — and the `swift-infer`
        // executable must not pull the kit's transitive swift-testing footprint. Same
        // reasoning as `SwiftInferMacro` above, which is already kit-dependent for the same
        // "lives in a test target" reason.
        .library(
            name: "SwiftInferKitEvidence",
            targets: ["SwiftInferKitEvidence"]
        ),
        .executable(
            name: "swift-infer",
            targets: ["swift-infer"]
        )
    ],
    dependencies: [
        // SwiftPropertyLaws v1.6.0+ exposes `DerivationStrategist` (and its
        // value types `TypeShape`, `StoredMember`, `RawType`, `MemberSpec`,
        // `DerivationStrategy`) publicly via the `PropertyLawCore` library
        // product. SwiftInferProperties M3 consumes `PropertyLawCore`;
        // M7.4's RefactorBridge writeouts emit `extension TypeName:
        // Semigroup {}` / `Monoid {}` against `import PropertyLawKit`,
        // requiring v1.8.0+ (the kit's first kit-defined protocol cluster).
        // M8's RefactorBridge widens this surface to `extension TypeName:
        // CommutativeMonoid {}` / `Group {}` / `Semilattice {}`, requiring
        // **v1.9.0+** (the kit's second algebraic cluster — M8.0 prereq
        // shipped at the kit's `v1.9.0` tag, 2026-05-02; v2.0.0 is the
        // post-rename equivalent).
        // **v2.1.0+** required from v1.42 onward — kit-side opt-in
        // `PropertyLawComplex` library product shipping
        // `Gen<Complex<Double>>.edgeCaseBiased()` for the Phase 1 test-
        // execution verify mode. The kit's main `PropertyLawKit` line
        // keeps a zero `swift-numerics` footprint; we only `import
        // PropertyLawComplex` from the verify harness (V1.43+).
        // `PropertyLawKit` transitively pulls swift-testing's
        // `Testing.framework`, which would prevent the `swift-infer`
        // executable from running outside a test context — only the
        // generated test-target writeouts import it.
        // **v2.6.0+** required from v1.141 onward — kit-side driver-level
        // backend shrinking (`CheckResult.shrunkFrom` / `shrinkSteps`, the
        // optional `shrink:` on `checkXxxPropertyLaws` + the per-arity law
        // builders) so verify stubs report the *minimal* counterexample.
        // **v3.3.0+** required for the WS-6 composite-carrier follow-up — the
        // now-`public` `DerivationStrategist.composedGenerator(forTypeName:resolve:)`
        // lets verify derive a top-level composite carrier (`[Rule]`, `Rule?`)
        // over an in-universe element type.
        // **v3.11.0+** — the derivation seam now recognizes Foundation value
        // types (`UUID` / `Data` / `URL` / `Decimal`) as members, mapping each
        // to the kit's curated `Gen<T>` convenience generator (v3.10.0's
        // `FoundationGenerators` + the v3.11.0 `Gen<Decimal>.decimal()`), so a
        // carrier with those members auto-derives instead of gating.
        // **v3.17.0+** — memberwise derivation composes beyond 10 members via
        // nested `zip` (chunk into groups of ≤10, zip the groups, `.map` with
        // `$0.group.position` access), raising the ceiling from 10 to 100. Pairs
        // with the discover-side composite fallback so ordinary 11–14-member
        // value types (a `Violation`, and its `[Violation]` carrier) derive
        // instead of reading "not derived" (SwiftLintRuleStudio road-test Fix 2).
        // **v4.15.0+** — `KitEvidenceRecorder` reads `PropertyLawViolation.allResults`.
        // `VerifierWorkdir.swiftPropertyLawsRequirement` is lower on purpose: a kit from
        // 4.11.0 on needs swift-syntax 603, and a verifier must also resolve beside a
        // package that is still on 602.
        .package(url: "https://github.com/Joseph-Cursio/SwiftPropertyLaws.git", from: "4.16.0"),
        .package(url: "https://github.com/swiftlang/swift-syntax.git", exact: "603.0.2"),
        .package(url: "https://github.com/apple/swift-argument-parser.git", from: "1.5.0"),
        // Idea #4 — the shared effect-vocabulary leaf. Owns the `Effect` lattice
        // and the canonical `PurityInferrer`. `SoundPurity` composes SIP's
        // `ReducerPurityAnalyzer` with SEI's purity oracle. Revision-pinned
        // (SEI carries no version tags yet); both this package and SEI pin
        // swift-syntax at exactly 603.0.2, so there is no version conflict.
        .package(
            url: "https://github.com/Joseph-Cursio/SwiftEffectInference.git",
            revision: "6062c135bcbb86b51e44d219c75dedf5714af577"
        ),
        // SHA-256 on Linux. The four hashing sites (`SuggestionIdentity`, `SamplingSeed`,
        // `SubjectFingerprint`, `LiftedTestEmitter.regressionFileHash`) import CryptoKit where it
        // exists and swift-crypto's `Crypto` where it does not; both expose the same
        // `SHA256.hash(data:)`. Every product below takes it only `.when(platforms: [.linux])`,
        // so nothing on Apple platforms builds or links it. SwiftPM still FETCHES and resolves it
        // there (with swift-asn1, its own dependency), because resolution is platform-independent.
        // The range is wide on purpose: `SHA256` has been stable since swift-crypto 1.0, and a
        // consumer pinning any 3.x–5.x release must still resolve this package.
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"6.0.0"),
        // Test-only: the Gherkin runner for the specs in Specs/. Only the `InferSpecs` test target
        // uses it, and it has no dependencies of its own.
        .package(url: "https://github.com/Joseph-Cursio/SwiftGherkin.git", from: "0.1.0")
    ],
    targets: [
        // SwiftInferCore — shared data model (FunctionSummary, Suggestion,
        // Score, ExplainabilityBlock). Pure data + parsing utilities; no CLI.
        .target(
            name: "SwiftInferCore",
            dependencies: [
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                // Evaluates `#if` against the package's build — `InactiveClauses`.
                .product(name: "SwiftIfConfig", package: "swift-syntax"),
                .product(name: "SwiftEffectInference", package: "SwiftEffectInference"),
                // M3 dep wiring (M3.1) — `PropertyLawCore` exposes
                // `DerivationStrategist` for the M4 generator-inference
                // hookup (PRD §11). M3 itself only references the types
                // (smoke test in SwiftInferCoreTests proves the dep
                // resolves and the public API is callable); active calls
                // into `DerivationStrategist.strategy(for:)` come in M4.
                .product(name: "PropertyLawCore", package: "SwiftPropertyLaws"),
                .product(name: "PropertyLawSyntaxSupport", package: "SwiftPropertyLaws"),
                // `SHA256` where CryptoKit does not exist — see the dependency's comment.
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux]))
            ]
        ),
        // SwiftInferTemplates — TemplateEngine template registry. M1 ships
        // round-trip and idempotence; subsequent milestones add the rest.
        // M4.2 adds the `PropertyLawCore` dep so `GeneratorSelection` can
        // call `DerivationStrategist.strategy(for:)` directly — Core
        // already pulls the same product (M3.1), but SwiftPM doesn't
        // re-export transitively, so the import has to be explicit here.
        .target(
            name: "SwiftInferTemplates",
            dependencies: [
                "SwiftInferCore",
                .product(name: "PropertyLawCore", package: "SwiftPropertyLaws"),
                // `LiftedTestEmitter.regressionFileHash` hashes with `SHA256`.
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux]))
            ]
        ),
        // SwiftInferTestLifter — TestLifter M1.0. Mirror of SwiftInferTemplates'
        // dep shape (Core + swift-syntax). Stays out of SwiftInferCLI's deps
        // until M1.5 wires the discover subcommand to scan tests too.
        .target(
            name: "SwiftInferTestLifter",
            dependencies: [
                "SwiftInferCore",
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax")
            ]
        ),
        // SwiftInferCLI — ArgumentParser-driven command surface. Subcommands
        // (discover, drift, etc.) live here; the executable target is a thin
        // entry point. M1.5 of TestLifter adds the SwiftInferTestLifter
        // dep so the discover pipeline can scan the test target and feed
        // CrossValidationKey records into TemplateRegistry's
        // `crossValidationFromTestLifter` parameter (the +20 PRD §4.1
        // signal lights up here).
        .target(
            name: "SwiftInferCLI",
            dependencies: [
                "SwiftInferCore",
                "SwiftInferTemplates",
                "SwiftInferTestLifter",
                // V1.47 — direct PropertyLawCore dep so IndexCommand
                // can call TypeShapeBuilder/DerivationStrategist and the
                // Verify pipeline can dispatch on a strategist result.
                // Core re-exports the product via its own dep, but
                // SwiftPM doesn't re-export transitively — the import
                // has to be explicit.
                .product(name: "PropertyLawCore", package: "SwiftPropertyLaws"),
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        ),
        // M5.2: user-facing macro target — declarations only. Re-exports
        // `PropertyLawKit` so users importing `SwiftInferMacro` can use
        // the macro-emitted `SwiftPropertyBasedBackend` + `Seed` types
        // without a second import. The actual macro impl lives in
        // `SwiftInferMacroImpl` below; this target exposes the
        // `@CheckProperty` attribute attached to it.
        .target(
            name: "SwiftInferMacro",
            dependencies: [
                "SwiftInferMacroImpl",
                .product(name: "PropertyLawKit", package: "SwiftPropertyLaws")
            ]
        ),
        // The kit → inference cable. `KitEvidenceStore.write` shipped with zero callers, so
        // `.swiftinfer/kit-evidence.json` could not be produced by anything and the kit
        // feedback loop was one-way in practice while being described as two-way.
        .target(
            name: "SwiftInferKitEvidence",
            dependencies: [
                "SwiftInferCore",
                .product(name: "PropertyLawKit", package: "SwiftPropertyLaws")
            ]
        ),
        // M5.2: compiler-plugin target hosting the macro implementation.
        // Plugin targets compile against swift-syntax and run during
        // macro expansion (a separate compiler subprocess). Mirrors the
        // kit's `PropertyLawMacroImpl` shape. Depends on `SwiftInferCore`
        // for the `SamplingSeed` derivation that the expansion embeds
        // as a literal `Seed(stateA:stateB:stateC:stateD:)` in the
        // emitted test stub, and on `PropertyLawCore` for the
        // `GeneratorExpressionEmitter` (K-prep-M1) that turns a
        // `DerivationStrategy` into the generator expression text the
        // emitted test will reference.
        .macro(
            name: "SwiftInferMacroImpl",
            dependencies: [
                "SwiftInferCore",
                // M6.3: SwiftInferTemplates dep for the shared
                // `LiftedTestEmitter` — the macro impl now delegates
                // its idempotent / round-trip text emission to the
                // emitter so the macro path and M6.4's interactive-
                // accept writeout share one canonical stub shape.
                "SwiftInferTemplates",
                .product(name: "PropertyLawCore", package: "SwiftPropertyLaws"),
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftSyntaxMacros", package: "swift-syntax"),
                .product(name: "SwiftCompilerPlugin", package: "swift-syntax"),
                .product(name: "SwiftDiagnostics", package: "swift-syntax")
            ]
        ),
        // swift-infer — executable. Sources/swift-infer/SwiftInferEntry.swift only
        // forwards to SwiftInferCommand.mainOnLargeStacks(); no logic lives here.
        .executableTarget(
            name: "swift-infer",
            dependencies: ["SwiftInferCLI"]
        ),
        // Phase 0.5's soundness arm. A separate executable because the probe must be a
        // SEPARATE PROCESS to be sandboxed at all, and `@testable` because five of the
        // nine trip-list subjects are `internal`. Not exposed as a product — nothing
        // outside this package can depend on it, and `swift-infer` does not link it.
        .executableTarget(
            name: "soundness-probe",
            dependencies: ["SwiftInferCLI", "SwiftInferCore"]
        ),
        .testTarget(
            name: "SwiftInferCoreTests",
            dependencies: [
                "SwiftInferCore",
                // Ten of this target's files `import SwiftInferTemplates` and the target never
                // declared it. That built anyway on every incremental run — SwiftPM leaves
                // `SwiftInferTemplates.swiftmodule` in the build directory and the implicit
                // search path finds it — and failed on a clean one, where this target can be
                // compiled before Templates exists. A dependency that resolves by build order
                // is not a dependency; `swift package clean && swift test` is what surfaced it.
                "SwiftInferTemplates",
                // V1.47.G.1 — tests of IndexedTypeShape ↔ TypeShape
                // conversion need PropertyLawCore symbols visible.
                .product(name: "PropertyLawCore", package: "SwiftPropertyLaws"),
                // V2.0.M2 smoke test — pins the v2.2.0 kit surface
                // (ActionSequenceFactory + StatefulGuard + Xoshiro
                // via PropertyBased) against accidental tightening.
                // Same posture as the v1.6.0 DerivationStrategist
                // smoke test.
                .product(name: "PropertyLawKit", package: "SwiftPropertyLaws"),
                // `SamplingSeedTests` re-derives a seed with `SHA256` directly.
                .product(name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux]))
            ]
        ),
        .testTarget(
            name: "SwiftInferTemplatesTests",
            dependencies: [
                "SwiftInferTemplates",
                "SwiftInferCore",
                // Test-only: the runtime backend, so the precision-boundary
                // characterization can pair each template suggestion with the
                // executable idempotence law's ground truth. Test target only —
                // the SwiftInferTemplates library product is unaffected.
                .product(name: "PropertyLawKit", package: "SwiftPropertyLaws")
            ]
        ),
        // TestLifter M1.0 — smoke test target. M1.1+ fill out the suites
        // for parser, slicer, detector, identity-equality. M1.4 adds
        // the SwiftInferTemplates dep so the load-bearing
        // CrossValidationKey-parity test can build a TemplateRegistry
        // suggestion alongside a LiftedSuggestion and assert key
        // equality.
        .testTarget(
            name: "SwiftInferTestLifterTests",
            dependencies: ["SwiftInferTestLifter", "SwiftInferTemplates", "SwiftInferCLI", "SwiftInferCore"]
        ),
        .testTarget(
            name: "SwiftInferCLITests",
            dependencies: [
                "SwiftInferCLI",
                "SwiftInferCore",
                // Imported directly by the pipeline and convert-counterexample
                // suites. Both were previously reachable only because
                // SwiftInferCLI builds them.
                "SwiftInferTemplates",
                "SwiftInferTestLifter",
                // V1.47.G.5 — StrategistDispatchEmitter tests need
                // PropertyLawCore symbols (TypeShape construction)
                // for the recipe-resolution coverage.
                .product(name: "PropertyLawCore", package: "SwiftPropertyLaws"),
                // V1.100 cycle-97 — KitV25InteractionInvariantTestsMacroSmokeTests
                // exercises kit v2.5.0's `@InteractionInvariantTests`
                // attached macro, which requires importing the
                // user-facing macro module (the `PropertyLawMacro`
                // product re-exports `PropertyLawKit`).
                .product(name: "PropertyLawMacro", package: "SwiftPropertyLaws"),
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        ),
        // Guards the write half of the kit loop. The load-bearing case is a round trip
        // through a REAL kit run: unit-testing the translation alone passes just as happily
        // while the recorded law names silently fail to match `equalityOracleLaws`.
        .testTarget(
            name: "SwiftInferKitEvidenceTests",
            dependencies: [
                "SwiftInferKitEvidence",
                "SwiftInferCore",
                .product(name: "PropertyLawKit", package: "SwiftPropertyLaws")
            ]
        ),
        .testTarget(
            name: "SwiftInferMacroTests",
            dependencies: [
                "SwiftInferMacroImpl",
                // `@testable import SwiftInferCore` in both expansion suites;
                // previously reachable only through the macro targets.
                "SwiftInferCore",
                .product(name: "SwiftSyntaxMacrosTestSupport", package: "swift-syntax")
            ]
        ),
        // SwiftInferIntegrationTests — M1.6 perf integration tests against
        // the §13 budgets, plus M1.7 §16 hard-guarantee tests. Kept in a
        // separate target so the unit suites stay fast while the
        // integration suite has room to scale. SwiftInferCLI dep added in
        // M6.2 so the discover→snapshot→reload integration test can call
        // BaselineLoader without re-implementing its read+write path.
        // TestLifter M1.5 adds SwiftInferTestLifter dep so the
        // end-to-end cross-validation +20 light-up integration test
        // can synthesize fixtures and call TestLifter.discover directly
        // alongside the CLI pipeline path.
        .testTarget(
            name: "SwiftInferIntegrationTests",
            dependencies: [
                "SwiftInferTemplates", "SwiftInferTestLifter", "SwiftInferCore", "SwiftInferCLI",
                // `DelegationGateCensusMeasuredTests` re-parses initializer bodies to resolve
                // `self.init(…)` to its target. Declared rather than reached through
                // SwiftInferCore, for the clean-build reason `SwiftInferCoreTests` records.
                .product(name: "SwiftSyntax", package: "swift-syntax"),
                .product(name: "SwiftParser", package: "swift-syntax"),
                // `NamespaceRoundTripVerifyMeasuredTests` drives `verify` through its command
                // shell and matches the `ExitCode` that `--fail-on-refutation` throws.
                .product(name: "ArgumentParser", package: "swift-argument-parser")
            ]
        ),
        // The living documentation: Specs/Features run as tests, one test case per scenario. See
        // Specs/README.md. `make test-fast` and `make ci` run it with everything else.
        .testTarget(
            name: "InferSpecs",
            dependencies: [
                "SwiftInferCore", "SwiftInferTemplates", "SwiftInferTestLifter", "SwiftInferCLI",
                // Built with the specs, which run it as a program of its own.
                "swift-infer",
                .product(name: "SwiftParser", package: "swift-syntax"),
                .product(name: "Gherkin", package: "SwiftGherkin"),
                .product(name: "GherkinTesting", package: "SwiftGherkin")
            ],
            path: "Specs/InferSpecs"
        ),
        // Wall-clock performance budgets, isolated in their own target so their
        // load-sensitive flakiness can't fail a correctness run. Skip them with
        // `swift test --skip SwiftInferPerformanceTests`; run them on their own
        // with `swift test --filter SwiftInferPerformanceTests`.
        .testTarget(
            name: "SwiftInferPerformanceTests",
            dependencies: ["SwiftInferTemplates", "SwiftInferTestLifter", "SwiftInferCore", "SwiftInferCLI"]
        )
    ]
)
