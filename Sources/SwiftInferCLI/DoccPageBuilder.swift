import Foundation
import SwiftInferCore

/// One verified property, container-grouped, ready to render.
public struct DoccProperty: Equatable, Sendable {
    /// Enclosing type name (the DocC symbol the property attaches to), or
    /// `nil` for a top-level function.
    public let container: String?
    /// Plain-language headline, e.g. "Idempotent".
    public let headline: String
    /// Plain-language consequence sentence (jargon translated to behavior).
    public let consequence: String

    public init(container: String?, headline: String, consequence: String) {
        self.container = container
        self.headline = headline
        self.consequence = consequence
    }
}

/// One DocC output file (a symbol-extension `.md` or the free-function
/// article).
public struct DoccPage: Equatable, Sendable {
    public let fileName: String
    public let markdown: String

    public init(fileName: String, markdown: String) {
        self.fileName = fileName
        self.markdown = markdown
    }
}

/// V1.142 — verified-only DocC generation. Reads the SemanticIndex + the
/// measured verify-evidence log and produces DocC documentation ONLY for
/// properties backed by an executed property test (`measured-bothPass`).
///
/// **The deliberate gate.** Published documentation is trusted as
/// authoritative, so it must be *provable*, not inferred — the useful
/// subset is exactly the subset the verify pipeline confirmed. Rows that
/// are merely `.likely` / `.possible` (inferred, unverified) are never
/// documented: a guess that reads as a guarantee is worse than silence.
/// Jargon (`monoid`, `semilattice`) is translated to the behavioral
/// consequence a caller actually cares about.
///
/// A pass that never tried some of the actions, or some form of one, is left out too. The sentences
/// here are unconditional ("at most one is active at a time"), and an action
/// nobody tried may be the one that breaks them. A caveat naming the verifier's
/// gaps would mean nothing to a reader of the docs, so `swift-infer docc` tells
/// the author instead.
///
/// So is a pass measured on code that has since changed, by the rule `discover` uses
/// (`VerifyEvidenceScoring.stalenessCaveat`): it is no longer evidence about what the
/// docs describe. The code compared is the tested function's own, not that of the functions it
/// calls, and each page says so (#902).
public enum DoccPageBuilder {

    // MARK: - Verified gate

    /// Which passes may be published, and why each other one may not.
    struct Gate {
        /// Normalized identity hashes (no `0x`) of the passes that tried every
        /// action, on the code as it is now. Only these become documentation.
        var verified: Set<String> = []
        /// Passed, but some actions were never tried. By hash, with what was left out.
        var partial: [String: String] = [:]
        /// Passed, but on code that has changed or can't be matched. By hash, with why.
        var stale: [String: String] = [:]
    }

    /// `currentFingerprints` is what `CurrentFingerprints.of` found; a pass it
    /// has nothing for is stale.
    static func gate(
        _ log: VerifyEvidenceLog,
        index: IndexStore.Index,
        currentFingerprints: [String: String]
    ) -> Gate {
        let interactions = Set(index.interactionEntries.map { normalizeHash($0.identityHash) })
        let copies = Dictionary(grouping: index.entries) { normalizeHash($0.identityHash) }
        let dedupes = Set(index.entries.filter { $0.dedupeBody != nil }.map { normalizeHash($0.identityHash) })
        let passes = log.passes(in: index)
        var gate = Gate()
        for (records, isComplete) in [(passes.complete, true), (passes.partial, false)] {
            for record in records {
                let hash = record.identityHash
                let current = currentFingerprints[hash]
                let isInteraction = interactions.contains(hash)
                let caveat = isInteraction
                    ? VerifyEvidenceScoring.interactionStalenessCaveat(evidence: record, current: current)
                    : VerifyEvidenceScoring.stalenessCaveat(
                        evidence: record, current: current, readsDedupeRoute: dedupes.contains(hash)
                    )
                if let caveat {
                    let isGone = current == nil && record.subjectFingerprint != nil
                    let gone = isInteraction ? goneFileNote : goneNote
                    let other = isGone ? nil : otherCopy(verifiedBy: record, among: copies[hash] ?? [])
                    gate.stale[hash] = other.map { otherTargetNote($0.target) } ?? (isGone ? gone : caveat)
                } else if isComplete {
                    gate.verified.insert(hash)
                } else {
                    gate.partial[hash] = record.partialPassNote
                }
            }
        }
        return gate
    }

    /// The shared caveat calls this "could not fingerprint", which would send the
    /// author looking for a broken scan.
    private static let goneNote = "the current source no longer has this law: its code was removed, "
        + "renamed, or changed so that the law isn't proposed any more"

    /// An invariant is looked up by its file, so that is all that can be missing.
    private static let goneFileNote = "there is no file where the index recorded it: it was moved, renamed "
        + "or removed. Re-run `swift-infer index`"

