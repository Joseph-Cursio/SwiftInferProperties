Feature: Which rules are suggested about an app's state

  Some things should be true of an app whatever its user has tapped: the selected track is still in the playlist, and a
  sheet and an alert aren't open together. `swift-infer discover-interaction` suggests such rules. It goes by the names
  and types of the state's fields and of the actions, so every rule is a guess until it has been checked.

  Rule: An action that sounds like it sets something should do the same twice as once

    Scenario: Clearing and selecting should do no more the second time, but adding and shuffling may
      Given the Swift file:
        """swift
        struct Playlist: Equatable { var tracks: [String] = [] }
        enum PlaylistAction { case add(String), clear, selectTrack(Int), shuffle }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer discover-interaction --target Demo"
      Then it says "2 interaction-invariant suggestions."
      And it says:
        """
        Family:    idempotence
        Score:     40 (Likely)
        Reducer:   reduce
        Location:  Sources/Demo/Demo.swift:4
        State:     Playlist
        Action:    PlaylistAction
        Predicate: .clear
        """
      And it says "Predicate: .selectTrack"

    # A name counts if it starts with "set", "select", "show" or "present", and it doesn't have to be a whole word. So
    # `settleBill` counts, though paying twice is just what it mustn't do quietly. Should the next letter have to be a
    # capital?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/871
    @undecided
    Scenario: Settling a bill is taken for setting something
      Given the Swift file:
        """swift
        struct Account: Equatable { var balance: Int = 0 }
        enum AccountAction { case settleBill(Int) }

        func reduce(state: Account, action: AccountAction) -> Account { state }
        """
      When I run "swift-infer discover-interaction --target Demo"
      Then it says "1 interaction-invariant suggestion."
      And it says "Predicate: .settleBill"

    # `clear`, `reset`, `refresh`, `dismiss`, `cancel`, `close` and `hide` count only as the whole name, while `show`
    # and `select` may have more after them. Closing a sheet twice is as harmless as showing it twice. Should they count
    # at the start of a name too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/871
    @undecided
    Scenario: Showing the sheet gets a rule, but dismissing the sheet doesn't
      Given the Swift file:
        """swift
        struct Player: Equatable { var volume: Int = 5 }
        enum PlayerAction { case showSheet, dismissSheet, clearQueue }

        func reduce(state: Player, action: PlayerAction) -> Player { state }
        """
      When I run "swift-infer discover-interaction --target Demo"
      Then it says "1 interaction-invariant suggestion."
      And it says "Predicate: .showSheet"

  Rule: Fields that belong together make a rule, which is shown with --include-possible

    Every reducer also gets a rule that the same state and action always give the same result. It is one of the
    suggestions counted here.

    Scenario: Without --include-possible, it only says how many rules are hidden
      Given the Swift file:
        """swift
        struct Playlist: Equatable {
          var tracks: [String] = []
          var trackCount: Int = 0
        }
        enum PlaylistAction { case add(String) }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer discover-interaction --target Demo"
      Then it says "0 interaction-invariant suggestions shown (2 at .possible tier hidden"

    Scenario: The selected track must be one of the tracks, and has nothing to do with the artists
      Given the Swift file:
        """swift
        struct Track: Identifiable, Equatable { let id: Int }
        struct Artist: Identifiable, Equatable { let id: Int }

        struct Playlist: Equatable {
          var tracks: [Track] = []
          var artists: [Artist] = []
          var selectedTrackID: Int?
        }
        enum PlaylistAction { case add(Track) }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "2 interaction-invariant suggestions."
      And it says "Family:    referential-integrity"
      And it says "Predicate: state.selectedTrackID == nil || state.tracks.contains { $0.id == state.selectedTrackID }"
      And it says "Predicate: reduce(s, a) == reduce(s, a)"

    # Today the rule compares each artist's id with the whole selected artist: `$0.id == state.selectedArtist`. Swift
    # refuses that, so the rule can never be checked.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/868
    @wip
    Scenario: When the state keeps the whole selected artist, the rule doesn't compare it with an id
      Given the Swift file:
        """swift
        struct Artist: Identifiable, Equatable { let id: Int }

        struct Library: Equatable {
          var artists: [Artist] = []
          var selectedArtist: Artist?
        }
        enum LibraryAction { case add(Artist) }

        func reduce(state: Library, action: LibraryAction) -> Library { state }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "Predicate: state.selectedArtist == nil || state.artists.contains {"
      And it doesn't say "$0.id == state.selectedArtist }"

    Scenario: A count that is kept beside a list must be the size of the list
      Given the Swift file:
        """swift
        struct Playlist: Equatable {
          var tracks: [String] = []
          var trackCount: Int = 0
        }
        enum PlaylistAction { case add(String) }

        func reduce(state: Playlist, action: PlaylistAction) -> Playlist { state }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "2 interaction-invariant suggestions."
      And it says "Family:    conservation"
      And it says "Predicate: state.trackCount == state.tracks.count"
      And it says "Predicate: reduce(s, a) == reduce(s, a)"

    Scenario: At most one of a sheet and an alert may be open
      Given the Swift file:
        """swift
        struct Player: Equatable {
          var isShowingSheet: Bool = false
          var isShowingAlert: Bool = false
        }
        enum PlayerAction { case play }

        func reduce(state: Player, action: PlayerAction) -> Player { state }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "2 interaction-invariant suggestions."
      And it says "Family:    cardinality"
      And it says "Predicate: (state.isShowingSheet ? 1 : 0) + (state.isShowingAlert ? 1 : 0) <= 1"
      And it says "Predicate: reduce(s, a) == reduce(s, a)"

    # Most Swift is written like this. Today only the rule that every reducer gets is suggested: a field with no written
    # type is passed over, and nothing says so.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/868
    @wip
    Scenario: The sheet and the alert get their rule when Swift works out that they are Bool
      Given the Swift file:
        """swift
        struct Player: Equatable {
          var isShowingSheet = false
          var isShowingAlert = false
        }
        enum PlayerAction { case play }

        func reduce(state: Player, action: PlayerAction) -> Player { state }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "Predicate: (state.isShowingSheet ? 1 : 0) + (state.isShowingAlert ? 1 : 0) <= 1"

    Scenario: A loading flag should be on exactly when there is a download, even if its type isn't written
      Given the Swift file:
        """swift
        struct Library: Equatable {
          var isLoading = false
          var download: String?
        }
        enum LibraryAction { case open }

        func reduce(state: Library, action: LibraryAction) -> Library { state }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "2 interaction-invariant suggestions."
      And it says "Family:    biconditional"
      And it says "Predicate: state.isLoading == (state.download != nil)"
      And it says "Predicate: reduce(s, a) == reduce(s, a)"

    # In a reducer's state, every such flag is paired with every optional, and the suggestion itself says that many of
    # the pairs will be wrong. In a view model, the optional's name must hold the flag's name without its `is`, as
    # `loadingError` does for `isLoading`. Should a reducer's names have to match too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/871
    @undecided
    Scenario: An open sheet is tied to the selected track, though the two have nothing in common
      Given the Swift file:
        """swift
        struct Player: Equatable {
          var isShowingSheet: Bool = false
          var selectedTrackID: Int?
        }
        enum PlayerAction { case play }

        func reduce(state: Player, action: PlayerAction) -> Player { state }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "2 interaction-invariant suggestions."
      And it says "Predicate: state.isShowingSheet == (state.selectedTrackID != nil)"

  Rule: Every reducer should give the same result for the same state and action

    Scenario: If anyone can add actions, one that the reducer doesn't know should change nothing
      Given the Swift file:
        """swift
        struct Player: Equatable { var volume: Int = 5 }
        protocol PlayerAction {}
        struct TurnUp: PlayerAction {}

        func reduce(state: Player, action: PlayerAction) -> Player {
          action is TurnUp ? Player(volume: state.volume + 1) : state
        }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "2 interaction-invariant suggestions."
      And it says "Predicate: reduce(s, unknown) == s"
      And it says "Predicate: reduce(s, a) == reduce(s, a)"

    # The reference says it runs against every reducer it detects. Today `press` is the only one of the two that gets
    # rules, as they share a state and an action, and nothing says that `hold` was left out.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/868
    @wip
    Scenario: Two reducers for the same state and actions both get their rules
      Given the Swift file:
        """swift
        struct Player: Equatable { var volume: Int = 5 }
        enum Button { case louder, reset }

        func press(player: Player, button: Button) -> Player {
          button == .reset ? Player() : Player(volume: player.volume + 1)
        }
        func hold(player: Player, button: Button) -> Player {
          button == .reset ? Player() : Player(volume: player.volume + 10)
        }
        """
      When I run "swift-infer discover-interaction --target Demo"
      Then it says "Reducer:   press"
      And it says "Reducer:   hold"

  Rule: A view model gets rules from its properties and methods too, but not the one about equal results

    Scenario: A playlist's view model gets five kinds of rule
      Given the Swift file:
        """swift
        import Observation

        struct Track: Identifiable, Equatable { let id: Int }

        @Observable
        final class PlaylistModel {
          var tracks: [Track] = []
          var selectedTrackID: Int?
          var trackCount: Int = 0
          var sheet: String?
          var alert: String?
          var isLoading: Bool = false
          var loadingError: String?

          func add(_ track: Track) { tracks.append(track); trackCount += 1 }
          func clear() { tracks = []; trackCount = 0 }
        }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "5 interaction-invariant suggestions."
      And it says "Predicate: action 'clear' matches the idempotence vocabulary"
      And it says "Predicate: 'selectedTrackID' should reference an element of a sibling collection (tracks)"
      And it says "Predicate: 'trackCount' should track the size of a sibling collection (tracks)"
      And it says "Predicate: at most one presentation route should be active at a time (mutually-exclusive Optionals: alert, sheet)"
      And it says "Predicate: 'isLoading' should hold iff 'loadingError != nil'"

    # Today nothing is suggested here at all. With `trackCount: Int = 0`, the rule is there, as above.
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/868
    @wip
    Scenario: A view model's count gets its rule when Swift works out that it is an Int
      Given the Swift file:
        """swift
        import Observation

        @Observable
        final class PlaylistModel {
          var tracks: [String] = []
          var trackCount = 0

          func add(_ track: String) { tracks.append(track); trackCount += 1 }
        }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "Predicate: 'trackCount' should track the size of a sibling collection (tracks)"

    # The same two fields in a reducer's state get the rule that at most one is open. In a view model, only optionals
    # such as `sheet: String?` do. Should flags count there too?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/871
    @undecided
    Scenario: A view model's two flags for a sheet and an alert get no rule
      Given the Swift file:
        """swift
        import Observation

        @Observable
        final class PlayerModel {
          var isShowingSheet: Bool = false
          var isShowingAlert: Bool = false

          func clear() { isShowingSheet = false; isShowingAlert = false }
        }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "1 interaction-invariant suggestion."
      And it says "Predicate: action 'clear' matches the idempotence vocabulary"

    # In a view model, any field whose name starts with "selected" is tied to any list, whatever their types. In a
    # reducer's state, it must be optional, and named after what is in the list. Should a view model's have to as well?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/871
    @undecided
    Scenario: The selected tab of a view model is expected to be one of its tracks
      Given the Swift file:
        """swift
        import Observation

        enum Tab { case library, search }

        @Observable
        final class PlaylistModel {
          var tracks: [String] = []
          var selectedTab: Tab = .library

          func add(_ track: String) { tracks.append(track) }
        }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "1 interaction-invariant suggestion."
      And it says "Predicate: 'selectedTab' should reference an element of a sibling collection (tracks)"
