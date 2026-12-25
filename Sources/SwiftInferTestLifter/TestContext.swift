import Foundation

/// What is known about the code around a test, for telling what the test changes. One is shared by a
/// whole scan, since both parts remember what they have looked up.
struct TestContext {

    /// The types whose methods can change what a `let` holds.
    let references: ReferenceTypes

    /// What the functions that the test calls change.
    let helpers = CalledHelpers()

    /// - Parameter directories: Where the types are declared.
    init(directories: [URL] = []) {
        references = ReferenceTypes(directories: directories)
    }
}
