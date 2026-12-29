/// How often each name is declared in the scanned sources, and by what.
///
/// Swift picks the function that `target.trim(to: 0)` runs, and nothing written in the call pins that
/// choice: an overload, a static function or a callable property can take it. So a function is called with
/// its defaults only when no other declaration that could answer has its name, and only when nothing hides
/// the function itself (`FunctionDeclSyntax.isPlainlyDeclared`).
struct DeclaredNames {

    /// One type declaration, one extension, or the free code of one file.
    struct Declaration {
        /// The type declared or extended, or `nil` for free code.
        let type: String?
        let kind: TypeDecl.Kind?
        let inheritedTypes: [String]
        let counts: [String: Int]
        /// The names in `counts` that are a global or static variable's which a call could run.
        let variables: Set<String>
    }

    private var byName: [String: [(declaration: Declaration, count: Int)]] = [:]
    /// The classes that inherit from anything but standard protocols.
    private var subclasses: Set<String> = []
    /// Names that are free code's or a typealias's, so that written as a type's they may mean another.
    private var otherMeanings: Set<String>
    private let aliases: Set<String>
    /// The types declared here that aren't protocols, and those of them with a parent no standard protocol is.
    private var concrete: Set<String> = []
    private var inheriting: Set<String> = []
    private var classes: Set<String> = []
    /// Whether some type gets a parent under an alias, which doesn't tell which type.
    private var hasAliasedParent = false
    private let knownProtocols: Set<String>

    init(_ declarations: [Declaration] = [], aliases: Set<String> = []) {
        otherMeanings = aliases
        self.aliases = aliases
        // A name the sources declare may be a class's.
        let protocols = Self.standardProtocols.subtracting(aliases)
            .subtracting(declarations.filter { $0.kind != .extension }.compactMap(\.type))
        knownProtocols = protocols
        for declaration in declarations {
            for (name, count) in declaration.counts { byName[name, default: []].append((declaration, count)) }
            guard let type = declaration.type.map(Self.lastComponent) else {
                otherMeanings.formUnion(declaration.counts.keys)
                continue
            }
            if declaration.kind != .extension, declaration.kind != .protocol { concrete.insert(type) }
            if declaration.kind == .class { classes.insert(type) }
            let parents = Set(declaration.inheritedTypes.flatMap(Self.components))
                .subtracting(declaration.kind == .enum ? Self.rawTypes : [])
            if !protocols.isSuperset(of: parents) {
                inheriting.insert(type)
                if declaration.kind == .extension, aliases.contains(type) { hasAliasedParent = true }
                if declaration.kind == .class { subclasses.insert(type) }
            }
        }
        concrete.subtract(declarations.filter { $0.kind == .protocol }.compactMap(\.type))
    }

    /// Whether another `name` than the one on `type` could answer a call that writes `type` in full.
    ///
    /// Unlike `isUnique`, this leaves out what can't be reached through `type`: an extension of a type
    /// declared here under another name, say. A reducer that is only hidden is worth calling if so.
    func hasRival(_ name: String, of type: String?) -> Bool {
        let rivals = byName[Self.withoutBackticks(name)] ?? []
        let target = type.map(Self.lastComponent)
        return rivals.reduce(0) { $0 + (canReach($1.declaration, from: target) ? $1.count : 0) } > 1
    }

    /// Whether a variable of the name could: a call without labels runs its closure, not the function. One
    /// with labels can only run a value whose type has a `callAsFunction`.
    func hasRivalVariable(_ name: String, of type: String?, isLabelled: Bool) -> Bool {
        guard !isLabelled || byName["callAsFunction"] != nil else { return false }
        let written = Self.withoutBackticks(name)
        let target = type.map(Self.lastComponent)
        return byName[written, default: []].contains {
            $0.declaration.variables.contains(written) && canReach($0.declaration, from: target)
        }
    }

    private func canReach(_ rival: Declaration, from target: String?) -> Bool {
        guard let target, let owner = rival.type.map(Self.lastComponent) else {
            return target == nil && rival.type == nil
        }
        // A requirement is met by the function itself, or by an extension's.
        if rival.kind == .protocol { return false }
        if owner == target || aliases.contains(target) { return true }
        let isInherited = rival.kind == .class && subclasses.contains(target)
        guard rival.kind == .extension else { return isInherited }
        if aliases.contains(owner) || knownProtocols.contains(owner) { return true }
        // Of the types declared here that aren't protocols, only a class can be a parent.
        if concrete.contains(owner) { return classes.contains(owner) && subclasses.contains(target) }
        return inheriting.contains(target) || !concrete.contains(target) || hasAliasedParent
    }

    /// Whether the sources declare exactly one `name` that a call on `type` (`nil` for a free function)
    /// could reach, and `type`'s own name means nothing else. Without sources, no name is unique.
    ///
    /// Every extension counts, whatever it extends: that may be a protocol `type` conforms to, or `type`
    /// under an alias, and a name alone can't show that it isn't. For a class that may have a superclass,
    /// so does every class. That is more than Swift would look at, never less within the scanned sources.
    func isUnique(_ name: String, of type: String?) -> Bool {
        let rivals = byName[Self.withoutBackticks(name)] ?? []
        guard let target = type.map(Self.lastComponent) else {
            return rivals.reduce(0) { $0 + ($1.declaration.type == nil ? $1.count : 0) } == 1
        }
        guard !otherMeanings.contains(target) else { return false }
        let count = rivals.reduce(0) { sum, rival in
            guard let owner = rival.declaration.type.map(Self.lastComponent) else { return sum }
            let isCounted = switch rival.declaration.kind {
            case .extension: true

            // A requirement is met by the function itself, or by an extension's.
            case .protocol: false

            case .class: owner == target || subclasses.contains(target)

            default: owner == target
            }
            return sum + (isCounted ? rival.count : 0)
        }
        return count == 1
    }

    /// `Buffer` for `Outer.Buffer<Int>`: an extension may spell the type either way.
    static func lastComponent(of type: String) -> String {
        withoutBackticks(type.prefix { $0 != "<" }.split(separator: ".").last.map(String.init) ?? "")
    }

    static func withoutBackticks(_ name: String) -> String { name.filter { $0 != "`" } }

    /// The types in an inheritance clause's entry: two in `Named & Sized`, one in `@unchecked Sendable`.
    private static func components(of inherited: String) -> [String] {
        inherited.split(separator: "&").compactMap { $0.split(separator: " ").last.map(String.init) }
    }

    private static let standardProtocols: Set<String> = [
        "Actor", "AnyObject", "CaseIterable", "Codable", "Comparable", "CustomDebugStringConvertible",
        "CustomStringConvertible", "Decodable", "Encodable", "Equatable", "Error", "Hashable", "Identifiable",
        "LosslessStringConvertible", "ObservableObject", "RawRepresentable", "Sendable",
    ]

    /// What an enum's inheritance clause can name without giving the enum any of its members.
    private static let rawTypes: Set<String> = [
        "Character", "Double", "Float", "Int", "Int8", "Int16", "Int32", "Int64", "String", "UInt", "UInt8",
        "UInt16", "UInt32", "UInt64",
    ]
}
