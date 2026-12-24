import Foundation
import SwiftParser
import SwiftSyntax

// MARK: - Per-type accumulator

/// Mutable per-type info gathered across the class declaration + all its
/// extensions. `observability` / `declLocation` are set only from the
/// class decl; methods + stored fields merge from every source.
struct RawTypeInfo {
    var observability: ViewModelObservability?
    var declLocation: SourceLocation?
    var rawFields: [RawStoredField] = []
    var methods: [RawMethod] = []
    var setters: [RawSetter] = []
    /// Parameters of each declared initializer — drives the zero-arg
    /// constructibility gate (a parameterized init suppresses the
    /// synthesized `init()`) and dependency-faking construction.
    var declaredInits: [[ViewModelInitParameter]] = []
    /// `<file>:<line>` of the type's `class` declaration, set for *every*
    /// class (not gated on observability). Non-`nil` iff the type is a class —
    /// the recognition signal `ConventionRoleDiscoverer` uses (presenters /
    /// interactors are reference types).
    var classLocation: SourceLocation?
    /// Inherited-type names from the class declaration + any extensions —
    /// the conformance signal for convention recognition (VIPER
    /// `FooInteractor: FooInteractorInput`). Not used by MVVM assembly.
    var inheritedTypeNames: [String] = []

    mutating func merge(_ other: Self) {
        observability = observability ?? other.observability
        declLocation = declLocation ?? other.declLocation
        classLocation = classLocation ?? other.classLocation
        rawFields.append(contentsOf: other.rawFields)
        methods.append(contentsOf: other.methods)
        setters.append(contentsOf: other.setters)
        declaredInits.append(contentsOf: other.declaredInits)
        inheritedTypeNames.append(contentsOf: other.inheritedTypeNames)
    }
}

/// A stored property gathered during the scan, before State-vs-dependency
/// classification (`ViewModelDiscoverer.classifyExclusion`).
struct RawStoredField: Equatable {
    let name: String
    let typeText: String
    let isMutable: Bool
    let isObservationIgnored: Bool
    /// `true` when the binding has an initializer (`var x = 0` / `var x: T = …`).
    let hasDefault: Bool
    /// See `ViewModelStateField.isPrivate`.
    var isPrivate: Bool = false
    /// See `ViewModelStateField.unannotatedInitializer`.
    var unannotatedInitializer: String?
    var isOptional: Bool { typeText.hasSuffix("?") }
}

/// One instance method gathered during the scan, with its precomputed
/// body mutation signals. Private ones are kept to resolve their callers;
/// `ViewModelDiscoverer.resolveActions` never returns them.
struct RawMethod: Equatable {
    let name: String
    let parameterTypes: [String]
    let firstParameterLabel: String?
    /// Full label+type per parameter — the source of truth for synthetic
    /// Action-enum case + dispatch-call emission.
    let parameters: [ViewModelActionParameter]
    let isAsync: Bool
    let isThrows: Bool
    /// Clock-determinism claim on the method decl (workplan Phase 4) —
    /// carried through to `ViewModelAction` so the enum emitter's async
    /// gate can apply the conjunction. Defaults to `false` so signal-only
    /// fabrication sites stay terse.
    var isClockDeterministic: Bool = false
    /// `private` or `fileprivate`, so callable only from its own file.
    let isPrivate: Bool
    let obstacles: Set<ViewModelActionObstacle>
    let body: RawBody
}

/// What a method or accessor body does, and the file whose private helpers it can call.
struct RawBody: Equatable {
    let file: String
    let signals: ViewModelMethodSignals
    /// The part of `signals` that comes from a task the body doesn't wait for.
    let taskSignals: ViewModelMethodSignals
}

/// The code that assigning `property` runs: a computed property's setter, or
/// a stored one's observer. A method can change state through it alone.
struct RawSetter: Equatable {
    let property: String
    let body: RawBody
}

/// The members found so far to do something that whoever uses them does too.
/// Calls are matched by name, so actions and private helpers stay apart: a
/// query that shares its name with a private mutator is still a query. A
/// helper is reachable only from its own file.
private struct ReachedMembers {
    private(set) var actions: Set<String> = []
    private var helpers: [String: Set<String>] = [:]
    /// Properties whose setter or observer does it.
    private var properties: Set<String> = []

    /// Every member whose body `matches`, given the ones already found, until no more do.
    init(among methods: [RawMethod], _ setters: [RawSetter], where matches: (RawBody, Self) -> Bool) {
        var changed = true
        while changed {
            changed = false
            for setter in setters where matches(setter.body, self) {
                changed = properties.insert(setter.property).inserted || changed
            }
            for method in methods where matches(method.body, self) {
                let isNew = method.isPrivate
                    ? helpers[method.body.file, default: []].insert(method.name).inserted
                    : actions.insert(method.name).inserted
                changed = changed || isNew
            }
        }
    }

