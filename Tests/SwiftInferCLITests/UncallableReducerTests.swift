import Foundation
@testable import SwiftInferCLI
@testable import SwiftInferCore
import Testing

/// A reducer the generated program can't call gets a reason, not another function's verdict.
struct UncallableReducerTests {

    /// Whether the first reducer of `source` is declined.
    private static func isDeclined(_ source: String, isImported: Bool = true) throws -> Bool {
        let candidate = try #require(ReducerDiscoverer.discover(source: source, file: "F.swift").first)
        let decline = VerifyInteractionPipeline.uncallableReducer(candidate, isImported: isImported)
        #expect(decline == nil || decline?.outcome == .architecturalCoveragePending)
        return decline != nil
    }

    private static func source(_ declaration: String, rest: String = "") -> String {
        let isOpen = declaration.filter { $0 == "{" }.count - declaration.filter { $0 == "}" }.count
        return "\(declaration) reduce(_ s: AppState, _ a: AppAction\(rest)) -> AppState { s }"
            + String(repeating: " }", count: isOpen)
    }

    /// The program imports the module without `@testable`, and writes `App.reduce(…)`.
    @Test(arguments: [
        ("public enum App { public static func", true), ("open class App { open class func", true),
        ("public extension App { static func", true), ("extension App { public static func", true),
        ("public func", true), ("public enum `App` { public static func", true),
        ("public enum App {}; extension App { public static func", true),
        ("public enum App { static func", false), ("enum App { public static func", false),
        ("extension App { static func", false), ("public extension App { internal static func", false),
        ("enum App {}; extension App { public static func", false), ("func", false),
        ("@_spi(Testing) public func", false), ("@_spi(Testing) public extension App { static func", false),
    ])
    func onlyAPublicReducerIsReached(declaration: String, isReachable: Bool) throws {
        for rest in ["", ", log: Bool = false"] where !(declaration.contains("@_spi") && !rest.isEmpty) {
            let source = Self.source(declaration, rest: rest)
            #expect(try Self.isDeclined(source) == !isReachable, "\(source)")
            // TCA and Mobius sources are compiled into the program, where `internal` is visible.
            #expect(try !Self.isDeclined(source, isImported: false), "\(source)")
        }
    }

    /// Every type around it has to be public, and an extension's access is its members' default.
    @Test(arguments: [
        ("public enum Shop { public enum App { public static func", true),
        ("public extension Shop { enum App { public static func", true),
        ("enum Shop { public enum App { public static func", false),
        ("public enum Shop { enum App { public static func", false),
        ("enum Shop { public enum App {} }; extension Shop.App { public static func", false),
    ])
    func aNestedReducerIsReachedThroughPublicTypes(declaration: String, isReachable: Bool) throws {
        #expect(try Self.isDeclined(Self.source(declaration)) == !isReachable)
    }

    @Test
    func anInstanceMethodIsNeverCalled() throws {
        let source = Self.source("public struct App { public func")
        #expect(try Self.isDeclined(source))
        #expect(try Self.isDeclined(source, isImported: false))
    }

    /// Swift runs the other function when it can't, or would rather not, run this one.
    @Test(arguments: [
        "public enum App { @available(*, unavailable) public static func",
        "public enum App { @_disfavoredOverload public static func",
        "public enum App<Model> { public static func",
    ])
    func aReducerThatMayBePassedOverNeedsToBeTheOnlyOne(declaration: String) throws {
        let only = Self.source(declaration)
        #expect(try !Self.isDeclined(only))
        let other = "public extension App { static func reduce<S>(_ s: S, _ a: AppAction) -> S { s } }"
        #expect(try Self.isDeclined("\(only)\n\(other)"))
        // Nothing hides this one.
        #expect(try !Self.isDeclined("\(Self.source("public enum App { public static func"))\n\(other)"))
    }

    /// Only a declaration the call could reach counts, and `Booth`'s can't be reached through `App`.
    @Test(arguments: [
        ("public enum Booth {}; public extension Booth { OTHER }", false),
        ("public enum Booth { OTHER }", false), ("OTHER", false),
        ("public enum Booth { public typealias App = AppState }", false),
        ("public extension App { OTHER }", true), ("public extension Equatable { OTHER }", true),
        ("public typealias Booth = App; public extension Booth { OTHER }", true),
    ])
    func onlyAReachableNamesakeCounts(rest: String, isDeclined: Bool) throws {
        let hidden = Self.source("@available(macOS 13, *) public enum App { public static func")
        let other = "public static func reduce(_ s: Int, _ a: String) -> Bool { true }"
        let source = "\(hidden)\n\(rest.replacingOccurrences(of: "OTHER", with: other))"
        #expect(try Self.isDeclined(source) == isDeclined, "\(source)")
    }

    /// Such a type has its parents' members, and those of any protocol.
    @Test(arguments: [
        ("public enum App: Booth", "public extension Booth { OTHER }", true),
        ("public final class App: Booth", "open class Booth { OTHER }", true),
        ("public final class App: Booth", "open class Booth {}; public extension Booth { OTHER }", true),
        ("public enum App: Stall", "public struct Booth {}; public extension Booth { OTHER }", false),
    ])
    func anInheritedNamesakeCounts(declaration: String, rest: String, isDeclined: Bool) throws {
        let hidden = Self.source("@available(macOS 13, *) \(declaration) { public static func")
        let other = "static func reduce(_ s: Int, _ a: String) -> Bool { true }"
        let source = "\(hidden)\n\(rest.replacingOccurrences(of: "OTHER", with: other))"
        #expect(try Self.isDeclined(source) == isDeclined, "\(source)")
    }

