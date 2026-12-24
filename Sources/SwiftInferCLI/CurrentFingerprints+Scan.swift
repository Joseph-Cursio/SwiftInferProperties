import Foundation
import SwiftInferCore
import SwiftInferTemplates

extension CurrentFingerprints {

    /// One statement of a law in the current source.
    struct LawCopy {
        let fingerprint: String
        let subjects: [LawSubject]
        /// Whether `discover` would still propose it. A subject that became impure isn't.
        let isProposed: Bool
    }

    /// One of the functions a law is about, and where it is now.
    struct LawSubject {
        /// Its file, symlinks resolved.
        let file: String
        let name: String
        /// Its type and name, which an edit where it stands is least likely to change.
        let key: String
        /// The same with its parameters, which tells overloads apart.
        let signature: String

        init(_ function: FunctionSummary) {
            file = resolved(function.location.file)
            name = function.name
            key = (function.containingTypeName.map { $0 + "." } ?? "") + function.name
            let parameters = function.parameters.map { ($0.label ?? "_") + ":" + $0.typeText }
            signature = key + "(" + parameters.joined(separator: ",") + ")"
        }
    }

    /// The functions of one file, and the target that builds it.
    struct BuiltFile {
        let target: String
        let functions: [FunctionSummary]
    }

    /// Every copy of the wanted laws in the current source, from the scan `discover` makes. Two
    /// targets can each hold one, with one identity. Nothing is written.
    struct Scan {
        private let layout: SourceLayout
        private var copies: [String: [LawCopy]] = [:]
        /// The functions each file declares, and each target, by `LawSubject.key` and by `signature`.
        private var inFile: [String: Set<String>] = [:]
        private var inTarget: [String: Set<String>] = [:]

        init(
            of identities: Set<String>, in layout: SourceLayout, diagnostics: any DiagnosticOutput
        ) throws {
            self.layout = layout
            var purity: PackagePurity?
            var scans: [SwiftInferCommand.Discover.PipelineResult] = []
            for root in layout.roots {
                // One table for the whole package, unless a root belongs to another one.
                if purity?.covers(root) != true { purity = PackagePurity.forJudging(directory: root) }
                scans.append(try SwiftInferCommand.Discover.collectVisibleSuggestions(
                    directory: root, diagnostics: diagnostics, includePossible: SettingOverride(true), purity: purity
                ))
            }
            let summaries = Dictionary(grouping: scans.flatMap(\.summaries)) { resolved($0.location.file) }
            inFile = summaries.mapValues { Set($0.map(LawSubject.init).flatMap { [$0.key, $0.signature] }) }
            for (file, keys) in inFile {
                if let target = layout.target(of: file) { inTarget[target.name, default: []].formUnion(keys) }
            }
            let built = summaries.sorted { $0.key < $1.key }.compactMap { file, functions in
                layout.target(of: file).map { BuiltFile(target: $0.name, functions: functions) }
            }
            var views: [String: [[FunctionSummary]]] = [:]
            for scan in scans {
                let byLocation = SubjectFingerprint.byLocation(scan.summaries)
                let functions = Dictionary(scan.summaries.map { ($0.location, $0) }) { first, _ in first }
                let laws = scan.everyCopy.filter { identities.contains($0.identity.normalized) }
                // In the scan's order, since `discover` keeps the first of two copies in one file.
                for (law, isProposed) in zip(laws, Self.judge(laws, in: layout, built: built, views: &views)) {
                    guard let fingerprint = SubjectFingerprint.forSuggestion(law, byLocation: byLocation)
                    else { continue }
                    let subjects = law.evidence.compactMap { functions[$0.location].map(LawSubject.init) }
                    copies[law.identity.normalized, default: []].append(
                        LawCopy(fingerprint: fingerprint, subjects: subjects, isProposed: isProposed)
                    )
                }
            }
        }