    func isReached(by signals: ViewModelMethodSignals, in file: String) -> Bool {
        signals.write(anyOf: properties)
            || !signals.calledMethodNames.isDisjoint(with: actions.union(helpers[file] ?? []))
    }
}

/// PROTOTYPE — SwiftSyntax pass that recognises SwiftUI MVVM view models
/// (`@Observable` macro or `: ObservableObject`) and emits each as a
/// `ViewModelCandidate`: its stored properties (State) + its
/// state-mutating methods (the Action alphabet). This is the MVVM
/// carrier `ReducerDiscoverer` is missing — a view model is a reducer in
/// disguise (stored props = State, each mutating method = an Action),
/// but its methods are ordinary instance methods, not a `(State, Action)
/// -> State` signature, so the signature scanner never sees them.
///
/// **Cross-file / extension-aware.** A view model's methods routinely
/// live in `extension VM { … }` blocks across several files (e.g.
/// `VM+Selection.swift`, `VM+Filtering.swift`). The directory scan
/// therefore accumulates per-type info from *all* files into one table
/// keyed by type name, then assembles candidates — so methods in
/// extensions are attributed to the `@Observable` class declared
/// elsewhere.
///
/// **Action heuristic (two-pass).** A method is an action if it mutates
/// state directly (assigns a stored field, calls a curated mutator on one, or
/// passes one inout) OR transitively (calls another action or a private helper
/// that changes state, or assigns a property whose setter or observer does). A
/// private method is never an action itself, since nothing outside its file can
/// call it. Pure queries (no mutation, e.g. computed-value helpers) are
/// excluded. This is a
/// prototype heuristic — body-level data-flow, not type-checked — and
/// stays conservative + curated like the algebraic vocabulary lists.
public enum ViewModelDiscoverer {

    /// The MVVM view models (`@Observable` or `ObservableObject`) declared in one source string.
    public static func discover(source: String, file: String) -> [ViewModelCandidate] {
        var table: [String: RawTypeInfo] = [:]
        accumulate(source: source, file: file, into: &table)
        return assemble(table)
    }

    /// The MVVM view models declared in the Swift file at `file`.
    public static func discover(file: URL) throws -> [ViewModelCandidate] {
        let source = try String(contentsOf: file, encoding: .utf8)
        return discover(source: source, file: file.path)
    }

    /// Recursively scan every `.swift` file under `directory`, merging
    /// per-type info across files (sorted-path order for determinism)
    /// before assembling candidates.
    public static func discover(directory: URL) throws -> [ViewModelCandidate] {
        let swiftFiles = SwiftSourceFiles.sorted(in: directory)
        var table: [String: RawTypeInfo] = [:]
        for fileURL in swiftFiles {
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            accumulate(source: source, file: fileURL.path, into: &table)
        }
        return assemble(table)
    }

    // MARK: - Phase 1 — accumulate

    private static func accumulate(
        source: String,
        file: String,
        into table: inout [String: RawTypeInfo]
    ) {
        let tree = Parser.parse(source: source)
        let visitor = ViewModelDiscoveryVisitor(file: file, tree: tree)
        visitor.walk(tree)
        for (typeName, partial) in visitor.collected {
            table[typeName, default: RawTypeInfo()].merge(partial)
        }
    }

    // MARK: - Phase 2 — assemble

    /// Resolve each `@Observable` / `ObservableObject` type's action
    /// alphabet and emit a `ViewModelCandidate`. Non-observable types in
    /// the table (collected because they declared methods) are dropped.
    static func assemble(_ table: [String: RawTypeInfo]) -> [ViewModelCandidate] {
        var candidates: [ViewModelCandidate] = []
        for (typeName, info) in table {
            guard let observability = info.observability,
                  let location = info.declLocation else {
                continue
            }
            var state: [ViewModelStateField] = []
            var excluded: [ViewModelExcludedField] = []
            for field in info.rawFields {
                if let reason = classifyExclusion(field) {
                    excluded.append(
                        ViewModelExcludedField(name: field.name, typeText: field.typeText, reason: reason)
                    )
                } else {
                    state.append(
                        ViewModelStateField(
                            name: field.name,
                            typeText: field.typeText,
                            isMutable: field.isMutable,
                            isPrivate: field.isPrivate,
                            unannotatedInitializer: field.unannotatedInitializer
                        )
                    )
                }
            }
            // Action detection keys on the *State* surface only — assigning
            // an injected dependency or a transient `@ObservationIgnored`
            // flag is reconfiguration / bookkeeping, not a state transition.
            let storedNames = Set(state.map(\.name))
            let actions = resolveActions(
                methods: info.methods, setters: info.setters, storedNames: storedNames
            )
            candidates.append(
                ViewModelCandidate(
                    location: location,
                    typeName: typeName,
                    observability: observability,
                    stateFields: state.sorted { $0.name < $1.name },
                    actions: actions,
                    excludedFields: excluded.sorted { $0.name < $1.name },
                    constructibility: constructibility(of: info),
                    initParameters: info.declaredInits.first ?? []
                )
            )
        }
        return candidates.sorted(by: SourceLocatedCandidateOrdering.byLocationThenTypeName)
    }

