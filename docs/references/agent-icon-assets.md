# Agent Terminal icon assets

## Applies to

This note covers the eight `Resources/FileIcons/agent-*.svg` vendor marks and
the `ConductorCLIIcons` catalog used by Agent Terminal identity surfaces. The
existing `claude.svg`, `codex.svg`, and `gemini.svg` file-tree assets are a
separate catalog and are deliberately out of scope.

## Last verified

- 2026-07-26
- `@lobehub/icons-static-svg` 1.94.0
- npm tarball integrity:
  `sha512-Inx1TYkjLH6YeHOIHeVW9+OM/xxRnk8TmcQVKquFUDBmE3X9sUuRGt7kALrrDBNNAbrWz7Qq6fAiFj9E9Mmw9Q==`
- Apple Swift 6.3.3 on macOS 26.5.2 (25F84), arm64

## Provenance and committed checksums

The package is published by the
[`lobehub/lobe-icons`](https://github.com/lobehub/lobe-icons) project. Each
source file came from
`https://unpkg.com/@lobehub/icons-static-svg@1.94.0/icons/<slug>.svg`.

| `ConductorCLIID` | Source slug | Vendored filename | Committed SHA-256 |
|---|---|---|---|
| `claudeCode` | `claude` | `agent-claude-code.svg` | `0ac9f74817666e66ca23a6e30b9738374f442ac589917f95dd98d51763ec213b` |
| `codex` | `openai` (**not** `codex`) | `agent-codex.svg` | `a4b3229f45f5c7e3b31bf972a4dd5c488518e34c920ae1d0650dcf90d0e8f047` |
| `openCode` | `opencode` | `agent-opencode.svg` | `ebfb6fa62d13adadcb7b870a13cff01952b9ab9c3f4c40ce1ea7e7adda0cb7c0` |
| `cline` | `cline` | `agent-cline.svg` | `c5773fd2d3f5302c0237df15e1c38a7cd7dcddbbe0b1550eed964356686743e6` |
| `kimi` | `kimi` | `agent-kimi.svg` | `ec134c64f7e70b931128c85ccc05afee1bd2cd0549b2fad2c97cc6ae24c8db70` |
| `geminiCLI` | `gemini` | `agent-gemini.svg` | `d56e3c1bd24b0dfe57acddf8b09f41dc467b68928a92663cfbb3a7c78c7e12af` |
| `grokBuild` (replaced `cursor` on 2026-12-07) | `grok` | `agent-grok.svg` | `b2a1586218284760dacb7eb961bb84de830ebdab127146092a5475ce07498c58` |
| `antigravity` | `antigravity` | `agent-antigravity.svg` | `664230644f855f8767d06d2a4f7aa33e69a53795ce1e6399ddeb9200f81d3198` |

### Grok Build replaces the Cursor mark (2026-12-07)

The roster entry "Cursor CLI" became "Grok Build" (the decision record about the agent CLI roster, ADR 0018,
amendment of 2026-12-07). `agent-grok.svg` comes from the `grok` slug of the same pinned 1.94.0 catalog and got the
same normalization. The SHA-256 above is the value of the committed file as the coordinator's handoff gives it; the
source file's SHA-256 is not in the handoff (the brief names `9175fc90c22655160231976c849f25a03b888d7cc0e04c5f1b987b659bb07c95`
for the `grok` slug, checked live on 2026-12-07 before the work). The Cursor **editor** usage card still shows the
Cursor mark through `ConductorCLIIcons.cursorEditor`, which keeps the file `agent-cursor.svg`. That file is no
longer a roster mark. Its last recorded SHA-256 is `6fa750417439491bb76ef6a781f479e17d513311bf2c1f6f5d9e0d091f3ca18a`
(the row that this change removed from the table; the handoff does not say that the file was re-checked). The refresh
loop below still lists `cursor agent-cursor` for the editor card; add `grok agent-grok` to the loop when you refresh.
Other facts about Grok Build: [`grok-build-cli.md`](grok-build-cli.md).

### Antigravity uses the official mark (2026-11-29)

