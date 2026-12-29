# Claude Code Keychain credential for exact usage

- **Applies to:** `UsageClaudeKeychainTool`
  (`Sources/RafuApp/Usage/UsageClaudeKeychainTool.swift`),
  `UsageOAuthConnector` and `UsageCredentialStore`
  (`Sources/RafuApp/Usage/UsageStores.swift`), the Settings texts in
  `UsageConnectionIssueText` (`Sources/RafuApp/Settings/UsageSettingsTab.swift`),
  and the signing step of `script/build_and_run.sh`.
- **Last verified:** macOS 27.3 (Darwin 27.3.0), Claude Code 2.1.358,
  2026-12-29 for the read with `/usr/bin/security` and the partition list. The
  release signature section is from 2026-11-21 (Swift 6.4.2, macOS 27.2,
  v0.1.24-beta).

## Why macOS asked again and again, and the read since 2026-12-29

Rule: Rafu reads the item only with `/usr/bin/security find-generic-password -s
<service> -w`, after Connect. Never add a Security framework read of this item
again. The decision record is
[`0076-read-claude-keychain-item-with-the-macos-security-tool.md`](../decisions/0076-read-claude-keychain-item-with-the-macos-security-tool.md).

| Fact | Status | Evidence |
|---|---|---|
| A write by the security tool resets the item's partition list to `apple-tool:`; the list of trusted applications does not change | CHECKED | Throwaway keychain, invented values: the list was `apple-tool:, teamid:8ALC7HQV4D`; after `security -i` with `add-generic-password -U -a … -s … -X <hex>` it was `apple-tool:` |
| Claude Code reads and writes the item with the security tool | CHECKED | Its program text (2.1.358) has both commands |
| So each token renewal removes an "Always Allow" of Rafu, whatever signature Rafu has | CHECKED from the two facts above | The signed release asked too |
| Exit 0 prints the value and one newline; a value with a control or non-ASCII byte prints as lower-case hex and one newline; exit 44 is "not found" | CHECKED | Throwaway keychain |
| The lookup works with an empty environment (Rafu passes `HOME`, `USER` and `LOGNAME`) | CHECKED | Attributes only, on the real item |
| Exit 128 is "user cancelled", 51 is "authentication failed", 36 is "interaction not allowed" | INFERRED | The exit code is the low byte of the `OSStatus`; only 44 was run. A wrong number changes only the Settings text |
| The security tool shows no question for the real item | INFERRED | It is in the item's application list and in `apple-tool:`. The first hand check covers it |
| A question of a stopped security tool goes away | NOT CHECKED | A test shows a question on the user's screen |

To repeat the partition test, set `HOME=<temporary folder>` and put the file at
`<temporary folder>/Library/Keychains/x.keychain-db`. A keychain file outside
`Library/Keychains` gets the old format, which has no partition list. Never use
the login keychain, and never use `-w` or `-g` on the real item.

What Rafu does with each result:

| Result of the tool | Rafu | Background reads of that account |
|---|---|---|
| Exit 0, a value of 16 KiB or less in UTF-8 | `.credential` | Go on; the count of time limits is cleared |
| Exit 44 | `.unavailable`, "Connect again" | Next read after 15 minutes |
| Exit 128 or 51 | `.denied` | Stop |
| Time limit (30 s Connect, 10 s refresh) | `.timedOut` | The first one: next read after 15 minutes. The second with no good read between: stop |
| Any other exit or signal | `.keychainError(exit code)` | Stop |
| The start failed (-1); the output is empty, too long or not UTF-8 (-2) | `.keychainError(-1 or -2)` | Stop |
| The task was cancelled | `.cancelled`; the output is dropped | Next read after 15 minutes |

"Stop" is until Connect, Disconnect or a launch. The actor
`UsageCredentialStore` is free while the tool runs, so a Disconnect can come in
between: a generation number for each account makes the late result worthless.

The log (`Logger`, category `usage`, level notice) has one line for each read:
the state and the exit code only.

## Observation

