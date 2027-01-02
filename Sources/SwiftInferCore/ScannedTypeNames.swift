/// The names the scanned declarations give their types, read the way Swift reads them, and what each type
/// conforms to under its full name.
///
/// Inside `Outer`, a signature says `Item` where a test file must say `Outer.Item`, and an inheritance
/// clause says `Ranked` for `Outer.Ranked`. `inheritedTypesByName` keeps the names as written, so an `Item`
/// in one type is mixed up with the `Item` of another. Here every name is resolved in the scope that it was
/// written in.
///
/// Not read: a type inherited from a superclass, a generic alias, and a clause that spells its own module.
public struct ScannedTypeNames: Sendable {

    /// Where a name is written.
    public struct Scope {
        /// What `Self` means, or `nil` at file scope.
        let owner: String?
        /// The types whose members can be named bare, innermost first.
        let enclosing: [String]
        /// Names that mean something else here: the generic parameters of the function itself.
        let shadowed: Set<String>
        /// The file it is written in, or `nil` when that is not known.
        let file: String?

        /// - Parameter extended: the type of the enclosing `extension`. `extension A.B` sees the members of
        ///   `A.B` and not those of `A`, unlike a declaration inside `A`.
        public init(owner: String?, extended: String? = nil, shadowed: Set<String> = [], file: String? = nil) {
            var types: [String] = []
            var path = (owner ?? "").split(separator: ".").map(String.init)
            while !path.isEmpty {
                types.append(path.joined(separator: "."))
                if types.last == extended { break }
                path.removeLast()
            }
            self.owner = owner
            self.enclosing = types
            self.shadowed = shadowed
            self.file = file
        }

        public init(of evidence: Evidence) {
            self.init(
                owner: evidence.qualifiedTypeName, extended: evidence.extendedTypeName,
                shadowed: Set(evidence.genericParameters.map(\.name)), file: evidence.location.file
            )
        }
    }

    /// Every scanned type and protocol, by its full name.
    private var declared: Set<String> = []
    /// The files that can see a type, for a type that is private wherever it is declared.
    private var filesSeeing: [String: Set<String>] = [:]
    /// Full names only, so `Theme.Duration` doesn't change what `Duration` means at file scope.
    public private(set) var aliases: [String: String] = [:]
    private var genericParameters: [String: Set<String>] = [:]
    private var associatedTypes: [String: Set<String>] = [:]
    private var protocols: Set<String> = []
    /// The scanned modules, whose names can stand in front of a type's.
    private let modules: Set<String>
    /// What the declaration and the extensions of each type list after the colon.
    private var clauses: [String: Set<String>] = [:]

    public init() {
        // Nothing scanned: every name keeps its spelling.
        modules = []
    }

    /// - Parameters:
    ///   - aliases: `ScannedCorpus.qualifiedAliases`.
    ///   - modules: the modules that the declarations are in. `Vendor.Item` is not the scan's own `Item`.
    public init(typeDecls everyDecl: [TypeDecl], aliases: [String: String] = [:], modules: Set<String> = []) {
        self.aliases = aliases
        self.modules = modules
        // `Feed.Entry`, declared in an accessor of `Feed`, would stand for a type that doesn't exist.
        let typeDecls = everyDecl.filter { !$0.isInsideCode }
        var visible: Set<String> = []
        for decl in typeDecls where decl.kind != .extension {
            declared.insert(decl.qualifiedName)
            if decl.kind == .protocol { protocols.insert(decl.qualifiedName) }
            if !decl.isFilePrivate { visible.insert(decl.qualifiedName) }
            filesSeeing[decl.qualifiedName, default: []].insert(decl.location.file)
            genericParameters[decl.qualifiedName] = Set(decl.genericParameters.map(\.name))
            associatedTypes[decl.qualifiedName] = Set(decl.associatedTypeNames)
        }
        visible.forEach { filesSeeing[$0] = nil }
        for decl in typeDecls {
            let name = canonical(decl.qualifiedName)
            // A type's own members can't be named in its clause, so the scope starts one level out.
            let scope = Scope(
                owner: decl.kind == .extension ? nil : Self.parent(of: decl.qualifiedName),
                extended: decl.extendedTypeName, file: decl.location.file
            )
            let listed = decl.inheritedTypes.flatMap(Self.conformanceNames).map { canonical(spelled($0, in: scope)) }
            clauses[name, default: []].formUnion(listed)
        }
    }

    // MARK: - Conformances

    /// Whether the scan read the declaration of `name`. A type that it only saw extended may conform to
    /// anything.
    public func isDeclared(_ name: String) -> Bool {
        declared.contains(name)
    }

