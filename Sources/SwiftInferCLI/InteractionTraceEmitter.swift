import Foundation
import SwiftInferCore

/// V2.0 M8.C — emits a `@Test`-shape Swift source file that replays
/// a failing interaction-verify run. The trace file lives at
/// `Tests/Generated/SwiftInferTraces/<workdirSegment>/trace-replay.swift`
/// and runs as a standard Swift Testing regression on subsequent
/// `swift test` invocations.
///
/// **Trace shape.** The same verifier loop M3.B / M8.A emits, but
/// wrapped in a `@Suite` + `@Test` and using `#expect(false, ...)`
/// inside a Swift trap catch — since traps cannot be intercepted in
/// Swift, the trace instead asserts that the reducer + action-
/// sequence-generator from the recorded seed completes without a
/// trap. If the trap regresses, the test crashes (which Swift Testing
/// renders as a failure); if the user fixes the bug, the test passes.
///
/// **Determinism.** The trace re-creates the verifier's Xoshiro256**
/// state from the same seed tuple (`ActionSequenceStubEmitter.seedTuple`)
/// so the same action sequences are produced. PRD §16 #6.
///
/// **Shrinking deferred.** PRD §7.2 #3's drop-prefix / drop-suffix /
/// halving shrinking is a follow-up cycle — M8.C ships the un-shrunk
/// trace as the v1 regression artifact. Shrinking lands when the
/// failing-sequence-index recovery from the verifier's stderr is
/// wired (currently the M3.B stub doesn't print which sequence
/// trapped).
public enum InteractionTraceEmitter {

    /// V2.0 M8.C / M8.D.1 / M8.D.3 / M8.D.4 — inputs to the
    /// trace-file emit. `failingSequenceIndex` supplied →
    /// burn-then-replay-one form. `minimumFailingPrefixLength`
    /// supplied (M8.D.3) → truncate the action list to a prefix.
    /// `minimumFailingSuffixStart` additionally supplied (M8.D.4) →
    /// drop the leading actions before truncation, so the replay
    /// runs only the minimal window `rawActions[start..<start+prefix]`.
    public struct Inputs: Equatable, Sendable {
        public let candidate: ReducerCandidate
        public let userModuleName: String
        public let sequenceCount: Int
        public let lengthLowerBound: Int
        public let lengthUpperBound: Int
        public let failingSequenceIndex: Int?
        public let minimumFailingPrefixLength: Int?
        public let minimumFailingSuffixStart: Int?

        public init(
            candidate: ReducerCandidate,
            userModuleName: String,
            sequenceCount: Int = ActionSequenceStubEmitter.defaultSequenceCount,
            lengthLowerBound: Int = 0,
            lengthUpperBound: Int = 16,
            failingSequenceIndex: Int? = nil,
            minimumFailingPrefixLength: Int? = nil,
            minimumFailingSuffixStart: Int? = nil
        ) {
            self.candidate = candidate
            self.userModuleName = userModuleName
            self.sequenceCount = sequenceCount
            self.lengthLowerBound = lengthLowerBound
            self.lengthUpperBound = lengthUpperBound
            self.failingSequenceIndex = failingSequenceIndex
            self.minimumFailingPrefixLength = minimumFailingPrefixLength
            self.minimumFailingSuffixStart = minimumFailingSuffixStart
        }
    }

    /// V2.0 M8.C — header marker (first non-blank line of trace
    /// output) so tests can pin the format without depending on
    /// emit-time variables.
    public static let traceHeaderMarker =
        "// swift-infer interaction-trace regression (V2.0 M8.C)"

