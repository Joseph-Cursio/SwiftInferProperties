import SwiftInferCore
import SwiftSyntax

/// One literal-or-binding-of-literal value found in the property
/// region. The lifted property would generalize over these — the
/// `kind` informs which generator shape to suggest in M3+.
public struct ParameterizedValue {

    public enum Kind: Equatable, Sendable {
        case integer
        case string
        case boolean
        case float

        /// The kind of a plain literal, or `nil` for any other expression. Swift reads `-5` as a minus sign
        /// before the literal 5, and it is a number all the same.
        init?(literal expression: ExprSyntax) {
            let sign = expression.as(PrefixOperatorExprSyntax.self).flatMap { $0.operator.text == "-" ? $0 : nil }
            switch (sign?.expression ?? expression).kind {
            case .integerLiteralExpr: self = .integer
            case .floatLiteralExpr: self = .float
            case .stringLiteralExpr where sign == nil: self = .string
            case .booleanLiteralExpr where sign == nil: self = .boolean
            default: return nil
            }
        }
    }

    /// `nil` for inline literal expressions used directly as
    /// assertion / call arguments. Set when the literal appears as a
    /// `let x = 42`-shaped binding the property region uses.
    public let bindingName: String?

    /// The literal's surface text (e.g. `"42"`, `"-5"`, `"\"hello\""`).
    public let literalText: String

    /// The literal's type, which picks the generator shape the lifted property suggests.
    public let kind: Kind

    /// Builds a value from its optional binding name, literal text and literal kind.
    public init(bindingName: String?, literalText: String, kind: Kind) {
        self.bindingName = bindingName
        self.literalText = literalText
        self.kind = kind
    }
}

/// A recognized assertion call — what the slicer anchored on.
/// `kind` discriminates between XCTest's `XCTAssert*` family and
/// Swift Testing's `#expect` / `#require` macros so M1.3's round-trip
/// detector can choose the right argument-shape walk per assertion
/// kind.
public struct AssertionInvocation {

    public enum Kind: Equatable, Sendable {
        case xctAssertEqual
        case xctAssertTrue
        case xctAssert
        case xctAssertNotNil
        /// Asserts the single argument IS `nil` — the negative polarity of
        /// `.xctAssertNotNil`.
        ///
        /// Added because the swift.org corpus spells it 809 times
        /// (`StdlibUnittest.expectNil`), and until this case existed the only
        /// options were to drop those sites or map them onto
        /// `.xctAssertNotNil` — which would **invert** the assertion, so a
        /// detector would read "asserted non-nil" from `expectNil(x)` and infer
        /// the opposite law. Dropping was the safe choice; this is the correct
        /// one.
        case xctAssertNil
        case xctAssertLessThan
        case xctAssertLessThanOrEqual
        // M7.0 — negative-form assertion kinds for the
        // `AsymmetricAssertionDetector` counter-signal pass.
        case xctAssertNotEqual
        case xctAssertGreaterThan
        case xctAssertGreaterThanOrEqual
        // M11.0 — negative-polarity boolean assertion. Paired with
        // `.xctAssertTrue` for the M11
        // `PredicateEquivalenceClassDetector` polarity-homogeneity check
        // (per M11 plan OD #2: `XCTAssertFalse` as a first-class kind
        // beats parsing `XCTAssert(!predicate(x))` via expression-shape
        // inspection).
        case xctAssertFalse
        case expectMacro
        case requireMacro
    }

    /// Which assertion was called: an `XCTAssert*` variant, `#expect` or `#require`.
    public let kind: Kind

    /// The argument expressions passed to the assertion. M1.3 reads
    /// these to detect the round-trip shape — one argument per side
    /// for `XCTAssertEqual(x, y)`, one boolean expression for
    /// `XCTAssertTrue(...)` / `#expect(...)`.
    public let arguments: [ExprSyntax]

    /// Where the assertion call appears in the test source.
    public let location: SwiftInferCore.SourceLocation

