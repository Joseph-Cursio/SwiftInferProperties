/// Why a verifier in another module can't drive an action, apart from the
/// `async`, `throws` and payload reasons its signature already shows.
///
/// Such an action is still discovered: a verdict has to name what it left out.
public enum ViewModelActionObstacle: String, Sendable, Equatable, Codable {
    /// It changes state in a `Task`, or on a dispatch queue, that it doesn't
    /// wait for. A verifier that checks the state as soon as the call returns
    /// races that work, and its verdict changes from run to run.
    case startsTask = "starts a Task"
    /// It isn't `public` or `open`, so a plain `import` can't reach it.
    case notPublic = "not public"
    /// Synchronous and `@MainActor` by its own attribute, which the verifier's
    /// nonisolated dispatcher can't call.
    case mainActor = "@MainActor"
    /// The same, on another global actor.
    case globalActor = "on a global actor"
    /// `@available(*, unavailable)`, on it or on what encloses it.
    case unavailable = "unavailable"
    /// Inside an `#if` branch that the verifier's macOS build leaves out, such as `#if os(iOS)`.
    case notCompiled = "not compiled in this build"
}