A user of the released app saw "Connection failed: credential access was
denied." under Settings, Usage, Claude. They chose "Always Allow" on the
Keychain prompt a second time and it still failed. Rafu Lightning worked.

## Where the credential is

- Keychain item: generic password, service `Claude Code-credentials`, in the
  login keychain. It is local (not synchronizable). Claude Code writes it with
  `security add-generic-password -U`.
- Content: JSON with the object `claudeAiOauth`. Rafu needs only
  `accessToken` and `expiresAt` from it (`UsageExternalCredentialParser.claude`).
  The item is about 4.8 KB; Rafu refuses more than 16 KiB.
- Never print the value. Check only that it exists and which keys it has:
  `security find-generic-password -s "Claude Code-credentials"` (attributes
  only, no `-w`).

## The invalid release signature

Most likely cause of the failure on the release app: its code signature was
invalid, so the Keychain could not bind an "Always Allow" grant to it.

```sh
codesign --verify --deep --strict --verbose=2 /Applications/Rafu.app
# code has no resources but signature indicates they must be present
codesign -dvvv /Applications/Rafu.app 2>&1 | grep -E 'Identifier|Info.plist|Sealed|CDHash'
# Identifier=RafuApp-<hash>   Info.plist=not bound   Sealed Resources=none
codesign -d -r- /Applications/Rafu.app
# designated => cdhash H"..."   (no bundle identifier)
```

Cause: the release workflow's toolchain emits flat SwiftPM resource bundles.
The script copied them to the `.app` root, where `codesign` cannot seal them
("unsealed contents present in the bundle root"), and the signing call ended in
`|| true`. Rafu Lightning, built on Swift 6.4, kept them in `Contents/Resources`
and had a valid sealed signature. A toy bundle shows the failure and that a
symlink at the root does not help (see
[`build-and-run.md`](build-and-run.md), "The release bundle must verify").

## Ad-hoc builds and Rafu's own Keychain items

This section is about items that Rafu writes itself (API keys, cookies), not
about Claude Code's item. An ad-hoc signature has no team or certificate. Its
designated requirement is the code directory hash (`cdhash`), which changes on
every build, so each ad-hoc build is a new application to the Keychain and
macOS asks again. A stable signing identity (Developer ID) removes this for
Rafu's own items (INFERRED: Rafu writes them itself, so nothing resets their
partition list; not checked by hand). It does not help for Claude Code's item (see the partition
list above).

## The credential of a Claude Code profile (2026-11-29)

Last verified: Claude Code 2.1.332; macOS 26 / Swift 6.2 (baseline given by the coordinator). The name rule was read from the code of Claude Code 2.1.332 and checked on a real sign-in on 2026-11-29 (hand test H17, `security find-generic-password -s …`, attributes only, no `-w`; no item value was read). Built on `main` (`UsageOAuthConnector.claudeKeychainService(forProfileFolder:)`, `loadProfileCredential`).

