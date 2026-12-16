import CryptoKit
import Darwin
import Foundation

/// The one-shot marker that tells Antigravity (`agy`) at the end of a turn
/// that Ensemble messages wait for it.
///
/// `agy` has no channel push. Rafu's bridge writes one empty marker file
/// when a message waits in the inbox of an `agy` terminal on a live link;
/// the `Stop` hook helper (`rafu-agent-events agy <spool> --message-note`)
/// deletes it and, only when the delete succeeded, prints
/// `{"decision":"continue","reason":"<fixed note>"}`. `agy` then continues
/// the turn and reads the note (hand checks, `agy` 1.5.20).
///
/// The delete is the loop guard: `agy`'s own `continuationActive` stays
/// `false` in every loop, so it cannot stop a forced loop. One marker gives
/// at most one continue; only a new message writes a new marker.
///
/// - The folder is `AgentTrackingPaths.antigravityMessageNotes` (0700).
/// - The file name is the SHA-256 hex of the terminal's
///   `RAFU_CANVAS_TOKEN`. The token itself is never written.
/// - The file is empty (0600). No message text is ever written, and the
///   note is a fixed text.
///
/// A second one-shot marker, the arm marker, asks `agy` at the end of a turn
/// to start Rafu's message waiter (`rafu-wait-messages`,
/// `CanvasBridgeMessageWait`). The bridge writes it only when the route has
/// no waiter and the arm budget permits. Same file name, modes and
/// `O_NOFOLLOW` rule, in its own folder
/// (`AgentTrackingPaths.antigravityWaitNotesDirectory`). With both markers,
/// the hook prints one continue with the message note and the arm sentence.
///
/// Each call is one bounded system call (or a few), with no wait. The bridge
/// calls it off the main actor.
public nonisolated struct AntigravityMessageNote: Equatable, Sendable {
    /// The marker folder.
    public let directory: URL
    /// The arm marker folder, or `nil`: then the arm marker calls do nothing.
    public let waitDirectory: URL?

    public init(directory: URL, waitDirectory: URL? = nil) {
        self.directory = directory
        self.waitDirectory = waitDirectory
    }

    /// The marker folders that belong to `spool`.
    public init(spool: URL) {
        directory = AgentTrackingPaths.antigravityMessageNotesDirectory(forSpool: spool)
        waitDirectory = AgentTrackingPaths.antigravityWaitNotesDirectory(forSpool: spool)
    }

    // MARK: - Fixed texts

    /// The `Stop` reason the note follows: a normal turn end. Every other
    /// reason (an error, a limit, a cancel) gets `{}`.
    public static let turnEndReason = "NO_TOOL_CALL"

    /// The reason text of the continue output. Fixed: no peer text, no
    /// path, no token.
    public static func noteText(entryName: String) -> String {
        "Rafu Ensemble messages wait for you. Call the receive_messages tool of the \(entryName) server now, one message for each call until none waits, and do what the messages ask."
    }

    /// The one line Rafu types at an idle `agy` prompt (the opt-in
    /// automatic line, or the "Deliver" button). One line, no control
    /// characters, no peer text.
    public static func typedLine(entryName: String) -> String {
        "Rafu: Ensemble messages wait. Call the receive_messages tool of the \(entryName) server, one message for each call until none waits."
    }

    /// `{}` and a newline: the neutral output of an `agy` hook.
    public static let emptyOutput = AgentHookHelperPolicy.antigravityActivityOutput

    /// The arm sentence of the `Stop` hook (`CanvasBridgeMessageWait.armText`).
    public static let armText = CanvasBridgeMessageWait.armText

    /// `{"decision":"continue","reason":"<note>"}` and a newline.
    public static func continueOutput(entryName: String) -> Data {
        continueOutput(reason: noteText(entryName: entryName))
    }

    /// The continue object for a turn end that found the message marker, the
    /// arm marker, or both (one continue, never two). `emptyOutput` for none.
    public static func continueOutput(entryName: String, message: Bool, arm: Bool) -> Data {
        switch (message, arm) {
        case (true, true): continueOutput(reason: noteText(entryName: entryName) + " " + armText)
        case (true, false): continueOutput(entryName: entryName)
        case (false, true): continueOutput(reason: armText)
        case (false, false): emptyOutput
        }
    }

    private static func continueOutput(reason: String) -> Data {
        let object: [String: String] = ["decision": "continue", "reason": reason]
        guard
            let data = try? JSONSerialization.data(
                withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return emptyOutput }
        return data + Data("\n".utf8)
    }

    // MARK: - Marker files

    /// The SHA-256 hex of `token`: the marker's file name.
    public static func markerName(token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    public func markerURL(token: String) -> URL {
        Self.markerURL(token: token, in: directory)
    }

    private static func markerURL(token: String, in folder: URL) -> URL {
        folder.appending(path: markerName(token: token), directoryHint: .notDirectory)
    }

    /// Writes the marker for `token`. Creates the folder (0700) when it is
    /// missing; refuses a folder that is a symbolic link. An existing marker
    /// stays. Returns `false` when nothing could be written.
    @discardableResult
    public func arm(token: String) -> Bool {
        Self.arm(token: token, in: directory)
    }

    /// Deletes the marker for `token`. `true` only when this call deleted
    /// it: of two hook runs, only one can win. This is the loop guard.
    public func consume(token: String) -> Bool {
        Self.consume(token: token, in: directory)
    }

    /// Deletes the marker for `token`, if there is one.
    public func clear(token: String) {
        guard !token.isEmpty else { return }
        _ = consume(token: token)
    }

    /// Writes the arm marker for `token` (same rules as `arm`). `false`
    /// with no arm folder.
    @discardableResult
    public func armWait(token: String) -> Bool {
        guard let waitDirectory else { return false }
        return Self.arm(token: token, in: waitDirectory)
    }

    /// Deletes the arm marker for `token`; `true` only when this call
    /// deleted it.
    public func consumeWait(token: String) -> Bool {
        guard let waitDirectory else { return false }
        return Self.consume(token: token, in: waitDirectory)
    }

    /// Deletes the arm marker for `token`, if there is one.
    public func clearWait(token: String) {
        guard !token.isEmpty else { return }
        _ = consumeWait(token: token)
    }

    /// Deletes every marker of both folders: a marker left by a Rafu that
    /// quit or crashed belongs to a terminal that is gone. Bounded to
    /// `maximumMarkers` files for each folder.
    public func clearAll() {
        Self.clearAll(in: directory)
        if let waitDirectory { Self.clearAll(in: waitDirectory) }
    }

    private static func arm(token: String, in folder: URL) -> Bool {
        guard !token.isEmpty, prepareDirectory(folder) else { return false }
        let descriptor = open(
            markerURL(token: token, in: folder).path,
            O_WRONLY | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { return false }
        close(descriptor)
        return true
    }

    private static func consume(token: String, in folder: URL) -> Bool {
        guard !token.isEmpty, !AgentTrackingFileCheck.isSymbolicLink(folder) else {
            return false
        }
        return unlink(markerURL(token: token, in: folder).path) == 0
    }

    private static func clearAll(in folder: URL) {
        guard !AgentTrackingFileCheck.isSymbolicLink(folder),
            let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path)
        else { return }
        for name in names.prefix(maximumMarkers) where isMarkerName(name) {
            unlink(folder.appending(path: name).path)
        }
    }

    /// At most this many markers are removed by one `clearAll`.
    static let maximumMarkers = 4_096

    /// 64 lowercase hex characters.
    static func isMarkerName(_ name: String) -> Bool {
        name.utf8.count == 64
            && name.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
    }

    private static func prepareDirectory(_ directory: URL) -> Bool {
        let fileManager = FileManager.default
        if AgentTrackingFileCheck.isSymbolicLink(directory) { return false }
        do {
            try fileManager.createDirectory(
                at: directory, withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try fileManager.setAttributes(
                [.posixPermissions: 0o700], ofItemAtPath: directory.path)
        } catch {
            return false
        }
        return true
    }

    // MARK: - The `Stop` hook

    /// What the `Stop` hook helper prints for one `payload`. It deletes the
    /// markers only when every rule of
    /// `AgentHookAntigravityInput.messageNoteToken` holds, and prints one
    /// continue output for the markers that this run deleted (the message
    /// note, the arm sentence, or the two in one reason); else `{}`.
    public func stopOutput(payload: Data?, environment: [String: String], entryName: String)
        -> Data
    {
        guard let payload,
            let token = AgentHookAntigravityInput.messageNoteToken(
                payload: payload, environment: environment)
        else { return Self.emptyOutput }
        let message = consume(token: token)
        let arm = consumeWait(token: token)
        return Self.continueOutput(entryName: entryName, message: message, arm: arm)
    }
}
