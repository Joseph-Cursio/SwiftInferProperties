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
    }

    private var byName: [String: [(declaration: Declaration, count: Int)]] = [:]
    /// The classes that inherit from anything but standard protocols.
    private var subclasses: Set<String> = []
    /// Names that are free code's or a typealias's, so that written as a type's they may mean another.
    private var otherMeanings: Set<String>

    init(_ declarations: [Declaration] = [], aliases: Set<String> = []) {
        otherMeanings = aliases
        // A name the sources declare may be a class's.
        let protocols = Self.standardProtocols.subtracting(aliases)
            .subtracting(declarations.filter { $0.kind != .extension }.compactMap(\.type))
        for declaration in declarations {
            for (name, count) in declaration.counts { byName[name, default: []].append((declaration, count)) }
            guard let type = declaration.type.map(Self.lastComponent) else {
                otherMeanings.formUnion(declaration.counts.keys)
                continue
            }
            if declaration.kind == .class,
               !protocols.isSuperset(of: declaration.inheritedTypes.flatMap(Self.components)) {
                subclasses.insert(type)
            }
        }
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
        "AnyObject", "Codable", "Comparable", "CustomDebugStringConvertible", "CustomStringConvertible", "Decodable",
        "Encodable", "Equatable", "Error", "Hashable", "Identifiable", "ObservableObject", "Sendable",
    ]
}
