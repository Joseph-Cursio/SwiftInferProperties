import Foundation

/// Puts the markers a verdict is read from at the start of a line.
///
/// `VerifyResultParser` finds a marker at the start of a line. A function under test that prints
/// without ending its line (`print(".", terminator: "")`) leaves the next marker in the middle of
/// one, and the run was then saved as an error though the law had passed or failed.
///
/// Applied where a stub is written to disk, so an emitter can't leave it out. Only for a marker that
/// follows the function's own code: in front of any other, the newline would become part of the
/// value printed before it. `VERIFY_DEFAULT_SHRUNK` is one of those in `ViewModelInvariantStubEmitter`.
/// The emitters whose shrink phase calls the function print that newline themselves, after
/// `VERIFY_SHRINK_BEGIN`, which ends the last value.
enum StubMarkers {

    private static let opening = [
        "VERIFY_DEFAULT_RESULT:", "VERIFY_EDGE_RESULT:", "VERIFY_NOT_EXERCISED:",
        ActionSequenceStubEmitter.cleanOutcomeMarker,
    ] + VerifyResultParser.companionLawNames.flatMap { law in
        ["VERIFY_DEFAULT_LAW_\(law)_BEGIN", "VERIFY_DEFAULT_LAW_\(law)_RESULT:"]
    }

    static func onOwnLines(_ stub: String) -> String {
        opening.reduce(stub) { source, marker in
            source.replacingOccurrences(of: #"print("\#(marker)"#, with: #"print("\n\#(marker)"#)
        }
    }
}
