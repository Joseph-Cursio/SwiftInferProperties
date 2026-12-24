import SwiftInferCore

/// The keyed form of referential integrity: a selection that holds an element's
/// ID (`selectedTrackID: Int?`) over a list of `Identifiable` elements
/// (`tracks: [Track]`).
///
/// **It declines rather than guesses (#756).** A wrong pairing refutes a correct
/// model, and the survey records that verdict as evidence. So whenever the
/// declarations don't settle which lists the ID may come from, or a verifier
/// couldn't read one of them, the answer is a reason, which the survey prints.
extension ViewModelRefintResolver {

    /// Why a keyed selection can't be checked, in words for the survey's output.
    struct KeyedDecline: Error, Equatable {
        let reason: String
    }

    /// Scalar key types a keyed selection (`selectedID`) plausibly indexes
    /// a collection by — matched against the selection's element type.
    static let keyLikeTypes: Set<String> = ["UUID", "Int", "String", "Int64", "Int32"]

    /// The check for one keyed selection, a decline, or `nil` when the selection
    /// isn't an ID over a sibling collection at all.
    ///
    /// The name must say it is an ID, unless the key is a `UUID`, which can be
    /// nothing else: `selectedTrackIndex: Int?` indexes `tracks` by position, and
    /// comparing it with `\.id` would refute a correct model.
    static func keyedCheck(
        _ selection: ViewModelStateField,
        candidate: ViewModelCandidate,
        identifiable: IdentifiableResolver
    ) -> SelectionCheck? {
        let key = scalarKey(of: selection.typeText)
        guard namesAnID(selection.name) || key == "UUID" else { return nil }
        let siblings = candidate.stateFields.filter { !isSelectionName($0.name) }
        guard siblings.contains(where: { ViewModelNameHeuristics.isCollection(declaredType(of: $0)) }) else {
            return nil
        }
        do throws(KeyedDecline) {
            guard key != nil else {
                throw KeyedDecline(reason: "its type `\(selection.typeText)` isn't an optional or a set of "
                    + keyLikeTypes.sorted().joined(separator: " / "))
            }
            let element = try pairedElement(selection, siblings: siblings, identifiable: identifiable)
            let lists = try readableLists(of: element, selection: selection, siblings: siblings, in: candidate)
            return .check(keyedPredicate(selection, lists: lists))
        } catch {
            return .declined(selectionField: selection.name, reason: error.reason)
        }
    }

    // MARK: - Pairing

    /// The element type the selection indexes: the one its name spells
    /// (`selectedTrackID` → `Track`), else the only `Identifiable` one its name is
    /// part of (`selectedTrackID` → `TrackRow`).
    private static func pairedElement(
        _ selection: ViewModelStateField,
        siblings: [ViewModelStateField],
        identifiable: IdentifiableResolver
    ) throws(KeyedDecline) -> String {
        let stem = selectionStem(selection.name)
        let related = Set(siblings.compactMap(listElement)).filter { matchesElementAffinity(stem: stem, element: $0) }
        let paired: String
        if let exact = related.first(where: { $0.lowercased() == stem }) {
            paired = exact
        } else {
            let usable = related.filter { identifiable.classify(typeText: $0) == .identifiable }
            let choices = (usable.isEmpty ? related : usable).sorted()
            guard let only = choices.first else {
                throw KeyedDecline(reason: "its name doesn't match the element type of any sibling list")
            }
            guard choices.count == 1 else {
                throw KeyedDecline(reason: "it could index any of \(choices.joined(separator: " / "))")
            }
            paired = only
        }
        switch identifiable.classify(typeText: paired) {
        case .identifiable:
            return paired

        case .notIdentifiable:
            throw KeyedDecline(reason: "`\(paired)` has no stored `id` and isn't declared Identifiable")

        case .unknown:
            throw KeyedDecline(reason: "`\(paired)` isn't declared in this target, so its `id` can't be confirmed")
        }
    }

