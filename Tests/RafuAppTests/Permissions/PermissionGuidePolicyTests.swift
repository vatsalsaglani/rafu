import AppKit
import Foundation
import RafuCore
import Testing

@testable import RafuApp

@Suite("Permission guide policy")
struct PermissionGuidePolicyTests {
    @Test("Status table covers allowed, not allowed, and older copy after update")
    func statusEvaluationTable() {
        let update = AppVersionChange.changed(from: "0.1.30-beta", to: "0.1.31-beta")
        let unchanged = AppVersionChange.unchanged(current: "0.1.31-beta")
        let first = AppVersionChange.firstLaunch(current: "0.1.31-beta")

        #expect(
            PermissionGuidePolicy.status(
                isAllowed: true, allowedInVersion: nil, versionChange: update) == .allowed)
        #expect(
            PermissionGuidePolicy.status(
                isAllowed: true, allowedInVersion: "0.1.30-beta", versionChange: update)
                == .allowed)

        #expect(
            PermissionGuidePolicy.status(
                isAllowed: false, allowedInVersion: nil, versionChange: update) == .notAllowed)
        #expect(
            PermissionGuidePolicy.status(
                isAllowed: false, allowedInVersion: "", versionChange: update) == .notAllowed)

        #expect(
            PermissionGuidePolicy.status(
                isAllowed: false, allowedInVersion: "0.1.30-beta", versionChange: update)
                == .allowedForOlderCopy(previousVersion: "0.1.30-beta"))
        // Still reports older copy on a second launch before the user repairs it.
        #expect(
            PermissionGuidePolicy.status(
                isAllowed: false, allowedInVersion: "0.1.30-beta", versionChange: unchanged)
                == .allowedForOlderCopy(previousVersion: "0.1.30-beta"))
        // Downgrade then re-upgrade back to the same version still triggers on isUpdate.
        #expect(
            PermissionGuidePolicy.status(
                isAllowed: false, allowedInVersion: "0.1.31-beta", versionChange: update)
                == .allowedForOlderCopy(previousVersion: "0.1.31-beta"))
        // Manual revoke inside the same version reads as Not allowed.
        #expect(
            PermissionGuidePolicy.status(
                isAllowed: false, allowedInVersion: "0.1.31-beta", versionChange: unchanged)
                == .notAllowed)
        #expect(
            PermissionGuidePolicy.status(
                isAllowed: false, allowedInVersion: "0.1.31-beta", versionChange: first)
                == .notAllowed)
    }

    @Test("Stored allowed version clears only on same-version revoke")
    func clearStoredVersionRule() {
        let update = AppVersionChange.changed(from: "0.1.30-beta", to: "0.1.31-beta")
        let unchanged = AppVersionChange.unchanged(current: "0.1.31-beta")

        #expect(
            PermissionGuidePolicy.shouldClearStoredVersion(
                isAllowed: false, allowedInVersion: "0.1.31-beta", versionChange: unchanged))
        #expect(
            !PermissionGuidePolicy.shouldClearStoredVersion(
                isAllowed: false, allowedInVersion: "0.1.30-beta", versionChange: unchanged))
        #expect(
            !PermissionGuidePolicy.shouldClearStoredVersion(
                isAllowed: false, allowedInVersion: "0.1.31-beta", versionChange: update))
        #expect(
            !PermissionGuidePolicy.shouldClearStoredVersion(
                isAllowed: true, allowedInVersion: "0.1.31-beta", versionChange: unchanged))
    }

    @Test("Every permission state has a clear word and a distinct icon")
    func stateWordsAndIcons() {
        let allowed = PermissionGuidePolicy.presentation(for: .allowed)
        let notAllowed = PermissionGuidePolicy.presentation(for: .notAllowed)
        let older = PermissionGuidePolicy.presentation(
            for: .allowedForOlderCopy(previousVersion: "0.1.30-beta"))

        #expect(allowed.word == "Allowed")
        #expect(notAllowed.word == "Not allowed")
        #expect(older.word == "Allowed for an older copy of Rafu")
        #expect(Set([allowed.symbolName, notAllowed.symbolName, older.symbolName]).count == 3)

        let micAllowed = PermissionGuidePolicy.microphonePresentation(for: .allowed)
        let micNotAsked = PermissionGuidePolicy.microphonePresentation(for: .notAsked)
        let micDenied = PermissionGuidePolicy.microphonePresentation(for: .denied)
        #expect(micAllowed.word == "Allowed")
        #expect(micNotAsked.word == "Not requested")
        #expect(micDenied.word == "Not allowed")
        #expect(
            Set([micAllowed.symbolName, micNotAsked.symbolName, micDenied.symbolName]).count == 3)

        let managed = PermissionGuidePolicy.managedInSystemSettingsPresentation
        #expect(!managed.word.isEmpty)
        #expect(!managed.symbolName.isEmpty)
    }

    @Test("Mandatory security, helper-app, and confirmation strings match the brief")
    func requiredCopy() {
        #expect(
            PermissionGuidePolicy.terminalRiskNotice
                == "Each program that runs in a Rafu terminal can use this permission.")
        #expect(PermissionGuidePolicy.helperAppNote.contains("helper app"))

        let restart = PermissionGuidePolicy.restartConfirmation()
        #expect(restart.title == "Restart Rafu?")
        #expect(restart.message == "All terminals and agents in Rafu stop.")

        let reset = PermissionGuidePolicy.resetConfirmation(
            for: .accessibility, appName: "Rafu")
        #expect(reset.title == "Remove the old Accessibility entry?")
        #expect(reset.confirmButtonTitle == "Remove Old Entry")

        func texts(_ permission: ManagedPermission, _ status: PermissionRowStatus) -> [String] {
            let guide = PermissionGuidePolicy.guide(
                for: permission, status: status, needsRestart: false, hasOpenedList: false,
                appName: "Rafu")
            #expect(guide.steps.map(\.number) == Array(1...guide.steps.count))
            return guide.steps.flatMap { [$0.title, $0.text, $0.spokenTitle] }
                + [guide.doneTitle, guide.doneText, guide.progressText]
        }
        let oldSteps = texts(.accessibility, .allowedForOlderCopy(previousVersion: "0.1.30-beta"))
        #expect(
            oldSteps.contains(
                "Select Rafu in the list and click the minus button. Then drag this icon into the list."
            ))
        let screenSteps = texts(.screenRecording, .notAllowed)
        #expect(screenSteps.contains("Restart Rafu"))
        let axSteps = texts(.accessibility, .notAllowed)
        #expect(!axSteps.contains { $0.contains("Restart Rafu") })
        #expect(axSteps.contains { $0.contains("click the plus button and select Rafu") })

        // Never leak internal names into user-visible strings.
        let visibleStrings =
            [
                PermissionGuidePolicy.terminalRiskNotice,
                PermissionGuidePolicy.helperAppNote,
                PermissionGuidePolicy.screenRecordingRestartNote,
                PermissionGuidePolicy.automationDescription,
                PermissionGuidePolicy.microphoneDescription,
                PermissionGuidePolicy.systemAudioDescription,
                restart.title,
                restart.message,
            ] + oldSteps + screenSteps + axSteps
        for text in visibleStrings {
            #expect(!text.contains("Canvas"))
            #expect(!text.contains("Conductor"))
        }
    }

    @Test("The guide opens one step for each state, and the restart from step 2 on")
    func guideStates() {
        func guide(
            _ permission: ManagedPermission, _ status: PermissionRowStatus, restart: Bool = false,
            opened: Bool = false
        ) -> PermissionGuide {
            PermissionGuidePolicy.guide(
                for: permission, status: status, needsRestart: restart, hasOpenedList: opened,
                appName: "Rafu Lightning")
        }
        let older = PermissionRowStatus.allowedForOlderCopy(previousVersion: "0.1.30-beta")

        for status in [PermissionRowStatus.notAllowed, older] {
            let start = guide(.accessibility, status)
            #expect(start.steps.map(\.state) == [.current, .next])
            #expect(start.steps.map(\.isOpen) == [true, false])
            #expect(start.progressText == "Step 1 of 2")
            #expect(!start.isComplete)
            #expect(
                guide(.accessibility, status, opened: true).steps.map(\.state) == [.done, .current])
        }
        #expect(guide(.accessibility, .allowed).isComplete)

        let second = guide(.screenRecording, .notAllowed, opened: true)
        #expect(second.steps.map(\.state) == [.done, .current, .next])
        // macOS can give the old answer until the restart.
        #expect(second.steps.map(\.isOpen) == [false, true, true])
        let restart = guide(.screenRecording, .allowed, restart: true, opened: true)
        #expect(restart.steps.map(\.state) == [.done, .done, .current])
        #expect(restart.steps.last?.text.contains("stops all terminals and agents") == true)
        let done = guide(.screenRecording, .allowed)
        #expect(done.isComplete && done.steps.allSatisfy { !$0.isOpen })
        #expect(done.doneTitle == "Rafu Lightning has Screen Recording permission.")
        #expect(
            PermissionGuidePolicy.presentation(for: .allowed, needsRestart: true).word
                == "Restart needed")
        #expect(
            PermissionGuidePolicy.presentation(for: .notAllowed, needsRestart: true).word
                == "Not allowed")
    }

    @Test("System Settings URLs target the exact Privacy & Security panes")
    func systemSettingsURLs() {
        #expect(
            SystemPermissionAnchor.accessibility.settingsURL.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
        #expect(
            SystemPermissionAnchor.screenRecording.settingsURL.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")
        #expect(
            SystemPermissionAnchor.automation.settingsURL.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")
        #expect(
            SystemPermissionAnchor.microphone.settingsURL.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        #expect(
            SystemPermissionAnchor.systemAudio.settingsURL.absoluteString
                == "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture")
        #expect(
            SystemPermissionAnchor.notifications.settingsURL.absoluteString
                == "x-apple.systempreferences:com.apple.Notifications-Settings.extension")
    }

    @Test("tccutil reset command uses argument array and current bundle id only")
    func tccResetCommandArguments() {
        let ax = PermissionGuidePolicy.tccResetCommand(
            for: .accessibility,
            bundleIdentifier: "dev.vatsalsaglani.rafu.lightning")
        #expect(ax?.executableURL.path == "/usr/bin/tccutil")
        #expect(ax?.arguments == ["reset", "Accessibility", "dev.vatsalsaglani.rafu.lightning"])

        let screen = PermissionGuidePolicy.tccResetCommand(
            for: .screenRecording,
            bundleIdentifier: "dev.vatsalsaglani.rafu")
        #expect(screen?.executableURL.path == "/usr/bin/tccutil")
        #expect(screen?.arguments == ["reset", "ScreenCapture", "dev.vatsalsaglani.rafu"])

        #expect(
            PermissionGuidePolicy.tccResetCommand(for: .accessibility, bundleIdentifier: nil) == nil
        )
        #expect(
            PermissionGuidePolicy.tccResetCommand(for: .accessibility, bundleIdentifier: "") == nil)
        #expect(
            PermissionGuidePolicy.tccResetCommand(for: .screenRecording, bundleIdentifier: "   ")
                == nil)
    }

    @Test("Relaunch command waits for the process id and passes the path as an argument")
    func relaunchCommandArguments() {
        let bundleURL = URL(fileURLWithPath: "/Applications/Rafu Lightning.app")
        let command = PermissionGuidePolicy.relaunchCommand(
            bundleURL: bundleURL, processIdentifier: 4321)
        #expect(command?.executableURL.path == "/bin/sh")
        #expect(
            command?.arguments == [
                "-c", AppRelauncher.script, "rafu-relaunch", "4321",
                "/Applications/Rafu Lightning.app",
            ])
        // The wait is by process id, not by a fixed sleep.
        #expect(AppRelauncher.script.contains("kill -0"))
        #expect(!(command?.arguments.contains(#"sleep 1; open "$0""#) ?? true))

        let rawBinary = URL(fileURLWithPath: "/tmp/.build/debug/RafuApp")
        #expect(PermissionGuidePolicy.relaunchCommand(bundleURL: rawBinary) == nil)
    }

    @Test("Guide panel origin places the panel inside the top-trailing corner")
    func guidePanelOrigin() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 900)
        let origin = PermissionGuidePanelGeometry.origin(
            visibleFrame: visible, size: PermissionGuidePanelGeometry.size)
        #expect(
            origin.x
                == (visible.maxX - PermissionGuidePanelGeometry.size.width
                - PermissionGuidePanelGeometry.edgeMargin).rounded())
        #expect(
            origin.y
                == (visible.maxY - PermissionGuidePanelGeometry.size.height
                - PermissionGuidePanelGeometry.edgeMargin).rounded())
    }

    @MainActor
    @Test("Bundle drag item carries the app bundle file URL")
    func dragItemProvidesBundleURL() {
        let url = URL(fileURLWithPath: "/Applications/Rafu.app")
        let icon = NSImage(size: NSSize(width: 40, height: 40))
        let item = PermissionBundleDragNSView.makeDraggingItem(
            bundleURL: url, icon: icon, frame: NSRect(x: 0, y: 0, width: 40, height: 40))
        let draggedURL = item.item as? URL
        #expect(draggedURL == url)
    }
}