    /// Swift runs a closure of the name rather than the function, unless the call has labels.
    @Test
    func aClosureOfTheNameTakesTheCall() throws {
        let closure = "static let reduce: (AppState, AppAction) -> AppState = { state, _ in state }"
        let reducer = Self.source("public static func")
        #expect(try Self.isDeclined("public enum App { \(reducer); public \(closure) }"))
        #expect(try Self.isDeclined("\(Self.source("public func"))\npublic \(closure.dropFirst("static ".count))"))
        #expect(try !Self.isDeclined("public enum App { \(reducer) }; enum Booth { \(closure) }"))
        let labelled = reducer.replacingOccurrences(of: "_ s:", with: "state s:")
        #expect(try !Self.isDeclined("public enum App { \(labelled); public \(closure) }"))
        let overload = "public static func reduce<S>(_ s: S, _ a: AppAction) -> S { s }"
        #expect(try !Self.isDeclined("public enum App { \(reducer); \(overload) }; enum Booth { \(closure) }"))
        #expect(try !Self.isDeclined("public struct App { \(reducer); \(closure.dropFirst("static ".count)) }"))
    }

    /// Whether `App.reduce` may lose the call to what `rest` declares, where a type's `OTHER` is a variable.
    @Test(arguments: [
        // A value nobody can call, or one that can't be seen.
        ("enum App", "public extension App { public static let reduce = \"Reduce\" }", false),
        ("enum App", "public extension App { public static let reduce = Color(\"Reduce\") }", false),
        ("enum App", "public extension App { public static var reduce: String { name } }", false),
        ("enum App", "public extension App { private static let reduce = run }", false),
        ("enum App", "public extension App { public private(set) static var reduce = run }", true),
        ("enum App", "public extension App { public static let (reduce, other) = (run, 1) }", true),
        // Whose members `App` has.
        ("enum App: Booth", "extension Notification.Name { static let reduce = Self(\"R\") }", false),
        ("enum App: String, CaseIterable", "extension String { static let reduce = run }", false),
        ("final class App: Booth", "enum Words {}; extension Words { static let reduce = run }", false),
        ("final class App: Booth", "class Booth {}; extension Booth { static let reduce = run }", true),
        ("enum App: Booth", "extension Booth { static var reduce: Reduction { run } }", true),
        ("enum App", "typealias Pub = App; extension Pub: Bar {}; extension Bar { static let reduce = run }", true),
        ("actor App", "extension Actor { static var reduce: Reduction { run } }", true),
    ])
    func aVariableCountsIfTheCallCanRunIt(declaration: String, rest: String, isDeclined: Bool) throws {
        let source = "\(Self.source("public \(declaration) { public static func"))\n\(rest)"
        #expect(try Self.isDeclined(source) == isDeclined, "\(source)")
    }

    /// Only a value whose type has a `callAsFunction` takes a call with labels.
    @Test
    func aCallableValueTakesALabelledCall() throws {
        let labelled = Self.source("public static func").replacingOccurrences(of: "_ s:", with: "state s:")
        let app = "public enum App { \(labelled); public static let reduce = Engine() }"
        #expect(try !Self.isDeclined("\(app)\npublic struct Engine {}"))
        #expect(try Self.isDeclined("\(app)\npublic struct Engine { public func callAsFunction() {} }"))
    }

    /// The other branch isn't in the program.
    @Test
    func aNamesakeThatIsNotCompiledDoesNotCount() throws {
        let reducer = Self.source("public static func")
        #expect(try !Self.isDeclined("public enum App {\n#if os(iOS)\n\(reducer)\n#else\n\(reducer)\n#endif\n}"))
    }

    /// The call names no item, so Swift runs whichever extension settles it.
    @Test
    func anExtensionOfAGenericTypeIsGenericToo() throws {
        let reducer = Self.source("public static func")
        let rest = "public extension Shelf where Item == String { static func reduce(_ s: Int, _ a: Int) {} }"
        #expect(try Self.isDeclined("public struct Shelf<Item> {}; extension Shelf { \(reducer) }\n\(rest)"))
        #expect(try !Self.isDeclined("public struct Shelf<Item> {}; extension Shelf { \(reducer) }"))
        #expect(try Self.isDeclined("extension Shelf where Item == Int { \(reducer) }\n\(rest)"))
        // This call names it.
        #expect(try !Self.isDeclined("public struct Shelf<Item> {}; extension Shelf<Int> { \(reducer) }\n\(rest)"))
    }

    @Test
    func theBranchIsUnknown() throws {
        let reducer = "public func reduce(_ s: AppState, _ a: AppAction) -> AppState { s }"
        #expect(try !Self.isDeclined("#if canImport(Combine)\n\(reducer)\n#endif"))
        #expect(try Self.isDeclined("#if canImport(Combine)\n\(reducer)\n#else\n\(reducer)\n#endif"))
    }

    /// A TCA body is run through an instance of its type.
    @Test
    func aFrameworkReducerIsNotImported() throws {
        let folder = URL(fileURLWithPath: "/tmp/App")
        let plain = try #require(ReducerDiscoverer.discover(source: Self.source("func"), file: "F.swift").first)
        var feature = plain
        feature.carrierKind = .tca
        #expect(VerifyInteractionPipeline.importsModule(plain, corpusSourceDirectory: folder))
        #expect(!VerifyInteractionPipeline.importsModule(feature, corpusSourceDirectory: folder))
        #expect(VerifyInteractionPipeline.importsModule(feature, corpusSourceDirectory: nil))
        #expect(VerifyInteractionPipeline.uncallableReducer(feature, isImported: true) == nil)
    }
}
