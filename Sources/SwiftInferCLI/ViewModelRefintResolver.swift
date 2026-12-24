import Foundation
import SwiftInferCore

/// PROTOTYPE — resolves a *verifiable* referential-integrity pairing on a
/// view model: a `selected*` State field whose elements are drawn from a
/// sibling collection by VALUE (the selection's element type matches the
/// collection's element type). Emits the invariant predicate the refint
/// verifier checks after every action.
///
/// **Verifiable shape (this slice):** value membership —
///   - `selected: Set<T>` ⊆ `items: [T]` / `Set<T>`
///     → `selected.isSubset(of: Set(items))`
///   - `selected: T?` ∈ `items` (or nil)
///     → `selected == nil || Set(items).contains(selected!)`
///
/// **Keyed shape:** the selection holds the ID of an `Identifiable` element
/// (`selectedTrackID: Int?` over `tracks: [Track]`) — see
/// `ViewModelRefintResolver+Keyed.swift`.
public enum ViewModelRefintResolver {

    public struct Resolved: Equatable {
        /// The invariant predicate over a `probe` instance (e.g.
        /// `probe.selected.isSubset(of: Set(probe.items))`).
        public let predicate: String
        public let selectionField: String
        /// The condition under which `predicate` says anything, such as
        /// `probe.selectedTrackID != nil`. The verifier won't report a pass when no
        /// trial met it. `nil` for the value-membership form, which doesn't track it.
        public let exercisedWhen: String?
    }

    /// What can be done about one selection field.
    public enum SelectionCheck: Equatable {
        case check(Resolved)
        case declined(selectionField: String, reason: String)
    }

    enum CollectionShape: Equatable { case array, set }

    /// One entry per selection field that references a sibling collection, in
    /// field order. `identifiable` enables the **keyed** form (see
    /// `keyedCheck`); without it only value membership is resolved.
    public static func checks(
        _ candidate: ViewModelCandidate,
        identifiable: IdentifiableResolver? = nil
    ) -> [SelectionCheck] {
        let collections = candidate.stateFields.compactMap { field -> (String, String)? in
            guard !isSelectionName(field.name),
                  let element = collectionElement(of: field.typeText)?.1 else {
                return nil
            }
            return (field.name, element)
        }
        return candidate.stateFields.filter { isSelectionName($0.name) }.compactMap { selection in
            // An ID that names its list outranks a list that merely shares its type:
            // `selectedTrackID: String?` indexes `tracks: [Track]`, not `tags: [String]`.
            let keyed = identifiable.flatMap { keyedCheck(selection, candidate: candidate, identifiable: $0) }
            if case .check = keyed { return keyed }
            // Value membership (selection element type == collection element).
            if let resolved = resolveSetSelection(selection, collections: collections)
                ?? resolveOptionalSelection(selection, collections: collections) {
                return .check(resolved)
            }
            return keyed
        }
    }

    /// The first selection of `candidate` that can be checked. The survey uses
    /// `checks`, which covers every selection.
    public static func resolve(
        _ candidate: ViewModelCandidate,
        identifiable: IdentifiableResolver? = nil
    ) -> Resolved? {
        for case let .check(resolved) in checks(candidate, identifiable: identifiable) {
            return resolved
        }
        return nil
    }

    // MARK: - Selection shapes

    private static func resolveSetSelection(
        _ selection: ViewModelStateField,
        collections: [(String, String)]
    ) -> Resolved? {
        guard let (_, element) = collectionElement(of: selection.typeText),
              let collection = collections.first(where: { $0.1 == element }) else {
            return nil
        }
        return Resolved(
            predicate: "probe.\(selection.name).isSubset(of: Set(probe.\(collection.0)))",
            selectionField: selection.name,
            exercisedWhen: nil
        )
    }

    private static func resolveOptionalSelection(
        _ selection: ViewModelStateField,
        collections: [(String, String)]
    ) -> Resolved? {
        // Only a *scalar* Optional (not an Optional collection) is a
        // single-element selection.
        guard collectionElement(of: selection.typeText) == nil,
              let element = optionalElement(of: selection.typeText),
              let collection = collections.first(where: { $0.1 == element }) else {
            return nil
        }
        return Resolved(
            predicate: "(probe.\(selection.name) == nil "
                + "|| Set(probe.\(collection.0)).contains(probe.\(selection.name)!))",
            selectionField: selection.name,
            exercisedWhen: nil
        )
    }

    // MARK: - Type helpers

    static func isSelectionName(_ name: String) -> Bool {
        name.lowercased().hasPrefix("selected")
    }

    /// The entity stem of a selection name: `selectedViolationId` →
    /// `"violation"` (strip the `selected` prefix + a trailing `id`/`ids`/`s`).
    static func selectionStem(_ name: String) -> String {
        var stem = name.lowercased()
        if stem.hasPrefix("selected") {
            stem = String(stem.dropFirst("selected".count))
        }
        if stem.hasSuffix("ids") {
            stem = String(stem.dropLast(3))
        } else if stem.hasSuffix("id") {
            stem = String(stem.dropLast(2))
        } else if stem.hasSuffix("s") {
            stem = String(stem.dropLast())
        }
        return stem
    }

    /// The selection stem must relate to the collection's *element type*
    /// name (`violation` ↔ `Violation`), not just any sibling collection —
    /// the field name is too noisy (`filteredViolations` contains "file").
    static func matchesElementAffinity(stem: String, element: String) -> Bool {
        guard stem.count >= 3 else { return false }
        let lowered = element.lowercased()
        return lowered.contains(stem) || stem.contains(lowered)
    }

    /// `[T]` / `Array<T>` / `Set<T>` → `(shape, T)`; else `nil`.
    static func collectionElement(of type: String) -> (CollectionShape, String)? {
        let trimmed = type.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
            return (.array, inner(trimmed, dropLeading: 1, dropTrailing: 1))
        }
        if trimmed.hasPrefix("Set<"), trimmed.hasSuffix(">") {
            return (.set, inner(trimmed, dropLeading: 4, dropTrailing: 1))
        }
        if trimmed.hasPrefix("Array<"), trimmed.hasSuffix(">") {
            return (.array, inner(trimmed, dropLeading: 6, dropTrailing: 1))
        }
        return nil
    }

    static func optionalElement(of type: String) -> String? {
        let trimmed = type.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasSuffix("?") else { return nil }
        return String(trimmed.dropLast()).trimmingCharacters(in: .whitespaces)
    }

    private static func inner(_ text: String, dropLeading: Int, dropTrailing: Int) -> String {
        String(text.dropFirst(dropLeading).dropLast(dropTrailing)).trimmingCharacters(in: .whitespaces)
    }
}
