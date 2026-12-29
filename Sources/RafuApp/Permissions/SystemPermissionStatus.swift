import AVFoundation
import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// System permission queries and click-triggered macOS requests behind a
/// protocol so tests can inject a fake without touching TCC.
nonisolated protocol SystemPermissionStatus: Sendable {
    func isAccessibilityAllowed() -> Bool
    func isScreenRecordingAllowed() -> Bool
    func microphoneAccess() -> SystemMicrophoneAccess

    /// Prompts macOS for Accessibility (`AXIsProcessTrustedWithOptions` with
    /// the prompt option). Call only from an explicit button click.
    @MainActor @discardableResult
    func requestAccessibility() -> Bool

    /// Prompts macOS for Screen Recording (`CGRequestScreenCaptureAccess`).
    /// Call only from an explicit button click.
    @MainActor @discardableResult
    func requestScreenRecording() -> Bool

    /// Requests Microphone access. Call only from an explicit button click.
    func requestMicrophone() async -> Bool

    /// Whether macOS shows notifications of Rafu, or `nil` when it cannot
    /// tell. It never asks.
    func notificationAccess() async -> SystemMicrophoneAccess?

    /// Requests notifications. Call only from an explicit button click.
    func requestNotifications() async
}

/// Live macOS implementation of `SystemPermissionStatus`.
nonisolated struct LiveSystemPermissionStatus: SystemPermissionStatus {
    /// Documented Core Foundation key string for `kAXTrustedCheckOptionPrompt`,
    /// avoiding Swift 6 concurrency diagnostics on the C global symbol.
    private static let axTrustedCheckOptionPromptKey = "AXTrustedCheckOptionPrompt"

    func isAccessibilityAllowed() -> Bool {
        AXIsProcessTrusted()
    }

    func isScreenRecordingAllowed() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    func microphoneAccess() -> SystemMicrophoneAccess {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .allowed
        case .notDetermined: .notAsked
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    @MainActor @discardableResult
    func requestAccessibility() -> Bool {
        let options = [Self.axTrustedCheckOptionPromptKey as CFString: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    @MainActor @discardableResult
    func requestScreenRecording() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    func requestMicrophone() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    func notificationAccess() async -> SystemMicrophoneAccess? {
        await SystemTerminalAttentionNotifier.access()
    }

    func requestNotifications() async {
        await SystemTerminalAttentionNotifier.request()
    }
}

/// Result of running a short system utility such as `/usr/bin/tccutil`.
nonisolated struct PermissionCommandOutcome: Equatable, Sendable {
    let terminationStatus: Int32
    var succeeded: Bool { terminationStatus == 0 }
}

/// Side-effecting system actions used by `PermissionGuideStore`, behind a
/// protocol so tests can verify argument arrays, URLs, and termination order
/// without executing `tccutil`, opening System Settings, or quitting the app.
nonisolated protocol PermissionSystemActions: Sendable {
    func runCommand(_ command: PermissionProcessCommand) async throws -> PermissionCommandOutcome
    func launchDetached(_ command: PermissionProcessCommand) throws
    @MainActor func openURL(_ url: URL)
    @MainActor func revealInFinder(_ url: URL)
    @MainActor func terminateApp()
}

/// Live macOS implementation of `PermissionSystemActions`.
nonisolated struct LivePermissionSystemActions: PermissionSystemActions {
    func runCommand(_ command: PermissionProcessCommand) async throws -> PermissionCommandOutcome {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = command.executableURL
            process.arguments = command.arguments
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            process.terminationHandler = { finished in
                continuation.resume(
                    returning: PermissionCommandOutcome(
                        terminationStatus: finished.terminationStatus))
            }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
    }

    func launchDetached(_ command: PermissionProcessCommand) throws {
        let process = Process()
        process.executableURL = command.executableURL
        process.arguments = command.arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
    }

    @MainActor
    func openURL(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    @MainActor
    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    @MainActor
    func terminateApp() {
        NSApp.terminate(nil)
    }
}
