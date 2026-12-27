import Foundation
import PropertyLawKit
import Testing

// A COMPILED witness for the determinism stubs accept writes. `DeterminismStubCompiledWitnessTests`
// scans the subjects below out of this very file, has accept write each stub, and checks this file
// holds that text byte for byte — so the test target building is the proof the emitted text
// compiles, and the stubs running green is the proof the law passes a deterministic subject. Keep
// the subjects at the top, and add new ones after the old: the seed is derived from the law's
// identity, which names the subject's location.

/// `approximatelyEqual` used to be called and never declared: *cannot find 'approximatelyEqual'
/// in scope*.
enum DeterminismWitnessGauge {
    static func scale(_ factor: Double) -> Double { factor * 3 }
}

/// `(args: (Self, Self))` and `Self.gen()` used to be written at file scope, where there is no
/// `Self`.
struct DeterminismWitnessPoint: Equatable {
    let value: Int

    static func merge(_ lhs: Self, _ rhs: Self) -> Self { Self(value: Swift.max(lhs.value, rhs.value)) }
}

// The two above used to be written and could not compile. The ones below compile, and
// `UnequatableResultGate` used to withdraw them — each a result whose `==` the gate misread.

/// A scanned type with no `Equatable`, named only as a `KeyPath` root and a phantom tag.
struct DeterminismWitnessRow {
    let name: String
    let title: String
}

/// `Hashable` whatever its phantom tag is.
struct DeterminismWitnessTagged<Tag, Raw: Hashable>: Hashable {
    let raw: Raw
}

/// `KeyPath<Row, String>` and `Tagged<Row, Int>` used to decline on `Row`.
enum DeterminismWitnessColumns {
    static func sortKey(_ index: Int) -> KeyPath<DeterminismWitnessRow, String> {
        index.isMultiple(of: 2) ? \.name : \.title
    }

    static func rowID(_ raw: Int) -> DeterminismWitnessTagged<DeterminismWitnessRow, Int> {
        DeterminismWitnessTagged(raw: raw)
    }
}

/// `Equatable` reached through a superclass the subclass names by its qualified, nested spelling.
enum DeterminismWitnessLedger {
    class Entry: Equatable {
        let amount: Int

        init(amount: Int) { self.amount = amount }

        static func == (lhs: Entry, rhs: Entry) -> Bool { lhs.amount == rhs.amount }
    }
}

final class DeterminismWitnessCredit: DeterminismWitnessLedger.Entry {}

/// A hand-written `==` and no `Equatable`: operator lookup finds the member.
struct DeterminismWitnessReading {
    let value: Int

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.value == rhs.value }
}

/// The superclass link and the hand-written `==` used to decline too.
enum DeterminismWitnessBank {
    static func credit(_ amount: Int) -> DeterminismWitnessCredit { DeterminismWitnessCredit(amount: amount) }

    static func read(_ raw: Int) -> DeterminismWitnessReading { DeterminismWitnessReading(value: raw) }
}

/// #764 — a pure function whose result holds NaN used to fail, because `==` says NaN is not equal to
/// itself. Each is one place a number can sit; a throwing function's result is compared as an `Optional`.
enum DeterminismWitnessNumbers {
    static func list(_ value: Double) -> [Double] { [value, .nan] }

    static func bounds(_ value: Double) -> (low: Double, unit: String, high: Double) { (value, "m", .nan) }

    static func table(_ value: Double) -> [String: [Double]]? { value < 0 ? nil : ["row": [.nan, value]] }

    static func parsed(_ value: Double) throws -> Double { value * .nan }

    /// Four elements that are not numbers: enough that joining `==`s stopped the file compiling.
    static func summary(_ value: Double) -> (name: String, low: Int, high: Int, exact: Bool, mean: Double) {
        ("m", 0, 1, false, value * .nan)
    }
}

// WITNESS-BEGIN — emitted text, verbatim; the rules below are the ones it trips. `identical_operands`
// is the determinism law itself, `f(x) == f(x)`; `type_name` is a suite name past this repo's
// 40-character limit. `closure_end_indentation` and `line_length` were on this list until the
// written file was laid out (`GeneratedFileLayout`).
// swiftlint:disable identical_operands type_name
struct DeterminismWitnessGaugeScaleDeterminismTests {

