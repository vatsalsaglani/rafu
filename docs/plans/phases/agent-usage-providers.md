# U — Agent usage providers (Cursor, Cline, OpenCode, exact Claude %)

Status: implemented (2026-07-23), including the coordinator-owned Settings
input and cookie-reader follow-up. Extends the shipped Notch Companion usage
strip (terminal-notch-hud.md NC-D) from two hardcoded local parsers to a
provider registry covering more agents and better data.

**Execution model (decided 2026-07-22): parallel worktrees.** This plan
is split into nine phases (W0 shim + eight fan-out phases) engineered
for independent agents in separate git worktrees with disjoint owned
paths, merged locally by the coordinator. The authoritative split,
dependency graph, ground rules, merge protocol, and per-phase goal-mode
prompts live in [`usage-providers/README.md`](usage-providers/README.md).
The U-A…U-F staging table below is SUPERSEDED by that split (it remains
as scope reference; W0≈U-A, W2≈U-B(+ADR), W3≈U-C, W4≈U-D+OpenRouter+Qwen,
W1/W6–W8≈U-E/U-F).

**Work log, 2026-12-29 — no macOS question for Claude Code's sign-in item.**
Rafu now reads the item with `/usr/bin/security` after Connect, because each
token renewal of Claude Code removed the "Always Allow" of Rafu. This replaces
the sentences below that say the Keychain read raises a macOS dialog and never
happens in a background refresh. See the decision about reading Claude Code's
Keychain item with the macOS security tool
([`0076-read-claude-keychain-item-with-the-macos-security-tool.md`](../../decisions/0076-read-claude-keychain-item-with-the-macos-security-tool.md))
and [`claude-keychain-usage-credential.md`](../../references/claude-keychain-usage-credential.md).
Owed: the hand checks in that note.

**Work log, 2026-11-15 — hook-driven usage refresh (merge 1f8d146).** The
menu-bar percent and popover rings did not update by themselves: the 180 s
timer started only in `NotchCompanionModel.clicked()` for a pinned panel, and
`clicked()` returns early in menu-bar mode. The pure `UsageRefreshSchedule`
now plans reads: coalesced turn-end reads from Activity tracking hooks, a 60 s
minimum between automatic reads, a 300 s fallback, and a failure backoff. The
age label and the card timeline (30 s tick) were corrected, and a sentence was
added to the Settings ▸ Usage footer. ADR 0027 has an amendment; rules are in
[`usage-rings-and-pace.md`](../../references/usage-rings-and-pace.md). The
implementor ran format, build and the full parallel suite green on the branch;
the main gate (both modes) is run by the coordinator. On-device checks still
owed: the percent updates 15 to 75 s after a Claude turn with Activity tracking
on; no reads while the screen is locked; at most one read per minute under
rapid turns.

