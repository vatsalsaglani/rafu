# ADR 0076: Read Claude Code's Keychain item with the macOS security tool

- **Status:** Accepted (2026-12-29) on the user's direction ("now that we've signed it can we just not do it, allow all
  or something once"). Built; hand checks open.
- **Date:** 2026-12-29
- **Supersedes:** in the decision about connected usage refresh
  ([`0027-connected-usage-refresh.md`](0027-connected-usage-refresh.md)) only how Rafu reads the Keychain item, the
  sentence "macOS still controls access to the item", and the rule that only a denial stops later reads. All other
  rules of that record stay.

## Context

For exact Claude usage, Rafu read Claude Code's sign-in item (`Claude Code-credentials`, or the one item of a
connected profile) with the Security framework inside its own process. macOS asked for access again and again, some
times each day, also after "Always Allow" and also in the Developer ID signed release.

CHECKED cause (2026-12-29, macOS 27.3, Claude Code 2.1.358, on a throwaway keychain with invented values): Claude Code
writes the item with `/usr/bin/security` (`add-generic-password -U`). That write resets the item's partition list to
`apple-tool:`. An "Always Allow" for Rafu adds Rafu's team to that list, and the next token renewal removes it. So no
signature of Rafu can keep the permission. The earlier belief of this project, "only a stable signing identity removes
the prompt", was incomplete.

## Decision

1. **One consent.** Connect in Settings > Usage is the only consent, and Disconnect is the only control. Rafu does not
   ask for the macOS permission of the item.
2. **The read.** Rafu runs `/usr/bin/security` with exactly `find-generic-password -s <service> -w`, as an executable
   plus an argument array. No shell, no keychain path, no secret in the arguments. The environment has only `HOME`,
   `USER` and `LOGNAME`; the working folder is `/`; standard input and standard error are `/dev/null`. The service is
   the default name or the one name of the connected profile's folder. Rafu never lists or searches items, and never
   writes, deletes or changes the access of the item.
3. **Limits.** Standard output 32 769 bytes (twice 16 KiB for the hex form, plus one newline); the value 16 KiB; the
   time 30 s for Connect and 10 s for a refresh. Cancellation, a limit and quit end the process.
4. **When Rafu stops by itself.** The tool has no option that forbids a macOS question. So each failure other than
   "item not found" stops the background reads of that account until Connect, Disconnect or the next launch. One
   exception: the first time limit permits one more read after the normal 15 minutes, because a Mac under load starts
   the tool slowly; the second time limit with no good read between them stops.
5. **The old path is gone.** Rafu has no Security framework read of a Claude Code item. The Security framework stays
   for Rafu's own items and for browser cookie import.
6. **A Disconnect or Connect during a read wins.** The result of the read is dropped and no memory copy stays.
7. **Unchanged:** the order (credential file, memory copy, Keychain item), the 15-minute gate for each account, the
   consent checks around the read, the token only in memory and only to `api.anthropic.com`, no refresh token use.
8. **Log.** Only the state and the exit code. Never the output, the service name or an error text.

This is a short run of a macOS system tool, not an agent process. The visible-terminal rule for agents does not change.

## Security case

For: each process of the user can already read this item with no question through `/usr/bin/security`, so the question
to Rafu protected nothing. Claude Code reads and writes the item with the same tool.

Against, and accepted:

- macOS no longer controls Rafu's read, and Keychain Access cannot revoke it. Disconnect does.
- The rule depends on how Claude Code writes the item. If that changes, a macOS question titled "security" can show.
- The whole item goes through a pipe into Rafu's memory; it is the same data as before. Rafu keeps only the token and
  its end time.
- The service name of a profile is in the argument list for a short time. It holds 8 hex characters of a path hash.

## Alternatives considered

- **Sign Rafu and choose "Always Allow".** Rejected: the next token renewal removes the permission (checked).
- **Change the item's access list or partition list.** Rejected: Rafu does not change another program's item, macOS
  asks for the login password for it, and the next renewal removes it.
- **Read only on a button.** Rejected: tokens renew some times each day, so each click asks again.
- **An in-process read with user interaction off.** Rejected: no question, but it fails after each renewal.
- **Usage from a source with no credential.** Parked: a hidden `claude -p /usage` run or the status line limits are
  not verified.

## Consequences

In the normal case no macOS question shows, at Connect or later. In a case that Rafu does not know (for example Claude
Code writes the item another way), a question can show and close again after 10 s; then at most two show in one launch,
15 minutes or more apart. If the person permits the question with the one-time answer, a later token read can ask
again. A saved "blocked" flag for each account was not built; decide after the hand check on a throwaway keychain.

A person who is connected now stays connected and does nothing.

## Revisit trigger

A Claude Code release that changes how it writes or names the item (check at each CLI update), a macOS question titled
"security" in normal use, or a supported Claude sign-in for other applications.

## Related

- [`claude-keychain-usage-credential.md`](../references/claude-keychain-usage-credential.md): facts, exit codes, checks.
- [`0017-usage-provider-trust-transition.md`](0017-usage-provider-trust-transition.md),
  [`0053-agent-profiles.md`](0053-agent-profiles.md).
- `Sources/RafuApp/Usage/UsageClaudeKeychainTool.swift`, `UsageStores.swift`, `UsageRegistryReader.swift`;
  `Tests/RafuAppTests/Usage/UsageClaudeKeychainToolTests.swift`.
