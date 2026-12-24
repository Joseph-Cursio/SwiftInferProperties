import ComposableArchitecture

// Two actions whose payload hides that they aren't idempotent:
// `.setOffset(0)` twice changes nothing, `.setOffset(1)` twice adds twice,
// and `.selectTag` does the same with a string. A check that double-applies
// the canned `0` or `""` alone passes, so a sampled payload must refute them.
@Reducer
struct TagFeature {
    @ObservableState
    struct State: Equatable {
        var query = ""
        var offset = 0.0
    }

    enum Action {
        case selectTag(String)
        case setOffset(Double)
        case wipe
    }

    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case let .selectTag(tag):
                state.query += tag
                return .none

            case let .setOffset(offset):
                state.offset += offset
                return .none

            case .wipe:
                state.query = ""
                state.offset = 0
                return .none
            }
        }
    }
}
