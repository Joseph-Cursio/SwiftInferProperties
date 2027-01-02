Feature: Functions that depend on the world outside aren't suggested
  A property test calls a function hundreds of times with made-up values, and the rule must hold each time. That can't
  work for a function that reads the clock, and it does harm with one that deletes files. So discover looks at what a
  function's code calls, and leaves such functions out.

  # By name and type, discover would suggest every `normalize` and the like here: see templates/idempotence.feature. Each
  # scenario also has a function that is suggested, to show that discover did look.

  Rule: A function whose answer comes from outside is left out

    Scenario Outline: A function that reads <what> is left out
      Given the Swift file:
        """swift
        import Foundation

        public enum Text {
            public static func normalize(_ text: String) -> String {
                <code> ? text : text.lowercased()
            }
            public static func trimmed(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions   |
        | idempotence | trimmed(_:) |

      Examples:
        | what                | code                                           |
        | the clock           | Date() > .distantFuture                        |
        | the user's calendar | Calendar.current.firstWeekday == 1             |
        | a random number     | Int.random(in: 0...1) == 1                     |
        | the file system     | FileManager.default.fileExists(atPath: text)   |
        | standard input      | FileHandle.standardInput.availableData.isEmpty |
        | saved settings      | UserDefaults.standard.bool(forKey: text)       |

      # The reference lists these beside the ones above, as calls that rule a suggestion out. Each function is suggested
      # as Strong, with no word about the call, and `--effect-annotations` says that it is deterministic.
      # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/843
      @wip
      Examples: Calls the reference promises
        | what                                       | code                                             |
        | the environment                            | ProcessInfo.processInfo.environment["CI"] == nil |
        | the environment with getenv                | getenv("CI") == nil                              |
        | a date the way the user's region writes it | DateFormatter().date(from: text) == nil          |

    Scenario: A function that calls another by its bare name, as in `isLate()`, is left out if that reads the clock
      Given the Swift file:
        """swift
        import Foundation

        func isLate() -> Bool { Date() > .distantFuture }
        func plain(_ text: String) -> String { text.lowercased() }

        public func normalize(_ text: String) -> String { isLate() ? text : text.lowercased() }
        public func sanitize(_ text: String) -> String { plain(text) }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions    |
        | idempotence | sanitize(_:) |

    # The call is followed only one step, and only if it is written with the bare name and `isLate` can't throw.
    # `Clock.isLate()`, a method of a value, a function that calls `isLate()` in turn, and an `isLate()` marked `throws`
    # are not followed, and nothing says so. Should they be?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/899
    @undecided
    Scenario: A function that reads the clock through another type's function is still suggested
      Given the Swift file:
        """swift
        import Foundation

        enum Clock { static func isLate() -> Bool { Date() > .distantFuture } }

        public func normalize(_ text: String) -> String { Clock.isLate() ? text : text.lowercased() }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     | score | tier   |
        | idempotence | normalize(_:) | 70    | Likely |

    # `Date(timeIntervalSince1970:)` gives the same date for the same number, and reads no clock. Telling such forms from
    # those that do, `Date(timeIntervalSinceNow:)` among them, is a list to keep right, and a mistake in it would suggest
    # a rule that can't hold.
    Scenario Outline: A function that makes <what> is left out too, to be on the safe side
      Given the Swift file:
        """swift
        import Foundation

        public enum Text {
            public static func normalize(_ text: String) -> String {
                <code> ? text : text.lowercased()
            }
            public static func trimmed(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions   |
        | idempotence | trimmed(_:) |

      Examples:
        | what                                 | code                                                        |
        | a date from a number                 | Date(timeIntervalSince1970: 0) > .distantFuture             |
        | a date from another date             | Date(timeInterval: 1, since: .distantPast) > .distantFuture |
        | a date that is always the same       | Date.distantPast > .distantFuture                           |
        | a date some seconds from now         | Date(timeIntervalSinceNow: 1) > .distantFuture              |
        | a unique identifier (UUID) from text | UUID(uuidString: text) == nil                               |

  Rule: A function that changes something outside is left out

    Scenario Outline: A function that <does what> is left out
      Given the Swift file:
        """swift
        import Foundation

        public enum Text {
            nonisolated(unsafe) static var calls = 0

            public static func normalize(_ text: String) -> String {
                <code>
                return text.lowercased()
            }
            public static func trimmed(_ text: String) -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule        | functions   |
        | idempotence | trimmed(_:) |

      Examples:
        | does what                | code                                                 |
        | prints                   | print(text)                                          |
        | deletes a file           | try? FileManager.default.removeItem(atPath: text)    |
        | saves a setting          | UserDefaults.standard.set(text, forKey: "last")      |
        | counts with `Self.calls` | Self.calls += 1                                      |

      # Each is suggested as Strong. `swift-infer verify` then runs the function on 2,000 made-up texts and reports that
      # the rule holds. If the code gives the full path of a file, that file is written over each time. A bare name such
      # as `notes.txt` ends up in the folder that `verify` works in.
      # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/842
      @wip
      Examples: Writing a file
        | does what                           | code                                                                    |
        | writes a file with `write(toFile:)` | try? text.write(toFile: "notes.txt", atomically: true, encoding: .utf8) |
        | writes a file with `write(to:)`     | try? Data(text.utf8).write(to: URL(filePath: "notes.txt"))              |

      # The same counter as `Self.calls` above, written as Swift allows inside the type. Only the longer spelling is
      # seen.
      # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/843
      @wip
      Examples: The shorter way to write to a static variable
        | does what           | code       |
        | counts with `calls` | calls += 1 |

    Scenario Outline: A function that <does what> is left out when it can throw, too
      Given the Swift file:
        """swift
        import Foundation

        public enum Text {
            nonisolated(unsafe) static var calls = 0

            public static func normalize(_ text: String) throws -> String {
                <code>
                return text.lowercased()
            }
            public static func trimmed(_ text: String) throws -> String { text.lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions   |
        | idempotence | trimmed(_:) |

      Examples:
        | does what                       | code                                                           |
        | deletes a file                  | try FileManager.default.removeItem(atPath: text)               |
        | writes to standard error        | FileHandle.standardError.write(Data(text.utf8))                |
        | reads a file                    | _ = try String(contentsOf: URL(filePath: text))                |
        | saves a setting                 | UserDefaults.standard.set(text, forKey: "last")                |
        | opens a web page                | URLSession.shared.dataTask(with: URL(filePath: text)).resume() |
        | prints                          | print(text)                                                    |
        | writes to the log               | NSLog(text)                                                    |
        | reads the clock with `Date.now` | if Date.now > .distantFuture { return text }                   |
        | reads the user's calendar       | if Calendar.current.firstWeekday == 1 { return text }          |
        | counts with `Self.calls`        | Self.calls += 1                                                |

    # The calls of `check` can't be followed, and say nothing about what it does. Leaving such functions out would cost
    # every `encode(to:)` its round trip, and nearly all code that throws has such a call.
    Scenario: A function that only passes on an error from code that can't be followed is suggested
      Given the Swift file:
        """swift
        public enum Text {
            public static func normalize(_ text: String) throws -> String { try Rules.check(text).lowercased() }
        }
        """
      When I run "swift-infer discover --target Demo"
      Then it suggests:
        | rule        | functions     |
        | idempotence | normalize(_:) |

    # An accepted `input-totality` test tries random input to see that nothing crashes, so it would run such a function.
    Scenario: Code that reads text and deletes a file isn't tried with random text, though it can throw
      Given the Swift file:
        """swift
        import Foundation

        public func parse(_ text: String) throws -> Int {
            try FileManager.default.removeItem(atPath: text)
            return text.count
        }

        public func parseAge(_ text: String) throws -> Int { try Ages.check(Int(text)!) }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it suggests:
        | rule           | functions    |
        | input-totality | parseAge(_:) |

  Rule: `--effect-annotations` lists the functions that touch nothing outside, for you to mark as pure

    Scenario: A function that only works on its argument is listed, and one that prints isn't
      Given the Swift file:
        """swift
        public func initial(of name: String) -> String { String(name.prefix(1)) }

        public func announce(_ name: String) -> Int {
            print(name)
            return name.count
        }
        """
      When I run "swift-infer discover --target Demo --effect-annotations"
      Then it says "Pure-effect annotations (1 function):"
      And it says "• initial(of:)  (String) -> String"
      And it says "add: /// @lint.effect pure"

    # `save` is listed too, for having "no side effects".
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/842
    @wip
    Scenario: A function that writes a file isn't listed
      Given the Swift file:
        """swift
        import Foundation

        public func initial(of name: String) -> String { String(name.prefix(1)) }

        public func save(_ name: String) -> Int {
            try? name.write(toFile: "name.txt", atomically: true, encoding: .utf8)
            return name.count
        }
        """
      When I run "swift-infer discover --target Demo --effect-annotations"
      Then it says "Pure-effect annotations (1 function):"

  Rule: A function that is left out isn't mentioned

    # The reference says that the call is named, "so the developer can see why the suggestion was vetoed", and also that
    # a suppressed suggestion is never shown. The PRD leaves `--show-suppressed` for later. Should there be a way to see
    # what was left out, and why?
    # https://github.com/Joseph-Cursio/SwiftInferProperties/issues/845
    @undecided
    Scenario: Nothing says which function was left out, or why
      Given the Swift file:
        """swift
        import Foundation

        public func normalize(_ text: String) -> String { Date() > .distantFuture ? text : text.lowercased() }
        """
      When I run "swift-infer discover --target Demo --include-possible"
      Then it says "0 suggestions."
      And it doesn't say "normalize"
