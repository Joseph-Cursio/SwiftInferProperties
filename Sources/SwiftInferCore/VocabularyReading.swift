/// A `vocabulary.json` read entry by entry, so that one that can't be read leaves the others standing (#847).
/// JSON that isn't an object still fails as a whole.
public struct VocabularyReading: Decodable {

    public let vocabulary: Vocabulary

    /// What was left out and what it should look like, such as
    /// `entry 2 of markerPairs, which should look like ["Pass", "Fail"]`.
    public let skipped: [String]

    /// Why the first of them couldn't be read, for `Vocabulary.init(from:)`, which throws it.
    let firstError: (any Error)?

    public init(from decoder: any Decoder) throws {
        var reader = Reader(container: try decoder.container(keyedBy: Vocabulary.CodingKeys.self))
        vocabulary = Vocabulary(
            inversePairs: reader.list(.inversePairs, like: #"["pickle", "unpickle"]"#),
            idempotenceVerbs: reader.names(.idempotenceVerbs),
            commutativityVerbs: reader.names(.commutativityVerbs),
            antiCommutativityVerbs: reader.names(.antiCommutativityVerbs),
            monotonicityVerbs: reader.names(.monotonicityVerbs),
            inverseElementVerbs: reader.names(.inverseElementVerbs),
            markerPairs: reader.list(.markerPairs, like: #"["Pass", "Fail"]"#),
            markerSets: reader.list(.markerSets, like: #"{ "name": "sizes", "values": ["Small", "Large"] }"#),
            dualStyleNamePairs: reader.list(.dualStyleNamePairs, like: #"["sort", "sorted"]"#),
            compositionVerbs: reader.names(.compositionVerbs),
            registeredGenerators: reader.generators()
        )
        skipped = reader.skipped
        firstError = reader.firstError
    }

    private struct Reader {
        let container: KeyedDecodingContainer<Vocabulary.CodingKeys>
        var skipped: [String] = []
        var firstError: (any Error)?

        init(container: KeyedDecodingContainer<Vocabulary.CodingKeys>) {
            self.container = container
        }

        mutating func names(_ key: Vocabulary.CodingKeys) -> [String] {
            list(key, like: #""name""#)
        }

        mutating func list<Entry: Decodable>(_ key: Vocabulary.CodingKeys, like example: String) -> [Entry] {
            var read: [Entry] = []
            for (index, attempt) in value([Attempt<Entry>].self, key, kind: "a list", or: []).enumerated() {
                switch attempt.result {
                case let .success(entry): read.append(entry)

                case let .failure(error):
                    skip("entry \(index + 1) of \(key.stringValue), which should look like \(example)", error)
                }
            }
            return read
        }

        mutating func generators() -> [String: RegisteredGenerator] {
            let key = Vocabulary.CodingKeys.registeredGenerators
            let example = #"{ "expression": "Node.gen()", "imports": ["Yams"] }"#
            var read: [String: RegisteredGenerator] = [:]
            let found = value([String: Attempt<RegisteredGenerator>].self, key, kind: "an object", or: [:])
            for (name, attempt) in found.sorted(by: { $0.key < $1.key }) {
                switch attempt.result {
                case let .success(entry): read[name] = entry

                case let .failure(error):
                    skip("\"\(name)\" of \(key.stringValue), which should look like \(example)", error)
                }
            }
            return read
        }

        private mutating func value<Value: Decodable>(
            _ type: Value.Type, _ key: Vocabulary.CodingKeys, kind: String, or fallback: Value
        ) -> Value {
            do {
                return try container.decodeIfPresent(type, forKey: key) ?? fallback
            } catch {
                skip("\(key.stringValue), which should be \(kind)", error)
                return fallback
            }
        }

        private mutating func skip(_ what: String, _ error: any Error) {
            skipped.append(what)
            firstError = firstError ?? error
        }
    }

    /// One entry, which decodes whether or not it is a `Value`.
    private struct Attempt<Value: Decodable>: Decodable {
        let result: Result<Value, any Error>

        init(from decoder: any Decoder) {
            result = Result { try Value(from: decoder) }
        }
    }
}