Depends on: Notch Companion (shipped), `AgentUsage.swift` (the current
`AgentUsageProvider`/`AgentUsageReader` seam), ADR 0016 amendment (reading
other tools' local files).

## Prior art: CodexBar (MIT — code-compatible)

[CodexBar](https://github.com/steipete/CodexBar) is steipete's MIT menu
bar app showing usage for 60+ providers. **MIT means we may adapt its
code directly** (unlike GPLv3 open-vibe-island) — with attribution in the
file header and a NOTICE entry when we do. Its architecture and per-
provider data sources were read from a full source clone on 2026-07-22;
the load-bearing facts below are quoted from that reading, not the README.

### The architecture worth mirroring (simplified)

One registry of per-provider descriptors; each descriptor resolves an
ORDERED list of fetch strategies (`oauth → cli → web`, etc.); the pipeline
tries them in order with an explicit `shouldFallback(on:)` gate; every
strategy returns the same `UsageSnapshot` (up to three rate windows, each
`usedPercent` + `windowMinutes` + `resetsAt`, plus optional cost/identity).
Rafu's version should be smaller: we only adopt the descriptor + ordered
strategies + shared snapshot shape, not the browser/WebView machinery.

### What each provider actually needs (verified from source)

| Provider | Zero-config path | Data | Network? | Rafu verdict |
|---|---|---|---|---|
| **Claude (exact %)** | read Claude Code's OAuth token: `~/.claude/.credentials.json`, else Keychain item `"Claude Code-credentials"` → `GET https://api.anthropic.com/api/oauth/usage` (`anthropic-beta: oauth-2025-04-20`) | REAL `five_hour`/`seven_day` (+ per-model 7d) utilization % + `resets_at` + monthly extra-usage credits | Yes (Anthropic API, bearer token) | **U-B — the headline upgrade.** Replaces our token-total estimate with the same % Claude Code shows. Keychain read triggers a macOS consent prompt: read the FILE first, Keychain only on explicit user action |
| **Codex** | (shipped) rollout tail parse; CodexBar instead reads `~/.codex/auth.json` → `https://chatgpt.com/backend-api/wham/usage` | our parse: 5h/7d % (stale until next session); OAuth: fresh % + credits | OAuth path yes | Keep local-first; optional OAuth freshness later (U-E) |
| **Cursor** | read Cursor.app's own token from SQLite `~/Library/Application Support/Cursor/User/globalStorage/state.vscdb` (`ItemTable` key `cursorAuth/accessToken`) → synthesize `WorkosCursorSessionToken` cookie → `GET https://cursor.com/api/usage-summary` (+ `/api/auth/me`) | plan % used, on-demand $ used/limit, billing-cycle reset, plan name | Yes (cursor.com) | **U-C.** Zero-config (no browser cookies needed — skip that whole path) |
| **OpenCode / OpenCode Go** | local SQLite `~/.local/share/opencode/opencode.db` (sum `$.cost` from `message`/`part` rows) + `~/.local/share/opencode/auth.json` presence check | $ spend vs caps (session/weekly/monthly) → % | **No** (fully local) | **U-C.** Cheapest add — same class as our Codex parser, just SQLite instead of JSONL. Web/Zen enrichment: skip |
| **Cline** | none — needs an API key (env `CLINE_API_KEY` or user-entered) → `GET https://api.cline.bot/api/v1/users/me/plan/usage-limits` | `five_hour`/`weekly`/`monthly` `percentUsed` + `resetsAt` | Yes | **U-D.** Only provider needing a Settings credential field (stored in OUR Keychain, per AGENTS) |

### Provider roster (user-decided 2026-07-22; supersedes the earlier
### "five providers, no cookies" criteria)

We adopt CodexBar's architecture AND a substantial slice of its catalog —
every provider below exists in CodexBar's MIT source as adaptable prior
art. The filter stays "coding agents/tools, not generic API metering",
but the user explicitly widened both the roster and the auth rules:
**browser-cookie import is now an allowed auth pattern** (per-provider
opt-in; Chromium-family cookies work directly, Safari requires the user
to grant Full Disk Access — documented plainly, never demanded).

Tier 1 (target roster, 19):

1. Claude (local token/transcripts; cookies also allowed for the web %)
2. Codex (rollouts; auth.json OAuth; cookies allowed)
3. Cline / ClinePass incl. pay-as-you-go (API key)
4. OpenCode (local db; cookies for workspace %)
5. OpenCode Go / Zen (local db + web enrichment)
6. Cursor (state.vscdb token; cookies as fallback)
7. Antigravity
8. Grok Build (xAI)
9. Gemini CLI
10. Kilo Code
11. GitHub Copilot (premium-request quotas; huge install base)
12. Windsurf (Cascade credits)
13. Amp (Sourcegraph)
14. Factory Droid
15. OpenRouter (key + credits endpoint — ALSO the honest coverage for
    Roo Code and BYO-key Cline setups; see Roo note below)
16. Kimi / Moonshot (Kimi CLI)
17. Warp (AI request quota in the terminal itself)
18. Qwen — Alibaba coding/token plan, the quota `qwen-code` draws from
    (API key `ALIBABA_QWEN_API_KEY` or cookies; intl + `.com.cn` regions;
    CodexBar's `Alibaba` provider)
19. Qoder — Alibaba's agentic IDE (cookie-ONLY:
    `qoder.com/api/v2/me/usages/big_model_credits`, dual-region;
    eligible precisely because cookie auth is now allowed)

**Roo Code note:** NOT in CodexBar's catalog — no prior art. Roo is
BYO-key, so its spend lands on the backing key (OpenRouter/Anthropic/…);
the OpenRouter tile plus vendor tiles IS Roo coverage. A dedicated Roo
tile would require net-new reverse engineering; deferred unless demand
appears.

Tier 2 (in CodexBar's catalog, one-descriptor adds on demand): Augment,
Zed, Kiro, JetBrains AI/Junie, Devin, Codebuff, CommandCode.

Skip: non-coding APIs (ElevenLabs, Deepgram, Perplexity, Poe, Manus…),
infra clouds (Bedrock, Vertex AI, Azure OpenAI), proxy/router niches
(LiteLLM, LLMProxy, ClawRouter, Sub2API, ZenMux…), Ollama (local, no
quota to display), and regional model vendors absent user demand.

With cookies now allowed, the Settings "Usage" tab's row anatomy gains a
FOURTH fill pattern: **cookie-import** (per-provider "Import from
browser" action with a browser picker; the Safari/Full-Disk-Access
requirement stated inline; imported cookie headers cached in memory and
Rafu's own Keychain only). The strip stays glanceable-only; with 17
possible tiles the peek panel's usage section becomes a wrapping compact
grid past 2-3 enabled providers, and Settings gains per-provider "show
in strip" ordering so users pick their front-line tiles.

### What we deliberately do NOT adopt from CodexBar

- ~~Browser cookie import~~ — REVERSED by the user 2026-07-22 (see the
  roster section): cookie import is now an allowed, per-provider opt-in
  auth pattern. Chromium-family reads work directly; Safari requires the
  user to grant Full Disk Access, stated inline in Settings and never
  demanded. We still adopt CodexBar's access-gate discipline (back off
  after failures, never re-read cookies on a background cadence).
- **WKWebView dashboard scraping** and **PTY-driving agent CLIs** for
  usage. Fragile, heavyweight, and against Rafu's calm-native posture.
- **In-app login flows.** Rafu piggybacks on sessions the user's agents
  already own, imported cookies, or a pasted API key; it never runs its
  own OAuth browser dance for third-party tools.

## The trust transition (ADR required before U-B)

NC-D's contract was: local files, read-only, no network, no credentials.
U-B/U-C/U-D cross two explicit lines:

1. **Network calls carrying a user credential** (Anthropic, cursor.com,
   cline.bot). Only the token/key ever leaves the machine, only to that
   provider's own first-party endpoint, only to READ usage numbers.
   Nothing else is transmitted — no content, no telemetry, no other
   fields. Responses are parsed for the metric fields only.
2. **Reading other apps' credential stores** (Claude's credentials file,
   Cursor's state.vscdb). File reads are silent; the Claude KEYCHAIN item
   read raises a macOS consent dialog — it must only ever happen from an
   explicit user action in Settings (CodexBar needed a whole gate system
   because it reads in the background; we avoid the problem by policy).

Rules, to be codified in a new ADR:

- Per-provider **opt-in**: network-using providers ship OFF; the shipped
  local-only parsers (codex rollouts, claude transcripts, opencode db)
  stay on by default. Each Settings row states plainly what is read and
  where the request goes.
- Tokens/keys: never logged, never persisted by Rafu except user-entered
  keys in Rafu's OWN Keychain entries; other apps' tokens are held in
  memory for the request only, never copied to disk or Keychain.
- All fetches off-main, bounded timeouts (15s), honor 429 `Retry-After`,
  TTL-gated (existing 60s/180s cadence); a failing provider hides its
  tile — never a fake number, never a blocked panel (NC-D rules carry
  over verbatim).
- Token refresh: v1 does NOT refresh other tools' expired tokens (CodexBar
  refreshes Claude/Codex tokens with the CLIs' public client IDs; that is
  a deeper impersonation step — deferred, revisit only with its own ADR).
  An expired token = tile falls back to the local estimate.

## UI implications (companion peek panel)

- The usage strip stays ONE line by default; with >2 enabled providers it
  wraps to a compact grid in the peek panel (still muted, tabular).
- % tiles get a subtle emphasis when a window is near exhaustion (e.g.
  ≥80%: the number goes accent; never color alone — the % text IS the
  signal). No alerts, no notifications — glanceable only, for now.

## Multi-provider display in the notch (decided 2026-07-22; W0 builds it)

The resting strip NEVER shows usage — wings stay editors + attention
(calm contract; budgets aren't urgent enough for resting pixels).

The peek panel's usage area has two zones:

1. **Front line** — up to 4 tiles the user picks and orders in Settings
   ("Show in strip" toggle + order). Default: the auto-detected local
   providers (Claude, Codex) in detection order.
2. **Overflow** — every other enabled provider sits behind ONE
   disclosure line (`▸ 7 more providers`); expanding it (per-peek,
   never persisted) reveals a two-column compact grid inside the
   existing ScrollView — the 60% height cap + internal scroll already
   govern any tile count. `peekContentHeight()` gains a front-line term
   and, only while expanded, a grid-rows term.

**Amended 2026-07-23: Per-row front-line layout supersedes single-line
rendering.** The front line now renders as a SwiftUI `Grid` with one
provider per row (up to 4 rows), aligned name column + windows column,
monospaced 10.5pt. Each row has `.lineLimit(1)` and its own accessibility
label via `UsageDisplayPolicy.plainText(tile)`. Rationale: a single line
cannot hold 4 variable-width tiles without truncating percentages; the
per-row design honors the user's 4-tile selection without ellipsis.

**Window cap:** `UsageDisplayPolicy.tileWindowCap = 2` applies contextually.
When 2+ providers are on the front line, each shows only its first 2 windows
(via `frontLineWindowCap(providerCount:)` → nil for 1, 2 for 2+). A SOLE
front-line provider (providerCount = 1) renders all its windows uncapped,
keeping per-model detail visible (e.g. Claude's `Fable 7d 48%`). Overflow
grid tiles always cap at 2 windows. Emphasis (≥80% accent-semibold,
≥95% ⚠) applies to surviving windows only.

**Height:** `NotchCompanionModel`'s single `usageFrontLineHeight = 24`
replaced by per-row `usageFrontLineRowHeight = 16` + one-time
`usageFrontLineTopPadding` (`RafuMetrics.space2`). `peekContentHeight()`
widened from `private` to internal so tests can verify per-row growth.

Tile anatomy (both zones): `Name · 5h 82% · 7d 41%` — primary window
first, tabular numerals; cost-only providers render `Name · $41.20`.
Near-exhaustion emphasis: ≥80% → accent semibold number; ≥95% → adds a
`⚠` glyph (text + glyph carry the signal, never color alone). No
provider icons in v1; no urgency-based reordering — the user's order is
stable, emphasis changes, position doesn't.

Failure/staleness: a failed or token-expired provider's tile silently
disappears from the notch; ONLY its Settings row explains ("token
expired · Reconnect"). The notch never explains, it just shows what is
currently true.

## Registration panel (decided 2026-07-22: Settings ONLY, own tab)

Provider registration lives exclusively in a new Settings **"Usage"**
tab — never in the notch panel. Rationale: registration is durable
configuration (credentials, consent, enable state); the notch is
glanceable-only, and the trust-transition ADR requires consent-bearing
actions (the Claude Keychain read, key entry) to happen from an explicit
user action in a predictable place. Settings also gives the mandatory
menu/keyboard path (`⌘,`) for free.

One row per provider, same anatomy, three fill patterns:

1. **Local zero-config** (codex rollouts, claude token estimate, opencode
   db): no registration — a detection state ("Active · reading
   `~/.codex/sessions`") and an enable toggle. Default ON.
2. **Piggyback network** (Claude exact %, Cursor): detection state
   ("Claude Code login found") + an explicit **Connect** button. The
   Connect press is the ONLY site where the Claude Keychain read (and its
   macOS consent dialog) may occur — never during background refresh.
   Default OFF until connected.
3. **Key-entry** (Cline): masked API-key field stored in Rafu's OWN
   Keychain + a "Test" action performing one fetch and reporting the
   outcome inline. Default OFF.

Every row carries: the plain-language disclosure line ("reads X; sends
only the token to Y to fetch usage numbers"), the connection status
(Connected as `account@…` / expired / not found — identity shown in
Settings only, never in the notch), and the enable toggle.

The notch surface stays read-only about all of this: enabled+working
providers render tiles; a failing/expired provider silently hides its
tile (no error badges in the notch); zero enabled providers = no strip
and NO "set up usage" call-to-action in the panel.

## Stages

| Stage | Contents | Size |
|---|---|---|
| U-A | Registry refactor: `UsageProviderDescriptor` + ordered strategies + shared `UsageSnapshot` (3 windows + optional cost); migrate the two shipped parsers onto it unchanged; per-provider enable store; Settings "Usage" TAB with the provider-row anatomy above (detection states + toggles for the local providers; Connect/key rows land with their providers in U-B/U-D) | M |
| U-B | Claude exact %: credentials-FILE read → `api/oauth/usage` fetch strategy ahead of the transcript fallback; opt-in toggle; Keychain path only via explicit "Connect" button in Settings; ADR lands WITH this stage | M |
| U-C | OpenCode local SQLite provider (no network — can ship default-on) + Cursor provider (state.vscdb token → usage-summary; opt-in) | M |
| U-D | Cline: API-key field (Rafu Keychain) + usage-limits fetch; opt-in | S |
| U-E | Codex OAuth freshness (auth.json → wham/usage); cookie-import infrastructure (browser picker, Rafu-Keychain cookie cache, access-gate backoff, Safari/FDA disclosure) as a shared strategy kind | M |
| U-F | Roster wave 2 (one descriptor each, CodexBar-adapted): Copilot, Gemini CLI, Antigravity, Grok Build, Kilo, Windsurf, Amp, Factory Droid, OpenRouter, Kimi/Moonshot, Warp, Qwen (Alibaba plans), Qoder — landed in small batches, each with fixture tests; "show in strip" ordering + wrapping usage grid past 2-3 tiles | L (batched) |

Status (2026-12-07, Grok Build): the Grok Build provider now has a first strategy, the opt-in hidden `grok usage --json`
run (the decision record about the hidden Grok usage run, ADR 0059; contract rule 15 in
[`usage-provider-contract.md`](../../references/usage-provider-contract.md)). The token and cookie strategies stay as the
fallback for a Mac without `grok`; cookie import is no longer offered. Built on branch `grok-integration`; hand checks
are open.

Gates per stage: the standard six (build 0 warnings, both test modes,
format lint, staged-app launch, screenshot pass for UI stages) plus, for
every network strategy: a fixture-driven parser test, a no-credential →
tile-hidden test, and a redaction audit (no token in any error/log path).

## Open questions (decide before U-B)

1. SQLite reads (Cursor state.vscdb, opencode.db): Foundation has no
   SQLite API — link `libsqlite3` directly (CodexBar ships a `CSQLite3`
   shim target; MIT, small, adaptable) or hand-roll a minimal reader?
   Recommendation: tiny `CSQLite3`-style system-library shim, read-only
   flags, no third-party package.
2. Does `api/oauth/usage` count against any user quota or raise abuse
   flags at unusual UAs? CodexBar spoofs `claude-code/<version>` as UA.
   Recommendation: send an honest `Rafu/<version>` UA first; only revisit
   if the endpoint rejects it.
3. Provider identity display: show account email (available from most
   endpoints) in Settings to disambiguate multi-account setups? Cheap,
   useful — recommend yes, Settings-only (never in the notch).
