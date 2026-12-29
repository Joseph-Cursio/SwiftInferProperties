import Foundation
import SwiftInferCore

public extension TestLifter {

    /// Result of a `TestLifter.discover(in:)` run. Carries lifted
    /// suggestions for every TestLifter pattern surfaced from the
    /// detector pipeline — round-trip (M1), idempotence + commutativity
    /// (M2). M5+ patterns (ordering / count-change / reduce-equivalence)
    /// extend the same `liftedSuggestions` array without changing the
    /// `Artifacts` shape. M7 adds `counterSignals` for the negative-form
    /// asymmetric-assertion mirror pass.
    struct Artifacts: Sendable, Equatable {

        public let liftedSuggestions: [LiftedSuggestion]

        /// M7 — counter-signals collected by the
        /// `AsymmetricAssertionDetector` pass. Each detection is a
        /// negative-form mirror of one of the six positive `LiftedSuggestion`
        /// patterns; the discover pipeline applies the matching
        /// `-25 .asymmetricAssertion` Signal to TE-side suggestions
        /// and filters the lifted-side suggestions whose key matches.
        public let counterSignals: [LiftedCounterSignal]

        /// M4.2 — per-origin setup-region annotation maps for the
        /// `LiftedSuggestionRecovery` annotation tier. One entry per
        /// `LiftedOrigin` with at least one detection; entries are
        /// computed once per slice and reused across all detectors that
        /// fired on that slice. Empty for projects with no annotated /
        /// bare-constructor bindings — the recovery pass treats it as
        /// purely additive (FunctionSummary tier still runs first).
        public let setupAnnotationsByOrigin: [LiftedOrigin: [String: String]]

        /// The same for bindings to a literal: see `SetupRegionTypeAnnotationScanner.literalTypes(in:)`.
        public let literalTypesByOrigin: [LiftedOrigin: [String: String]]

        /// M4.3 — corpus-wide construction record built once per
        /// `discover(in:)` run by `SetupRegionConstructionScanner.
        /// record(over: testMethods)`. The CLI pipeline's mock-inferred
        /// fallback queries this for `MockGeneratorSynthesizer.synthesize(
        /// typeName:record:)` lookups when a lifted-promoted Suggestion
        /// exits `GeneratorSelection.apply` with `.notYetComputed` source.
        /// Empty when the test corpus has no `T(...)` constructor sites.
        public let constructionRecord: ConstructionRecord

        /// M10.3 — corpus-wide call-site map built once per
        /// `discover(in:)` run by `DomainCorpusScanner.artifacts(in:)`
        /// over each slice + `mergeCallSites(...)` to flatten. Keyed by
        /// the consumer function's trailing-identifier name; each
        /// site's `argument` classification has already been resolved
        /// against its originating slice's setup bindings (so corpus
        /// merge is safe — identifiers that don't resolve in their own
        /// slice degrade to `.other` and become outliers). The CLI
        /// pipeline's `applyDomainInference(...)` queries this map per
        /// round-trip suggestion to populate `MockGenerator.domainHint`.
        /// Empty when the test corpus has no relevant call sites.
        public let domainCallSitesByConsumer: [String: [DomainCallSite]]

        /// M11.2 — corpus-wide partition candidates built once per
        /// `discover(in:)` run by `EquivalenceClassMarkerExtractor.extract(
        /// methods:slices:markerTable:)` over the parsed test target.
        /// Each candidate is one `(predicateName, markerPair)` partition;
        /// the CLI pipeline's `applyEquivalenceClassEmission(...)` runs
        /// the M11.1 `PredicateEquivalenceClassDetector` against each
        /// (with `summariesByName` for the predicate-shape veto) and
        /// emits one `LiftedSuggestion` per surviving partition into the
        /// promotion stream. Empty when the test corpus has no methods
        /// carrying a curated marker.
        public let equivalenceClassCandidates: [PartitionCandidate]

        public init(
            liftedSuggestions: [LiftedSuggestion],
            setupAnnotationsByOrigin: [LiftedOrigin: [String: String]] = [:],
            literalTypesByOrigin: [LiftedOrigin: [String: String]] = [:],
            constructionRecord: ConstructionRecord = ConstructionRecord(entries: []),
            counterSignals: [LiftedCounterSignal] = [],
            domainCallSitesByConsumer: [String: [DomainCallSite]] = [:],
            equivalenceClassCandidates: [PartitionCandidate] = []
        ) {
            self.liftedSuggestions = liftedSuggestions
            self.setupAnnotationsByOrigin = setupAnnotationsByOrigin
            self.literalTypesByOrigin = literalTypesByOrigin
            self.constructionRecord = constructionRecord
            self.counterSignals = counterSignals
            self.domainCallSitesByConsumer = domainCallSitesByConsumer
            self.equivalenceClassCandidates = equivalenceClassCandidates
        }