    /// Builds an invocation from its assertion kind, argument expressions and source location.
    public init(
        kind: Kind,
        arguments: [ExprSyntax],
        location: SwiftInferCore.SourceLocation
    ) {
        self.kind = kind
        self.arguments = arguments
        self.location = location
    }

    /// The two sides of `XCTAssertEqual(lhs, rhs)` or `#expect(lhs == rhs)`, with or without a message.
    var equatedOperands: (lhs: ExprSyntax, rhs: ExprSyntax)? {
        switch kind {
        case .xctAssertEqual:
            return arguments.count >= 2 ? (arguments[0], arguments[1]) : nil

        case .expectMacro:
            return arguments.first?.equalityOperands

        default:
            return nil
        }
    }
}

/// The result of `Slicer.slice(_:)` — partitions a test method body
/// into the property region (statements that contribute to the
/// terminal assertion's argument values) and the setup region
/// (everything else). Plus the parameterized values found inside the
/// property region — literals + `let x = <literal>` patterns the
/// generated property would generalize over.
///
/// Per PRD §15: an empty property region is the failure mode for tests
/// with no terminal assertion. The slicer never throws.
public struct SlicedTestBody {

    /// Statements that don't contribute to the assertion's argument
    /// values: encoder configuration, mock instantiation, fixture
    /// loading, side-effecting mutations on objects whose bindings
    /// aren't transitively in the slice, etc.
    public let setup: [CodeBlockItemSyntax]

    /// Statements that the assertion transitively depends on, plus the
    /// assertion itself (when one was found). Computed by an SSA-like
    /// backward walk from the assertion's argument names through any
    /// `let`/`var` binding whose pattern names are in the live set.
    /// Mutating assignments and bindings whose names are never touched
    /// by the assertion fall through to `setup`.
    public let propertyRegion: [CodeBlockItemSyntax]

    /// Literals and `let x = <literal>` bindings inside the property
    /// region — the candidate inputs the lifted property generalizes
    /// over (PRD §7.2 rule 4). M1's round-trip detector consumes
    /// `bindingName` for the input-binding candidate; M2+ patterns
    /// consume the `kind` for generator-shape inference.
    public let parameterizedValues: [ParameterizedValue]

    /// The terminal assertion the slicer anchored on. `nil` when the
    /// body had no recognized assertion call — `propertyRegion` is
    /// empty and the entire body falls through to `setup` in that
    /// case.
    public let assertion: AssertionInvocation?

    /// Names bound in the property region that, by the assertion, may no longer hold what their
    /// initializers say: the name was changed since, or something the initializer read was.
    var outdatedNames: Set<String> = []

    /// Statements before the assertion that read a name which may have changed since.
    var outdatedStatements: Set<SyntaxIdentifier> = []

    /// Where to look for the `a < b` of a monotonicity law: every statement that still holds.
    var currentPreconditions: [CodeBlockItemSyntax] {
        (setup + propertyRegion).filter { !outdatedStatements.contains($0.id) }
    }

    /// The property region without the bindings of `outdatedNames`, for a detector that reads a name
    /// as its initializer.
    var currentBindings: [CodeBlockItemSyntax] {
        propertyRegion.filter { item in
            guard let name = item.item.as(VariableDeclSyntax.self)?.bindings.first?.pattern
                .as(IdentifierPatternSyntax.self)?.identifier.text else { return true }
            return !outdatedNames.contains(name)
        }
    }

    /// Builds a slice from its setup items, property region, parameterized values and anchor assertion.
    public init(
        setup: [CodeBlockItemSyntax],
        propertyRegion: [CodeBlockItemSyntax],
        parameterizedValues: [ParameterizedValue],
        assertion: AssertionInvocation?
    ) {
        self.setup = setup
        self.propertyRegion = propertyRegion
        self.parameterizedValues = parameterizedValues
        self.assertion = assertion
    }

    /// Empty slice — for bodies with no terminal assertion. Setup
    /// holds the original body items in source order; property region
    /// is empty.
    public static func emptySlice(setup: [CodeBlockItemSyntax]) -> Self {
        Self(
            setup: setup,
            propertyRegion: [],
            parameterizedValues: [],
            assertion: nil
        )
    }
}