    /// V2.0 M8.C / M8.D.1 — emit the trace file's Swift source.
    /// Pure: no disk I/O. When `inputs.failingSequenceIndex` is
    /// supplied, the body burns the (i) sequences that passed and
    /// replays only the failing one — minimal regression artifact.
    public static func emit(_ inputs: Inputs) -> String {
        let reducerCall = ActionSequenceStubEmitter.makeReducerCall(inputs.candidate)
        let applyStep = ActionSequenceStubEmitter.makeApplyStep(
            shape: inputs.candidate.signatureShape,
            reducerCall: reducerCall,
            isAsync: inputs.candidate.isAsync
        )
        let seed = ActionSequenceStubEmitter.seedTuple(for: inputs.candidate)
        var lines: [String] = [
            traceHeaderMarker,
            "// Reducer: \(inputs.candidate.qualifiedName)",
            "// Carrier: \(inputs.candidate.carrierKind.rawValue)",
            "// Signature: \(inputs.candidate.signatureDescription)",
            "// Purity: \(inputs.candidate.purity.rawValue)",
        ]
        if let failingIndex = inputs.failingSequenceIndex {
            lines.append("// Failing sequence index: \(failingIndex) (M8.D.1 recovery)")
        }
        if let prefix = inputs.minimumFailingPrefixLength {
            lines.append("// Minimum failing prefix length: \(prefix) (M8.D.3 shrinking)")
        }
        if let suffixStart = inputs.minimumFailingSuffixStart {
            lines.append("// Minimum failing suffix start: \(suffixStart) (M8.D.4 shrinking)")
        }
        lines.append("// DO NOT EDIT — regenerated on each verify-interaction "
            + "`.measuredDefaultFails` outcome.")
        lines.append("")
        // A default's type can be Foundation's.
        if !inputs.candidate.defaultedArguments.isEmpty { lines.append("import Foundation") }
        lines.append("import Testing")
        lines.append("import \(inputs.userModuleName)")
        lines.append("import PropertyBased")
        lines.append("import PropertyLawKit")
        lines.append("")
        lines.append("@Suite(\"SwiftInferTraces — \(inputs.candidate.qualifiedName)\")")
        lines.append("struct \(suiteIdentifier(for: inputs.candidate)) {")
        lines.append("    @Test(\"Replay of failing action sequence (deterministic seed)\")")
        // Async candidate (clock-deterministic-admitted, workplan Phase 4)
        // → async @Test awaiting the apply step; sync traces byte-identical.
        lines.append("    func replay()\(inputs.candidate.isAsync ? " async" : "") {")
        lines.append("        var rng = Xoshiro(seed: (\(seed)))")
        lines.append("        let generator = ActionSequenceFactory.actionSequence(")
        lines.append("            forCaseIterable: \(inputs.candidate.spelled.action).self,")
        lines.append("            length: \(inputs.lengthLowerBound)...\(inputs.lengthUpperBound)")
        lines.append("        )")
        appendReplayBody(
            inputs: inputs,
            applyStep: applyStep,
            lines: &lines
        )
        lines.append("    }")
        lines.append("}")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    /// M8.C posture (no index) vs M8.D.1 posture (burn + replay-one).
    /// Pulled to a helper so `emit` stays under SwiftLint's
    /// `function_body_length` cap as M8.D.1 branches the body.
    private static func appendReplayBody(
        inputs: Inputs,
        applyStep: [String],
        lines: inout [String]
    ) {
        if let failingIndex = inputs.failingSequenceIndex {
            // Burn the passing sequences so `rng` advances to the
            // exact state the verifier had when it produced the
            // failing sequence — same Xoshiro256** trajectory as the
            // original run.
            if failingIndex > 0 {
                lines.append("        for _ in 0..<\(failingIndex) {")
                lines.append("            _ = generator.run(using: &rng)")
                lines.append("        }")
            }
            // M8.D.3 + M8.D.4 — slice to the minimal trap-inducing
            // window when shrinking found one. drop-prefix
            // (`suffixStart`) is applied before drop-suffix (`prefix`).
            let prefix = inputs.minimumFailingPrefixLength
            let suffixStart = inputs.minimumFailingSuffixStart
            if prefix != nil || suffixStart != nil {
                lines.append("        let rawActions = generator.run(using: &rng)")
                lines.append(makeShrunkActionsExpression(
                    suffixStart: suffixStart,
                    prefixLength: prefix
                ))
            } else {
                lines.append("        let actions = generator.run(using: &rng)")
            }
            lines.append("        var state = \(inputs.candidate.spelled.state)()")
            lines.append("        for action in actions {")
            for line in applyStep {
                lines.append("            \(line)")
            }
            lines.append("        }")
        } else {
            lines.append("        for _ in 0..<\(inputs.sequenceCount) {")
            lines.append("            let actions = generator.run(using: &rng)")
            lines.append("            var state = \(inputs.candidate.spelled.state)()")
            lines.append("            for action in actions {")
            for line in applyStep {
                lines.append("                \(line)")
            }
            lines.append("            }")
            lines.append("        }")
        }
    }

    /// V2.0 M8.D.4 — emit the `let actions = ...` line for the
    /// replay body. Combines drop-prefix (`suffixStart`) and
    /// drop-suffix (`prefixLength`); either may be nil. Returns a
    /// single pre-indented (8 spaces) line ending with the
    /// expression that produces `actions`.
    static func makeShrunkActionsExpression(
        suffixStart: Int?,
        prefixLength: Int?
    ) -> String {
        switch (suffixStart, prefixLength) {
        case let (.some(start), .some(prefix)):
            return "        let actions = Array(rawActions.dropFirst(\(start)).prefix(\(prefix)))"

        case let (.some(start), .none):
            return "        let actions = Array(rawActions.dropFirst(\(start)))"

        case let (.none, .some(prefix)):
            return "        let actions = Array(rawActions.prefix(\(prefix)))"

        case (.none, .none):
            return "        let actions = rawActions"
        }
    }

    /// Build the filesystem path for the trace file under
    /// `Tests/Generated/SwiftInferTraces/<workdirSegment>/trace-replay.swift`.
    /// `packageRoot` is the user's package root (typically the working
    /// directory passed to `verify-interaction`).
    public static func traceFilePath(
        packageRoot: URL,
        candidate: ReducerCandidate
    ) -> URL {
        packageRoot
            .appendingPathComponent("Tests")
            .appendingPathComponent("Generated")
            .appendingPathComponent("SwiftInferTraces")
            .appendingPathComponent(VerifyInteractionPipeline.workdirSegment(for: candidate))
            .appendingPathComponent("trace-replay.swift")
    }

    /// V2.0 M8.C — write the trace source to disk under the canonical
    /// `Tests/Generated/SwiftInferTraces/` layout. Returns the
    /// absolute path of the written file. Creates the directory
    /// hierarchy on demand.
    public static func persist(
        inputs: Inputs,
        packageRoot: URL
    ) throws -> URL {
        let source = emit(inputs)
        let path = traceFilePath(packageRoot: packageRoot, candidate: inputs.candidate)
        try FileManager.default.createDirectory(
            at: path.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try source.write(to: path, atomically: true, encoding: .utf8)
        return path
    }

    /// Filename-safe Swift identifier for the trace's `@Suite`-bearing
    /// struct. `Inbox.body` → `Inbox_body_InteractionTrace`; bare
    /// `reduce` → `reduce_InteractionTrace`.
    ///
    /// Spelled by `VerifyInteractionPipeline.nameSegment(_:)`, the same injective spelling as
    /// the trace's directory. Each reducer's trace is its own file, but every file under
    /// `Tests/Generated/SwiftInferTraces/` compiles into one test target, so two reducers
    /// whose names differ only by `.` against `_` must not declare one struct (#716).
    static func suiteIdentifier(for candidate: ReducerCandidate) -> String {
        "\(VerifyInteractionPipeline.nameSegment(candidate.qualifiedName))_InteractionTrace"
    }
}
