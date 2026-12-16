// The extension copy of the Live Activity intents. The system runs a
// `LiveActivityIntent` in the app process, so these declarations only give
// the island's buttons a type to name; `perform` does nothing here. The app
// declares a type with exactly the same name for each
// (`RafuActivityIntentAction.intentTypeName`), and the build compares the
// two App Intents metadata files.
//
// An intent cannot carry a parameter on macOS, so each action, and each
// request slot, is its own type. Titles are literals (the metadata step
// reads them at compile time) and equal `RafuActivityIntentAction.title`.
#if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
    import AppIntents

    @available(macOS 27.3, *)
    struct RafuAllow0Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuAllow1Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuAllow2Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuAllowSession0Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow for session"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuAllowSession1Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow for session"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuAllowSession2Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Allow for session"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuDeny0Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Deny"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuDeny1Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Deny"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuDeny2Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Deny"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuPauseMeetingIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Pause recording"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuResumeMeetingIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Resume recording"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuStopMeetingIntent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Stop recording"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuShowPage0Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Show page"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuShowPage1Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Show page"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuShowPage2Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Show page"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuShowPage3Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Show page"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }

    @available(macOS 27.3, *)
    struct RafuShowPage4Intent: LiveActivityIntent {
        static let title: LocalizedStringResource = "Show page"
        static let isDiscoverable = false

        func perform() async throws -> some IntentResult { .result() }
    }
#endif
