/// `SemanticIndexEntry`'s `Codable` conformance, split out when the file hit
/// SwiftLint's 400-line cap.
///
/// The seam is meaningful rather than arbitrary: back-compatibility lives
/// entirely on the DECODER side (`decodeIfPresent` for every field added after
/// v1.33), while the encoder writes every stored property unconditionally. That
/// asymmetry is a rule the file states in a comment and that
/// `FieldCoverageReflectionTests` enforces, so keeping both halves together and
/// away from the value's shape reads better than interleaving them.
extension SemanticIndexEntry {

    /// Custom decoder uses `decodeIfPresent` for `typeShape` so
    /// pre-v1.47 entries (without the field) decode cleanly. All
    /// other fields stay required — they've been part of the schema
    /// since v1.33.
    private enum CodingKeys: String, CodingKey {
        case identityHash
        case templateName
        case typeName
        case score
        case tier
        case primaryFunctionName
        case location
        case decision
        case decisionAt
        case firstSeenAt
        case lastSeenAt
        case typeShape
        case secondaryFunctionName
        case secondaryMemberShape
        case secondaryOwner
        case documentedRange
        case dedupeBody
        case carrierTypeName
        case isInstanceMethod
        case isMutatingMethod
        case isNullary
        case returnsSelfType
        case isComputedProperty
        case parameterTypeNames
        case qualifiedTypeName
        case structuralBlocker
        case subjectFingerprint
        case target
    }

