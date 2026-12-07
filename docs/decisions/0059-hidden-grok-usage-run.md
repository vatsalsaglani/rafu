# ADR 0059: A hidden `grok usage --json` run for the Grok Build usage card

- **Status:** Accepted (2026-12-07) on the user's direction (opt-in card, at most one hidden run in 15 minutes, and
  Grok's own short-lived background service accepted). Built on branch `grok-wp2-usage` and combined on branch
  `grok-integration` (2026-12-07). Open hand tests are listed in "Open".
- **Date:** 2026-12-07
- **Related:** the visible-terminal rule in [`AGENTS.md`](../../AGENTS.md), the decision about a hidden Antigravity usage
  run ([`0051-hidden-antigravity-usage-run.md`](0051-hidden-antigravity-usage-run.md), the model for this record),
  the decision about a meeting agent with no visible terminal
  ([`0046-meeting-agent-without-visible-terminal.md`](0046-meeting-agent-without-visible-terminal.md), decision 10:
  "each other hidden process needs its own decision record"), the decision about usage tracking and network consent
  ([`0017-usage-provider-trust-transition.md`](0017-usage-provider-trust-transition.md)),
  [`usage-provider-contract.md`](../references/usage-provider-contract.md).

## Context

Grok Build has no file and no documented network address that gives the plan usage of a cursor.com sign-in. The
earlier Rafu card reads a token scope of `auth.x.ai` that such a sign-in does not have.

The program has a command, `grok usage --json`, that prints one small JSON object: status, plan, period, used
percent, reset time and pay-as-you-go cents. Form CHECKED on 2026-12-07 with `grok 2.0.13`:
`{"status":"ok","plan":"Premium","period":"weekly","usedPercent":2.34,"resetsAt":"2026-12-13T21:17:12Z",
"payAsYouGo":{"mode":"limited","usedCents":0,"limitCents":500},"partialFailure":null}`. The object holds no name and
no email.

The same check showed that the command starts Grok's own background service (a supervisor `sh`, `node`, `deno`) for
about 3 seconds, and stops it at exit, also while the user's own Grok runs. It makes no session. It leaves one empty
lock file in `~/.grok/agent-host/` for each run. A run in an empty private folder leaves that folder empty (checked
again for this work).

Rafu starts processes only in visible terminals. The exceptions before this record are the hidden meeting agent with
its probe and summary run, and the hidden Antigravity usage run.

## Decision

1. **One more narrow exception.** When the Grok Build usage provider is on and connected, Rafu may run
   `grok usage --json` with no terminal on the usage refresh. This record permits this command and no other. It is the
   third exception to the visible-terminal rule.
2. **Opt-in.** The provider stays off by default. The disclosure text says: "Runs `grok usage --json` in the
   background to read your plan usage, at most once in 15 minutes. Grok Build starts its background service for about
   3 seconds for each read. Rafu sends no prompt and no file, and reads no Grok token for this run." The Settings
   Connect action is the consent. Connect checks only that `grok` is there and starts no process. A user who turned
   the card on before this version has no Connect consent for Grok Build (the old card was cookie import, with no
   Connect), so the card stays empty until the user presses Connect.