        public static let empty = Self(
            liftedSuggestions: [],
            setupAnnotationsByOrigin: [:],
            constructionRecord: ConstructionRecord(entries: []),
            counterSignals: [],
            domainCallSitesByConsumer: [:],
            equivalenceClassCandidates: []
        )

        /// The cross-validation keys to feed into
        /// `TemplateRegistry.discover(crossValidationFromTestLifter:)`.
        /// Sorted-array → set conversion is collision-free because
        /// `LiftedSuggestion.crossValidationKey` is `Hashable`.
        public var crossValidationKeys: Set<CrossValidationKey> {
            Set(liftedSuggestions.map(\.crossValidationKey))
        }

        /// Which test each cross-validation key came from, so the `+20` signal can name
        /// its corroborator instead of saying only "Cross-validated by TestLifter".
        ///
        /// **Advisory, and deliberately separate from `crossValidationKeys`.** The key set
        /// stays authoritative for *whether* the signal fires; this map only affects how it
        /// **renders**. A missing entry degrades to the unqualified text, so the two
        /// collections disagreeing can never produce a wrong score — only a less specific
        /// sentence.
        ///
        /// It exists because the `+20` was designed to mean *this codebase independently
        /// states this law*, and once TestLifter could read property tests it could equally
        /// mean *this codebase took our advice*: the four `merge(_:)` commutativity rows are
        /// corroborated by a suite whose own header says `discover` proposed them
        /// (`docs/measurements/roadtest-self-dogfood-2026-08-08.md` §7.6). Those are different
        /// claims and they rendered identically. Naming the source lets a reader judge
        /// independence instead of inferring it.
        ///
        /// Ties are broken by `(file, line)` so a key corroborated in several places always
        /// names the same one — the byte-identical-reproducibility guarantee (PRD §16 #6).
        public var crossValidationOrigins: [CrossValidationKey: LiftedOrigin] {
            var result: [CrossValidationKey: LiftedOrigin] = [:]
            for lifted in liftedSuggestions {
                guard let origin = lifted.origin, origin.sourceLocation.isResolvable else {
                    continue
                }
                guard let existing = result[lifted.crossValidationKey] else {
                    result[lifted.crossValidationKey] = origin
                    continue
                }
                if isEarlier(origin, than: existing) {
                    result[lifted.crossValidationKey] = origin
                }
            }
            return result
        }

        private func isEarlier(_ lhs: LiftedOrigin, than rhs: LiftedOrigin) -> Bool {
            if lhs.sourceLocation.file != rhs.sourceLocation.file {
                return lhs.sourceLocation.file < rhs.sourceLocation.file
            }
            return lhs.sourceLocation.line < rhs.sourceLocation.line
        }

        /// M7 — counter-signal keys to feed into
        /// `TemplateRegistry.discover(counterSignalsFromTestLifter:)`.
        /// Same shape as `crossValidationKeys`; the discover pipeline
        /// uses these to (a) apply `-25 .asymmetricAssertion` to
        /// matching TE-side suggestions and (b) filter matching
        /// lifted-side suggestions out of the visible stream.
        public var counterSignalKeys: Set<CrossValidationKey> {
            Set(counterSignals.map(\.crossValidationKey))
        }
    }

    /// Walk `directory` recursively, parse every `.swift` file as a
    /// potential test source, slice each test method body, run all
    /// TestLifter detectors against the slice, and collect the
    /// surviving `LiftedSuggestion` records.
    ///
    /// **No directory filtering at this layer** — TestSuiteParser only
    /// emits summaries for files containing recognized test methods
    /// (XCTestCase subclasses or `@Test func`), so production source
    /// files naturally produce no summaries and contribute nothing to
    /// the artifacts. M1.5 calls this with the same `discover` target
    /// directory the TemplateEngine uses; the M1 plan's open
    /// decision #1 default `(a)` resolves the layering.
    static func discover(
        in directory: URL,
        markerTable: MarkerTable = MarkerTable(
            pairs: MarkerTable.curatedPairs,
            sets: MarkerTable.curatedSets
        )
    ) throws -> Artifacts {
        try discover(in: [directory], markerTable: markerTable)
    }

