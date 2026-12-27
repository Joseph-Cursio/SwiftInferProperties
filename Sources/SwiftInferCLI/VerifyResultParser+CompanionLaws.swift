import SwiftInferCore

/// #711 — reading the companion laws a stub ran beside its primary law
/// (`StrategistDispatchEmitter.dedupeCompanionLaws`, `CompanionLawOutcome`).
///
/// **Read apart from `parse`, which decides the primary law's verdict.** A companion never prints
/// the primary law's markers and never exits, so the one thing it can do to that verdict is crash
/// before the edge pass starts (`verdictSurvivingTrappedCompanion`). Per law:
///
/// - no `_BEGIN`: the law did not run (the primary law failed first, or the entry has none), and
///   nothing is reported;
/// - `_BEGIN` and `_RESULT: PASS` / `FAIL`: held or failed, with the failing trial, input and output;
/// - `_BEGIN`, no `_RESULT` and a crash: `trapped`, inside the law;
/// - `_BEGIN`, no `_RESULT` and any other end, such as SIGKILL: the law was not checked, and nothing
///   is reported. `crashSignals` has why SIGKILL is not a crash.
extension VerifyResultParser {

    /// The laws a stub may run as companions, in the order it runs them.
    static let companionLawNames = ["C1", "C2"]

    /// Printed after the last companion. A crash before it belongs to the companions.
    static let companionLawsEnd = "VERIFY_DEFAULT_LAWS_END"

    static func companionLaws(_ output: VerifierSubprocess.Output) -> [CompanionLawOutcome] {
        let lines = markerLines(output.stdout)
        let crashed = trapReason(from: output) != nil
        return companionLawNames.compactMap { law in
            companionLaw(law, prefix: "VERIFY_DEFAULT_LAW_\(law)_", in: lines, crashed: crashed)
        }
    }

    /// The primary law's default pass printed PASS, then the run crashed among the companions.
    /// `companionLaws` reports how far they got, and the default pass's verdict stands. The edge pass
    /// comes after the companions, so it never started: zero edge trials says that, and
    /// `.edgePassTrapped` would blame a boundary value nothing had tried.
    static func verdictSurvivingTrappedCompanion(
        _ output: VerifierSubprocess.Output, lines: [String]
    ) -> VerifyOutcome? {
        guard lines.contains(where: { $0.hasPrefix("VERIFY_DEFAULT_RESULT: PASS") }),
              trapReason(from: output) != nil,
              companionLawNames.contains(where: { lines.contains("VERIFY_DEFAULT_LAW_\($0)_BEGIN") }),
              !lines.contains(companionLawsEnd) else {
            return nil
        }
        return .bothPass(
            defaultTrials: Int(value(forMarker: "VERIFY_DEFAULT_TRIALS:", in: lines) ?? "") ?? 0,
            edgeTrials: 0,
            edgeSampled: 0
        )
    }

    /// `companionLaws` as a record stores it: `nil` when none ran, so a record without
    /// companions encodes as it did before the field existed.
    static func recordedCompanionLaws(_ output: VerifierSubprocess.Output) -> [CompanionLawOutcome]? {
        let laws = companionLaws(output)
        return laws.isEmpty ? nil : laws
    }

    private static func companionLaw(
        _ law: String, prefix: String, in lines: [String], crashed: Bool
    ) -> CompanionLawOutcome? {
        guard lines.contains(prefix + "BEGIN") else { return nil }
        switch value(forMarker: prefix + "RESULT:", in: lines) {
        case "PASS":
            return CompanionLawOutcome(law: law, status: .held)

        case "FAIL":
            return CompanionLawOutcome(
                law: law,
                status: .failed,
                trial: value(forMarker: prefix + "TRIAL:", in: lines).flatMap { Int($0) },
                input: printedValue(forMarker: prefix + "INPUT:", in: lines),
                output: value(forMarker: prefix + "OUTPUT:", in: lines)
            )

        default:
            return crashed ? CompanionLawOutcome(law: law, status: .trapped) : nil
        }
    }
}
