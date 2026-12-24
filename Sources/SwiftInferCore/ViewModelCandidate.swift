/// Whether a view model is constructible with no arguments — the verify
/// gate. `.requiresArguments` carries the stored-field names that lack a
/// default (usually injected dependencies), for a clear skip disclosure.
public enum ViewModelConstructibility: Sendable, Equatable {
    case zeroArgument
    case requiresArguments([String])
}

/// One initializer parameter — its external label (`nil` for `_`) and
/// type text. Used by dependency-faking construction to call the init.
public struct ViewModelInitParameter: Sendable, Equatable, Codable {
    public let label: String?
    public let typeText: String

    public init(label: String?, typeText: String) {
        self.label = label
        self.typeText = typeText
    }
}

/// A stored property filtered out of a view model's State, tagged with
/// why. Kept on the candidate for explainability (the recognizer never
/// silently drops a field).
public struct ViewModelExcludedField: Sendable, Equatable, Codable {
    public let name: String
    public let typeText: String
    public let reason: ViewModelFieldExclusion

    public init(name: String, typeText: String, reason: ViewModelFieldExclusion) {
        self.name = name
        self.typeText = typeText
        self.reason = reason
    }
}

/// PROTOTYPE — one candidate interaction invariant statically surfaced
/// over a `ViewModelCandidate` (its action alphabet + State surface),
/// before any measured verification. The five families
/// (`InteractionInvariantFamily`) are the same ones the reducer pipeline
/// runs; this is the MVVM-shaped *discovery* of them. Always `.possible`
/// — unverified; execution (a future witness strategy that constructs the
/// view model) decides.
public struct ViewModelInteractionCandidate: Sendable, Equatable {
    /// Which interaction family this candidate belongs to.
    public let family: InteractionInvariantFamily
    /// The view model type the candidate was surfaced on.
    public let typeName: String
    /// The actions and/or State fields the invariant ranges over (e.g.
    /// `["selectAll()"]` for idempotence, `["selectedViolationId"]` for
    /// referential integrity).
    public let subjects: [String]
    /// One-line human rationale — why this shape suggests the invariant.
    public let rationale: String

    public init(
        family: InteractionInvariantFamily,
        typeName: String,
        subjects: [String],
        rationale: String
    ) {
        self.family = family
        self.typeName = typeName
        self.subjects = subjects
        self.rationale = rationale
    }
}

/// Why a stored property is not part of State.
public enum ViewModelFieldExclusion: String, Sendable, Equatable, Codable {
    /// `@ObservationIgnored` — not observed; plumbing (Combine bags) or
    /// transient control flags (`isUpdatingSelection`, `isInitialized`).
    case observationIgnored = "observation-ignored"
    /// Injected dependency — an existential (`any Foo`) / `*Protocol`-typed
    /// service, or an `AnyCancellable` Combine bag.
    case dependency
}

/// How a view model's observability was recognised.
public enum ViewModelObservability: String, Sendable, Equatable, Codable {
    /// The Observation framework `@Observable` macro.
    case observableMacro = "observable-macro"
    /// Combine-era `: ObservableObject` conformance.
    case observableObject = "observable-object"
}

/// One stored property of a view model — the State surface.
public struct ViewModelStateField: Sendable, Equatable, Codable {
    public let name: String
    public let typeText: String
    /// `let` constants are state-but-immutable; `var`s are the mutable
    /// surface the action alphabet writes to.
    public let isMutable: Bool
    /// `private` or `fileprivate` to read. A verifier in another module can't
    /// name such a field; `private(set)` stays readable and is `false` here.
    public let isPrivate: Bool
    /// The initializer's text when the field has no type annotation
    /// (`var tracks = [Track]()`), where `typeText` is only `"?"`.
    public let unannotatedInitializer: String?

    public init(
        name: String,
        typeText: String,
        isMutable: Bool,
        isPrivate: Bool = false,
        unannotatedInitializer: String? = nil
    ) {
        self.name = name
        self.typeText = typeText
        self.isMutable = isMutable
        self.isPrivate = isPrivate
        self.unannotatedInitializer = unannotatedInitializer
    }
}

