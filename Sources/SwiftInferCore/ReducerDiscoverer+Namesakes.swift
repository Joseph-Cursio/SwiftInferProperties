extension ReducerDiscoverer {

    /// `candidates`, where a nested one whose `Type.function` name is another's too gets its full path:
    /// `Shop.Till.reduce` beside a top-level `Till.reduce`. Under one name the two would share their
    /// identities, and one's evidence would be shown for the other.
    static func tellingNamesakesApart(_ candidates: [ReducerCandidate]) -> [ReducerCandidate] {
        let paths = Dictionary(grouping: candidates, by: \.qualifiedName).mapValues { Set($0.map(\.spelled.type)) }
        return candidates.map { candidate in
            guard paths[candidate.qualifiedName, default: []].count > 1 else { return candidate }
            var renamed = candidate
            renamed.enclosingTypeName = candidate.spelled.type
            renamed.stateTypeName = candidate.spelled.state
            renamed.actionTypeName = candidate.spelled.action
            return renamed
        }
    }
}
