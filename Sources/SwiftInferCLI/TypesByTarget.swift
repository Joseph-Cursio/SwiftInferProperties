import Foundation
import PropertyLawCore
import SwiftInferCore
import SwiftInferTemplates

/// The types and aliases that the code of each target declares, read when one of its laws is judged.
final class TypesByTarget {
    typealias Types = (names: ScannedTypeNames, shapes: [String: TypeShape])

    private let artifacts: TemplateRegistry.DiscoverArtifacts
    private let resolver: SourceModuleResolver
    private var modules: [String: String?] = [:]
    private var read: [String?: Types] = [:]

    init(_ artifacts: TemplateRegistry.DiscoverArtifacts, packageRoot: URL?) {
        self.artifacts = artifacts
        resolver = SourceModuleResolver(packageRoot: packageRoot)
    }

    func types(seenFrom file: String) -> Types {
        let module = module(of: file)
        if let types = read[module] { return types }
        // An extension in another target can make the type `Equatable`.
        let decls = artifacts.typeDecls.filter { $0.kind == .extension || self.module(of: $0.location.file) == module }
        let aliases = artifacts.aliasesByFile.filter { self.module(of: $0.key) == module }.map(\.value)
        let types = (
            names: ScannedTypeNames(
                typeDecls: decls, aliases: TypeAliasMap.merged(aliases), modules: Set([module].compactMap(\.self))
            ),
            shapes: Dictionary(uniqueKeysWithValues: TypeShapeBuilder.shapes(from: decls).map { ($0.name, $0) })
        )
        read[module] = types
        return types
    }

    private func module(of file: String) -> String? {
        if let known = modules[file] { return known }
        let module = resolver.module(forSourceFile: file)
        modules[file] = .some(module)
        return module
    }
}