    /// Lift from several scan roots as one corpus.
    ///
    /// The plural form exists for **target scoping** — `discover --target X` lifts
    /// only from the test targets that could be exercising `X`, which is a set of
    /// sibling directories rather than one subtree. See `TestTargetScope`.
    ///
    /// Passing `[]` is meaningful and returns empty artifacts: a production target
    /// that no test target reaches lifts nothing. That is the case the scoping fix
    /// exists to produce — before it, such a target inherited every lifted law in
    /// the package (measured at 4 of 4 rows on two targets of this repo).
    ///
    /// - Parameter sourceDirectories: Where the code under test is. Only the names of its classes are
    ///   read, to tell whether a method can change what a test holds in a `let` (`ReferenceTypes`).
    static func discover(
        in directories: [URL],
        sourceDirectories: [URL] = [],
        markerTable: MarkerTable = MarkerTable(
            pairs: MarkerTable.curatedPairs,
            sets: MarkerTable.curatedSets
        )
    ) throws -> Artifacts {
        let summaries = try TestSuiteParser.scanTests(directories: directories)
        let context = TestContext(directories: sourceDirectories + directories)
        var lifted: [LiftedSuggestion] = []
        var counterSignals: [LiftedCounterSignal] = []
        var annotationsByOrigin: [LiftedOrigin: [String: String]] = [:]
        var literalTypesByOrigin: [LiftedOrigin: [String: String]] = [:]
        var sliceArtifactsList: [DomainCorpusScanner.SliceArtifacts] = []
        // M11.2 — streaming aggregator avoids retaining all `[SlicedTestBody]`
        // for the discover run (each slice carries SwiftSyntax tree refs).
        // Per §13 row 4 memory ceiling: M11.0's eager (methods, slices)
        // extractor regressed by ~65MB on the 500-file corpus.
        // M13.3 — `markerTable` carries both M11/M13.1 two-class pairs
        // and M13.2 N-class sets. Default is `MarkerTable.curatedPairs`
        // + empty sets; the CLI's `Discover+Pipeline` constructs an
        // effective table by appending vocabulary-supplied entries.
        var equivalenceClassAggregator = PartitionAggregator()
        for summary in summaries {
            let slice = Slicer.slice(summary.body, in: context)
            equivalenceClassAggregator.observe(
                method: summary, slice: slice, markerTable: markerTable.pairs
            )
            equivalenceClassAggregator.observeNClass(
                method: summary, slice: slice, markerSets: markerTable.sets
            )
            sliceArtifactsList.append(DomainCorpusScanner.artifacts(in: slice))
            let origin = LiftedOrigin(
                testMethodName: summary.methodName,
                sourceLocation: summary.location
            )
            // M4.2 — per-test-method annotation map for the
            // `LiftedSuggestionRecovery` annotation tier. Populated
            // unconditionally (cheap walk, linear in slice size); the
            // recovery pass only consults it when the FunctionSummary
            // tier misses, so empty maps are fine.
            let annotations = SetupRegionTypeAnnotationScanner.annotations(in: slice)
            if !annotations.isEmpty {
                annotationsByOrigin[origin] = annotations
            }
            literalTypesByOrigin[origin] = SetupRegionTypeAnnotationScanner.literalTypes(in: slice)
            let detections = detections(in: slice, origin: origin)
            lifted += detections.lifted
            counterSignals += detections.counterSignals
        }
        // M4.3 — build the corpus-wide construction record once per
        // discover run; the CLI pipeline's mock-inferred fallback
        // queries it after `GeneratorSelection.apply` to fire mock
        // synthesis on lifted-promoted Suggestions whose type isn't
        // memberwise-derivable from `corpus.typeDecls`.
        let constructionRecord = SetupRegionConstructionScanner.record(over: summaries)
        let domainCallSitesByConsumer = DomainCorpusScanner.mergeCallSites(sliceArtifactsList)
        // M11.2 — finalize the partition candidates collected
        // streaming-style by `equivalenceClassAggregator.observe` above.
        let equivalenceClassCandidates = equivalenceClassAggregator.finalize()
        return Artifacts(
            liftedSuggestions: lifted,
            setupAnnotationsByOrigin: annotationsByOrigin,
            literalTypesByOrigin: literalTypesByOrigin,
            constructionRecord: constructionRecord,
            counterSignals: counterSignals,
            domainCallSitesByConsumer: domainCallSitesByConsumer,
            equivalenceClassCandidates: equivalenceClassCandidates
        )
    }
}
