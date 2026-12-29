import Foundation
import Testing

@testable import RafuApp

@Suite("Settings: the Permissions page")
struct PermissionsPageTests {
    private let rows: [SettingsRowID] = [
        .accessibility, .screenRecording, .automation, .microphonePermission,
        .systemAudioPermission, .notificationsPermission,
    ]

    private func card(
        _ row: SettingsRowID, _ change: (inout PermissionPageState) -> Void = { _ in }
    ) throws -> PermissionCardContent {
        var state = PermissionPageState()
        change(&state)
        return try #require(PermissionCardContent.content(row, state: state))
    }

    @Test("Accessibility and Screen Recording have one main button for each state")
    func managedCards() throws {
        let older = PermissionRowStatus.allowedForOlderCopy(previousVersion: "0.1.30-beta")
        #expect(try card(.accessibility).step == .giveAccess)
        #expect(try card(.accessibility).next.contains("guide beside System Settings"))
        #expect(try card(.accessibility) { $0.accessibility = older }.step == .repair)
        #expect(
            try card(.accessibility) { $0.accessibility = older }.next.contains("older copy"))
        let allowed = try card(.accessibility) { $0.accessibility = .allowed }
        #expect(allowed.step == nil)
        #expect(allowed.next == "Programs in Rafu terminals can use it now.")

        #expect(try card(.screenRecording).step == .giveAccess)
        #expect(try card(.screenRecording).next.contains("after you restart Rafu"))
        #expect(try card(.screenRecording) { $0.screenRecording = .allowed }.step == nil)
        let restart = try card(.screenRecording) {
            $0.screenRecording = .allowed
            $0.needsRestart = true
        }
        #expect(restart.step == .restart)
        #expect(restart.status.word == "Restart needed")
        #expect(restart.next == "After the restart: agents can take screenshots.")
        // The restart belongs to Screen Recording only.
        #expect(
            try card(.accessibility) {
                $0.accessibility = .allowed
                $0.needsRestart = true
            }.step == nil)
    }

    @Test("Microphone and Notifications ask macOS only when it was not asked")
    func askedCards() throws {
        for (access, step) in [
            (SystemMicrophoneAccess.notAsked, PermissionCardContent.Step?.some(.askMacOS)),
            (.allowed, nil), (.denied, nil),
        ] {
            let microphone = try card(.microphonePermission) { $0.microphone = access }
            let notifications = try card(.notificationsPermission) { $0.notifications = access }
            #expect(microphone.step == step)
            #expect(notifications.step == step)
            #expect(microphone.status == notifications.status)
        }
        #expect(
            try card(.microphonePermission) { $0.microphone = .denied }.next
                == "Turn it on in System Settings.")
        // No answer of macOS: no button and no wrong state.
        let unknown = try card(.notificationsPermission)
        #expect(unknown.step == nil)
        #expect(unknown.status.word == "Check in System Settings")
    }

    @Test("Automation and System Audio say that macOS gives no state")
    func unknownCards() throws {
        for row in [SettingsRowID.automation, .systemAudioPermission] {
            let content = try card(row)
            #expect(content.step == nil)
            #expect(content.status.word == "Check in System Settings")
            #expect(content.purpose.contains("macOS has no status check"))
        }
    }

    @Test("Each card says who uses the permission and where its settings are")
    func uses() throws {
        for row in rows {
            let content = try card(row)
            #expect(!content.uses.isEmpty && !content.purpose.isEmpty && !content.next.isEmpty)
            let all = content.uses.map(\.text) + [content.purpose, content.next]
            #expect(all.allSatisfy { !$0.contains("Canvas") && !$0.contains("Conductor") })
        }
        #expect(try card(.microphonePermission).uses.map(\.page) == [.voice, .meetings])
        #expect(try card(.systemAudioPermission).uses.map(\.page) == [.meetings])
        for row in [SettingsRowID.accessibility, .screenRecording] {
            #expect(
                row.info.marks().contains(.risk("Each program in a Rafu terminal can use it")))
        }
        #expect(PermissionCardContent.content(.fullDiskAccess, state: .init()) == nil)
    }

    /// The page asks before a reset and before a restart, and it reads the
    /// states only while it shows.
    @Test("The page keeps its confirmations and reads only while it shows")
    func source() throws {
        func source(_ path: String) throws -> String {
            try String(contentsOf: SettingsSourceRoot.url.appending(path: path), encoding: .utf8)
        }
        for path in [
            "Permissions/PermissionsSettingsSection.swift",
            "Permissions/PermissionGuidePanel.swift",
        ] {
            let text = try source(path)
            #expect(text.contains("PermissionGuidePolicy.resetConfirmation("))
            #expect(text.contains("PermissionGuidePolicy.restartConfirmation()"))
        }
        let page = try source("Permissions/PermissionsSettingsSection.swift")
        #expect(page.contains(".onSettingsPageActive {"))
        #expect(!page.contains("didBecomeActiveNotification"))
    }
}
