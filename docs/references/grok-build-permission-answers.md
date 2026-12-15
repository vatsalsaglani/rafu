# Grok Build permission and question answers from Up next

- Applies to: answering a Grok Build shell command, whole-file write or single-choice question from the Up next row
  and the agent peek (decision record: answering agent requests from the Up next row, ADR 0042, amendment 2026-12-07).
- Last verified: `grok` 2.0.13, Swift 6.4.2, macOS 27.2.x, 2026-12-07. Both test modes passed on the combined branch at
  `04711342` (serial and parallel; RafuApp 5318 tests, RafuCore 1554). Hand checks in Rafu Lightning are open.

## Rule or observed behavior

1. **The digit of an option differs in each dialog, and the marked row is not always "allow once".** In the checked
   dialogs "allow once" was 3, then 2; digit 1 was "Always allow". A fixed digit would write a lasting rule. A probe
   that answered a Grok dialog with a fixed "1" made a lasting "Always allow" rule in Grok's own session permission
   file. Rafu reads the digit from the row text at answer time and never presses Return.
2. **"No, reject" ends the turn.** So the only refusal is "Deny and stop". `CanvasAgentRequest.offersDecline`
   (default on) is off for Grok Build requests. Rafu never offers a save-rule or always option.
3. **Answers:** a shell command, a whole-file write, and a card with one single-choice question (at most 6 choices).
   Every other prompt shows a notice with "Open terminal".
4. **Timing:** a 1.1 s quiet gap, one key, then a 2 s post-check. If the status is unchanged, the row says "Could not
   answer. Open the terminal." There is no second key.
5. **Answer hook:** `PreToolUse` with `grok <spool> --answer`, timeout 1 s. It prints nothing, writes only while Rafu
   holds the Grok answer watch lock (`answers-grok`), and never writes in the hidden usage run.
6. **Known residual risks (advisor, low):**
   - A write matches by path only, because the screen shows no content. If the hook event of the asking write was lost
     and an earlier write to the same path was not asked about, Up next can show older content.
   - A quoted dotted TOML key makes the tool entry Connect refuse. This is the safe result.
   - A repeated `blocked` report could reopen a closed row. UNVERIFIED.

## Why it matters

A wrong key press is a lasting permission rule in the user's Grok files, or an approval of a dialog that the person
did not see. This is the highest risk of the Grok Build work.

## Reproduction or evidence

The dialog captures and the status log are in `.rafu/plans/spikes/grok-captures/` (local to the coordinator's Mac, not
in the repository). A test pins that "allow once" is not the digit 1.

## Verification

`swift test` and `swift test --no-parallel`. Hand checks (Rafu Lightning, a scratch folder, signed-in `grok`): run
`chmod 700 x` in ask mode, answer Run, and confirm that no new rule appears in Grok's session permission file; Deny and
stop ends the turn; a whole-file write; a two-option question; a tool server tool shows the notice.

## Related code, ADRs, and phases

- ADR 0042 (Grok Build amendment), ADR 0060 (the status channel). Facts about `grok`: [`grok-build-cli.md`](grok-build-cli.md).
- Added surface (2026-12-15): the Dynamic Island Live Activity shows Grok Build requests through the same answer path.
  Because Grok Build has no Deny (rule 2), its island card shows Allow and "Open Rafu", never Allow alone with no way
  to refuse in Rafu. See [`macos-live-activities.md`](macos-live-activities.md), item 20.
- Antigravity counterpart: [`antigravity-cli.md`](antigravity-cli.md), section "Up next key press".
- Code: `Sources/RafuApp/AgentTracking/GrokRequestCoordinator.swift`, `Sources/RafuCore/AgentTracking/GrokPermissionDialog.swift`,
  `GrokQuestionCard.swift`, `GrokPermissionMatch.swift`, `Sources/RafuCore/CanvasBridge/CanvasAgentRequest.swift`.
- Phase: [`ensemble-canvas.md`](../plans/phases/ensemble-canvas.md), status 2026-12-07 (Grok Build).