    /// Every list of `element` in the model, as an expression over `probe`.
    ///
    /// **All of them, or none.** A model often keeps a second list of the same
    /// elements (`searchResults` beside `tracks`), and the law
    /// `ViewModelInteractionAnalyzer` states is membership in *a* sibling
    /// collection. Checking only some of them would refute a correct model.
    private static func readableLists(
        of element: String,
        selection: ViewModelStateField,
        siblings: [ViewModelStateField],
        in candidate: ViewModelCandidate
    ) throws(KeyedDecline) -> [String] {
        let lists = siblings.filter { listElement(of: $0) == element }
        if let hidden = ([selection] + lists).first(where: \.isPrivate) {
            throw KeyedDecline(reason: "`\(hidden.name)` is private, so a verifier can't read it")
        }
        let unreadable = siblings.first { field in
            guard listElement(of: field) != element else { return false }
            if let initializer = field.unannotatedInitializer, emptyCollectionType(initializer) == nil {
                return initializer.lowercased().contains(element.lowercased())
            }
            return mentions(element, collection: declaredType(of: field))
        }?.name ?? candidate.excludedFields.first { mentions(element, collection: $0.typeText) }?.name
        if let unreadable {
            throw KeyedDecline(reason: "`\(unreadable)` may hold more `\(element)` elements, "
                + "and its declaration doesn't show it as a plain `[\(element)]` property")
        }
        return lists.map { field in
            ViewModelNameHeuristics.isOptional(declaredType(of: field))
                ? "(probe.\(field.name) ?? [])" : "probe.\(field.name)"
        }
    }

    private static func keyedPredicate(_ selection: ViewModelStateField, lists: [String]) -> Resolved {
        let field = "probe.\(selection.name)"
        if collectionElement(of: selection.typeText) != nil {
            let ids = lists.map { "\($0).map { $0.id }" }.joined(separator: " + ")
            return Resolved(
                predicate: "\(field).isSubset(of: Set(\(ids)))",
                selectionField: selection.name,
                exercisedWhen: "!\(field).isEmpty"
            )
        }
        let memberships = lists.map { "|| \($0).contains { $0.id == \(field)! }" }.joined(separator: " ")
        return Resolved(
            predicate: "(\(field) == nil \(memberships))",
            selectionField: selection.name,
            exercisedWhen: "\(field) != nil"
        )
    }

    // MARK: - Reading declarations

    /// `Int?` / `Set<Int>` → `"Int"` when that is a key-like scalar.
    private static func scalarKey(of type: String) -> String? {
        let key: String?
        if let (shape, element) = collectionElement(of: type) {
            key = shape == .set ? element : nil
        } else {
            key = optionalElement(of: type)
        }
        return key.flatMap { keyLikeTypes.contains($0) ? $0 : nil }
    }

    /// `selectedTrackID` / `selectedTrackIds`, but not `selectedGrid`.
    private static func namesAnID(_ name: String) -> Bool {
        ["ID", "Id", "IDs", "Ids"].contains { name.hasSuffix($0) }
    }

    /// The annotation, or for `var tracks = [Track]()` the type it constructs.
    private static func declaredType(of field: ViewModelStateField) -> String {
        field.unannotatedInitializer.flatMap(emptyCollectionType) ?? field.typeText
    }

    /// `[Track]()` → `[Track]`; `nil` for any other expression.
    private static func emptyCollectionType(_ initializer: String) -> String? {
        guard initializer.hasSuffix("()") else { return nil }
        let type = String(initializer.dropLast(2))
        return collectionElement(of: type) == nil ? nil : type
    }

    /// The element of a field that is plainly a list of one named type, optional
    /// or not. `[String: Track]` and `[[Track]]` are not.
    private static func listElement(of field: ViewModelStateField) -> String? {
        let type = ViewModelNameHeuristics.stripOptional(declaredType(of: field))
        guard let element = collectionElement(of: type)?.1,
              element.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }) else {
            return nil
        }
        return element
    }

    private static func mentions(_ element: String, collection type: String) -> Bool {
        ViewModelNameHeuristics.isCollection(type)
            && type.split { !($0.isLetter || $0.isNumber || $0 == "_") }.contains { $0 == element }
    }
}