3. **The run is fixed.** The executable is `grok`, found as a regular executable file in the curated search path, in
   order, after links resolve (the user's shell `PATH` is never read; no shell, no `which`). Rafu starts the folder
   entry (a link), not the resolved file, because the program reads its own `argv[0]` and the resolved file is named
   `agent-host-<version>-<platform>`. Arguments are exactly `["usage", "--json"]`. Standard input is `/dev/null`. The
   working folder is one fixed, private, empty folder of Rafu, `<temporary folder>/GrokUsageRun-<app variant>/`, mode
   0700, checked to be empty at each start (never a workspace). The environment has the four keys of each hidden agent
   run (`PATH`, `HOME`, `USER`, `LOGNAME`) plus `RAFU_AGENT_EVENTS_IGNORE=1`, which tells Rafu's own hook helper to do
   nothing for this run. No user text, no file, no `RAFU_CANVAS_*` value and no Rafu-held credential goes to the
   process.
4. **Only `grok`.** Rafu does not run `cursor-agent` for usage, although it is the same program on a 2.x install. An
   old Cursor program could read the words `usage --json` as a prompt, and that would start a hidden model run.
5. **Bounds.** Time limit 15 s; output limit 4 KB; one run at a time; at most one start in 15 minutes (a call inside
   that floor gets the result of the last run; the floor is longer than the 5 minutes of the Antigravity run, because
   each run starts Grok's service and leaves a lock file); the release app and Rafu Lightning each have their own
   gate. Rafu ends the process group on a timeout, on cancellation and when the app quits: SIGTERM, SIGKILL after 2 s,
   and SIGKILL of the whole group when the root process ends (Grok's supervisor shell ignores SIGTERM).
6. **Strict parse.** One JSON object, at most 4 KB, `status` is `ok`, `usedPercent` a finite number from 0 to 100.
   `period` `weekly`, `monthly` or `daily` gives that label; any other value gives the label "usage". `resetsAt` is an
   ISO-8601 date or absent. `plan` is shown only when it is 1 to 32 characters with no control character. The
   pay-as-you-go cents give one cost line only when both are whole, non-negative numbers. Any other output gives
   "could not read usage" and keeps the last good value as stale. Rafu decodes only these keys: a name or email, if a
   later version adds one, is never read.
7. **Order of sources.** The hidden run is the first strategy. It is available when `grok` is found, and it runs only
   with the Connect consent. A run that started and failed does not fall back to the token or cookie strategies. A
   missing `grok` or a missing consent starts nothing, and then those two strategies stay as the sources for a Mac
   without `grok`. The usage provider now asks for Connect (it was cookie import), so a new
   cookie import for Grok Build is no longer offered in Settings; cookies that were imported before still work for the
   fallback.
8. **Nothing is logged** but the result state (ok, failed, timeout, bad output, not connected, start failed,
   cancelled) and the exit code. Rafu never reads `~/.grok/auth.json` for this path.

## Alternatives considered

- **Read the token and call the service directly.** Rafu would hold a Grok credential and depend on an address with
  no contract. Rejected.
- **Show the card only from the `auth.x.ai` scope.** The card stays empty for a cursor.com sign-in. Kept as the
  fallback, not as the answer.
- **Run the command in a visible terminal.** Noise for one number, and the terminal list would change every 15
  minutes. Rejected.
- **Keep the cookie import and add a separate consent key.** Needs a second Connect path in Settings for a provider
  that already has one. The existing Connect for a local session does the same job. Rejected.

## Consequences

- Each read starts and stops Grok's service: about 3 seconds of three processes. The 15-minute floor limits it.
- Empty lock files can collect in `~/.grok/agent-host/`. Rafu does not delete files in Grok's folder.
- A Grok update can change the JSON form. Then the card says it could not read usage, and the last good value shows
  as stale.
- The Agents pane row of Grok Build shows one weekly ring (the inside ring) from this snapshot. A monthly or daily
  period shows no ring.
- The card has no plan field, so the plan name and the pay-as-you-go cost share one line, for example
  "Premium · pay-as-you-go $0.00 of $5.00".

## Open

- Does the service of this run start the user's tool servers or hooks, or use plan quota? UNVERIFIED. Unblock: a run
  with a probe hook and a probe tool server in a throwaway `GROK_HOME` that has a sign-in (needs the user, because
  it needs a credential in that folder).
- Does Grok remove the empty lock files? UNVERIFIED. Unblock: count them before and after a day.
- The output when the user is signed out. UNVERIFIED. Unblock: the user signs out once. The parser gives "could not
  read usage" for any output that is not the checked form.
- Hand check: end Rafu Lightning in the middle of a run and confirm that no `grok usage` process is left after 100 s.

## Revisit trigger

Grok documents a usage file or address; or the run starts to cost quota; or the service does not stop after the run;
or a user report that the background run is a surprise.

## Related paths

`Sources/RafuApp/Usage/Providers/GrokBuildCLIUsageStrategy.swift`, `GrokBuildUsageReport.swift`,
`GrokBuildProvider.swift`, `Sources/RafuApp/Agents/AgentRowUsage.swift`,
`Sources/RafuApp/Usage/UsageCardPresentation.swift`.
