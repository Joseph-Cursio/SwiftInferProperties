import SwiftSyntax

extension FunctionCallExprSyntax {

    /// The expression this call consumes — **from either argument position or receiver
    /// position**.
    ///
    /// ## The gap this closes
    ///
    /// The round-trip detectors read the consumed value as `arguments.first`, which models
    /// `backward(forward(x))` and nothing else. The dominant Swift spelling of a parse/print
    /// pair is a **method chain**, where the value travels through the receiver and the
    /// argument list is empty:
    ///
    /// ```swift
    /// #expect(Cfg.parse(sample).serialized() == sample)   // arguments.first == nil
    /// #expect(decode(encode(x)) == x)                     // arguments.first == the inner call
    /// ```
    ///
    /// Measured on `SwiftFormatRuleStudioCore`: `SwiftFormatConfigTests.roundTrip` states the
    /// top-scoring suggestion's law byte-exactly and contributed **zero** cross-validation
    /// signals across 19 picks (`docs/measurements/exploratory-swiftformatrulestudio.md`
    /// §5.2). The `+20` seam exists to reward a codebase that already states its laws, and it
    /// was unreachable for the way this one is written.
    ///
    /// **This is the same class as §7.3's `propertyCheck` miss, on a different axis.** That
    /// one was about the enclosing *form* a law is written in; this is about which *position*
    /// carries the value. Both made the lifter blind to house style rather than to the law.
    ///
    /// ## Why receiver-position is an argument position
    ///
    /// `x.f()` and `f(x)` denote the same application. Swift chooses between them by where the
    /// author put the type, not by what the code means — and a detector keyed on one is keyed
    /// on a spelling. This returns the receiver **only when the argument list is empty**, so a
    /// call that genuinely takes an argument is unaffected and no existing match changes.
    var consumedValueExpression: ExprSyntax? {
        if let first = arguments.first?.expression { return first }
        // `parsed.map { name(for: $0) }`: the closure does the work, so `map` is not the function.
        guard trailingClosure == nil else { return nil }
        // Zero-argument call: the value can only have arrived through the receiver.
        guard let member = calledExpression.as(MemberAccessExprSyntax.self) else { return nil }
        return member.base
    }

    /// Whether this call's result is read off what `inner` returned (`inner(x).read()`), when
    /// `inner` was given `x` by a value that was already there.
    ///
    /// ```swift
    /// #expect(try view.inspect().find(text: "Sync Now").string() == "Sync Now")
    /// #expect(try promise.futureResult.unwrap(orReplace: 42).wait() == 42)
    /// ```
    ///
    /// Both have the shape `f(x).g() == x`, and neither is a round trip: `x` is a key to look up,
    /// or a fallback, and what comes back is the view's or the promise's. Reading through `try`
    /// put the first at the top of a repo's output, as a Strong round trip of `find` and `string`.
    ///
    /// A chain that does round-trip makes its value from `x` alone: `Config.parse(x).serialized()`,
    /// `parse(x).text()`. So the inner call has to be a free function or a type's.
    /// `self.parse(x)` counts, since a helper in a test class is a free function in all but name.
    ///
    /// This also drops `parser.parse(x).serialized()`, which can be a round trip: nothing in the
    /// spelling tells it from the two above. `decoder.decode(encoder.encode(x))` is unaffected,
    /// because there the outer call takes the result as an argument.
    func readsOffValue(answeredBy inner: Self) -> Bool {
        guard arguments.isEmpty, !inner.arguments.isEmpty,
              let base = inner.calledExpression.as(MemberAccessExprSyntax.self)?.base else {
            return false
        }
        let named = base.as(GenericSpecializationExprSyntax.self)?.expression ?? base
        guard let name = named.trailingIdentifierName else { return true }
        return name != "self" && name.first?.isUppercase != true
    }

    /// Whether this call's first argument says where it writes or reads, and is not itself the value:
    /// `data.copyBytes(to: buffer)`, `text.write(into: file)`, `String(contentsOf: file)`.
    ///
    /// A backward function reads what the forward one made. Two shapes look like that and are not:
    ///
    /// ```swift
    /// let buffer = allocate(size)
    /// #expect(data.copyBytes(to: buffer) == size)            // writes to the buffer
    ///
    /// let file = createTempFile(text)
    /// importer.importInvalid(into: file)
    /// #expect(String(contentsOf: file) == text)              // the file was left alone
    /// ```
    ///
    /// The second is how a test says that something in between wrote nothing: all five such tests
    /// read in 29 repositories did.
    var firstArgumentIsAPlace: Bool {
        guard let label = arguments.first?.label?.text else { return false }
        return ["to", "into", "contentsOf", "contentsOfFile", "atPath"].contains(label)
    }
}

extension ExprSyntax {

    /// The source text of this expression when it denotes a **stable value reference**, or
    /// `nil` when it denotes a computation.
    ///
    /// ## Why text, and why only these forms
    ///
    /// The collapsed round-trip shape has to decide that two expressions name the same value:
    /// `f(x).g() == x`. It did that by requiring a `DeclReferenceExprSyntax` on both sides and
    /// comparing `baseName`, which admits a local `let` and nothing else — so the two
    /// commonest ways to write a fixture input are invisible:
    ///
    /// ```swift
    /// #expect(Cfg.parse(Self.sample).serialized() == Self.sample)   // member access
    /// #expect(Cfg.parse("--indent 4").serialized() == "--indent 4") // literal
    /// ```
    ///
    /// The first is the measured witness — `SwiftFormatConfigTests` writes exactly that.
    ///
    /// **A call expression is deliberately excluded, and that exclusion is the precision
    /// mechanism.** Comparing arbitrary expression text would match
    /// `f(makeValue()).g() == makeValue()`, which states a law only if `makeValue` is
    /// deterministic — and if it is not, the lifter would report a codebase as corroborating a
    /// law it never asserted. A reference or a literal denotes the same value on both sides by
    /// construction; a call does not.
    ///
    /// Trimmed rather than fully normalised: these are two expressions from one assertion, so
    /// they are formatted alike, and an intra-expression whitespace normaliser would be
    /// machinery earning nothing.
    var stableValueReferenceText: String? {
        if self.is(DeclReferenceExprSyntax.self) { return trimmedDescription }
        if self.is(StringLiteralExprSyntax.self)
            || self.is(IntegerLiteralExprSyntax.self)
            || self.is(FloatLiteralExprSyntax.self)
            || self.is(BooleanLiteralExprSyntax.self) {
            return trimmedDescription
        }
        if let member = self.as(MemberAccessExprSyntax.self) {
            // `Self.sample` and `Fixtures.config.text` qualify; `loader().text` does not —
            // walk the base chain and refuse if any link computes.
            var base = member.base
            while let current = base {
                if current.is(DeclReferenceExprSyntax.self) { return trimmedDescription }
                guard let inner = current.as(MemberAccessExprSyntax.self) else { return nil }
                base = inner.base
            }
            // A bare `.foo` implicit-member reference has no base — not a value reference.
            return nil
        }
        return nil
    }
}
