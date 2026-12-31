import SwiftUI

extension FocusedValues {
    /// The chat that shows in the focused window, if any.
    @Entry var chatScreen: ChatScreenModel?
}

/// The items of the Edit menu for the text of a reply: the path with no pointer.
struct ChatQuoteMenu: View {
    @FocusedValue(\.chatScreen) private var model

    var body: some View {
        Button("Select in Newest Reply") { model?.selectInNewestReply() }
            .keyboardShortcut(CanvasNavigationShortcuts.selectInReply)
            .disabled(model == nil)
        ForEach(ChatQuoteAction.allCases, id: \.self) { action in
            Button(action.menuTitle) { model?.perform(action) }
                .disabled(model?.canQuote != true)
        }
    }
}
