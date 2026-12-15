// The only file in RafuApp that calls ActivityKit. Compiled only with the
// macOS 27.3 SDK (ActivityKit 313.3) and not with `-DRAFU_NO_LIVE_ACTIVITY`.
// Every use has an availability guard, so the linker loads ActivityKit
// weakly and the app still runs on macOS 15.
#if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
    @preconcurrency import ActivityKit
    import Foundation
    import RafuWidgetShared
    import os

    @available(macOS 27.3, *)
    @MainActor
    final class ActivityKitBackend: RafuActivityBackend {
        private static let log = Logger(
            subsystem: "dev.vatsalsaglani.rafu", category: "live-activity")

        private var activity: Activity<RafuActivityAttributes>?
        private var watchTask: Task<Void, Never>?

        var isSupported: Bool { true }
        var hasActivity: Bool { activity != nil }
        var onSystemEnd: (@MainActor () -> Void)?

        func endAll() async {
            let stale = Activity<RafuActivityAttributes>.activities
            for old in stale {
                await old.end(nil, dismissalPolicy: .immediate)
            }
            if !stale.isEmpty {
                Self.log.notice("ended \(stale.count, privacy: .public) old activities")
            }
        }

        func start(_ state: RafuActivityState, staleDate: Date?) throws(RafuActivityStartFailure) {
            do {
                let started = try Activity.request(
                    attributes: RafuActivityAttributes(),
                    content: ActivityContent(state: state, staleDate: staleDate), pushType: nil)
                activity = started
                watch(started)
                Self.log.notice(
                    "started, scene \(state.scene.rawValue, privacy: .public)")
            } catch let error as ActivityAuthorizationError {
                let failure = Self.failure(error)
                Self.log.error("request failed: \(String(describing: error), privacy: .public)")
                throw failure
            } catch {
                Self.log.error("request failed: \(type(of: error), privacy: .public)")
                throw .other(String(describing: type(of: error)))
            }
        }

        func update(_ state: RafuActivityState, staleDate: Date?, alert: RafuActivityAlert?) async {
            guard let activity else { return }
            let configuration = alert.map {
                AlertConfiguration(
                    title: LocalizedStringResource(stringLiteral: $0.title),
                    body: LocalizedStringResource(stringLiteral: $0.body), sound: .default)
            }
            await activity.update(
                ActivityContent(state: state, staleDate: staleDate),
                alertConfiguration: configuration)
        }

        func detach() -> (@MainActor () async -> Void)? {
            guard let ending = activity else { return nil }
            activity = nil
            watchTask?.cancel()
            watchTask = nil
            return {
                await ending.end(nil, dismissalPolicy: .immediate)
                Self.log.notice("ended")
            }
        }

        /// Reports an end that Rafu did not ask for: macOS ended the
        /// activity, or the user dismissed it.
        private func watch(_ watched: Activity<RafuActivityAttributes>) {
            watchTask?.cancel()
            let id = watched.id
            watchTask = Task { @MainActor [weak self] in
                for await state in watched.activityStateUpdates {
                    guard !Task.isCancelled else { return }
                    switch state {
                    case .ended, .dismissed:
                        guard let self, self.activity?.id == id else { return }
                        self.activity = nil
                        self.watchTask = nil
                        Self.log.notice("ended by the system")
                        self.onSystemEnd?()
                        return
                    default:
                        continue
                    }
                }
            }
        }

        private static func failure(_ error: ActivityAuthorizationError)
            -> RafuActivityStartFailure
        {
            switch error {
            case .visibility: .visibility
            case .denied: .denied
            case .unsupportedTarget: .unsupportedTarget
            case .globalMaximumExceeded, .targetMaximumExceeded: .tooMany
            default: .other(String(describing: error))
            }
        }
    }
#endif
