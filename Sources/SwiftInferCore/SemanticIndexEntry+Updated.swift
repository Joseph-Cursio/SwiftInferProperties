public extension SemanticIndexEntry {

    /// Returns a copy of `self` with the upsert-mutable columns
    /// (`score`, `tier`, `primaryFunctionName`, `location`, `decision`,
    /// `decisionAt`, `lastSeenAt`, `typeShape`) replaced from `other`
    /// while preserving `firstSeenAt` from `self`. Used by
    /// `IndexStore.upsert` (V1.33.B). `identityHash`, `templateName`,
    /// `typeName` are immutable across upserts (the PRD §7.5 identity
    /// hash is a function of those fields, so they cannot change
    /// without also changing the hash). `typeShape` is upsert-mutable
    /// because the type's structural shape can evolve (e.g., a user
    /// adds a stored property between two indexer runs).
    /// Uses the **exhaustive** initializer deliberately — see `EveryColumn`. A
    /// column added to this type and forgotten here is then a compile error
    /// rather than a silent revert-to-default on the next re-index.
    func updated(from other: Self) -> Self {
        Self(
            everyColumn: .required,
            identityHash: identityHash,
            templateName: templateName,
            typeName: typeName,
            score: other.score,
            tier: other.tier,
            primaryFunctionName: other.primaryFunctionName,
            location: other.location,
            decision: other.decision,
            decisionAt: other.decisionAt,
            firstSeenAt: firstSeenAt,
            lastSeenAt: other.lastSeenAt,
            typeShape: other.typeShape,
            secondaryFunctionName: other.secondaryFunctionName,
            // From `other`, with the name it describes: a member that changed from a property to
            // a method between scans changes how the law must be spelled.
            secondaryMemberShape: other.secondaryMemberShape,
            secondaryOwner: other.secondaryOwner,
            // From `other`: an edited doc comment is an edited law.
            documentedRange: other.documentedRange,
            // From `other`: an edited body is an edited route.
            dedupeBody: other.dedupeBody,
            carrierTypeName: carrierTypeName,
            isInstanceMethod: other.isInstanceMethod,
            isMutatingMethod: other.isMutatingMethod,
            isNullary: other.isNullary,
            returnsSelfType: other.returnsSelfType,
            isComputedProperty: other.isComputedProperty,
            // From `other`: a re-scan is authoritative for the signature, exactly as it is for
            // every other shape column. A parameter list that changed is a law that changed.
            parameterTypeNames: other.parameterTypeNames,
            // From `other`, and this one is load-bearing: the fingerprint's entire job is to
            // record what the body looked like at the LAST scan. Keeping `self`'s would pin
            // the index to a body that no longer exists and re-validate evidence the edit
            // should have invalidated — the defect this field closes, reintroduced one layer
            // down.
            subjectFingerprint: other.subjectFingerprint,
            // From `other`, unless it couldn't tell: the function may have moved.
            target: other.target ?? target,
            qualifiedTypeName: other.qualifiedTypeName,
            structuralBlocker: other.structuralBlocker
        )
    }
}