    /// Classify a stored field as a non-State exclusion, or `nil` if it is
    /// genuine observable State. `@ObservationIgnored` → plumbing /
    /// control flag; an existential (`any Foo`) / `*Protocol`-typed /
    /// `AnyCancellable` field → an injected dependency.
    static func classifyExclusion(_ field: RawStoredField) -> ViewModelFieldExclusion? {
        if field.isObservationIgnored { return .observationIgnored }
        if isDependencyType(field.typeText) { return .dependency }
        // A stored field that doesn't self-initialize (no default, not an
        // Optional `var`) must be supplied at construction — structurally an
        // injected dependency, not observable State (and often non-Equatable,
        // so it must stay out of the verifier's field comparison).
        if !(field.hasDefault || (field.isOptional && field.isMutable)) {
            return .dependency
        }
        return nil
    }

    /// `Type()` constructs the view model iff every stored property is
    /// self-initializing (has a default, or is an Optional `var` →
    /// auto-nil) AND a no-arg initializer is reachable (no custom init, or
    /// an explicit zero-arg one). A field that needs an init value — an
    /// injected dependency `let storage: Foo` — makes it `.requiresArguments`.
    static func constructibility(of info: RawTypeInfo) -> ViewModelConstructibility {
        let needsValue = info.rawFields
            .filter { !($0.hasDefault || ($0.isOptional && $0.isMutable)) }
            .map(\.name)
        if !needsValue.isEmpty {
            return .requiresArguments(needsValue.sorted())
        }
        // A custom parameterized init suppresses the synthesized `init()`.
        let initParamCounts = info.declaredInits.map(\.count)
        if !initParamCounts.isEmpty, !initParamCounts.contains(0) {
            return .requiresArguments(["<no zero-argument initializer>"])
        }
        return .zeroArgument
    }

    private static func isDependencyType(_ typeText: String) -> Bool {
        if typeText.contains("any ") { return true }          // existential service
        if typeText.contains("AnyCancellable") { return true } // Combine bag
        let base = typeText.trimmingCharacters(in: CharacterSet(charactersIn: "?! "))
        return base.hasSuffix("Protocol")
    }

    /// Two-pass action resolution: seed with direct mutators, then add
    /// methods that transitively drive one until the set is stable. A private
    /// mutator makes its callers actions without being one. Were it ignored, a
    /// method that changes state only through it would be neither driven by a
    /// verifier nor named as left out, and an invariant it breaks could pass.
    /// Internal (not `private`) so `ConventionRoleDiscoverer` reuses the same
    /// action alphabet resolution for VIPER/MVP roles.
    static func resolveActions(
        methods: [RawMethod],
        setters: [RawSetter],
        storedNames: Set<String>
    ) -> [ViewModelAction] {
        func writesState(_ signals: ViewModelMethodSignals) -> Bool { signals.write(anyOf: storedNames) }
        let mutators = ReachedMembers(among: methods, setters) { body, found in
            writesState(body.signals) || found.isReached(by: body.signals, in: body.file)
        }
        func startsTask(_ body: RawBody, _ found: ReachedMembers) -> Bool {
            writesState(body.taskSignals) || mutators.isReached(by: body.taskSignals, in: body.file)
                || found.isReached(by: body.signals, in: body.file)
        }
        let taskStarters = ReachedMembers(among: methods, setters, where: startsTask)
        // `#if os(iOS) … #else …` around two versions of one method is one action, and nothing is left out.
        func hasCompiledTwin(_ method: RawMethod) -> Bool {
            method.obstacles.contains(.notCompiled) && methods.contains {
                $0.name == method.name && $0.parameters == method.parameters && !$0.obstacles.contains(.notCompiled)
            }
        }
        return methods
            .filter { !$0.isPrivate && mutators.actions.contains($0.name) && !hasCompiledTwin($0) }
            .map { method in
                // An `async` action isn't driven without a claim that its timing is settled.
                let isRacy = !method.isAsync && startsTask(method.body, taskStarters)
                return ViewModelAction(
                    name: method.name,
                    parameterTypes: method.parameterTypes,
                    isAsync: method.isAsync,
                    isThrows: method.isThrows,
                    mutatesStateDirectly: writesState(method.body.signals),
                    firstParameterLabel: method.firstParameterLabel,
                    parameters: method.parameters,
                    isClockDeterministic: method.isClockDeterministic,
                    obstacles: isRacy ? method.obstacles.union([.startsTask]) : method.obstacles
                )
            }
            .sorted { $0.name < $1.name }
    }
}
