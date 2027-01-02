import Foundation

/// A file that the tool adds to can't be read, so writing it would lose what is in it.
public struct UnreadableFileError: Error, Equatable, CustomStringConvertible, LocalizedError {

    /// What is wrong, and with which file.
    public let problem: String

    public init(problem: String) {
        self.problem = problem
    }

    public var description: String {
        problem + "\nThe file is left as it is, and nothing was added to it. Fix it, for example by "
            + "resolving a merge conflict, or move it away, and then run the command again."
    }

    public var errorDescription: String? { description }
}
