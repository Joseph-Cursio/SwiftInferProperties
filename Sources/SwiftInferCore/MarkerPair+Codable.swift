extension MarkerPair: Codable {

    private enum CodingKeys: String, CodingKey {
        case positive
        case negative
        case positiveSynonyms
        case negativeSynonyms
    }

    /// `{ "positive": "Pass", "negative": "Fail" }`, which has room for synonyms, or as the guide writes
    /// it, `["Pass", "Fail"]`.
    public init(from decoder: any Decoder) throws {
        if let pair = try? decoder.singleValueContainer().decode([String].self) {
            guard pair.count == 2 else {
                throw DecodingError.dataCorrupted(
                    DecodingError.Context(
                        codingPath: decoder.codingPath,
                        debugDescription: "MarkerPair must be a two-element array [positive, negative]; "
                            + "got \(pair.count) string(s)."
                    )
                )
            }
            self.init(positive: pair[0], negative: pair[1])
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            positive: try container.decode(String.self, forKey: .positive),
            negative: try container.decode(String.self, forKey: .negative),
            positiveSynonyms: try container.decodeIfPresent(
                [String].self, forKey: .positiveSynonyms
            ) ?? [],
            negativeSynonyms: try container.decodeIfPresent(
                [String].self, forKey: .negativeSynonyms
            ) ?? []
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(positive, forKey: .positive)
        try container.encode(negative, forKey: .negative)
        try container.encode(positiveSynonyms, forKey: .positiveSynonyms)
        try container.encode(negativeSynonyms, forKey: .negativeSynonyms)
    }
}