- **Where it is.** For a profile account Rafu reads, in this order: `<folder>/.credentials.json` (a usable file wins, nothing else is read); then the memory copy of that account; then, at most once in 15 minutes for that account, exactly one Keychain service: `Claude Code-credentials-` plus the first 8 lower-case hex characters of the SHA-256 of the profile folder's absolute path (NFC, UTF-8). Codex: `<folder>/auth.json` only.
- **The text is used exactly as the profile stores it.** `~/` is already expanded and end slashes already removed by the profile store, and Rafu adds no slash change and no link resolution. A trailing slash gives a different name. Test vectors (`UsageProfileAccountTests`): `/Users/test/.claude-personal` gives `Claude Code-credentials-b7eb89f8`; the same path with a trailing slash gives `Claude Code-credentials-b7f93940`.
- **Never a second name; never list or search.** "Not found" (`.unavailable`) gives `credentialsUnavailable` and Settings or the pane says "Connect again…". Rafu does not try the default service or another hash. It never enumerates the Keychain. If Claude Code changes the rule (re-check at each CLI update), the account shows "Connect again…" and nothing else breaks.
- **Gates are for each account.** The 15-minute read gate, the stop after a failure, the 429 gate and the memory copy belong to one account; a failure for one profile does not stop another. macOS does not ask (see the read with the security tool above).
- **Consent is checked three times around the read:** first, again right before the Keychain read, and once more after it. A Disconnect can happen while the read runs; the memory copy is then dropped and the result is `.unavailable`. Since 2026-12-29 the default account has the same three checks (`UsageRegistryReader.defaultAccountCredential`).
- **Eligibility and what the service answers.** An organisation or single sign-on subscription sign-in is eligible with the user's consent (the user's decision, option A; the status check cannot tell it from a personal one). Console (API billing) and gateway sign-ins get no Connect and their credential is never read or sent. Hand results (2026-11-29, H18): an organisation account's `/usage` shows only a monthly "Usage credits $0 / $150" and the Session block, and no 5-hour or weekly limit; a Console account shows only the Session block. When the answer has no 5-hour or weekly limit the card shows the local numbers and says so; it never shows 0%. The card now also shows the monthly credit line, for example "Usage credits $0.00 / $150.00".
- **Monthly credit: verified answer shape (2026-11-30, enterprise account, Claude Code 2.1.332).** A redacted capture of `GET /api/oauth/usage` had `five_hour`, `seven_day`, `seven_day_opus` and `seven_day_sonnet` all `null` and `limits` empty. The credit is in two blocks. `spend` has `enabled`, `limit` and `used`, each `{"amount_minor": 15000, "currency": "USD", "exponent": 2}` (15000 with exponent 2 is 150.00). `extra_usage` has `is_enabled`, `monthly_limit` (15000), `used_credits` (0), `currency` and `decimal_places` (2). Rafu reads `spend` first and `extra_usage` second, and no other field. It formats the line with the user's locale. A disabled block, currencies that do not match, an exponent outside 0 to 4, a negative amount, or an amount of 10^12 minor units or more gives no line. That `used_credits` in `extra_usage` uses minor units is not verified (it was 0); it matters only when `spend` is missing. An answer with no lanes and no credit still shows the local numbers and the note. Code: `ClaudeOAuthStrategy.parseUsage` and `UsageAccountReader.withCredit`; tests in `ClaudeOAuthTests` and `UsageProfileAccountTests`. The capture came from a short-lived Rafu Lightning diagnostic that kept keys, numbers, dates and currency codes and replaced all other text; it was removed in the same change.

## Not changed

- The consent: Rafu reads the item only after the person selects Connect (and
  for the later re-read while connected).
- The Codex credential path and Rafu's own Keychain items.

## Owed checks (by hand)

1. Rafu Lightning: Settings, Usage, Claude, Disconnect, then Connect. Expected:
   Connected, and no macOS question.
2. Quit and open again. Expected: the exact percent, and no question.
3. Use Claude Code until its token renews, then wait 15 minutes. Expected: no
   question in one full day. The same with a connected profile, and with the
   next release.
4. Optional, on a throwaway keychain only: remove `apple-tool:` from the
   partition list of an invented item, read it with the tool, and see if the
   question goes away when the tool is stopped. Record the exit code after Deny.

## Verification commands

```sh
swift test --filter UsageClaudeKeychainTool   # the fixed run, limits, hex form, exit codes (fake runner)
swift test --filter UsageProfileAccount      # profile credential, Keychain name vectors, consent, account limit
./script/test.sh --filter ClaudeOAuth
./script/test.sh --filter UsageSettingsMessage
RAFU_APP_NAME="Rafu Lightning" ./script/build_and_run.sh --stage   # non-launching
```

## Related

`Sources/RafuApp/Usage/UsageStores.swift`, `Sources/RafuApp/Support/RafuResourceBundle.swift`,
`script/build_and_run.sh`, [`usage-rings-and-pace.md`](usage-rings-and-pace.md),
[`test-keychain-isolation.md`](test-keychain-isolation.md).
