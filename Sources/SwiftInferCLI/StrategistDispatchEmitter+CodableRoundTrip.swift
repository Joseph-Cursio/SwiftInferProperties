// Split from `StrategistDispatchEmitter+Templates.swift` to keep that file under
// the `file_length` cap after the unary collision sweep was wired in. Holds the
// codable-round-trip pass, which is self-contained: it is the one template whose
// oracle is a codec rather than a call to the function under test.
extension StrategistDispatchEmitter {

    /// The collision sweep's per-trial body for the codable round trip, hoisted
    /// out of the composer so that function stays under the body-length cap.
    private static func codableCollisionBody(carrier: String) -> String {
        """
                var encodedText = "(not encoded)"
                do {
                    let encoded = try roundTripEncoder.encode(collisionValue)
                    encodedText = String(decoding: encoded, as: UTF8.self)
                    let decoded = try roundTripDecoder.decode(\(carrier).self, from: encoded)
                    if decoded != collisionValue {
                        print("VERIFY_DEFAULT_RESULT: FAIL")
                        print("VERIFY_DEFAULT_PASS_KIND: collision")
                        print("VERIFY_DEFAULT_TRIAL: \\(trial)")
                        print("VERIFY_DEFAULT_INPUT: \\(collisionValue)")
                        print("VERIFY_DEFAULT_FORWARD: \\(encodedText)")
                        print("VERIFY_DEFAULT_INVERSE: \\(decoded)")
                        exit(1)
                    }
                } catch {
                    print("VERIFY_DEFAULT_RESULT: FAIL")
                    print("VERIFY_DEFAULT_PASS_KIND: collision")
                    print("VERIFY_DEFAULT_TRIAL: \\(trial)")
                    print("VERIFY_DEFAULT_INPUT: \\(collisionValue)")
                    print("VERIFY_DEFAULT_FORWARD: \\(encodedText)")
                    print("VERIFY_DEFAULT_INVERSE: codec threw: \\(error)")
                    exit(1)
                }
        """
    }

    /// `VERIFY_DEFAULT_FORWARD` is the JSON and `VERIFY_DEFAULT_INVERSE` the decoded value, the two
    /// fields the report reads for every equation. A codec that threw has its error for the second.
    static func composeCodableRoundTripPass(
        recipe: GeneratorRecipe
    ) -> String {
        let carrier = recipe.carrierTypeName
        return """
        // --- Pass 1: default (strategist-derived generator) ---

        let defaultGenerator: Generator<\(carrier), some SendableSequenceType> =
            \(recipe.expression)
        let roundTripEncoder = JSONEncoder()
        // The report shows the JSON, and unsorted keys come out in a different order each run.
        roundTripEncoder.outputFormatting = .sortedKeys
        let roundTripDecoder = JSONDecoder()

        for trial in 0 ..< trials {
            let value = defaultGenerator.run(using: &rng)
            var encodedText = "(not encoded)"
            do {
                let encoded = try roundTripEncoder.encode(value)
                encodedText = String(decoding: encoded, as: UTF8.self)
                let decoded = try roundTripDecoder.decode(\(carrier).self, from: encoded)
                if decoded != value {
                    print("VERIFY_DEFAULT_RESULT: FAIL")
                    print("VERIFY_DEFAULT_TRIAL: \\(trial)")
                    print("VERIFY_DEFAULT_INPUT: \\(value)")
                    print("VERIFY_DEFAULT_FORWARD: \\(encodedText)")
                    print("VERIFY_DEFAULT_INVERSE: \\(decoded)")
                    exit(1)
                }
            } catch {
                print("VERIFY_DEFAULT_RESULT: FAIL")
                print("VERIFY_DEFAULT_TRIAL: \\(trial)")
                print("VERIFY_DEFAULT_INPUT: \\(value)")
                print("VERIFY_DEFAULT_FORWARD: \\(encodedText)")
                print("VERIFY_DEFAULT_INVERSE: codec threw: \\(error)")
                exit(1)
            }
        }


        \(CollisionPass.unarySweep(carrier: carrier, body: codableCollisionBody(carrier: carrier)))
        print("VERIFY_DEFAULT_RESULT: PASS")
        print("VERIFY_DEFAULT_TRIALS: \\(trials)")
        """
    }
}
