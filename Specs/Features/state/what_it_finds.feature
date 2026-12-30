Feature: Which code counts as an app's state

  An app's state is what it remembers, such as the tracks of a playlist and the one that is selected. Bugs in it often
  need a few taps in an unlucky order. `swift-infer discover-reducers` lists the code that changes the state: reducers,
  which are functions, and view models, which are classes. The rules suggested about them are in rules.feature.

  Rule: A function that takes a state and an action, and gives the new state, is a reducer

    Scenario: A function from a state and an action to a new state is a reducer
      Given the Swift file:
        """swift
        struct Player { var volume = 5 }
        enum Button { case louder, quieter }

        func press(player: Player, button: Button) -> Player {
          Player(volume: button == .louder ? player.volume + 1 : player.volume - 1)
        }
        """
      When I run "swift-infer discover-reducers --target Demo"
      Then it says "detected 1 reducer-shaped function:"
      And it says "Sources/Demo/Demo.swift:4  press"
      And it says "state:Player  action:Button"

    Scenario: The new state can also be written in place, or come back with an effect
      Given the Swift file:
        """swift
        struct Player { var volume = 5 }
        enum Button { case louder, quieter }
        struct Effect<Action> {}

        func press(player: inout Player, button: Button) { player.volume += 1 }
        func tap(player: inout Player, button: Button) -> Effect<Button> { Effect() }
        func hold(player: Player, button: Button) -> (Player, Effect<Button>) { (player, Effect()) }
        """
      When I run "swift-infer discover-reducers --target Demo"
      Then it says "detected 3 reducer-shaped functions:"
      And it says "Sources/Demo/Demo.swift:5  press"
      And it says "Sources/Demo/Demo.swift:6  tap"
      And it says "Sources/Demo/Demo.swift:7  hold"

    Scenario: A reducer written with the Composable Architecture is found by its body
      Given the Swift file:
        """swift
        import ComposableArchitecture

        @Reducer
        struct Player {
          struct State: Equatable { var volume = 5 }
          enum Action { case louder }

          var body: some ReducerOf<Self> {
            Reduce { state, action in
              state.volume += 1
              return .none
            }
          }
        }
        """
      When I run "swift-infer discover-reducers --target Demo"
      Then it says "detected 1 reducer-shaped function:"
      And it says "Player.body"
      And it says "state:Player.State  action:Player.Action"

    Scenario: A function that is private, gives something else, or only does sums with numbers isn't a reducer
      Given the Swift file:
        """swift
        struct Player { var volume = 5 }
        enum Button { case louder, quieter }

        func press(player: Player, button: Button) -> Player { player }
        private func hold(player: Player, button: Button) -> Player { player }
        func volume(player: Player, button: Button) -> Int { player.volume }
        func add(first: Int, second: Int) -> Int { first + second }
        """
      When I run "swift-infer discover-reducers --target Demo"
      Then it says "detected 1 reducer-shaped function:"
      And it says "Sources/Demo/Demo.swift:4  press"

    # Only the types decide, as the reference says, so adding two amounts of money counts: the first is taken for the
    # state and the second for the action. The rules then say that an unknown "action" changes nothing, which is false
    # for a sum. Should a function that takes the same type twice, or an operator, be left out?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/871
    @undecided
    Scenario: Adding two amounts of money counts as a reducer
      Given the Swift file:
        """swift
        struct Money: Equatable {
          var cents = 0

          static func + (left: Money, right: Money) -> Money {
            Money(cents: left.cents + right.cents)
          }
        }
        """
      When I run "swift-infer discover-interaction --target Demo --include-possible"
      Then it says "2 interaction-invariant suggestions."
      And it says "Reducer:   Money.+"
      And it says "Predicate: reduce(s, unknown) == s"

  Rule: An observable class is a view model, and works like a reducer

    Its stored properties are the state, and its methods that change them are the actions.

    Scenario: A view model's state is its properties, and its actions are the methods that change them
      Given the Swift file:
        """swift
        import Observation

        @Observable
        final class PlaylistModel {
          var tracks: [String] = []
          var volume = 5
          var isEmpty: Bool { tracks.isEmpty }

          func add(_ track: String) { tracks.append(track) }
          func title() -> String { "\(tracks.count) tracks" }
          private func turnUp() { volume += 1 }
        }
        """
      When I run "swift-infer discover-reducers --target Demo"
      Then it says "detected 1 view-model carrier"
      And it says:
        """
          Sources/Demo/Demo.swift:4  PlaylistModel  [@Observable]
            state (2): tracks, volume
            action alphabet (1):
              - add(String)
        """

    Scenario: An ObservableObject is a view model, and a class that nothing observes isn't
      Given the Swift file:
        """swift
        import Combine

        final class PlayerModel: ObservableObject {
          @Published var volume = 5
          func turnUp() { volume += 1 }
        }

        final class VolumeStore {
          var volume = 5
          func turnUp() { volume += 1 }
        }
        """
      When I run "swift-infer discover-reducers --target Demo"
      Then it says "detected 1 view-model carrier"
      And it says "Sources/Demo/Demo.swift:3  PlayerModel  [ObservableObject]"

    Scenario: A method counts if it changes the state through another one, or is in another file
      Given the Swift file:
        """swift
        import Observation

        @Observable
        final class PlaylistModel {
          var tracks: [String] = []

          func add(_ track: String) { tracks.append(track) }
          func addTwice(_ track: String) { add(track); add(track) }
        }
        """
      And the file "Sources/Demo/PlaylistModel+Clearing.swift":
        """swift
        extension PlaylistModel {
          func clear() { tracks = [] }
        }
        """
      When I run "swift-infer discover-reducers --target Demo"
      Then it says:
        """
            action alphabet (3):
              - add(String)
              - addTwice(String)  (transitive)
              - clear()
        """

    Scenario: Things a view model is given to work with, and those it hides from observers, aren't its state
      Given the Swift file:
        """swift
        import Observation

        protocol MusicStore {
          func save(_ tracks: [String])
        }

        @Observable
        final class PlaylistModel {
          var tracks: [String] = []
          let store: any MusicStore
          @ObservationIgnored var saveCount = 0

          init(store: any MusicStore) { self.store = store }
          func add(_ track: String) { tracks.append(track) }
          func save() { store.save(tracks); saveCount += 1 }
        }
        """
      When I run "swift-infer discover-reducers --target Demo"
      Then it says:
        """
            state (1): tracks
            excluded (2): saveCount [observation-ignored], store [dependency]
            action alphabet (1):
              - add(String)
        """

  Rule: An app without a package can be read from its folder

    Scenario: The folder of an Xcode app is read with --sources
      Given the file "MusicApp/Player.swift":
        """swift
        struct Player { var volume = 5 }
        enum Button { case louder, quieter }

        func press(player: Player, button: Button) -> Player { player }
        """
      When I run "swift-infer discover-reducers --sources MusicApp"
      Then it says "detected 1 reducer-shaped function:"
      And it says "MusicApp/Player.swift:4  press"

  Rule: One reducer can be picked by name, and the tool never guesses which one is meant

    Scenario: The type's name in front picks one of two reducers called reduce
      Given the Swift file:
        """swift
        struct Player {
          struct State { var volume = 5 }
          enum Action { case louder }
          static func reduce(state: State, action: Action) -> State { state }
        }

        struct Playlist {
          struct State { var tracks: [String] = [] }
          enum Action { case add(String) }
          static func reduce(state: State, action: Action) -> State { state }
        }
        """
      When I run "swift-infer discover-reducers --target Demo --reducer Playlist.reduce"
      Then it exits with 0
      And it says "detected 1 reducer-shaped function:"
      And it says "Sources/Demo/Demo.swift:10  Playlist.reduce"

    Scenario: A name that fits two reducers is refused, and both are named
      Given the Swift file:
        """swift
        struct Player {
          struct State { var volume = 5 }
          enum Action { case louder }
          static func reduce(state: State, action: Action) -> State { state }
        }

        struct Playlist {
          struct State { var tracks: [String] = [] }
          enum Action { case add(String) }
          static func reduce(state: State, action: Action) -> State { state }
        }
        """
      When I run "swift-infer discover-reducers --target Demo --reducer reduce"
      Then it exits with 1
      And it says "matches 2 reducers: Player.reduce, Playlist.reduce"

    Scenario: A name that fits no reducer is refused
      Given the Swift file:
        """swift
        struct Player { var volume = 5 }
        enum Button { case louder, quieter }

        func press(player: Player, button: Button) -> Player { player }
        """
      When I run "swift-infer discover-reducers --target Demo --reducer release"
      Then it exits with 1
      And it says "no reducer matches pin 'release'"

    Scenario: With no reducer at all, verify-interaction says so and fails, as there is nothing to check
      Given the Swift file:
        """swift
        struct Player { var volume = 5 }
        """
      When I run "swift-infer verify-interaction --target Demo"
      Then it exits with 1
      And it says "no reducer-shaped functions detected in target"
