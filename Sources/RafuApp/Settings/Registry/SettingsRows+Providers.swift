/// The rows of Settings ▸ Providers & keys.
nonisolated enum SettingsRowsProviders {
    static let all: [SettingsRowInfo] = [
        SettingsRowInfo(
            id: .aiProviders,
            title: "Providers",
            oldTitle:
                "List with + and −; Name, Provider, Base URL, Model ID, Alias, API, API Key, Remove API Key, Test Connection, Save",
            oldPlace: "AI › Commit Message Providers",
            page: .providers,
            section: "Providers",
            leavesThisMac:
                "Only what you ask for: the diff that you select for a commit message, the file names for an ignore file, your description of a theme, and what you say to Voice. Test Connection sends one request.",
            cost: .money("Each request uses your provider account."),
            details:
                "Provider: OpenAI, Anthropic, Google or OpenAI-compatible. API (Responses or Chat Completions) shows only for the OpenAI kinds. The model ID is sent exactly as typed. The alias is never sent.",
            keywords:
                "api key openai anthropic google model commit message ignore file theme voice base url alias"
        )
    ]
}