    @Test func scale_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0xF0A41D3886A1C0A6,
            stateB: 0xEECB1A53B0AA4E22,
            stateC: 0xF16713FC264E7912,
            stateD: 0x6B55A2016CEB6CAE
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in (Gen<Double>.double(in: -1_000_000...1_000_000)).run(using: &rng) },
            property: { value in
                approximatelyEqual(DeterminismWitnessGauge.scale(value), DeterminismWitnessGauge.scale(value))
            }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessGauge.scale(_:) is not deterministic — same input produced different output at input \
                \(input). \(error?.message ?? "")
                """
            )
        }
    }

    /// Relative-tolerance equality, emitted inline so this file needs no swift-numerics
    /// dependency. Tolerance matches that library's default (`ulpOfOne.squareRoot()`).
    private func approximatelyEqual<Value: FloatingPoint>(_ lhs: Value, _ rhs: Value) -> Bool {
        if lhs == rhs { return true }
        if lhs.isNaN, rhs.isNaN { return true }
        let delta = (lhs - rhs).magnitude
        let scale = Swift.max(lhs.magnitude, rhs.magnitude)
        return delta.isFinite && delta <= scale * Value.ulpOfOne.squareRoot()
    }
}

struct DeterminismWitnessPointMergeDeterminismTests {

    @Test func merge_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0x6D33E7351283AE43,
            stateB: 0xFD9B5076DD4F8379,
            stateC: 0x3EB93870160B6DFE,
            stateD: 0xB506C56F81971C03
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in
                let arg0 = (Gen<Int>.int().map { DeterminismWitnessPoint(value: $0) }).run(using: &rng)
                let arg1 = (Gen<Int>.int().map { DeterminismWitnessPoint(value: $0) }).run(using: &rng)
                return (arg0, arg1)
            },
            property: { (args: (DeterminismWitnessPoint, DeterminismWitnessPoint)) in
                DeterminismWitnessPoint.merge(args.0, args.1) == DeterminismWitnessPoint.merge(args.0, args.1)
            }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessPoint.merge(_:_:) is not deterministic — same input produced different output at \
                input \(input). \(error?.message ?? "")
                """
            )
        }
    }
}

struct DeterminismWitnessColumnsSortKeyDeterminismTests {

    @Test func sortKey_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0xD7271E13E6E9C14D,
            stateB: 0x766AC1594948DF51,
            stateC: 0x8046983798D6D2E5,
            stateD: 0x1BEB2C74A8445C8D
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in (Gen<Int>.int(in: -10_000 ... 10_000)).run(using: &rng) },
            property: { value in DeterminismWitnessColumns.sortKey(value) == DeterminismWitnessColumns.sortKey(value) }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessColumns.sortKey(_:) is not deterministic — same input produced different output at \
                input \(input). \(error?.message ?? "")
                """
            )
        }
    }
}

struct DeterminismWitnessColumnsRowIDDeterminismTests {

    @Test func rowID_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0x00C91CBAB9BD7C6E,
            stateB: 0x96CC85781051F7E5,
            stateC: 0x590A3CD028F0AD94,
            stateD: 0x4004B8B8658AC410
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in (Gen<Int>.int(in: -10_000 ... 10_000)).run(using: &rng) },
            property: { value in DeterminismWitnessColumns.rowID(value) == DeterminismWitnessColumns.rowID(value) }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessColumns.rowID(_:) is not deterministic — same input produced different output at \
                input \(input). \(error?.message ?? "")
                """
            )
        }
    }
}

struct DeterminismWitnessBankCreditDeterminismTests {

    @Test func credit_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0xEB60D1CD37CB0FD6,
            stateB: 0x165DEE3FF7080F7A,
            stateC: 0x1E81C7EC7BAE245B,
            stateD: 0xA6EBDF23F5894CDE
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in (Gen<Int>.int(in: -10_000 ... 10_000)).run(using: &rng) },
            property: { value in DeterminismWitnessBank.credit(value) == DeterminismWitnessBank.credit(value) }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessBank.credit(_:) is not deterministic — same input produced different output at input \
                \(input). \(error?.message ?? "")
                """
            )
        }
    }
}

struct DeterminismWitnessBankReadDeterminismTests {

    @Test func read_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0x50F1DAC950B3EFAF,
            stateB: 0xC293B5C4484143DC,
            stateC: 0x71E90C4082A73335,
            stateD: 0x7F018C27BF71F770
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in (Gen<Int>.int(in: -10_000 ... 10_000)).run(using: &rng) },
            property: { value in DeterminismWitnessBank.read(value) == DeterminismWitnessBank.read(value) }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessBank.read(_:) is not deterministic — same input produced different output at input \
                \(input). \(error?.message ?? "")
                """
            )
        }
    }
}