    /// The row `record` is about when that isn't the `current` one, whose code was compared.
    private static func otherCopy(
        verifiedBy record: VerifyEvidence, among copies: [SemanticIndexEntry]
    ) -> SemanticIndexEntry? {
        func isVerified(_ row: SemanticIndexEntry) -> Bool { row.evidenceFingerprint == record.subjectFingerprint }
        guard let current = IndexStore.current(among: copies), !isVerified(current) else { return nil }
        return copies.first(where: isVerified)
    }

    /// Evidence is kept once per law (#747), and a page can't say which target it means.
    private static func otherTargetNote(_ target: String?) -> String {
        "more than one target states this law, with different code, and the last pass was for "
            + (target ?? "another one")
    }

    /// The indexed laws `notes` is about, as they would have been published,
    /// each with a line for the author.
    static func withheld(
        in index: IndexStore.Index,
        notes: [String: String]
    ) -> [(property: DoccProperty, line: String)] {
        let algebraic = IndexStore.onePerLaw(index.entries).compactMap { entry in
            notes[normalizeHash(entry.identityHash)].map { note in
                let subject = [entry.typeName, entry.primaryFunctionName].compactMap(\.self).joined(separator: ".")
                return (algebraicProperty(entry), "\(entry.templateName)  \(subject)  (\(note))")
            }
        }
        let interaction = IndexStore.onePerLaw(index.interactionEntries).compactMap { entry in
            notes[normalizeHash(entry.identityHash)].map { note in
                (interactionProperty(entry), "\(entry.family)  \(entry.reducerQualifiedName)  (\(note))")
            }
        }
        return algebraic + interaction
    }

    // MARK: - Index → properties

    /// Both index surfaces, filtered to verified rows and mapped to
    /// container-grouped properties. Deduplicated by
    /// (container, headline, consequence).
    public static func verifiedProperties(
        in index: IndexStore.Index,
        verified: Set<String>
    ) -> [DoccProperty] {
        var seen = Set<String>()
        var out: [DoccProperty] = []
        func add(_ property: DoccProperty) {
            let key = "\(property.container ?? "")|\(property.headline)|\(property.consequence)"
            if seen.insert(key).inserted { out.append(property) }
        }
        for entry in index.entries where verified.contains(normalizeHash(entry.identityHash)) {
            add(algebraicProperty(entry))
        }
        for entry in index.interactionEntries where verified.contains(normalizeHash(entry.identityHash)) {
            add(interactionProperty(entry))
        }
        return out
    }

    // MARK: - Properties → pages

    /// Group properties into output files: one symbol-extension per
    /// containing type (alphabetical), plus a single free-function article
    /// last (only when there are top-level-function properties).
    public static func pages(from properties: [DoccProperty]) -> [DoccPage] {
        var pages: [DoccPage] = []
        let containers = properties.compactMap(\.container).sorted()
        var emitted = Set<String>()
        for container in containers where emitted.insert(container).inserted {
            let forType = properties.filter { $0.container == container }
            pages.append(
                DoccPage(
                    fileName: fileName(for: container),
                    markdown: renderTypePage(container: container, properties: forType)
                )
            )
        }
        let free = properties.filter { $0.container == nil }
        if !free.isEmpty {
            pages.append(
                DoccPage(fileName: fileName(for: nil), markdown: renderArticle(properties: free))
            )
        }
        return pages
    }

    static func fileName(for container: String?) -> String {
        "\(container.map(bareTypeName) ?? "VerifiedProperties").md"
    }

