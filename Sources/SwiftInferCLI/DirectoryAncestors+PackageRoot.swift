import Foundation
import SwiftInferCore

extension DirectoryAncestors {

    /// The nearest directory with a `Package.swift`, from `directory` upwards.
    ///
    /// Every command starts from the working directory, and that can be deleted while the shell is still in it.
    /// It has no absolute path then, and a loop that climbs to `/` never ends. `chain(from:)` always does.
    static func packageRoot(
        above directory: URL,
        fileSystem: FileSystemReader = DefaultFileSystemReader()
    ) -> URL? {
        nearest(from: directory) { candidate in
            fileSystem.fileExists(atPath: candidate.appendingPathComponent("Package.swift").path)
        }
    }
}