struct DeterminismWitnessNumbersListDeterminismTests {

    @Test func list_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0x425245361546C162,
            stateB: 0x2F7982B596D837A2,
            stateC: 0x1C144FABE90DCA96,
            stateD: 0x2028458E7643EAD0
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in (Gen<Double>.double(in: -1_000_000...1_000_000)).run(using: &rng) },
            property: { value in
                sameElements(
                    DeterminismWitnessNumbers.list(value), DeterminismWitnessNumbers.list(value)
                ) { sameNumber($0, $1) }
            }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessNumbers.list(_:) is not deterministic — same input produced different output at \
                input \(input). \(error?.message ?? "")
                """
            )
        }
    }

    /// Equal, or both NaN, which `==` says is not equal to itself.
    nonisolated private func sameNumber<Value: FloatingPoint>(_ lhs: Value, _ rhs: Value) -> Bool {
        lhs == rhs || (lhs.isNaN && rhs.isNaN)
    }

    nonisolated private func sameElements<Elements: Collection>(
        _ lhs: Elements,
        _ rhs: Elements,
        by same: (Elements.Element, Elements.Element) -> Bool
    ) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { same($0, $1) }
    }
}

struct DeterminismWitnessNumbersBoundsDeterminismTests {

    @Test func bounds_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0x52DCE603865F4ABB,
            stateB: 0xB251E921F16E64FB,
            stateC: 0x63FA4F27CF5C0198,
            stateD: 0x219FFD2DDDD5BAC5
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in (Gen<Double>.double(in: -1_000_000...1_000_000)).run(using: &rng) },
            property: { value in
                sameParts(
                    DeterminismWitnessNumbers.bounds(value), DeterminismWitnessNumbers.bounds(value)
                ) { sameNumber($0.0, $1.0) && samePlain($0.1, $1.1) && sameNumber($0.2, $1.2) }
            }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessNumbers.bounds(_:) is not deterministic — same input produced different output at \
                input \(input). \(error?.message ?? "")
                """
            )
        }
    }

    /// Equal, or both NaN, which `==` says is not equal to itself.
    nonisolated private func sameNumber<Value: FloatingPoint>(_ lhs: Value, _ rhs: Value) -> Bool {
        lhs == rhs || (lhs.isNaN && rhs.isNaN)
    }

    nonisolated private func samePlain<Value: Equatable>(_ lhs: Value, _ rhs: Value) -> Bool {
        lhs == rhs
    }

    nonisolated private func sameParts<Parts>(
        _ lhs: Parts,
        _ rhs: Parts,
        by same: (Parts, Parts) -> Bool
    ) -> Bool {
        same(lhs, rhs)
    }
}

struct DeterminismWitnessNumbersTableDeterminismTests {

