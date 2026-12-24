import ComposableArchitecture
import Foundation

// Cardinality verify corpus: the PARTLY TRIED action.
//
// Every Action case can be constructed, so nothing is excluded. But a
// `Result<_, any Error>` payload is only ever sent as
// `.failure(CancellationError())`, and here `.success` is the branch that
// breaks the mutex: it opens the sheet without closing the alert. The run
// passes, because it never sends a success.
//
// So this pass is not full coverage: the Finding-G pin stays, and `docc`
// doesn't publish the invariant.
@Reducer
struct InboxFeature {
    @ObservableState
    struct State: Equatable {
        var isShowingInbox: Bool = false
        var isPresentingNotice: Bool = false
    }

    enum Action {
        case raiseNotice
        case loaded(Result<String, any Error>)
        case closeAll
    }

    var body: some Reducer<State, Action> {
        Reduce { state, action in
            switch action {
            case .raiseNotice:
                state.isPresentingNotice = true
                return .none
            case .loaded(.success):
                state.isShowingInbox = true    // BUG (deliberate): does not clear the notice
                return .none
            case .loaded(.failure):
                return .none
            case .closeAll:
                state.isShowingInbox = false
                state.isPresentingNotice = false
                return .none
            }
        }
    }
}
