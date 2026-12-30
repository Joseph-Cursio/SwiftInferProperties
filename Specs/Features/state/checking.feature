Feature: Finding out whether an app's state keeps its rules
  Some rules are about what must always be true of an app's state, such as "the selected message is one of the
  messages". `swift-infer verify-interaction --all` tests those that `discover-interaction` suggests. It sends random
  lists of actions to a reducer (a function from a state and an action to the next state), or calls a view model's
  methods in a random order, and looks at the rule after every step (docs/user/reference.md, `verify-interaction`).

  # In the reducer below, deleting the last message leaves the selection on it. The view model has the same mistake.

  Rule: Each rule about a reducer's state is tested on 1024 random lists of actions

    @builds
    Scenario: A selection that outlives its message is caught, and the count of messages is seen to be right
      Given the Swift file:
        """swift
        public struct Message: Equatable, Identifiable, Sendable {
          public let id: Int
        }

        public struct InboxState: Equatable, Sendable {
          public var messages: [Message] = []
          public var messageCount: Int = 0
          public var selectedMessageID: Int?

          public init() {}
        }

        public enum InboxAction: CaseIterable, Sendable {
          case receive, selectLast, deleteLast
        }

        public func inbox(state: InboxState, action: InboxAction) -> InboxState {
          var next = state
          switch action {
          case .receive:
            next.messages.append(Message(id: next.messages.count))
            next.messageCount += 1
          case .selectLast:
            next.selectedMessageID = next.messages.last?.id
          case .deleteLast:
            guard next.messages.popLast() != nil else { return next }
            next.messageCount -= 1
          }
          return next
        }
        """
      When I run "swift-infer verify-interaction --all --target Demo"
      Then it says "[measured-defaultFails]            inbox  referential-integrity  state.selectedMessageID == nil ||"
      And it says "inbox  conservation  state.messageCount == state.messages.count — totalRuns=1024 clean=1024"
      And it says "Summary: 3 measured-bothPass, 1 measured-defaultFails"

    # The run stops at a list of actions that breaks the rule, but only the list's number is shown, so the reader has to
    # find out alone how the state went wrong. The PRD (v2.0, "Trace replay") has the list cut short and saved as a test
    # under Tests/Generated/SwiftInferTraces. That happens today only when the reducer crashes. Should it be built for a
    # broken rule too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/874
    @builds @undecided
    Scenario: A broken rule comes without the actions that broke it, and no test is saved
      Given the Swift file:
        """swift
        public struct Message: Equatable, Identifiable, Sendable {
          public let id: Int
        }

        public struct InboxState: Equatable, Sendable {
          public var messages: [Message] = []
          public var messageCount: Int = 0
          public var selectedMessageID: Int?

          public init() {}
        }

        public enum InboxAction: CaseIterable, Sendable {
          case receive, selectLast, deleteLast
        }

        public func inbox(state: InboxState, action: InboxAction) -> InboxState {
          var next = state
          switch action {
          case .receive:
            next.messages.append(Message(id: next.messages.count))
            next.messageCount += 1
          case .selectLast:
            next.selectedMessageID = next.messages.last?.id
          case .deleteLast:
            guard next.messages.popLast() != nil else { return next }
            next.messageCount -= 1
          }
          return next
        }
        """
      When I run "swift-infer verify-interaction --all --target Demo --family referential-integrity"
      Then it says "verifier exited with code 5 at sequence index 0 — the invariant check trapped — property refuted"
      And it changes these files:
        | file                                                                               | change |
        | .swiftinfer/verify-evidence.json                                                   | new    |
        | .swiftinfer/verify-interaction-workdir/inbox/Package.resolved                      | new    |
        | .swiftinfer/verify-interaction-workdir/inbox/Package.swift                         | new    |
        | .swiftinfer/verify-interaction-workdir/inbox/Sources/SwiftInferVerifier/main.swift | new    |

    # The action has no values to make up, so its three cases could be listed. Today the program that is built needs
    # `CaseIterable`, and what is shown is the end of a compiler error. The docs ask for a list of cases only when an
    # action carries values (docs/reference/prove-then-show.md).
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/873
    @builds @wip
    Scenario: A reducer whose actions aren't CaseIterable is tested
      Given the Swift file:
        """swift
        public struct Message: Equatable, Identifiable, Sendable {
          public let id: Int
        }

        public struct InboxState: Equatable, Sendable {
          public var messages: [Message] = []
          public var messageCount: Int = 0
          public var selectedMessageID: Int?

          public init() {}
        }

        public enum InboxAction: Equatable, Sendable {
          case receive, selectLast, deleteLast
        }

        public func inbox(state: InboxState, action: InboxAction) -> InboxState {
          var next = state
          switch action {
          case .receive:
            next.messages.append(Message(id: next.messages.count))
            next.messageCount += 1
          case .selectLast:
            next.selectedMessageID = next.messages.last?.id
          case .deleteLast:
            guard next.messages.popLast() != nil else { return next }
            next.messageCount -= 1
          }
          return next
        }
        """
      When I run "swift-infer verify-interaction --all --target Demo --family referential-integrity"
      Then it says "[measured-defaultFails]            inbox  referential-integrity"

    # An app's own reducer is seldom public. `verify` and prove-then-show do reach functions that aren't, with
    # `@testable import`. Should this command do the same?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/873
    @undecided
    Scenario: A reducer that isn't public isn't tested, and the reason is given
      Given the Swift file:
        """swift
        struct Message: Equatable, Identifiable, Sendable {
          let id: Int
        }

        struct InboxState: Equatable, Sendable {
          var messages: [Message] = []
          var messageCount: Int = 0
          var selectedMessageID: Int?
        }

        enum InboxAction: CaseIterable {
          case receive, selectLast, deleteLast
        }

        func inbox(state: InboxState, action: InboxAction) -> InboxState {
          var next = state
          switch action {
          case .receive:
            next.messages.append(Message(id: next.messages.count))
            next.messageCount += 1
          case .selectLast:
            next.selectedMessageID = next.messages.last?.id
          case .deleteLast:
            guard next.messages.popLast() != nil else { return next }
            next.messageCount -= 1
          }
          return next
        }
        """
      When I run "swift-infer verify-interaction --all --target Demo --family referential-integrity"
      Then it says "[architectural-coverage-pending]   inbox  referential-integrity"
      And it says "the generated program can't call `inbox`: it isn't public"

  Rule: Each rule about a view model's properties is tested by calling its methods

    @builds
    Scenario: A selection that outlives its track is caught, and the count of tracks is seen to be right
      Given the Swift file:
        """swift
        import Observation

        public struct Track: Equatable, Identifiable, Sendable {
          public let id: Int
        }

        @Observable
        public final class PlaylistModel {
          public private(set) var tracks: [Track] = []
          public private(set) var trackCount: Int = 0
          public var selectedTrackID: Int?

          public init() {}

          public func addTrack() {
            tracks.append(Track(id: tracks.count))
            trackCount += 1
          }

          public func selectLastTrack() {
            selectedTrackID = tracks.last?.id
          }

          public func removeLastTrack() {
            guard tracks.popLast() != nil else { return }
            trackCount -= 1
          }
        }
        """
      When I run "swift-infer verify-interaction --all --target Demo"
      Then it says:
        """
          PlaylistModel.referential-integrity (selectedTrackID): REFUTED (trial 0)
          PlaylistModel.conservation (trackCount): VERIFIED (100 trials)
        """

    # Many SwiftUI view models are written like this. Today the program that is built calls the methods from outside the
    # main actor, so it doesn't compile, and each rule is an ERROR with some 90 lines of what the build said.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/873
    @builds @wip
    Scenario: A view model on the main actor is tested as well
      Given the Swift file:
        """swift
        import Observation

        public struct Track: Equatable, Identifiable, Sendable {
          public let id: Int
        }

        @MainActor
        @Observable
        public final class PlaylistModel {
          public private(set) var tracks: [Track] = []
          public private(set) var trackCount: Int = 0
          public var selectedTrackID: Int?

          public init() {}

          public func addTrack() {
            tracks.append(Track(id: tracks.count))
            trackCount += 1
          }

          public func selectLastTrack() {
            selectedTrackID = tracks.last?.id
          }

          public func removeLastTrack() {
            guard tracks.popLast() != nil else { return }
            trackCount -= 1
          }
        }
        """
      When I run "swift-infer verify-interaction --all --target Demo"
      Then it says "PlaylistModel.referential-integrity (selectedTrackID): REFUTED"

  Rule: A reducer that crashes is found, whatever rules it has

    # `removeLast` stops the program when the deck is empty.
    @builds
    Scenario: Drawing from an empty deck is reported as a crash in the reducer's own code
      Given the Swift file:
        """swift
        public struct DeckState: Equatable, Sendable {
          public var cards: [Int] = [1, 2, 3]
          public var hand: [Int] = []

          public init() {}
        }

        public enum DeckAction: CaseIterable, Sendable {
          case draw, discard
        }

        public func deck(state: DeckState, action: DeckAction) -> DeckState {
          var next = state
          switch action {
          case .draw:
            next.hand.append(next.cards.removeLast())
          case .discard:
            next.hand = []
          }
          return next
        }
        """
      When I run "swift-infer verify-interaction --target Demo"
      Then it says "trap in the subject's own code"

    # Generated files go in a test target's Generated folder
    # (docs/user/reference.md, Generated output layout). Today this one goes in Tests/Generated, which is in no target,
    # so `swift test` never runs it, and neither the output nor the file says so.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/874
    @builds @wip
    Scenario: The actions that drew from an empty deck are saved where swift test runs them
      Given the Swift file:
        """swift
        public struct DeckState: Equatable, Sendable {
          public var cards: [Int] = [1, 2, 3]
          public var hand: [Int] = []

          public init() {}
        }

        public enum DeckAction: CaseIterable, Sendable {
          case draw, discard
        }

        public func deck(state: DeckState, action: DeckAction) -> DeckState {
          var next = state
          switch action {
          case .draw:
            next.hand.append(next.cards.removeLast())
          case .discard:
            next.hand = []
          }
          return next
        }
        """
      When I run "swift-infer verify-interaction --target Demo"
      Then the file "Tests/DemoTests/Generated/SwiftInferTraces/deck/trace-replay.swift" has:
        """
        @Test("Replay of failing action sequence (deterministic seed)")
        """

  Rule: accept-check-interaction tests the rules you accepted once more

    @builds
    Scenario: An accepted rule that a change has broken no longer holds
      Given the Swift file:
        """swift
        public struct Message: Equatable, Identifiable, Sendable {
          public let id: Int
        }

        public struct InboxState: Equatable, Sendable {
          public var messages: [Message] = []
          public var messageCount: Int = 0
          public var selectedMessageID: Int?

          public init() {}
        }

        public enum InboxAction: CaseIterable, Sendable {
          case receive, selectLast, deleteLast
        }

        public func inbox(state: InboxState, action: InboxAction) -> InboxState {
          var next = state
          switch action {
          case .receive:
            next.messages.append(Message(id: next.messages.count))
            next.messageCount += 1
          case .selectLast:
            next.selectedMessageID = next.messages.last?.id
          case .deleteLast:
            guard next.messages.popLast() != nil else { return next }
            next.messageCount -= 1
            next.selectedMessageID = nil
          }
          return next
        }
        """
      When I run "swift-infer accept-interaction --target Demo --identity 6B6163E207F693B8 --decision accepted"
      And the Swift file is changed to:
        """swift
        public struct Message: Equatable, Identifiable, Sendable {
          public let id: Int
        }

        public struct InboxState: Equatable, Sendable {
          public var messages: [Message] = []
          public var messageCount: Int = 0
          public var selectedMessageID: Int?

          public init() {}
        }

        public enum InboxAction: CaseIterable, Sendable {
          case receive, selectLast, deleteLast
        }

        public func inbox(state: InboxState, action: InboxAction) -> InboxState {
          var next = state
          switch action {
          case .receive:
            next.messages.append(Message(id: next.messages.count))
            next.messageCount += 1
          case .selectLast:
            next.selectedMessageID = next.messages.last?.id
          case .deleteLast:
            guard next.messages.popLast() != nil else { return next }
            next.messageCount -= 1
          }
          return next
        }
        """
      And I run "swift-infer accept-check-interaction --target Demo"
      Then it says "[now-fails] referential-integrity invariant 0x6B6163E207F693B8 on inbox"

    # accept-interaction takes a decision about a view model's rule. Today accept-check-interaction looks for a reducer
    # called PlaylistModel, finds none, and calls that an error, so nothing watches over the rule.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/873
    @wip
    Scenario: An accepted rule about a view model is tested too
      Given the Swift file:
        """swift
        import Observation

        public struct Track: Equatable, Identifiable, Sendable {
          public let id: Int
        }

        @Observable
        public final class PlaylistModel {
          public private(set) var tracks: [Track] = []
          public private(set) var trackCount: Int = 0

          public init() {}

          public func addTrack() {
            tracks.append(Track(id: tracks.count))
            trackCount += 1
          }

          public func removeLastTrack() {
            guard tracks.popLast() != nil else { return }
            trackCount -= 1
          }
        }
        """
      When I run "swift-infer accept-interaction --target Demo --identity F1870975952344A9 --decision accepted"
      And I run "swift-infer accept-check-interaction --target Demo"
      Then it says "[still-passes] conservation invariant 0xF1870975952344A9 on PlaylistModel"
