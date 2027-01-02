import Foundation

/// A record of a decisions file that this version can't read, such as one with a decision that a newer
/// version added, or one with a slip in it. It is kept as it is, and written back with the others.
public struct UnreadRecord: Sendable, Equatable, Encodable {

    /// Why the record couldn't be read, such as "decision: Cannot initialize Decision from invalid
    /// String value postponed".
    public let reason: String

    private let json: JSONValue

    /// The suggestion the record is about, if it says so.
    public var identityHash: String? {
        guard case let .object(fields) = json, case let .string(hash) = fields["identityHash"] else { return nil }
        return hash
    }

    private init(json: JSONValue, error: any Error) {
        self.json = json
        reason = Self.reason(for: error)
    }

    /// The record as it was in the file.
    public func encode(to encoder: any Encoder) throws {
        try json.encode(to: encoder)
    }

    /// The records of a list, and those among them that can't be read as a `Record`.
    static func split<Record: Decodable>(
        _ elements: [Element<Record>]
    ) -> (records: [Record], unread: [Self]) {
        var records: [Record] = []
        var unread: [Self] = []
        for element in elements {
            switch element {
            case let .read(record): records.append(record)
            case let .unread(record): unread.append(record)
            }
        }
        return (records, unread)
    }

    /// The unread records of two files: each once, and in an order that doesn't depend on which file
    /// comes first, as `IdentityKeyedFold` does it for the others.
    static func merged(_ first: [Self], _ second: [Self]) -> [Self] {
        var byText: [String: Self] = [:]
        for record in first + second {
            byText[record.json.canonicalText] = record
        }
        return byText.sorted { $0.key < $1.key }.map(\.value)
    }

    private static func reason(for error: any Error) -> String {
        guard let decodingError = error as? DecodingError else { return "\(error)" }
        let context: DecodingError.Context
        switch decodingError {
        case let .typeMismatch(_, found), let .valueNotFound(_, found), let .keyNotFound(_, found),
             let .dataCorrupted(found):
            context = found

        @unknown default:
            return "\(error)"
        }
        // The path starts with the record's place in the file: `records`, `Index 3`.
        let field = context.codingPath.dropFirst(2).map(\.stringValue).joined(separator: ".")
        return (field.isEmpty ? "" : "\(field): ") + context.debugDescription
    }

    /// One element of a `records` list, which decodes whether or not it is a `Record`.
    enum Element<Record: Decodable>: Decodable {
        case read(Record)
        case unread(UnreadRecord)

        init(from decoder: any Decoder) throws {
            do {
                self = try .read(Record(from: decoder))
            } catch {
                self = try .unread(UnreadRecord(json: JSONValue(from: decoder), error: error))
            }
        }
    }
}