`agent-antigravity.svg` is the official Antigravity logo, the `antigravity` slug of the same pinned `@lobehub/icons-static-svg` 1.94.0 catalog. It replaces the placeholder of the first Antigravity step. It got the same normalization (drop `style`, drop `<title>`). The SHA-256 in the table is of the committed, normalized file (checked 2026-11-29 with `shasum -a 256 Resources/FileIcons/agent-antigravity.svg`).

### Codex uses the OpenAI mark (UX2-03)

`agent-codex.svg` is the `openai` slug, not the `codex` slug it started as. The
lobe `codex` mark — an abstract glyph — was not recognisable as Codex during
dogfooding, and the launcher grid is icon-only, so the mark is the whole visual
identity there. The OpenAI mark is the sign users actually associate with the
Codex CLI, comes from the same pinned 1.94.0 catalog, and needed the same
normalization (drop `style`, drop `<title>`; `fill="currentColor"` and
`viewBox="0 0 24 24"` preserved).

Its previous hash was
`cd3e7994c885868cb6fbccc685d5faf666e24e07d59bd5e9a940fb71e9570b76`. The refresh
loop below still lists `codex agent-codex`, which would silently revert this —
`FileIconAssetsTests.codexAgentMarkIsTheOpenAIMark` pins the new hash so a naive
re-run fails a test instead of shipping the wrong mark. **When refreshing, use
the `openai` slug for `agent-codex.svg`.**

The three read-only file-tree assets had these hashes before and after AT-01:

| Filename | SHA-256 |
|---|---|
| `claude.svg` | `76f284df8f840fa41d202c5bc94de60f69f34e8b4bd2c4b0c99527d738a3003b` |
| `codex.svg` | `54897ba150a45d473496bd141b1dcb3b3ac74b7dac2ddfab8b41ad0e6fba8315` |
| `gemini.svg` | `1b0ff9d938ee8df5c761c088eba9e38b9a631e0f73fa025cd9c9acfb737c3545` |

## Normalization rule

The vendored files preserve the upstream `viewBox="0 0 24 24"`,
`fill="currentColor"`, geometry, and `width`/`height` values. Normalization
removes only the web-only `style="flex:none;line-height:1"` attribute and the
embedded `<title>`. Rafu supplies contextual accessibility labels and renders
the SVG as a monochrome template image. Do not redraw, simplify, recolor, or
combine the marks.

`ConductorCLIIcons.icon(for:)` is an exhaustive switch over
`ConductorCLIID`. Every entry retains the `terminal` system symbol and
secondary tint as a fallback, so a missing or rejected asset degrades without
hiding the provider's text identity.

### Write the arc flags of an SVG path with spaces (2026-12-29)

An SVG icon with compact arc flags (for example `0 01-4.45`) can draw as a dot in `NSImage`. Write the flags and the
next number with spaces (`0 0 1 -4.45`). `agent-gemini.svg` was corrected this way. A refresh with the loop below
brings the compact form back, so correct the file again and check the picture. The table above has the SHA-256
of the corrected file.

## Exact refresh procedure

Run from the repository root. Review the resulting geometry diff and update
this note's version, tarball integrity, and checksums in the same change.

```bash
version=1.94.0
base_url="https://unpkg.com/@lobehub/icons-static-svg@${version}/icons"

for mapping in \
  "claude agent-claude-code" \
  "openai agent-codex" \
  "opencode agent-opencode" \
  "cline agent-cline" \
  "kimi agent-kimi" \
  "gemini agent-gemini" \
  "cursor agent-cursor"
do
  set -- $mapping
  slug="$1"
  filename="$2"
  curl --fail --location --silent --show-error \
    "${base_url}/${slug}.svg" \
    --output "Resources/FileIcons/${filename}.svg"
  sed -i '' -E \
    's/ style="[^"]*"//; s#<title>[^<]*</title>##g' \
    "Resources/FileIcons/${filename}.svg"
done

xmllint --noout Resources/FileIcons/agent-*.svg
shasum -a 256 Resources/FileIcons/agent-*.svg
```

Then run:

```bash
swift test --filter FileIconAssets
./script/format.sh --lint
```