/// One parameter of a lifted action method — its external argument label
/// (`nil` for an unlabelled `_ x:` param) and its type text. The full
/// per-parameter list an enum-case synthesizer needs: a faithful multi-arg
/// case (`case update(id: Item.ID, name: String)`) and the matching
/// dispatch call (`model.update(id: a0, name: a1)`) both require *every*
/// label, not just the first.
public struct ViewModelActionParameter: Sendable, Equatable, Codable {
    public let label: String?
    public let typeText: String

    public init(label: String?, typeText: String) {
        self.label = label
        self.typeText = typeText
    }
}

/// One action in a view model's action alphabet — a state-mutating
/// method. `parameterTypes` is the payload a generator would have to
/// produce (empty = a nullary action like `selectAll()` / `deselectAll()`).
public struct ViewModelAction: Sendable, Equatable, Codable {
    public let name: String
    public let parameterTypes: [String]
    /// External label of the first parameter (`nil` for an unlabelled
    /// `_ x:` param or a nullary action) — needed to emit the call at
    /// verify time (`probe.select(id: arg)` vs `probe.setColor(arg)`).
    public let firstParameterLabel: String?
    /// The full parameter list (label + type per position). Superset of
    /// `parameterTypes` + `firstParameterLabel`; the source of truth the
    /// synthetic-Action-enum emitter builds cases and dispatch calls from.
    /// Defaults to `[]` for back-compat with callers built before the
    /// enum-materialization work (they read the two legacy fields).
    public let parameters: [ViewModelActionParameter]
    public let isAsync: Bool
    public let isThrows: Bool
    /// `true` when the body directly assigns a stored field or calls a
    /// mutator on one; `false` when the method qualifies only because it
    /// calls another action (transitive). Surfaced so a human can see
    /// which actions are leaf mutators.
    public let mutatesStateDirectly: Bool
    /// `true` when the method carries the clock-determinism claim
    /// (`/// @lint.determinism clock_deterministic` / `@ClockDeterministic`)
    /// — the conjunction gate under which an `async` action is admitted to
    /// the synthetic action surface (collections/async workplan Phase 4:
    /// un-annotated async would make seeded sequence replays
    /// nondeterministic). Defaults to `false`; decoded with a default so
    /// records persisted before this field existed keep loading.
    public let isClockDeterministic: Bool
    /// What stops a verifier from driving the action, beyond its signature.
    /// Decoded as empty from records written before the field existed.
    public let obstacles: Set<ViewModelActionObstacle>

    public init(
        name: String,
        parameterTypes: [String],
        isAsync: Bool,
        isThrows: Bool,
        mutatesStateDirectly: Bool,
        firstParameterLabel: String? = nil,
        parameters: [ViewModelActionParameter] = [],
        isClockDeterministic: Bool = false,
        obstacles: Set<ViewModelActionObstacle> = []
    ) {
        self.name = name
        self.parameterTypes = parameterTypes
        self.firstParameterLabel = firstParameterLabel
        self.parameters = parameters
        self.isAsync = isAsync
        self.isThrows = isThrows
        self.mutatesStateDirectly = mutatesStateDirectly
        self.isClockDeterministic = isClockDeterministic
        self.obstacles = obstacles
    }

    /// Custom decode solely for `isClockDeterministic` and `obstacles`
    /// back-compat: the synthesized decoder would reject persisted records
    /// missing the new keys. Every pre-existing field decodes exactly as the synthesized
    /// form did; encoding stays synthesized.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.name = try container.decode(String.self, forKey: .name)
        self.parameterTypes = try container.decode([String].self, forKey: .parameterTypes)
        self.firstParameterLabel = try container.decodeIfPresent(
            String.self, forKey: .firstParameterLabel
        )
        self.parameters = try container.decode(
            [ViewModelActionParameter].self, forKey: .parameters
        )
        self.isAsync = try container.decode(Bool.self, forKey: .isAsync)
        self.isThrows = try container.decode(Bool.self, forKey: .isThrows)
        self.mutatesStateDirectly = try container.decode(Bool.self, forKey: .mutatesStateDirectly)
        self.isClockDeterministic = try container.decodeIfPresent(
            Bool.self, forKey: .isClockDeterministic
        ) ?? false
        self.obstacles = try container.decodeIfPresent(
            Set<ViewModelActionObstacle>.self, forKey: .obstacles
        ) ?? []
    }

    /// Rendered `name(Type, Type)` / `name()` action signature for output.
    public var signature: String {
        "\(name)(\(parameterTypes.joined(separator: ", ")))"
    }
}

