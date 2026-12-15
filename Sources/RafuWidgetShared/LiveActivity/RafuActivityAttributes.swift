// The only ActivityKit type in the shared target. Compiled only with the
// macOS 27.3 SDK (ActivityKit 313.3) and not in a build with
// `-Xswiftc -DRAFU_NO_LIVE_ACTIVITY`; everything else in this folder is
// Foundation only and always compiled. With the availability guard the
// linker loads ActivityKit weakly, so the package minimum stays macOS 15.
#if canImport(ActivityKit, _version: 313.3) && !RAFU_NO_LIVE_ACTIVITY
    import ActivityKit
    import Foundation

    /// The attributes of Rafu's one Live Activity. They carry nothing: every
    /// value that changes is in the content state, and nothing about the
    /// activity is fixed at its start.
    @available(macOS 27.3, *)
    public struct RafuActivityAttributes: ActivityAttributes {
        public typealias ContentState = RafuActivityState

        public init() {}
    }
#endif
