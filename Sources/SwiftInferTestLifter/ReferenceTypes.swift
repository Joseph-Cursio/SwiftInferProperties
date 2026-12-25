import Foundation
import SwiftInferCore

/// The names of the classes and actors that a package declares.
///
/// A method can change what a `let` holds only if that is one of them:
///
/// ```swift
/// let codec = Codec()              // `final class Codec`
/// let wire = codec.pack(value)
/// codec.reset()
/// let back = codec.unpack(wire)    // not the codec that packed it
/// ```
///
/// **Read from the text, and only when first asked for.** Most tests never ask, and parsing every
/// source again to answer the few that do would double the cost of a scan. The text of a comment can
/// name a type too, so a name that is also declared as a `struct` or an `enum` anywhere is left out:
/// which of the two a test means isn't known.
final class ReferenceTypes {

    private let directories: [URL]
    private lazy var names = Self.names(in: directories)

    init(directories: [URL]) {
        self.directories = directories
    }

    /// Whether any of `candidates` is known to be a class or an actor.
    func includesAny(of candidates: Set<String>) -> Bool {
        !candidates.isEmpty && !candidates.isDisjoint(with: names)
    }

    private static func names(in directories: [URL]) -> Set<String> {
        var references: Set<String> = []
        var values: Set<String> = []
        for file in directories.flatMap(SwiftSourceFiles.sorted(in:)) {
            guard let source = try? String(contentsOf: file, encoding: .utf8) else { continue }
            let whole = NSRange(source.startIndex..., in: source)
            for match in declaration?.matches(in: source, range: whole) ?? [] {
                guard let keyword = Range(match.range(at: 1), in: source),
                      let name = Range(match.range(at: 2), in: source) else { continue }
                if ["class", "actor"].contains(source[keyword]) {
                    references.insert(String(source[name]))
                } else {
                    values.insert(String(source[name]))
                }
            }
        }
        return references.subtracting(values)
    }

    private static let declaration = try? NSRegularExpression(
        pattern: #"\b(class|actor|struct|enum)\s+([A-Z]\w*)"#
    )
}