    /// Decodes an entry, tolerating files written before the fields added after v1.33.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.identityHash = try container.decode(String.self, forKey: .identityHash)
        self.templateName = try container.decode(String.self, forKey: .templateName)
        self.typeName = try container.decodeIfPresent(String.self, forKey: .typeName)
        self.score = try container.decode(Int.self, forKey: .score)
        self.tier = try container.decode(String.self, forKey: .tier)
        self.primaryFunctionName = try container.decode(String.self, forKey: .primaryFunctionName)
        self.location = try container.decode(String.self, forKey: .location)
        self.decision = try container.decodeIfPresent(String.self, forKey: .decision)
        self.decisionAt = try container.decodeIfPresent(String.self, forKey: .decisionAt)
        self.firstSeenAt = try container.decode(String.self, forKey: .firstSeenAt)
        self.lastSeenAt = try container.decode(String.self, forKey: .lastSeenAt)
        self.typeShape = try container.decodeIfPresent(IndexedTypeShape.self, forKey: .typeShape)
        self.secondaryFunctionName = try container.decodeIfPresent(
            String.self, forKey: .secondaryFunctionName
        )
        // Added for #701. Absent on any earlier index → `nil`, which verify reads as "not
        // recorded" and declines an `emptiness-agreement` entry as stale rather than guessing.
        self.secondaryMemberShape = try container.decodeIfPresent(
            MemberAccessShape.self, forKey: .secondaryMemberShape
        )
        // Added for #875, and read the same way: absent → `nil` → a pair whose second call needs a
        // type declines as stale.
        self.secondaryOwner = try container.decodeIfPresent(FunctionOwner.self, forKey: .secondaryOwner)
        // Added for #701, and read the same way: absent → `nil` → a `documented-range` entry
        // declines as stale.
        self.dedupeBody = try container.decodeIfPresent(DedupeBody.self, forKey: .dedupeBody)
        self.documentedRange = try container.decodeIfPresent(
            DocumentedRange.self, forKey: .documentedRange
        )
        self.carrierTypeName = try container.decodeIfPresent(String.self, forKey: .carrierTypeName)
        self.isInstanceMethod =
            try container.decodeIfPresent(Bool.self, forKey: .isInstanceMethod) ?? false
        self.isMutatingMethod =
            try container.decodeIfPresent(Bool.self, forKey: .isMutatingMethod) ?? false
        self.isNullary =
            try container.decodeIfPresent(Bool.self, forKey: .isNullary) ?? false
        self.returnsSelfType =
            try container.decodeIfPresent(Bool.self, forKey: .returnsSelfType) ?? false
        self.isComputedProperty =
            try container.decodeIfPresent(Bool.self, forKey: .isComputedProperty) ?? false
        // Absent on any index written before 2026-08-03 → empty, which verify reads as
        // "not recorded" and falls back to the single-carrier composition.
        self.parameterTypeNames =
            try container.decodeIfPresent([String].self, forKey: .parameterTypeNames) ?? []
        self.qualifiedTypeName =
            try container.decodeIfPresent(String.self, forKey: .qualifiedTypeName)
        self.structuralBlocker =
            try container.decodeIfPresent(String.self, forKey: .structuralBlocker)
        // Added v1.149. A pre-v1.149 index has no fingerprint, which reads downstream as
        // "cannot validate this evidence" rather than "evidence is fine" — see
        // `VerifyEvidenceScoring`.
        self.subjectFingerprint =
            try container.decodeIfPresent(String.self, forKey: .subjectFingerprint)
        // Added for #747. Absent on any earlier index → `nil`, and the next run works it out from
        // the row's location.
        self.target = try container.decodeIfPresent(String.self, forKey: .target)
    }

    /// Encodes every stored property, omitting optional fields that are `nil`.
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(identityHash, forKey: .identityHash)
        try container.encode(templateName, forKey: .templateName)
        try container.encodeIfPresent(typeName, forKey: .typeName)
        try container.encode(score, forKey: .score)
        try container.encode(tier, forKey: .tier)
        try container.encode(primaryFunctionName, forKey: .primaryFunctionName)
        try container.encode(location, forKey: .location)
        try container.encodeIfPresent(decision, forKey: .decision)
        try container.encodeIfPresent(decisionAt, forKey: .decisionAt)
        try container.encode(firstSeenAt, forKey: .firstSeenAt)
        try container.encode(lastSeenAt, forKey: .lastSeenAt)
        try container.encodeIfPresent(typeShape, forKey: .typeShape)
        try container.encodeIfPresent(secondaryFunctionName, forKey: .secondaryFunctionName)
        try container.encodeIfPresent(carrierTypeName, forKey: .carrierTypeName)
        try container.encode(isInstanceMethod, forKey: .isInstanceMethod)
        try container.encode(isMutatingMethod, forKey: .isMutatingMethod)
        try container.encode(isNullary, forKey: .isNullary)
        try container.encode(returnsSelfType, forKey: .returnsSelfType)
        try container.encode(isComputedProperty, forKey: .isComputedProperty)
        // Encoded unconditionally, including when empty. It was briefly omitted-when-empty to
        // keep an index of unary laws byte-identical to one written before the field existed —
        // and `FieldCoverageReflectionTests` rejected that within the hour. It is right to: a
        // stored property that silently never reaches the encoded form is the defect that guard
        // exists for, and a tidier diff is not worth reopening it. Old indexes still load,
        // because the DECODER is where back-compat belongs (`decodeIfPresent`).
        try container.encode(parameterTypeNames, forKey: .parameterTypeNames)
        // Encoded unconditionally (null when absent), for the same reason
        // `parameterTypeNames` is: back-compat belongs on the DECODER
        // (`decodeIfPresent`), and a stored property that never reaches the encoded
        // form is exactly what `FieldCoverageReflectionTests` exists to catch. It
        // caught this one — the first version used `encodeIfPresent`.
        try container.encode(qualifiedTypeName, forKey: .qualifiedTypeName)
        try container.encode(structuralBlocker, forKey: .structuralBlocker)
        try container.encode(subjectFingerprint, forKey: .subjectFingerprint)
        // Unconditional, for the reason the three above are: back-compat lives on the decoder,
        // and `FieldCoverageReflectionTests` rejects a stored property that can miss the encoded
        // form. Each is null except on its own template's rows: `secondaryMemberShape` on
        // `emptiness-agreement` rows, `documentedRange` on `documented-range` rows, and
        // `secondaryOwner` on the rows of laws that name two functions.
        try container.encode(secondaryMemberShape, forKey: .secondaryMemberShape)
        try container.encode(secondaryOwner, forKey: .secondaryOwner)
        try container.encode(documentedRange, forKey: .documentedRange)
        try container.encode(dedupeBody, forKey: .dedupeBody)
        try container.encode(target, forKey: .target)
    }
}