    /// Whether the scan read `name` as a protocol.
    public func isProtocol(_ name: String) -> Bool {
        protocols.contains(name)
    }

    /// Whether a test file can write `name` in front of a static member. A protocol has none to offer, and the
    /// arguments of a generic type, or of one around it, can't be told from the member.
    public func canStandBeforeMember(_ name: String) -> Bool {
        guard declared.contains(name), !protocols.contains(name) else { return false }
        return sequence(first: name, next: Self.parent).allSatisfy { genericParameters[$0]?.isEmpty != false }
    }

    /// Whether the scan read a declaration of `name` that `file` can see, or any if `file` is `nil`. A type
    /// that is private in another file isn't the one that is meant.
    public func isDeclared(_ name: String, seenFrom file: String?) -> Bool {
        guard declared.contains(name) else { return false }
        guard let file, let files = filesSeeing[name] else { return true }
        return files.contains(file)
    }

    /// Whether `name`, a full name as `fullName(of:in:)` gives it, may mean another type in `scope` than the one
    /// declared at file scope: a generic parameter of the function or of a type around it, or a member that such a
    /// type inherits, as it does an associated type. It may if the scan didn't read one of these types, or something
    /// that one inherits from: `Element` in an extension of `Array`, or in a `Collection`.
    public func mayMeanAnother(_ name: String, in scope: Scope) -> Bool {
        let first = String(name.prefix { $0 != "." })
        if scope.shadowed.contains(first) { return true }
        // `extension Tree.Leaf` sees the parameters of `Tree` too, though not its other members.
        let around = scope.owner.map { Array(sequence(first: canonical($0), next: Self.parent)) } ?? []
        if around.contains(where: { genericParameters[$0]?.contains(first) == true }) { return true }
        // One of these types, or a member of one.
        if around.contains(where: { (name + ".").hasPrefix($0 + ".") }) { return false }
        return !around.allSatisfy(declared.contains) || scope.enclosing.flatMap { ancestors(of: canonical($0)) }
            .contains { type in
                let member = "\(type).\(first)"
                return !declared.contains(type) && !Self.withoutTypeMembers.contains(type)
                    || associatedTypes[type]?.contains(first) == true
                    || declared.contains(member) || aliases[member] != nil
            }
    }

    /// Standard protocols that have no associated type.
    private static let withoutTypeMembers: Set<String> = [
        "AnyObject", "Sendable", "Copyable", "Escapable", "BitwiseCopyable", "Error", "LocalizedError",
        "Equatable", "Hashable", "Comparable", "Codable", "Encodable", "Decodable", "CodingKey",
        "CustomStringConvertible", "CustomDebugStringConvertible", "LosslessStringConvertible",
    ]

    /// `name` and everything that it inherits from, as far as the scan shows.
    private func ancestors(of name: String) -> Set<String> {
        var seen: Set<String> = []
        var pending = [name]
        while let current = pending.popLast() {
            if seen.insert(current).inserted { pending.append(contentsOf: clauses[current] ?? []) }
        }
        return seen
    }

    public enum Conformance {
        case conforms
        case doesNot
        /// A clause names something the scan did not read, such as a protocol of another module, or there may be
        /// more to a type than its clauses say.
        case unknown
    }

    /// Whether some chain of clauses from `name` reaches one of `protocols`.
    ///
    /// It steps through scanned names only. `enum Level: Int` lists a raw type, which is not a conformance,
    /// so a standard type is never stepped into, whatever an `extension Int` in the scan lists.
    ///
    /// - Parameters:
    ///   - unrelated: protocols that the scan did not read, known not to lead to `protocols`.
    ///   - unclear: names, as written, whose clauses don't tell everything. A type is as unclear as anything that
    ///     it inherits from.
    public func conformance(
        of name: String, to protocols: Set<String>, unrelated: Set<String>, unclear: Set<String> = []
    ) -> Conformance {
        let unclearNames = Set(unclear.map { canonical($0) })
        var answer = Conformance.doesNot
        var seen: Set<String> = []
        var pending = [name]
        while let current = pending.popLast() {
            guard seen.insert(current).inserted else { continue }
            if unclearNames.contains(current) { answer = .unknown }
            let listed = clauses[current] ?? []
            if !protocols.isDisjoint(with: listed) { return .conforms }
            let onward = listed.filter { declared.contains($0) || ProtocolCoverageMap.stdlibConformances[$0] == nil }
            if onward.contains(where: { !declared.contains($0) && !unrelated.contains($0) }) { answer = .unknown }
            pending.append(contentsOf: onward)
        }
        return answer
    }

    // MARK: - Spelling

