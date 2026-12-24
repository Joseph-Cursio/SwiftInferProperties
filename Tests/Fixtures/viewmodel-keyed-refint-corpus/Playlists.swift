// PROTOTYPE — verify-ready corpus for KEYED referential integrity: a
// scalar-key selection (`selectedTrackID: Int?`) references a collection
// of `Identifiable` elements (`[Track]`) by `\.id`. This is the common
// real-world shape (e.g. `ViolationInspectorViewModel.selectedViolationId`
// over `[Violation]`), gated by the Identifiable classifier. Self-contained.
// Public, because `verify-interaction --all` imports the module it verifies.

import Combine

public struct Track: Identifiable {
    public let id: Int
    public let title: String
}

public final class SafePlaylistModel: ObservableObject {
    @Published public var tracks: [Track] = [Track(id: 1, title: "a"), Track(id: 2, title: "b")]
    @Published public var selectedTrackID: Int?

    public init() {}

    /// Selects an existing track's id → keyed refint maintained → bothPass.
    public func selectFirst() {
        selectedTrackID = tracks.first?.id
    }

    public func deselect() {
        selectedTrackID = nil
    }
}

public final class GhostPlaylistModel: ObservableObject {
    @Published public var tracks: [Track] = [Track(id: 1, title: "a"), Track(id: 2, title: "b")]
    @Published public var selectedTrackID: Int?

    public init() {}

    public func selectFirst() {
        selectedTrackID = tracks.first?.id
    }

    /// Selects an id no track has → `selectedTrackID` dangles → the keyed
    /// invariant `tracks.contains { $0.id == selectedTrackID! }` fails →
    /// defaultFails.
    public func selectGhost() {
        selectedTrackID = 999
    }
}