        /// Whether each law would still be proposed, judged by what the target of each subject can call.
        private static func judge(
            _ laws: [Suggestion],
            in layout: SourceLayout,
            built: [BuiltFile],
            views: inout [String: [[FunctionSummary]]]
        ) -> [Bool] {
            var isProposed = laws.map { $0.score.tier != .suppressed }
            let homes = laws.map { law in
                Set(law.evidence.compactMap { layout.target(of: resolved($0.location.file))?.name })
            }
            for target in layout.targets {
                let indices = laws.indices.filter { homes[$0].contains(target.name) }
                guard !indices.isEmpty else { continue }
                let visible = views[target.name] ?? Self.views(from: target, built: built)
                views[target.name] = visible
                for view in visible {
                    let vetoed = TemplateRegistry.applyImpureSubjectVeto(to: indices.map { laws[$0] }, summaries: view)
                    for (index, law) in zip(indices, vetoed) where law.score.tier == .suppressed {
                        isProposed[index] = false
                    }
                }
            }
            return isProposed
        }

        /// What a target's code can call, to judge its functions by: first its own functions, since
        /// a name declared there means that one, then those of the targets it depends on as well,
        /// then all that was scanned, as an import works without the dependency being declared.
        ///
        /// A whole scan can't tell them apart. It takes a name as impure only when every function
        /// of that name is, so a pure one in an unrelated target would cover for an impure helper.
        private static func views(
            from target: TestTargetScope.SourceTarget, built: [BuiltFile]
        ) -> [[FunctionSummary]] {
            let own = built.filter { $0.target == target.name }
            let reachable = built.filter { $0.target == target.name || target.reaches($0.target) }
            return [own, reachable, built].map { files in
                PackagePurityJoin.applied(to: files.flatMap(\.functions))
            }
        }

        /// The fingerprint of the law in the file the index recorded, else of one that moved to
        /// another file the package builds. `nil` when there is neither.
        func fingerprint(of identity: String, _ entry: SemanticIndexEntry, recordedIn file: String?) -> String? {
            let name = String(entry.primaryFunctionName.prefix { $0 != "(" })
            let found = (copies[identity] ?? []).filter { copy in
                guard let file else { return true }
                // With the primary where it was, another overload of it is the law's other half.
                let isHome = copy.subjects.contains { $0.file == file && $0.name == name }
                return !copy.subjects.contains { isStandIn($0, recordedIn: file, primary: name, isHome: isHome) }
            }
            let own = file.map { file in closest(found.filter { $0.subjects.contains { $0.file == file } }) } ?? []
            guard own.isEmpty else { return own.allSatisfy(\.isProposed) ? own.first?.fingerprint : nil }
            return found.first { copy in
                copy.isProposed && copy.subjects.allSatisfy { layout.target(of: $0.file) != nil }
            }?.fingerprint
        }

        /// Whether `subject` only has the name of the function the index recorded, which is still where it was.
        ///
        /// A function that moved is gone from its old file, or from its old target. One that isn't was
        /// edited there, and a namesake somewhere else says nothing about it. An overload left behind
        /// looks the same as an edit, so a law about one that moved is left out until the next `index`.
        private func isStandIn(
            _ subject: LawSubject, recordedIn file: String, primary name: String, isHome: Bool
        ) -> Bool {
            guard subject.file != file else { return false }
            let key = isHome && subject.name == name ? subject.signature : subject.key
            if subject.name == name, inFile[file]?.contains(key) == true { return true }
            guard let home = layout.target(of: file)?.name, layout.target(of: subject.file)?.name != home else {
                return false
            }
            return inTarget[home]?.contains(key) == true
        }

        /// The copies that stay in one target, else those in code the package builds, else all.
        private func closest(_ candidates: [LawCopy]) -> [LawCopy] {
            let targets = candidates.map { copy in copy.subjects.map { layout.target(of: $0.file)?.name } }
            let within = zip(candidates, targets).filter { !$0.1.contains(nil) && Set($0.1).count == 1 }.map(\.0)
            let built = zip(candidates, targets).filter { !$0.1.contains(nil) }.map(\.0)
            return within.isEmpty ? (built.isEmpty ? candidates : built) : within
        }
    }
}