    /// `text` with every type that it names spelled in full, and `Self` as the type it stands for.
    ///
    /// A tuple's label is not a type, and neither is an attribute.
    public func spelled(_ text: String, in scope: Scope) -> String {
        spelled(text, in: scope, depth: 0)
    }

    /// `text` with every type named in full, and by its own name where an alias or a module's name is written.
    /// For telling whether two texts mean one type; a test file can do with less.
    public func fullName(of text: String, in scope: Scope) -> String {
        var result = ""
        var rest = spelled(text, in: scope)[...]
        while let character = rest.first {
            let word = rest.prefix(while: Self.isNamePart)
            result += word.isEmpty ? String(character) : canonical(String(word))
            rest = rest.dropFirst(max(1, word.count))
        }
        return result
    }

    private func spelled(_ text: String, in scope: Scope, depth: Int) -> String {
        var result = ""
        var brackets: [Character] = []
        var rest = text[...]
        while let character = rest.first {
            let word = rest.prefix(while: Self.isNamePart)
            guard word.isEmpty else {
                rest = rest.dropFirst(word.count)
                let isLabel = rest.first == ":" && brackets.last == "("
                let isAttribute = result.last == "@"
                result += isLabel || isAttribute ? String(word) : meaning(of: String(word), in: scope, depth: depth)
                continue
            }
            if "([<".contains(character) { brackets.append(character) }
            // The `>` of an arrow closes nothing.
            if ")]".contains(character) || (character == ">" && result.last != "-") { _ = brackets.popLast() }
            result.append(character)
            rest = rest.dropFirst()
        }
        return result
    }

    /// What the possibly dotted `name` means in `scope`. Swift looks its first part up from the innermost
    /// scope outward, and stops at the first type that has it, be it a type, an alias or a type parameter.
    private func meaning(of name: String, in scope: Scope, depth: Int) -> String {
        let first = String(name.prefix { $0 != "." })
        let rest = name.dropFirst(first.count)
        if first == "Self" { return (scope.owner ?? first) + rest }
        guard !first.isEmpty, !scope.shadowed.contains(first), depth < 8 else { return name }
        for type in scope.enclosing.map({ canonical($0, depth: depth) }) {
            if genericParameters[type]?.contains(first) == true { return name }
            let candidate = "\(type).\(first)"
            if isDeclared(candidate, seenFrom: scope.file) { return candidate + rest }
            guard let underlying = aliases[candidate] else { continue }
            let target = spelled(underlying, in: Scope(owner: type), depth: depth + 1)
            // `Handler?` for a function type would come out as `() -> Void?`, so such an alias keeps its name.
            let canStandIn = rest.isEmpty
                ? !target.contains("->") && !target.contains { "&, ".contains($0) }
                : target.allSatisfy(Self.isNamePart)
            return (canStandIn ? target : candidate) + rest
        }
        return name
    }

    /// The scanned type that `name`, as written at file scope, is an alias of, or `name`.
    private func canonical(_ name: String, depth: Int = 0) -> String {
        let bare = ProtocolCoverageMap.strippingGenericParameters(name)
        guard depth < 8, !declared.contains(bare) else { return bare }
        guard let underlying = aliases[bare] else {
            // `Current.Trip`, where `Current` is an alias of `SchemaV2`.
            guard let owner = Self.parent(of: bare) else { return bare }
            let target = canonical(owner, depth: depth + 1) + bare.dropFirst(owner.count)
            return declared.contains(target) ? target : withoutModule(bare)
        }
        // The target of `Outer.Other` is read inside `Outer`.
        let written = spelled(underlying, in: Scope(owner: Self.parent(of: bare)), depth: depth + 1)
        let target = canonical(written, depth: depth + 1)
        return declared.contains(target) ? target : bare
    }

    /// `Item` for `Demo.Item`, when `Demo` is a scanned module.
    private func withoutModule(_ name: String) -> String {
        let first = String(name.prefix { $0 != "." })
        let rest = String(name.dropFirst(first.count + 1))
        return modules.contains(first) && declared.contains(rest) ? rest : name
    }

    private static func parent(of qualifiedName: String) -> String? {
        qualifiedName.lastIndex(of: ".").map { String(qualifiedName[..<$0]) }
    }

    private static func isNamePart(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_" || character == "."
    }

    /// The names an inheritance entry spells: `Swift.Hashable` → `Hashable`, `@unchecked Sendable` →
    /// `Sendable`, `Codable & Hashable` → both.
    private static func conformanceNames(_ entry: String) -> [String] {
        entry.split(separator: "&").map { part in
            let last = part.split(whereSeparator: \.isWhitespace).last.map(String.init) ?? String(part)
            return last.hasPrefix("Swift.") ? String(last.dropFirst("Swift.".count)) : last
        }
    }
}
