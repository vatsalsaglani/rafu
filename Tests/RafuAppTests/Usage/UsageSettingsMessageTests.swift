import Testing

@testable import RafuApp

@Test("The denied text tells the person to choose Allow")
func deniedMessageTellsThePersonToChooseAllow() {
    #expect(
        UsageConnectionIssueText.credentialAccessDenied
            == "Connection failed: you denied Keychain access. Connect again and choose Allow.")
}

@Test("The Keychain error text shows the number of the tool")
func keychainErrorMessageShowsTheStatus() {
    #expect(
        UsageConnectionIssueText.keychainError(36)
            == "Connection failed: the Keychain tool returned error 36. Connect again.")
}

@Test("The time limit text tells the person to unlock the keychain")
func keychainTimeLimitMessage() {
    let text =
        "Connection failed: the Keychain did not answer in time. Unlock your login keychain, then connect again."
    #expect(UsageConnectionIssueText.keychainTimedOut == text)
    #expect(UsageAccountConnectText.failure(.keychainTimedOut) == text)
}

@Test("The Claude disclosure names the macOS program and what Disconnect stops")
func claudeDisclosureNamesTheKeychainTool() {
    let text = ClaudeProvider.descriptor.disclosure
    #expect(
        text.contains(
            "with the macOS program /usr/bin/security, as Claude Code does, so macOS does not ask you."
        ))
    #expect(text.contains("only to api.anthropic.com"))
    #expect(text.contains("Disconnect stops these reads and requests"))
}
