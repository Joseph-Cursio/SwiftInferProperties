import Foundation
import SwiftInferCore

/// Where the scan sees `==` arrive without an inheritance clause saying so.
///
/// *No clause in the scan reaches `Equatable`* is not *no `==`*. Two sources the scan does see
/// supply one with no clause (both compile, `swiftc`, Swift 6.4), and the gate withdrew stubs over
/// them that compiled:
///
/// - a hand-written `static func ==` and no `Equatable` — operator lookup finds the member;
/// - an attached macro — SwiftData's `@Model` conforms its class to `PersistentModel`, which
///   refines `Hashable`, and nothing in the source text says so.
extension UnequatableResultGate {

    /// Attributes a type declaration can carry that add no conformance: the compiler's own, and the
    /// macros known to add none. Any other attribute may be a macro, and a macro may add `Equatable`.
    static let attributesAddingNoConformance: Set<String> = [
        "available", "objc", "objcMembers", "nonobjc", "frozen", "usableFromInline", "inlinable",
        "dynamicMemberLookup", "dynamicCallable", "propertyWrapper", "resultBuilder", "globalActor",
        "MainActor", "preconcurrency", "main", "requires_stored_property_inits", "unchecked",
        "_spi", "_fixed_layout", "_documentation", "_nonSendable", "_originallyDefinedIn", "_marker",
        "_typeEraser", "IBDesignable", "NSApplicationMain", "UIApplicationMain", "Observable", "Suite",
    ]

    /// Every name the scan saw get `==` without an inheritance clause, for `declineReason`'s
    /// `equalityOutsideInheritance`.
    ///
    /// - A hand-written `==`: its owner under both spellings, for a member of the type or of an
    ///   extension of it (an `==` in a protocol extension names the protocol, which a conformer's
    ///   chain then reaches); a free `==` names each parameter's type, and what a generic one is constrained to.
    /// - A declaration carrying an attribute not in `attributesAddingNoConformance`, under its bare
    ///   and its qualified name.
    ///
    /// Generic arguments are stripped, so `Box<Int>`'s `==` lets `Box<String>` through too — the
    /// direction that writes the stub.
    static func equalityOutsideInheritance(
        typeDecls: [TypeDecl],
        summaries: [FunctionSummary]
    ) -> Set<String> {
        var names: [String] = []
        for summary in summaries where summary.name == "==" {
            if let owner = summary.containingTypeName {
                names += [owner, summary.qualifiedContainingTypeName ?? owner]
            } else {
                names += summary.parameters.flatMap { protocolNames(in: $0.typeText) }
                names += summary.genericParameters.compactMap(\.constraint).flatMap(protocolNames)
                // Its `where` clause, which the scan doesn't record, can name any protocol.
                if summary.genericParameters.contains(where: { $0.constraint == nil }) {
                    names += typeDecls.filter { $0.kind == .protocol }.map(\.qualifiedName)
                }
            }
        }
        for decl in typeDecls where decl.attributeNames.contains(where: mayAddConformance) {
            names += [decl.name, decl.qualifiedName]
        }
        return Set(names.map {
            ProtocolCoverageMap.strippingGenericParameters($0.trimmingCharacters(in: .whitespaces))
        })
    }

    /// `P` and `Q` for `some P & Q`, and for `any P & Q`.
    private static func protocolNames(in typeText: String) -> [String] {
        typeText.split { "&() ".contains($0) }.map(String.init).filter { $0 != "some" && $0 != "any" }
    }

    /// The types that the files in `directories` make `Equatable`, for `declineReason`'s
    /// `equalityOutsideInheritance`, except by a `==` that is private to its file.
    ///
    /// A type counts too when one of these files makes it conform to a protocol that may lead to `Equatable`.
    static func equalityInTests(_ directories: [URL], typeNames: ScannedTypeNames) -> Set<String> {
        let files = directories.flatMap { SwiftSourceFiles.sorted(in: $0) }
        let corpora = files.compactMap { try? FunctionScanner.scanCorpus(file: $0) }
        var names: Set<String> = []
        for corpus in corpora {
            let hidden = corpus.restricted.filter { $0.restriction == .notVisibleToTests }.map(\.summary)
            let visible = corpus.summaries.filter { !hidden.contains($0) }
            names.formUnion(equalityOutsideInheritance(typeDecls: [], summaries: visible))
        }
        let aliases = TypeAliasMap.merged(corpora.map(\.qualifiedAliases))
        let declarations = corpora.flatMap(\.typeDecls)
        let testNames = ScannedTypeNames(typeDecls: declarations, aliases: aliases)
        let protocols = Dictionary(grouping: declarations.filter { $0.kind == .protocol }, by: \.name)
        func mayLeadToEquatable(_ name: String, below seen: Set<String> = []) -> Bool {
            if names.contains(name) || UnequatableCarrierGate.equatableRefiners.contains(name) { return true }
            guard !protocolsAddingNoEquality.contains(name), !seen.contains(name) else { return false }
            if let target = aliases[name] ?? protocols[name]?.first?.inheritedTypes.joined(separator: "&") {
                return conformances(in: target).contains { mayLeadToEquatable($0, below: seen.union([name])) }
            }
            return typeNames.conformance(
                of: name, to: UnequatableCarrierGate.equatableRefiners, unrelated: protocolsAddingNoEquality
            ) != .doesNot || !typeNames.isDeclared(name)
        }
        for decl in declarations where decl.kind == .extension {
            let listed = decl.inheritedTypes.flatMap(conformances)
            guard listed.contains(where: { mayLeadToEquatable($0) }) else { continue }
            names.insert(decl.qualifiedName)
            guard let target = aliases[decl.qualifiedName] else { continue }
            // `Item`, as the target of `Outer.Other`, is `Outer.Item` if there is one.
            let scope = ScannedTypeNames.Scope(
                owner: decl.qualifiedName.lastIndex(of: ".").map { String(decl.qualifiedName[..<$0]) }
            )
            names.insert(typeNames.fullName(of: testNames.fullName(of: target, in: scope), in: scope))
        }
        return names
    }

    /// `Equatable` and `P` for `@retroactive Swift.Equatable & P`.
    private static func conformances(in clause: String) -> [String] {
        clause.split(separator: "&").compactMap { part in
            part.split { $0.isWhitespace || $0 == "." }.last.map(String.init)
        }
    }

    private static let protocolsAddingNoEquality = knownNotEquatable.union([
        "Error", "LocalizedError", "CaseIterable", "CustomTestStringConvertible", "CustomTestArgumentEncodable",
    ])

    /// Whether an attribute, written without `@`, may be a macro that adds a conformance.
    static func mayAddConformance(_ attribute: String) -> Bool {
        let name = attribute.split(separator: ".").last.map(String.init) ?? attribute
        return attributesAddingNoConformance.contains(name) == false
    }
}
