// PROTOTYPE — view models whose public method breaks an invariant without a plain
// `field = value` in its body, so discovery once missed the method.
//
// `HelperPlaylistModel` does it through private helpers. `selectGhost()` assigns nothing itself: it calls `choose(_:)`,
// which calls `commit(_:)`, which sets an id no track has. Discovery once skipped
// private methods, so `selectGhost()` was neither run nor named as left out, and
// the model read VERIFIED on the strength of `selectFirst()` alone.
//
// `SubscriptPlaylistModel` does it through a subscript: `replaceFirst()` swaps out
// the track that is selected.
//
// Public, because `verify-interaction --all` imports the module it verifies.

import Combine

public struct Track: Identifiable {
    public let id: Int
    public let title: String
}

public final class HelperPlaylistModel: ObservableObject {
    @Published public var tracks: [Track] = [Track(id: 1, title: "a"), Track(id: 2, title: "b")]
    @Published public var selectedTrackID: Int?

    public init() {}

    public func selectFirst() {
        selectedTrackID = tracks.first?.id
    }

    /// Dangles, through two private helpers → defaultFails.
    public func selectGhost() {
        choose(999)
    }

    private func choose(_ id: Int) {
        commit(id)
    }
}

extension HelperPlaylistModel {
    private func commit(_ id: Int) {
        selectedTrackID = id
    }
}

public final class SubscriptPlaylistModel: ObservableObject {
    @Published public var tracks: [Track] = [Track(id: 1, title: "a"), Track(id: 2, title: "b")]
    @Published public var selectedTrackID: Int?

    public init() {}

    public func selectFirst() {
        selectedTrackID = tracks.first?.id
    }

    /// Leaves an earlier selection pointing at a track that is gone → defaultFails.
    public func replaceFirst() {
        tracks[0] = Track(id: 3, title: "c")
    }
}
