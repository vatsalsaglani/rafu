# Look and feel: prototypes (2026-12-26)

**Pictures are not in Git (user decision, 2026-12-29).** The folders `screenshots/` and `comparisons/` held about
300 MB of pictures. The owner keeps them on the Mac, in the folder `rafu-design-pictures` beside the project. Git
ignores both folders, so a link to a picture there opens only after you copy the folder back. New comparison
pictures go to the same folders and also into `rafu-design-pictures`.

Clickable HTML prototypes for the next visual round. Open a file in a browser; it needs no server and no network. They
are drawings, not a specification: text, model names and data are examples. The user likes them ("love all of them") and asked for a Customize page where a user can turn options on and see the result. 

| File | What it shows | Recommended |
|---|---|---|
| [`effort.html`](effort.html) | Effort control in the model picker: slider, vertical rail, ladder; fun mode with gearbox, dial, stitches | Ladder; gearbox in fun mode |
| [`sidebar.html`](sidebar.html) | The icon strip as a centred pill; it opens as a floating card, grows, or docks; peek and pinned | Floating card |
| [`notes.html`](notes.html) | Notes with a slash menu, format bar, images, and agent edits | Live Markdown, in two steps (styled Markdown first) |
| [`board.html`](board.html) | Terminal cards, links, message field, focus with glow, spotlight or mascot, empty states | State edge, glow with mascot, pocket |
| [`terminals.html`](terminals.html) | Sleeker terminal cards; out of focus as a gradient slab, a bent screen, or real frost | Gradient slab |
| [`customize.html`](customize.html) | The Appearance settings with ready-made looks, all options, and a live preview | One large preview; changes apply at once |
| [`whats-new/`](whats-new/index.html) | The What's New window after an update: one page for each feature, playful text, the real mascot | Tour, chosen by the user on 2026-12-28 |
| [`replies/`](replies/index.html) | Replies of agents on the board, with no move to Chat: a sheet above the message field, a bubble at the card, thin slips, and messages on a link; 13 situations to play | "Flow" (option D), asked for by the user on 2026-12-28: slips that flow into a glass sheet. Approved by the user on 2026-12-28 as the standard, with option C "Slips" as the quiet choice in Settings; the final glass is judged in the app |
| [`settings/`](settings/index.html) | The whole Settings window in three structures (A sidebar, B top bar, C overview), pictures that show what a choice does, the permission guide, and a table of each setting with its old and new place. The user chose A, the sidebar, on 2026-12-29. **Built and merged; hand checks by the user are pending** (ADR 0077, [`settings-surface.md`](../../references/settings-surface.md)) | |
| [`memory/`](memory/index.html) | One memory for all agents: the Memory view, an agent that asks another one, the goal page on the board, the first start, a second Mac, two versions of one memory; three places to keep it. The [plan with pictures](memory/plan.html) has the steps | Pages in a folder, chosen by the user on 2027-01-01. The version with tinted cards, a timeline and an info panel was accepted on the same day |

Screenshots of each option are in [`screenshots/`](screenshots/), named by prototype and number.

## Choices of the user

- All variants of the prototypes stay available as options in the Customize page.
- The board mascot has a "Show mascot" option. It appears on a terminal only while the board's message field is shown.

Not decided yet: the build order, the contents of the ready-made looks, and if interface text size is in the first
release. A count on 2026-12-26 found about 690 fixed font sizes in the app and no shared type scale, so that option is
large. Code, terminal, chat and note text sizes are small to medium.

Known limits that the build must respect:

- A note stays one Markdown string of at most 64 KiB, because agents read and write it.
- No animation on the board runs without an end. An endless one in the notch used 15 % CPU.
- The Real frost option in the terminal and customize prototypes (`terminals.html`, `customize.html`) uses blur on
  cards that are out of focus. `customize.html` also uses blur to show the Frosted window setting that exists today.
  The decision record about the frosted window base (0038) keeps cards opaque, so Real frost needs a change to that
  record. Gradient slab and Bent screen are opaque.

**Running work in Ensemble Chat** (`running-work/`, 2026-12-29): subagents, shell commands and monitors at the message field. The user chose option A, the strip.

**The Rafu Voice in the message field** (`voice-in-chat/`, 2026-12-29): the voice orb lives in the field, and pictures sit in the text. The user likes option B, "Thread"; the user chose the form "Lead", at the end of the "To" line (2026-12-29).

**Views in chat replies** (`intelligent-ui/`, 2026-12-29): an agent puts a small readable block in its reply, and Rafu draws it as a native view: facts, test result, steps, changed files, comparison, chart, timeline, choice, link. The user approved it (2026-12-29): the agent chooses the look of each view (Tint, Card or Flat).

**Rich views in chat replies** (`rich-views/`, 2026-12-30): the second step. The agent makes a view with tabs, tiles, tables, charts or a form with the Rafu tool `reply_view`; the reply holds a short block with a title and a name, and the chat draws the view there. A form writes a draft in the message field; only Send sends. Being built.
