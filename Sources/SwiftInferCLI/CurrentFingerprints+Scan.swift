import Foundation
import SwiftInferCore
import SwiftInferTemplates

extension CurrentFingerprints {

    /// One statement of a law in the current source.
    struct LawCopy {
        let fingerprint: String
        /// The files its subjects are in, symlinks resolved.
        let files: [String]
        /// Whether `discover` would still propose it. A subject that became impure isn't.
        let isProposed: Bool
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
        /// The names of the functions each file declares.
        private var declared: [String: Set<String>] = [:]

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
            declared = summaries.mapValues { Set($0.map(\.name)) }
            let built = summaries.sorted { $0.key < $1.key }.compactMap { file, functions in
                layout.target(of: file).map { BuiltFile(target: $0.name, functions: functions) }
            }
            var views: [String: [[FunctionSummary]]] = [:]
            for scan in scans {
                let byLocation = SubjectFingerprint.byLocation(scan.summaries)
                let laws = scan.everyCopy.filter { identities.contains($0.identity.normalized) }
                // In the scan's order, since `discover` keeps the first of two copies in one file.
                for (law, isProposed) in zip(laws, Self.judge(laws, in: layout, built: built, views: &views)) {
                    guard let fingerprint = SubjectFingerprint.forSuggestion(law, byLocation: byLocation)
                    else { continue }
                    let files = law.evidence.map { resolved($0.location.file) }
                    copies[law.identity.normalized, default: []].append(
                        LawCopy(fingerprint: fingerprint, files: files, isProposed: isProposed)
                    )
                }
            }
        }

        /// Whether each law would still be proposed, judged by what its first subject's target can call.
        private static func judge(
            _ laws: [Suggestion],
            in layout: SourceLayout,
            built: [BuiltFile],
            views: inout [String: [[FunctionSummary]]]
        ) -> [Bool] {
            var isProposed = laws.map { $0.score.tier != .suppressed }
            let byTarget = Dictionary(grouping: laws.indices) { index in
                laws[index].evidence.first.flatMap { layout.target(of: resolved($0.location.file)) }?.name
            }
            for target in layout.targets {
                guard let indices = byTarget[target.name] else { continue }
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
        /// then the whole package's, as an import works without the dependency being declared.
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

        /// The fingerprint of the law in the file the index recorded, else of one in another file the
        /// package builds. `nil` when there is neither.
        ///
        /// Also `nil` when the recorded file still declares the function but the law isn't proposed
        /// for it: then it didn't move, and a copy elsewhere says nothing about it.
        func fingerprint(of identity: String, _ entry: SemanticIndexEntry, recordedIn file: String?) -> String? {
            let found = copies[identity] ?? []
            // A law about two functions can pair the recorded one with a namesake of the other.
            let own = file.map { file in closest(found.filter { $0.files.contains(file) }) } ?? []
            guard own.isEmpty else { return own.allSatisfy(\.isProposed) ? own.first?.fingerprint : nil }
            let name = String(entry.primaryFunctionName.prefix { $0 != "(" })
            if let file, declared[file]?.contains(name) == true { return nil }
            return found.first { $0.isProposed && $0.files.allSatisfy { layout.target(of: $0) != nil } }?.fingerprint
        }

        /// The copies that stay in one target, else those in code the package builds, else all.
        private func closest(_ candidates: [LawCopy]) -> [LawCopy] {
            let targets = candidates.map { copy in copy.files.map { layout.target(of: $0)?.name } }
            let within = zip(candidates, targets).filter { !$0.1.contains(nil) && Set($0.1).count == 1 }.map(\.0)
            let built = zip(candidates, targets).filter { !$0.1.contains(nil) }.map(\.0)
            return within.isEmpty ? (built.isEmpty ? candidates : built) : within
        }
    }
}