    @Test func table_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0x9110BD823268F384,
            stateB: 0x4FCD17DEBAAF535F,
            stateC: 0x3EBFD7A74DC0811B,
            stateD: 0xB610A7958E322DD4
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in (Gen<Double>.double(in: -1_000_000...1_000_000)).run(using: &rng) },
            property: { value in
                sameOptional(
                    DeterminismWitnessNumbers.table(value), DeterminismWitnessNumbers.table(value)
                ) { sameValues($0, $1) { sameElements($0, $1) { sameNumber($0, $1) } } }
            }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessNumbers.table(_:) is not deterministic — same input produced different output at \
                input \(input). \(error?.message ?? "")
                """
            )
        }
    }

    /// Equal, or both NaN, which `==` says is not equal to itself.
    nonisolated private func sameNumber<Value: FloatingPoint>(_ lhs: Value, _ rhs: Value) -> Bool {
        lhs == rhs || (lhs.isNaN && rhs.isNaN)
    }

    nonisolated private func sameElements<Elements: Collection>(
        _ lhs: Elements,
        _ rhs: Elements,
        by same: (Elements.Element, Elements.Element) -> Bool
    ) -> Bool {
        lhs.count == rhs.count && zip(lhs, rhs).allSatisfy { same($0, $1) }
    }

    /// `==` first: it holds for one stored dictionary with a NaN key, which no lookup finds.
    nonisolated private func sameValues<Key, Value: Equatable>(
        _ lhs: [Key: Value],
        _ rhs: [Key: Value],
        by same: (Value, Value) -> Bool
    ) -> Bool {
        if lhs == rhs { return true }
        return lhs.count == rhs.count && lhs.allSatisfy { key, value in
            rhs[key].map { same(value, $0) } ?? false
        }
    }

    nonisolated private func sameOptional<Wrapped>(
        _ lhs: Wrapped?,
        _ rhs: Wrapped?,
        by same: (Wrapped, Wrapped) -> Bool
    ) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return same(lhs, rhs)
    }
}

struct DeterminismWitnessNumbersParsedDeterminismTests {

    @Test func parsed_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0x43C25CE14A0F6A80,
            stateB: 0xB389C7FE806E5714,
            stateC: 0xF4E7017A1BE00ED8,
            stateD: 0x8C2BBB3EB0BBE827
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in (Gen<Double>.double(in: -1_000_000...1_000_000)).run(using: &rng) },
            property: { value in
                sameOptional(
                    (try? DeterminismWitnessNumbers.parsed(value)), (try? DeterminismWitnessNumbers.parsed(value))
                ) { sameNumber($0, $1) }
            }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessNumbers.parsed(_:) is not deterministic — same input produced different output at \
                input \(input). \(error?.message ?? "")
                """
            )
        }
    }

    /// Equal, or both NaN, which `==` says is not equal to itself.
    nonisolated private func sameNumber<Value: FloatingPoint>(_ lhs: Value, _ rhs: Value) -> Bool {
        lhs == rhs || (lhs.isNaN && rhs.isNaN)
    }

    nonisolated private func sameOptional<Wrapped>(
        _ lhs: Wrapped?,
        _ rhs: Wrapped?,
        by same: (Wrapped, Wrapped) -> Bool
    ) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        return same(lhs, rhs)
    }
}

struct DeterminismWitnessNumbersSummaryDeterminismTests {

    @Test func summary_isDeterministic() async {
        let backend = SwiftPropertyBasedBackend()
        let seed = Seed(
            stateA: 0xD02E0C8946866743,
            stateB: 0xDBCE7B31AB877B97,
            stateC: 0x72D013A85B7463EE,
            stateD: 0xAE81DC656C19BBD2
        )
        let result = await backend.check(
            trials: 100,
            seed: seed,
            sample: { rng in (Gen<Double>.double(in: -1_000_000...1_000_000)).run(using: &rng) },
            property: { value in
                sameParts(
                    DeterminismWitnessNumbers.summary(value), DeterminismWitnessNumbers.summary(value)
                ) { drawn0, drawn1 in
                    samePlain(
                        drawn0.0, drawn1.0
                    ) && samePlain(
                        drawn0.1, drawn1.1
                    ) && samePlain(
                        drawn0.2, drawn1.2
                    ) && samePlain(drawn0.3, drawn1.3) && sameNumber(drawn0.4, drawn1.4)
                }
            }
        )
        if case let .failed(_, _, input, error) = result {
            Issue.record(
                """
                DeterminismWitnessNumbers.summary(_:) is not deterministic — same input produced different output at \
                input \(input). \(error?.message ?? "")
                """
            )
        }
    }

    /// Equal, or both NaN, which `==` says is not equal to itself.
    nonisolated private func sameNumber<Value: FloatingPoint>(_ lhs: Value, _ rhs: Value) -> Bool {
        lhs == rhs || (lhs.isNaN && rhs.isNaN)
    }

    nonisolated private func samePlain<Value: Equatable>(_ lhs: Value, _ rhs: Value) -> Bool {
        lhs == rhs
    }

    nonisolated private func sameParts<Parts>(
        _ lhs: Parts,
        _ rhs: Parts,
        by same: (Parts, Parts) -> Bool
    ) -> Bool {
        same(lhs, rhs)
    }
}
// swiftlint:enable identical_operands type_name
// WITNESS-END
