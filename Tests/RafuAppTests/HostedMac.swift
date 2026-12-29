import AppKit
import SwiftUI

/// What a hosted CI Mac says about its settings: Reduce Transparency and Reduce
/// Motion are on, and scroll bars always show. The Mac of a developer usually
/// says the opposite, so a test that looks at a drawing can pass on one only.
///
/// `RAFU_TEST_HOSTED_MAC=1 ./script/test.sh --filter ...` gives the answers of
/// the hosted Mac to the tests that use the rigs below. It changes only the test
/// process, never the settings of the Mac.
@MainActor
enum HostedMac {
    static func simulateIfAsked() { _ = simulation }

    private static let simulation: Void = {
        guard ProcessInfo.processInfo.environment["RAFU_TEST_HOSTED_MAC"] != nil else { return }
        for name in [
            "accessibilityDisplayShouldReduceTransparency",
            "accessibilityDisplayShouldReduceMotion",
        ] {
            guard let method = class_getInstanceMethod(NSWorkspace.self, Selector((name))) else {
                fatalError("NSWorkspace has no \(name)")
            }
            let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
            method_setImplementation(method, imp_implementationWithBlock(yes))
        }
        let getter = #selector(getter: NSScroller.preferredScrollerStyle)
        guard let style = class_getClassMethod(NSScroller.self, getter) else {
            fatalError("NSScroller has no preferred style")
        }
        let legacy: @convention(block) (AnyObject) -> Int = { _ in
            NSScroller.Style.legacy.rawValue
        }
        method_setImplementation(style, imp_implementationWithBlock(legacy))
    }()
}

extension View {
    /// For a test of a glass style: Rafu draws no glass with Reduce Transparency
    /// or Increase Contrast, whatever the style.
    func allowsGlassInTests() -> some View {
        environment(\._accessibilityReduceTransparency, false)
            .environment(\._colorSchemeContrast, .standard)
    }
}
