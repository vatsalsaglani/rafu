import RafuCore

/// What Rafu reads on this Mac for one usage provider, and what it sends to
/// whom, in short words. The full text of the provider is behind "What Rafu
/// reads". `UsageSettingsPageTests` compares `hosts` with the requests in the
/// source of the providers.
nonisolated struct UsageProviderWords: Equatable, Sendable {
    let reads: String
    /// `nil`: nothing leaves this Mac.
    let sends: String?
    /// Each server that Rafu itself can ask for this provider.
    let hosts: [String]

    private init(reads: String, sends: String? = nil, hosts: [String] = []) {
        self.reads = reads
        self.sends = sends
        self.hosts = hosts
    }

    /// A provider that asks one server with a key.
    private static func key(_ key: String, _ host: String) -> UsageProviderWords {
        UsageProviderWords(
            reads: "The key that you save here, or \(key) from the environment.",
            sends: "The key, to \(host), to ask for your limits.", hosts: [host])
    }

    static func of(_ id: UsageProviderID) -> UsageProviderWords {
        switch id {
        case .claude:
            UsageProviderWords(
                reads:
                    "Recent Claude Code transcripts, for an estimate. After Connect also the Claude Code sign-in.",
                sends: "After Connect: the sign-in, to api.anthropic.com, to ask for your limits.",
                hosts: ["api.anthropic.com"])
        case .codex:
            UsageProviderWords(
                reads: "The newest Codex session file. After Connect also the Codex sign-in.",
                sends: "After Connect: the sign-in, to chatgpt.com, to ask for your limits.",
                hosts: ["chatgpt.com"])
        case .cline: key("CLINE_API_KEY or CLINEPASS_API_KEY", "api.cline.bot")
        case .openCode:
            UsageProviderWords(reads: "Cost and time values in the OpenCode database.")
        case .openCodeGo:
            UsageProviderWords(
                reads: "Cost and time values of OpenCode Go in the OpenCode database.")
        case .cursor:
            UsageProviderWords(
                reads: "After Connect: the Cursor sign-in, in its own database.",
                sends: "After Connect: the sign-in, to cursor.com, to ask for your limits.",
                hosts: ["cursor.com"])
        case .antigravity:
            UsageProviderWords(
                reads:
                    "After Connect: the sign-in of the Antigravity app. Without the app, Rafu runs “agy -p /usage” in the background, at most once in 5 minutes.",
                sends:
                    "After Connect: the sign-in of the app, to cloudcode-pa.googleapis.com. The agy program makes its own request.",
                hosts: ["cloudcode-pa.googleapis.com"])
        case .grokBuild:
            UsageProviderWords(
                reads:
                    "After Connect: Rafu runs “grok usage --json” in the background, at most once in 15 minutes. Without the grok program: the token in ~/.grok/auth.json, or Grok cookies in the Keychain of Rafu.",
                sends:
                    "After Connect: the grok program makes its own request. Without it, Rafu sends the token or the cookies to grok.com.",
                hosts: ["grok.com"])
        case .geminiCLI:
            UsageProviderWords(
                reads: "After Connect: the Gemini CLI sign-in and settings in ~/.gemini.",
                sends:
                    "After Connect: the sign-in, to cloudcode-pa.googleapis.com and, when needed, cloudresourcemanager.googleapis.com.",
                hosts: ["cloudcode-pa.googleapis.com", "cloudresourcemanager.googleapis.com"])
        case .kiloCode:
            UsageProviderWords(
                reads:
                    "The Kilo CLI sign-in, else the key that you save here, or KILO_API_KEY from the environment.",
                sends: "The sign-in or the key, to app.kilo.ai, to ask for your limits.",
                hosts: ["app.kilo.ai"])
        case .copilot:
            UsageProviderWords(reads: "Nothing.")
        case .windsurf:
            UsageProviderWords(reads: "The saved plan and quota values in the Windsurf database.")
        case .amp: key("AMP_API_KEY", "ampcode.com")
        case .factoryDroid:
            UsageProviderWords(
                reads:
                    "FACTORY_API_KEY from the environment or ~/.factory/.env, else the browser session that you import here.",
                sends: "The key or the session, to api.factory.ai, to ask for your limits.",
                hosts: ["api.factory.ai"])
        case .openRouter: key("OPENROUTER_API_KEY", "openrouter.ai")
        case .kimi:
            UsageProviderWords(
                reads: "After Connect: the Kimi Code sign-in and its device ID in ~/.kimi-code.",
                sends:
                    "After Connect: the sign-in and the device ID, to api.kimi.com, to ask for your limits.",
                hosts: ["api.kimi.com"])
        case .warp: key("WARP_API_KEY or WARP_TOKEN", "app.warp.dev")
        case .qwen:
            UsageProviderWords(
                reads:
                    "The key that you save here, or ALIBABA_CODING_PLAN_API_KEY, ALIBABA_QWEN_API_KEY or DASHSCOPE_API_KEY from the environment.",
                sends:
                    "The key, to modelstudio.console.alibabacloud.com or bailian.console.aliyun.com, for your region.",
                hosts: ["modelstudio.console.alibabacloud.com", "bailian.console.aliyun.com"])
        case .qoder:
            UsageProviderWords(
                reads: "The browser session that you import here.",
                sends: "The session, to qoder.com or qoder.com.cn, for your region.",
                hosts: ["qoder.com", "qoder.com.cn"])
        }
    }
}