The asset test also checks loadability as `NSImage`, template mapping,
`fill="currentColor"`, absence of `<title>` and `style`, and byte identity of
the three legacy file-tree assets. App-bundle staging asserts cover all seven
files in `script/build_and_run.sh`; AT-01 itself remains headless and does not
invoke that script.

## Licensing and trademark posture

`@lobehub/icons-static-svg` is MIT licensed, Copyright (c) 2023 LobeHub. That
license permits redistribution of the files; it contains no trademark clause
and does not decide rights in the depicted vendor marks. The marks remain
their owners' property.

Rafu uses each mark nominatively and only to identify that vendor's CLI. The
marks may be scaled and monochrome-tinted as template images, but must not be
redrawn, used as Rafu branding, or presented as an endorsement or partnership.
If a vendor objects, remove its asset and rely on the catalog's system-symbol
fallback.

## Why the `agent-` prefix exists

The flat FileIcons bundle already contains unrelated file-tree marks for
Claude, Codex, and Gemini. Those files come from different sources and use
different color and geometry conventions. Reusing or changing them would
couple Agent Terminal identity to file-name decoration and risk unrelated
regressions. The `agent-` namespace gives the uniform seven-provider catalog
clear ownership without changing the loader.

Unifying file-tree vendor icons with this catalog is a possible future
follow-up. It requires its own visual and regression review and is explicitly
out of scope for AT-01.

## Rafu's own marks: `RafuGlyph` (2026-11-29)

- Applies to: `Sources/RafuApp/Support/RafuGlyph.swift` and `Resources/RafuGlyphs/`. Last verified: macOS 26 / Swift 6.2, 2026-11-30 (source read; no test counts in the handoff).
- **Not vendor marks.** Rafu has two marks of its own: "agent head with thread" (`agents-head-thread.svg`, used for Agents, Start Agent and the Agent Terminal sheet) and "darn diamond" (`ensemble-darn-diamond.svg`, used for every Ensemble surface). Our design agent drew both on 2026-11-29. There is no third-party source, so the nominative-use rules above do not apply and there is no checksum table to keep. Both are 24 x 24, `stroke="currentColor"`, stroke width 1.75, round caps and joins, no fill (except one dot in the head mark).
- **API.** `RafuGlyph` is `.system(String)` (a string literal is an SF Symbol name, so old call sites compile) or `.custom(name)`. `RafuGlyph.allCustom` lists the marks; a test loads each one from the bundle.
- **Trap: an SVG `NSImage` draws at 1 x 1 pt inside an `NSMenu`.** This covers a SwiftUI `Menu`, a context menu and a `TabView` tab item. Rafu gives these an image from a drawing handler (`NSImage(size:flipped:drawingHandler:)`) with an explicit size (16 pt, `RafuGlyphAssets.menuSide`), set as a template. The vector source is drawn on demand, so it stays sharp at each scale. Use `menuGlyph:` for these places (`Label(_:menuGlyph:)`, `Button(_:menuGlyph:action:)`). A menu keeps only an `Image` icon, which is why `menuGlyph:` builds a plain `Image`.
- **Everywhere else use `glyph:`** (`Label(_:glyph:)`, `RafuGlyphImage`). In SwiftUI the mark sits over a hidden SF Symbol (`square`) in an overlay, so it takes the same size and baseline as an SF Symbol in a `Label` and follows `.font`, `.imageScale` and Dynamic Type. The mark is hidden from VoiceOver, so the label must carry the name.
- **Size match.** The marks keep about 2.4 units of margin. SF Symbols fill their bounds, so the mark is drawn from a 19.5-unit window (`visibleUnits`) to match an SF Symbol's visual size.
- **Fallback.** A missing resource shows the SF Symbol `questionmark.square.dashed`, so a bad bundle is visible and not blank.
- Verify: `swift test --filter RafuGlyph` (suite "Rafu glyphs" in `Tests/RafuAppTests/AgentSymbolsTests.swift`: both marks load from the bundle, the menu image is a cached template with an explicit size, the placeholder symbol exists). The handoff gives no test count.

## Related

- [ADR 0021](../decisions/0021-agent-terminals.md)
- [AT-01 phase](../plans/phases/conductor/AT-01-agent-terminal-sessions.md)
- [Agent Terminal launch contract](agent-terminals.md)
