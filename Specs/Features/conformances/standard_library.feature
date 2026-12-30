Feature: Looking up the rules Swift's own types keep
  `swift-infer known-properties` lists rules that types such as `Int`, `Bool` and `Set` are known to keep, and some that
  look right and aren't. It is a place to see what such rules look like, and what to expect of code built on those types.

  Rule: The list gives the true rules first, and then the false ones to beware of

    Scenario: What is known about Bool
      Given the Swift file:
        """swift
        public func isEven(_ number: Int) -> Bool { number.isMultiple(of: 2) }
        """
      When I run "swift-infer known-properties --type Bool"
      Then it says:
        """
        Bool
          • (a && b) == (b && a)   [semilattice under &&]  → witnesses Semilattice
          • ((a || b) || c) == (a || (b || c))   [semilattice under ||]  → witnesses Semilattice
          • (a && a) == a   [idempotent under &&]  → witnesses Semilattice

        Caveats — plausible but FALSE (never assert these):
          ✗ Bool: && / || short-circuit
        """

    Scenario: A type it knows nothing about is answered plainly
      Given the Swift file:
        """swift
        public func isEven(_ number: Int) -> Bool { number.isMultiple(of: 2) }
        """
      When I run "swift-infer known-properties --type Boolean"
      Then it prints:
        """
        No known properties for the requested types.
        """

  Rule: With a target, only the types its code uses are listed

    Scenario: Code that uses only Set is shown the rules of Set
      Given the Swift file:
        """swift
        public struct Tags<Name: Hashable> {
            let names: Set<Name>
            func adding(_ others: Set<Name>) -> Set<Name> { names.union(others) }
        }
        """
      When I run "swift-infer known-properties --target Demo"
      Then it says:
        """
        Set
          • a.union(b) == b.union(a)
        """
      And it says "✗ Set: subtracting is NOT commutative"
      And it doesn't say "String"
      And it doesn't say "Bool"

  Rule: `--verify` tries the true rules on made-up values

    Scenario: The three rules of Bool are tried, and all hold
      Given the Swift file:
        """swift
        public func isEven(_ number: Int) -> Bool { number.isMultiple(of: 2) }
        """
      When I run "swift-infer known-properties --type Bool --verify"
      Then it says "✓ (a && b) == (b && a)"
      And it says "Verified 3/3 laws held under executed property tests."
