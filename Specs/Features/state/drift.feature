Feature: What a check changes, and when new rules are warned about

  `swift-infer verify-interaction` tries a suggested rule on many random orders of actions, and keeps what it found in
  `.swiftinfer/verify-evidence.json`. `discover-interaction` then shows a rule that passed as Verified.
  `swift-infer drift-interaction` is for a build server: it is meant to warn about rules worth deciding on that are new
  since a snapshot, called the baseline, and it never fails the build.

  # The evidence files here were written by hand in the form that verify-interaction writes. Its own runs, which build the
  # package, are shown elsewhere.

  Rule: What a check found counts until the file with the reducer changes

    Scenario: A rule that nothing has checked is Likely
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction: CaseIterable { case shuffle, clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist {
          Playlist(tracks: action == .clear ? [] : state.tracks.reversed())
        }
        """
      When I run "swift-infer discover-interaction --target Demo"
      Then it says "1 interaction-invariant suggestion."
      And it says:
        """
        Family:    idempotence
        Score:     40 (Likely)
        """

    Scenario: A rule that passed its check is Verified
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction: CaseIterable { case shuffle, clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist {
          Playlist(tracks: action == .clear ? [] : state.tracks.reversed())
        }
        """
      And the file ".swiftinfer/verify-evidence.json":
        """json
        {
          "schemaVersion": 1,
          "records": [{
            "identityHash": "458CE3CB615CCD5D", "template": "idempotence", "outcome": "measured-bothPass",
            "detail": "totalRuns=1024 clean=1024", "excludedActionCount": 0,
            "subjectFingerprint": "CF3CFE6035525FC9", "capturedAt": "2026-12-01T09:00:00Z", "swiftInferVersion": "1.160.0"
          }]
        }
        """
      When I run "swift-infer discover-interaction --target Demo"
      Then it says "1 interaction-invariant suggestion."
      And it says:
        """
        Family:    idempotence
        Score:     90 (Verified)
        """

    Scenario: A rule that failed its check is no longer suggested
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction: CaseIterable { case shuffle, clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist {
          Playlist(tracks: action == .clear ? [] : state.tracks.reversed())
        }
        """
      And the file ".swiftinfer/verify-evidence.json":
        """json
        {
          "schemaVersion": 1,
          "records": [{
            "identityHash": "458CE3CB615CCD5D", "template": "idempotence", "outcome": "measured-defaultFails",
            "detail": "failed at sequence 3", "excludedActionCount": 0,
            "subjectFingerprint": "CF3CFE6035525FC9", "capturedAt": "2026-12-01T09:00:00Z", "swiftInferVersion": "1.160.0"
          }]
        }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "1 interaction-invariant suggestion."
      And it says "Family:    determinism"

    Scenario: Once anything in the reducer's file is changed, a pass on the old file doesn't count, and it says so
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction: CaseIterable { case shuffle, clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist {
          Playlist(tracks: action == .clear ? [] : state.tracks.reversed())
        }
        """
      And the file ".swiftinfer/verify-evidence.json":
        """json
        {
          "schemaVersion": 1,
          "records": [{
            "identityHash": "458CE3CB615CCD5D", "template": "idempotence", "outcome": "measured-bothPass",
            "detail": "totalRuns=1024 clean=1024", "excludedActionCount": 0,
            "subjectFingerprint": "CF3CFE6035525FC9", "capturedAt": "2026-12-01T09:00:00Z", "swiftInferVersion": "1.160.0"
          }]
        }
        """
      When the Swift file is changed to:
        """swift
        /// The tracks, in the order they play.
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction: CaseIterable { case shuffle, clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist {
          Playlist(tracks: action == .clear ? [] : state.tracks.reversed())
        }
        """
      And I run "swift-infer discover-interaction --target Demo"
      Then it says "1 interaction-invariant suggestion."
      And it says:
        """
        Family:    idempotence
        Score:     40 (Likely)
        """
      And it says "is NOT being applied: it was measured against a DIFFERENT version of the file"

  Rule: Drift warns about Strong and Verified rules that aren't in the baseline

    Scenario: A new rule that is only Likely isn't worth a warning
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction: CaseIterable { case shuffle, clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist {
          Playlist(tracks: action == .clear ? [] : state.tracks.reversed())
        }
        """
      When I run "swift-infer drift-interaction --target Demo"
      Then it exits with 0
      And it says "No drift detected."

    # No rule about state is Strong before its check, so without the file that verify-interaction keeps, such as on a build
    # server that wasn't given it, there is never a warning.
    Scenario: A new rule that passed its check is warned about
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction: CaseIterable { case shuffle, clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist {
          Playlist(tracks: action == .clear ? [] : state.tracks.reversed())
        }
        """
      And the file ".swiftinfer/verify-evidence.json":
        """json
        {
          "schemaVersion": 1,
          "records": [{
            "identityHash": "458CE3CB615CCD5D", "template": "idempotence", "outcome": "measured-bothPass",
            "detail": "totalRuns=1024 clean=1024", "excludedActionCount": 0,
            "subjectFingerprint": "CF3CFE6035525FC9", "capturedAt": "2026-12-01T09:00:00Z", "swiftInferVersion": "1.160.0"
          }]
        }
        """
      When I run "swift-infer drift-interaction --target Demo"
      Then it exits with 0
      And it says "warning: drift: new Verified idempotence invariant 0x458CE3CB615CCD5D on reduce"
      And it says "1 drift warning emitted."

    Scenario: The baseline keeps the rules that passed their checks, so they aren't warned about again
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction: CaseIterable { case shuffle, clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist {
          Playlist(tracks: action == .clear ? [] : state.tracks.reversed())
        }
        """
      And the file ".swiftinfer/verify-evidence.json":
        """json
        {
          "schemaVersion": 1,
          "records": [{
            "identityHash": "458CE3CB615CCD5D", "template": "idempotence", "outcome": "measured-bothPass",
            "detail": "totalRuns=1024 clean=1024", "excludedActionCount": 0,
            "subjectFingerprint": "CF3CFE6035525FC9", "capturedAt": "2026-12-01T09:00:00Z", "swiftInferVersion": "1.160.0"
          }]
        }
        """
      When I run "swift-infer discover-interaction --target Demo --update-baseline"
      Then the file ".swiftinfer/interaction-baseline.json" has:
        """
        458CE3CB615CCD5D
        """
      When I run "swift-infer drift-interaction --target Demo"
      Then it says "No drift detected."

    Scenario: A dry run says where the baseline would go, and writes nothing
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction: CaseIterable { case shuffle, clear }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist {
          Playlist(tracks: action == .clear ? [] : state.tracks.reversed())
        }
        """
      When I run "swift-infer discover-interaction --target Demo --update-baseline --dry-run"
      Then it changes no file
      And it says "[dry-run] would write interaction-baseline to"
      And it says ".swiftinfer/interaction-baseline.json"
