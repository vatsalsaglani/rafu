/// The options that work today. An option that is not here always gives the
/// behaviour of today, also when a look sets it or a value is stored, and the
/// Customize page does not show it. Add an option in the same change that
/// makes it work, one for each line.
nonisolated enum AppearanceBuiltOptions {
    static let list: Set<AppearanceOption> = [
        .interfaceTextSize,
        .codeFontSize,
        .terminalFontSize,
        .readingTextSize,
        .density,
        .motion,
        .boardCards,
        .boardFocus,
        .boardUnfocusedTerminals,
        .boardMessageField,
        .boardMascot,
        .boardReplies,
        .boardEmptyState,
        .sidebarStyle,
        .sidebarPinned,
        .sidebarMark,
        .sidebarChatAgents,
        .chatRunningWork,
        .chatReplyViews,
        .notesLiveMarkdown,
        .notesFormatBar,
        .notesCovers,
        .effortControl,
        .funMode,
        .effortFunControl,
    ]
}
