@testable import SwiftInferCLI
import SwiftInferCore
import Testing

/// The keyed resolver checks a selected ID only when the declarations settle
/// where it comes from, and otherwise says why not (#756). Models are written as
/// source, because access level and initializer text are part of what it reads.
@Suite("ViewModelRefintResolver — keyed selections")
struct ViewModelKeyedRefintResolverTests {

    private static let elements = """
    struct Track: Identifiable { let id: Int }
    struct TrackRow: Identifiable { let id: Int }
    struct TrackGroup: Identifiable { let id: Int }
    struct Album: Identifiable { let id: Int }
    struct Widget { let name: String }

    """

    private static func checks(_ fields: String) throws -> [ViewModelRefintResolver.SelectionCheck] {
        let source = elements + "@Observable final class Model {\n\(fields)\n}"
        let candidate = try #require(ViewModelDiscoverer.discover(source: source, file: "M.swift").first)
        let typeDecls = FunctionScanner.scanCorpus(source: source, file: "M.swift").typeDecls
        return ViewModelRefintResolver.checks(candidate, identifiable: IdentifiableResolver(typeDecls: typeDecls))
    }

    private static func predicates(_ fields: String) throws -> [String] {
        try checks(fields).compactMap { check in
            if case let .check(resolved) = check { resolved.predicate } else { nil }
        }
    }

    private static func declines(_ fields: String) throws -> [String] {
        try checks(fields).compactMap { check in
            if case let .declined(_, reason) = check { reason } else { nil }
        }
    }

    private static let single =
        "(probe.selectedTrackID == nil || probe.tracks.contains { $0.id == probe.selectedTrackID! })"

    // MARK: - Checked

    /// Checking `searchResults` alone would refute a model whose selected track
    /// is simply not in the current search.
    @Test("an ID may come from any list of the element", arguments: [
        ("[Track] = []", "probe.searchResults"),
        ("[Track]?", "(probe.searchResults ?? [])"),
    ])
    func everyListCounts(type: String, expression: String) throws {
        let lists = "var searchResults: \(type)\nvar tracks: [Track] = []\n"
        #expect(try Self.predicates(lists + "var selectedTrackID: Int?") == [
            "(probe.selectedTrackID == nil || \(expression).contains { $0.id == probe.selectedTrackID! } "
                + "|| probe.tracks.contains { $0.id == probe.selectedTrackID! })",
        ])
        #expect(try Self.predicates(lists + "var selectedTrackIDs: Set<Int> = []") == [
            "probe.selectedTrackIDs.isSubset(of: "
                + "Set(\(expression).map { $0.id } + probe.tracks.map { $0.id }))",
        ])
    }

    @Test("a list declared by its initializer is read")
    func readsConstructedList() throws {
        #expect(try Self.predicates("var tracks = [Track]()\nvar selectedTrackID: Int?") == [Self.single])
    }

    @Test("the element the name spells outranks one that contains it, and a same-typed list", arguments: [
        "var groups: [TrackGroup] = []",
        "var numbers: [Int] = []",
        "var isLoading = false",
        "private var hiddenAlbums: [Album] = []",
        "private(set) var count: Int = 0",
    ])
    func unrelatedSiblingsDoNotMatter(sibling: String) throws {
        let fields = "\(sibling)\nvar tracks: [Track] = []\nvar selectedTrackID: Int?"
        #expect(try Self.predicates(fields) == [Self.single])
    }

    @Test("every selection gets its own check")
    func checksEachSelection() throws {
        let checks = try Self.predicates("""
        var albums: [Album] = []
        var tracks: [Track] = []
        var selectedAlbumID: Int?
        var selectedTrackID: Int?
        """)
        #expect(checks.count == 2)
        #expect(checks.last == Self.single)
    }

    @Test("a check says when it means something")
    func carriesTheExerciseCondition() throws {
        let checks = try Self.checks("var tracks: [Track] = []\nvar selectedTrackID: Int?")
        guard case let .check(resolved) = checks.first else {
            Issue.record("expected a check, got \(checks)")
            return
        }
        #expect(resolved.exercisedWhen == "probe.selectedTrackID != nil")
    }

    // MARK: - Not an ID, so no check and nothing to report

    /// An index compared with `\.id` would refute a correct model.
    @Test("a selection that isn't an ID is left alone", arguments: [
        "selectedTrackIndex: Int?", "selectedTrackTitle: String?", "selectedTrackIndices: Set<Int> = []",
        "selectedGrid: Int?",
    ])
    func leavesNonIDs(selection: String) throws {
        #expect(try Self.checks("var tracks: [Track] = []\nvar \(selection)").isEmpty)
    }

    // MARK: - Declined, with a reason

    @Test("an unsettled pairing is declined with its reason", arguments: [
        // The ID could be either row type's.
        ("var groups: [TrackGroup] = []\nvar tracks: [TrackRow] = []", "could index any of TrackGroup / TrackRow"),
        // A list the verifier can't read could be the source.
        ("var tracks: [Track] = []\nprivate var allTracks: [Track] = []", "`allTracks` is private"),
        ("var tracks: [Track] = []\nvar byID: [Int: Track] = [:]", "`byID` may hold more `Track`"),
        ("var tracks: [Track] = []\nvar recent = loadTracks()", "`recent` may hold more `Track`"),
        ("var tracks: [Track] = []\n@ObservationIgnored var cache: [Track] = []", "`cache` may hold more `Track`"),
        // The element can't be shown to have an `id`.
        ("var tracks: [ExternalTrack] = []", "`ExternalTrack` isn't declared in this target"),
        ("var albums: [Album] = []", "doesn't match the element type"),
    ])
    func declines(lists: String, reason: String) throws {
        let fields = lists + "\nvar selectedTrackID: Int?"
        #expect(try Self.predicates(fields).isEmpty)
        let declines = try Self.declines(fields)
        #expect(declines.count == 1)
        #expect(declines.first?.contains(reason) == true, "\(declines)")
    }

    @Test("an element without an id, and a key type that isn't a scalar, are declined")
    func declinesUnusableKeys() throws {
        #expect(try Self.declines("var widgets: [Widget] = []\nvar selectedWidgetID: Int?")
            == ["`Widget` has no stored `id` and isn't declared Identifiable"])
        #expect(try Self.declines("var tracks: [Track] = []\nvar selectedTrackID: Track.ID?").count == 1)
    }
}
