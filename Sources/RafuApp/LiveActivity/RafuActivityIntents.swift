// The app's copy of the island buttons. The system runs a
// `LiveActivityIntent` in the app process, so this copy does the work; the
// extension declares the same types (same names) only so its views can draw
// `Button(intent:)`. The build compares the two metadata files.
//
// This file imports AppIntents only and uses nothing else of RafuApp, so the
// build's metadata step can compile it alone. Each intent takes no parameter
// (an App Intent parameter arrives empty on macOS) and is not discoverable.
// `perform` gives the type name to `RafuActivityIntentHook`; the controller
// checks the state on screen and does nothing when it does not match.
//
// The names are `RafuActivityIntentAction.intentTypeName` (shared contract).
#if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
    import AppIntents

    /// Set by the Live Activity controller at launch. `nil` (no handler)
    /// makes every button do nothing.
    @MainActor
    enum RafuActivityIntentHook {
        static var handler: (@MainActor (String) async -> Void)?

        static func run(_ type: Any.Type) async {
            await handler?(String(describing: type))
        }
    }

    // MARK: - Request answers: 3 answers x 3 slots

    @available(macOS 27.3, *)
    nonisolated struct RafuAllow0Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuAllow1Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuAllow2Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuAllowSession0Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow for session"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuAllowSession1Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow for session"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuAllowSession2Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow for session"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuDeny0Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Deny"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuDeny1Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Deny"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuDeny2Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Deny"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    // MARK: - Meeting recorder (no intent starts a recording)

    @available(macOS 27.3, *)
    nonisolated struct RafuPauseMeetingIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Pause recording"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuResumeMeetingIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Resume recording"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuStopMeetingIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Stop recording"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    // MARK: - Usage page tabs: page 0 (all agents) ... page 4

    @available(macOS 27.3, *)
    nonisolated struct RafuShowPage0Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Show page"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuShowPage1Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Show page"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuShowPage2Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Show page"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuShowPage3Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Show page"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }

    @available(macOS 27.3, *)
    nonisolated struct RafuShowPage4Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Show page"
        static let isDiscoverable = false
        func perform() async throws -> some IntentResult {
            await RafuActivityIntentHook.run(Self.self)
            return .result()
        }
    }
#endif