    /// Write `pages` into `directory` (created on demand), returning the
    /// written file URLs. Used by `swift-infer docc`; separated so tests can
    /// drive the write without the ArgumentParser shell.
    @discardableResult
    public static func write(_ pages: [DoccPage], to directory: URL) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return try pages.map { page in
            let url = directory.appendingPathComponent(page.fileName)
            try Data(page.markdown.utf8).write(to: url, options: .atomic)
            return url
        }
    }

    // MARK: - Consequence mapping (jargon → behavior)

    private static let algebraicDescriptions: [String: (headline: String, template: String)] = [
        "idempotence": ("Idempotent", "Applying `{sym}` twice is the same as applying it once."),
        "round-trip": ("Round-trip", "`{sym}` and `{sec}` are inverses — the original value is recovered."),
        "commutativity": ("Commutative", "The order of arguments to `{sym}` does not change the result."),
        "associativity": ("Associative", "How calls to `{sym}` are grouped does not change the result."),
        "monotonicity": ("Monotonic", "`{sym}` preserves ordering — larger inputs map to larger or equal outputs."),
        "dual-style-consistency": (
            "Consistent in-place / returning forms",
            "The mutating and non-mutating forms of `{sym}` agree."
        ),
        "composition": ("Composes", "Repeated `{sym}` calls combine into a single equivalent step."),
        "identity-element": ("Has an identity element", "`{sym}` has a neutral element that leaves values unchanged."),
        "inverse-pair": ("Invertible", "`{sym}` and `{sec}` undo each other."),
        "invariant-preservation": ("Preserves its invariant", "`{sym}` always maintains the type's invariant."),
    ]

    private static let interactionDescriptions: [String: (headline: String, template: String)] = [
        "idempotence": (
            "Idempotent action",
            "Dispatching the action twice leaves state as if it were dispatched once."
        ),
        "referential-integrity": (
            "Referential integrity",
            "A selected reference always points at a live element and never dangles."
        ),
        "cardinality": ("Mutual exclusion", "At most one of the tracked options is active at a time."),
        "biconditional": (
            "Kept in lockstep",
            "Two pieces of state stay consistent — one is set exactly when the other is."
        ),
        "conservation": ("Conserved count", "A stored count stays in sync with the collection it counts."),
    ]

    static func algebraicProperty(_ entry: SemanticIndexEntry) -> DoccProperty {
        let symbol = entry.primaryFunctionName
        let secondary = entry.secondaryFunctionName.map { qualified($0, secondOf: entry) } ?? "its inverse"
        let described = algebraicDescriptions[entry.templateName]
            ?? ("Verified property", "SwiftInfer verified a `\(entry.templateName)` property of `{sym}`.")
        let consequence = described.template
            .replacingOccurrences(of: "{sym}", with: symbol)
            .replacingOccurrences(of: "{sec}", with: secondary)
        return DoccProperty(container: entry.typeName, headline: described.headline, consequence: consequence)
    }

    /// The page is the first function's type's, so a function of another is named with its own (#875).
    private static func qualified(_ function: String, secondOf entry: SemanticIndexEntry) -> String {
        guard let owner = entry.secondaryOwner?.qualifiedTypeName,
              owner != entry.qualifiedTypeName ?? entry.typeName else { return function }
        return "\(owner).\(function)"
    }

    static func interactionProperty(_ entry: InteractionIndexEntry) -> DoccProperty {
        let described = interactionDescriptions[entry.family]
            ?? ("Verified invariant", "SwiftInfer verified a `\(entry.family)` invariant.")
        let consequence = "\(described.template) `\(entry.predicate)`"
        return DoccProperty(
            container: container(of: entry),
            headline: described.headline,
            consequence: consequence
        )
    }

    // MARK: - Rendering

    private static func renderTypePage(container: String, properties: [DoccProperty]) -> String {
        """
        # ``\(bareTypeName(container))``

        @Metadata {
            @DocumentationExtension(mergeBehavior: append)
        }

        ## Verified Properties

        Behavioral properties SwiftInfer verified by executed property tests.

        \(bulletList(properties))

        \(provenanceNote)
        """ + "\n"
    }

    private static func renderArticle(properties: [DoccProperty]) -> String {
        """
        # Verified Properties

        @Metadata {
            @PageKind(article)
        }

        Behavioral properties SwiftInfer verified by executed property tests for top-level functions.

        \(bulletList(properties))

        \(provenanceNote)
        """ + "\n"
    }

    private static func bulletList(_ properties: [DoccProperty]) -> String {
        properties
            .map(bullet)
            .joined(separator: "\n")
    }

    static func bullet(_ property: DoccProperty) -> String {
        "- **\(property.headline)** — \(property.consequence)"
    }

    /// How a page says `docc` wrote it.
    static let provenanceMarker = "Generated by `swift-infer docc`"

    private static let provenanceNote =
        "- Note: \(provenanceMarker) from measured verify evidence — "
            + "every property here is backed by a passing property test. "
            + "A later change in a function that the tested one calls isn't noticed, so run "
            + "`swift-infer verify` or `verify-interaction` again before you regenerate; do not edit by hand."

    // MARK: - Helpers

    static func normalizeHash(_ hash: String) -> String {
        hash.hasPrefix("0x") ? String(hash.dropFirst(2)) : hash
    }

    /// The type an invariant belongs to: everything before the last `.` of a
    /// reducer's name (`"NavFeature.reduce"` → `"NavFeature"`), or `nil` for a
    /// top-level function (`"reduce"`). A view model's row names the type
    /// itself, which is also its state.
    private static func container(of entry: InteractionIndexEntry) -> String? {
        let name = entry.reducerQualifiedName
        return name == entry.stateTypeName ? name : enclosingName(name)
    }

    static func enclosingName(_ name: String) -> String? {
        name.lastIndex(of: ".").map { String(name[..<$0]) }
    }

    /// Strip a generic argument list so the DocC symbol link + filename use
    /// the bare declaration name (`"Complex<Double>"` → `"Complex"`).
    private static func bareTypeName(_ name: String) -> String {
        if let openAngle = name.firstIndex(of: "<") {
            return String(name[..<openAngle])
        }
        return name
    }
}
