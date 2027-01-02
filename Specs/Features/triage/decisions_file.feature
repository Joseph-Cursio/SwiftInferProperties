Feature: The file that remembers decisions
  `.swiftinfer/decisions.json` holds every answer given to `swift-infer discover --interactive`. It is meant to be
  committed, so that a team decides on each suggestion once, and it is plain JSON that can be edited by hand.

  Rule: A record says what was decided, about which rule, and how sure the tool was then

    Scenario: Rejecting a suggestion that scores 70
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "n"
      Then it changes these files:
        | file                       | change |
        | .swiftinfer/decisions.json | new    |
      And the identity of the idempotence of "normalize(_:)" is 429B009882E39F40
      And the file ".swiftinfer/decisions.json" has:
        """
              "decision" : "rejected",
              "identityHash" : "429B009882E39F40",
              "scoreAtDecision" : 70,
        """
      And the file ".swiftinfer/decisions.json" has:
        """
              "template" : "idempotence",
              "tier" : "likely",
        """

  Rule: A decision can be written or taken back by hand

    Scenario: A record written by hand counts, and deleting it brings the question back
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      And the file ".swiftinfer/decisions.json":
        """json
        {
          "schemaVersion": 2,
          "records": [
            {
              "identityHash": "429B009882E39F40",
              "template": "idempotence",
              "scoreAtDecision": 70,
              "tier": "likely",
              "decision": "rejected",
              "timestamp": "2026-05-07T10:30:00Z",
              "signalWeights": []
            }
          ]
        }
        """
      When I run "swift-infer discover --target Demo --interactive"
      Then it says "No new suggestions to triage."
      When the file ".swiftinfer/decisions.json" is changed to:
        """json
        { "schemaVersion": 2, "records": [] }
        """
      And I run "swift-infer discover --target Demo --interactive" and answer "a"
      Then it suggests:
        | rule        | functions     |
        | idempotence | normalize(_:) |
      And the decisions in ".swiftinfer/decisions.json" are:
        | rule        | decision |
        | idempotence | accepted |

    Scenario: Of two records for the same suggestion, the newest counts
      Somebody skipped it on one branch and rejected it on another, and the merge kept both.

      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      And the file ".swiftinfer/decisions.json":
        """json
        {
          "schemaVersion": 2,
          "records": [
            {
              "identityHash": "429B009882E39F40",
              "template": "idempotence",
              "scoreAtDecision": 70,
              "tier": "likely",
              "decision": "skipped",
              "timestamp": "2026-05-01T10:30:00Z",
              "signalWeights": []
            },
            {
              "identityHash": "429B009882E39F40",
              "template": "idempotence",
              "scoreAtDecision": 70,
              "tier": "likely",
              "decision": "rejected",
              "timestamp": "2026-06-01T10:30:00Z",
              "signalWeights": []
            }
          ]
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "s"
      Then it says "No new suggestions to triage."
      And it changes no file

  Rule: A file that can't be read is reported, and the decisions in it are not lost

    Scenario: `drift` says that it can't read the file, and warns as if nothing had been decided
      Two branches each added a decision, and nobody has resolved the merge.

      Given the Swift file:
        """swift
        struct Path: Equatable {
          var parts: [String]
          func normalized() -> Path { Path(parts: parts.filter { !$0.isEmpty }) }
        }
        """
      And the file ".swiftinfer/decisions.json":
        """
        {
          "schemaVersion": 2,
          "records": [
        <<<<<<< HEAD
            {
              "identityHash": "0F72CD900ED8CEBC",
              "template": "idempotence",
              "scoreAtDecision": 75,
              "tier": "strong",
              "decision": "rejected",
              "timestamp": "2026-05-07T10:30:00Z",
              "signalWeights": []
            }
        =======
        >>>>>>> main
          ]
        }
        """
      When I run "swift-infer drift --target Demo"
      Then it says "warning: could not parse decisions at .swiftinfer/decisions.json"
      And it says "1 drift warning emitted."
      And it exits with 0
      And it changes no file

    Scenario: An interactive run stops before the first question, and leaves the file as it is
      The new answers would take the place of everything in it.

      Given the Swift file:
        """swift
        struct Path: Equatable {
          var parts: [String]
          func normalized() -> Path { Path(parts: parts.filter { !$0.isEmpty }) }
        }
        """
      And the file ".swiftinfer/decisions.json":
        """
        {
          "schemaVersion": 2,
          "records": [
        <<<<<<< HEAD
            {
              "identityHash": "0F72CD900ED8CEBC",
              "template": "idempotence",
              "scoreAtDecision": 75,
              "tier": "strong",
              "decision": "rejected",
              "timestamp": "2026-05-07T10:30:00Z",
              "signalWeights": []
            }
        =======
        >>>>>>> main
          ]
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "s"
      Then it fails
      And it says "could not parse decisions at .swiftinfer/decisions.json"
      And it says "The file is left as it is, and nothing was added to it."
      And it doesn't say "[1/1]"
      And it changes no file

    Scenario: A slip in one record leaves the others standing, and its suggestion isn't asked about
      `reject` should be `rejected`. An answer, or Enter, would take the place of what somebody decided.

      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      And the file ".swiftinfer/decisions.json":
        """json
        {
          "schemaVersion": 2,
          "records": [
            {
              "identityHash": "429B009882E39F40",
              "template": "idempotence",
              "scoreAtDecision": 70,
              "tier": "likely",
              "decision": "reject",
              "timestamp": "2026-05-07T10:30:00Z",
              "signalWeights": []
            }
          ]
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "s"
      Then it says "the record of 429B009882E39F40 is passed over, and kept in the file, as it can't be read"
      And it says "Cannot initialize Decision from invalid String value reject"
      And it says "No new suggestions to triage."
      And it changes no file

  Rule: A file from a newer version of the tool is read as far as this version understands it

    Scenario: A newer file with nothing new in it is read, with a warning
      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        """
      And the file ".swiftinfer/decisions.json":
        """json
        {
          "schemaVersion": 3,
          "records": [
            {
              "identityHash": "429B009882E39F40",
              "template": "idempotence",
              "scoreAtDecision": 70,
              "tier": "likely",
              "decision": "rejected",
              "timestamp": "2026-05-07T10:30:00Z",
              "signalWeights": []
            }
          ]
        }
        """
      When I run "swift-infer discover --target Demo --interactive"
      Then it says "file schemaVersion 3 is newer than v2; loading what we can"
      And it says "No new suggestions to triage."
      And it changes no file

    Scenario: One decision this version doesn't know leaves the others standing, and is written back
      The made-up "postponed" stands for a decision of a later version.

      Given the Swift file:
        """swift
        func normalize(_ text: String) -> String { text.lowercased() }
        func flatten(_ text: String) -> String { text.filter { $0 != "\n" } }
        """
      And the file ".swiftinfer/decisions.json":
        """json
        {
          "schemaVersion": 3,
          "records": [
            {
              "identityHash": "429B009882E39F40",
              "template": "idempotence",
              "scoreAtDecision": 70,
              "tier": "likely",
              "decision": "rejected",
              "timestamp": "2026-05-07T10:30:00Z",
              "signalWeights": []
            },
            {
              "identityHash": "0000000000000001",
              "template": "idempotence",
              "scoreAtDecision": 70,
              "tier": "likely",
              "decision": "postponed",
              "timestamp": "2026-05-08T10:30:00Z",
              "signalWeights": []
            }
          ]
        }
        """
      When I run "swift-infer discover --target Demo --interactive" and answer "a, a"
      Then it suggests:
        | rule        | functions   |
        | idempotence | flatten(_:) |
      And the decisions in ".swiftinfer/decisions.json" are:
        | rule        | decision  |
        | idempotence | rejected  |
        | idempotence | accepted  |
        | idempotence | postponed |
