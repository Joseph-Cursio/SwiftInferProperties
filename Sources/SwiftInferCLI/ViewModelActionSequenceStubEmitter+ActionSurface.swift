import PropertyLawCore
import SwiftInferCore

extension ViewModelActionSequenceStubEmitter {

    /// The actions the stub drives, and the ones it only names, each with its reason.
    struct ActionSurface {
        private(set) var driven: [ViewModelAction] = []
        private(set) var uncallable: [String] = []
        private(set) var nonGeneratable: [String] = []

        init(_ inputs: Inputs) {
            for action in inputs.actions {
                let name = ActionCoverage.displayName(of: action, among: inputs.actions)
                if let reason = Self.reasonUncallable(action, isImported: inputs.userModuleName != nil) {
                    uncallable.append("\(name) (\(reason))")
                } else if Self.isGeneratable(action) {
                    driven.append(action)
                } else {
                    nonGeneratable.append("\(name) (non-generatable payload)")
                }
            }
        }

        private static func reasonUncallable(_ action: ViewModelAction, isImported: Bool) -> String? {
            if let effect = ViewModelActionEnumEmitter.skipReason(for: action) { return effect.rawValue }
            // A model compiled into the stub's own target is called without an import.
            let order: [ViewModelActionObstacle] = [
                .notCompiled, .unavailable, .startsTask, .notPublic, .mainActor, .globalActor,
            ]
            return order.first { action.obstacles.contains($0) && (isImported || $0 != .notPublic) }?.rawValue
        }

        /// Payload-free, or one raw scalar the kit can draw.
        private static func isGeneratable(_ action: ViewModelAction) -> Bool {
            action.parameters.isEmpty
                || (action.parameters.count == 1 && RawType(typeName: action.parameters[0].typeText) != nil)
        }
    }
}