/// PROTOTYPE (SwiftUI MVVM carrier) — one detected `@Observable` /
/// `ObservableObject` view model, modelled as a reducer-in-disguise:
///
///   | Reducer            | ViewModel                                  |
///   |--------------------|--------------------------------------------|
///   | `State`            | the stored properties (`stateFields`)      |
///   | `Action` alphabet  | the state-mutating methods (`actions`)     |
///   | `reduce(into:_:)`  | each method body mutating `self`           |
///
/// This is the discovery shape the v2.0 interaction-invariant families
/// (idempotence / cardinality / biconditional / referential-integrity /
/// conservation) need to fire on MVVM code — `ReducerDiscoverer` only
/// recognises reducer *signatures* (TCA / Elm / ReSwift / Mobius /
/// Workflow), so an `@Observable` class with `func selectAll()` etc.
/// currently yields zero candidates. The candidate captures enough to
/// (a) render the action alphabet for a human, and (b) feed a future
/// witness strategy that constructs the view model and drives its
/// methods as the action sequence.
public struct ViewModelCandidate: Sendable, Equatable {

    /// `<path>:<line>` of the type declaration — same click-target UX as
    /// `ReducerCandidate.location`.
    public let location: SourceLocation

    /// The view model type name (`"ViolationInspectorViewModel"`).
    public let typeName: String

    /// How observability was detected — `@Observable` macro vs
    /// `: ObservableObject` conformance.
    public let observability: ViewModelObservability

    /// The stored instance properties that form the observable State —
    /// the surface the interaction invariants reason about. Excludes
    /// `static` props, computed props, `@ObservationIgnored` plumbing, and
    /// injected dependencies (see `excludedFields`).
    public let stateFields: [ViewModelStateField]

    /// Stored properties deliberately excluded from State, with the reason
    /// — `@ObservationIgnored` plumbing / transient control flags, or
    /// injected dependencies (existential / `*Protocol`-typed services,
    /// `AnyCancellable` bags). Surfaced for transparency so a human can
    /// see what was filtered and why.
    public let excludedFields: [ViewModelExcludedField]

    /// The action alphabet — instance methods that mutate State, either
    /// directly (assign a State field / call a mutator on one) or
    /// transitively (call another action). Sorted by name for stable
    /// output.
    public let actions: [ViewModelAction]

    /// Whether the view model can be constructed with `Type()` — the
    /// prerequisite for *verifying* an invariant (the verifier must build
    /// an instance to drive its actions). `.requiresArguments` when a
    /// stored property has no default / no-arg initializer (typically an
    /// injected dependency), which gates verify the way the refint
    /// `Identifiable` gate skips non-verifiable refint candidates.
    public let constructibility: ViewModelConstructibility

    /// The first declared initializer's parameters (label + type), or `[]`
    /// when the view model has only the synthesized `init()`. Drives
    /// dependency-faking construction — the verifier calls the init,
    /// passing a synthesized no-op fake for each protocol dependency.
    public let initParameters: [ViewModelInitParameter]

    public init(
        location: SourceLocation,
        typeName: String,
        observability: ViewModelObservability,
        stateFields: [ViewModelStateField],
        actions: [ViewModelAction],
        excludedFields: [ViewModelExcludedField] = [],
        constructibility: ViewModelConstructibility = .zeroArgument,
        initParameters: [ViewModelInitParameter] = []
    ) {
        self.location = location
        self.typeName = typeName
        self.observability = observability
        self.stateFields = stateFields
        self.excludedFields = excludedFields
        self.actions = actions
        self.constructibility = constructibility
        self.initParameters = initParameters
    }

    /// `true` when `Type()` constructs the view model — verify-ready.
    public var isZeroArgConstructible: Bool {
        constructibility == .zeroArgument
    }
}
