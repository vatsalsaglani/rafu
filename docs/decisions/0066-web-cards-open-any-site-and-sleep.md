# ADR 0066: Web cards open any site for the user and sleep when unused

- **Status:** Accepted (user direction, 2026-12-26). Source, unit tests and probes; hand checks open (see "Open").
- **Date:** 2026-12-26
- **Supersedes** three clauses of the decision record about the Workspace Canvas and app previews
  ([0025](0025-workspace-canvas-and-app-previews.md)): WebKit shows a loopback application only; at most two web
  controllers in a window; hidden web controllers unload.
- **Amends** the decision record about the Rafu popup language ([0033](0033-rafu-popup-language.md)): the look of a
  popup, not its rules.
- **Reference:** [`canvas-native-boundaries.md`](../references/canvas-native-boundaries.md) ("Web cards"),
  [`ui-design-language.md`](../references/ui-design-language.md) ("Popups", "Web card and panel tabs").

## Context

A popup asked for the address of a web card. Only an address on this Mac was permitted. A third page was refused, and a
board that was hidden lost its pages. The user asked for a lean address bar in the card, any address, and more pages
that sleep after some 20 minutes with no use, as in Chrome.

## Decision

1. **The address bar is always in the card**, on the board and in the side panel of Chat. No popup asks for an address.
   "Web Page" adds an empty card with the keyboard in its bar.
2. **The user can open any `http` or `https` site.** An address without a scheme gets `https`, or `http` for this Mac.
   `http` to another host is permitted and shows the words "Not secure". Each other scheme is refused, in the bar and
   in a page.
   A click of the user on a web link in an agent's reply counts as a typed address (amendment 2026-12-29, user
   direction): Rafu adds an `open` card, or shows the card with that address, and loads it. The bar shows the real
   address. Command or Shift opens the default browser. The part after `#` is not kept, as for a typed address.
3. **Agents stay on this Mac.** `node_create` still accepts only a loopback address. The saved card has its access:
   no value means a local app, `open` means that the user typed the address. An agent sees only the scheme, host and
   port of a typed address, because a path or a query can hold a private token.
4. **No sign-in data on disk.** Each card has its own store in memory. It stays while the page sleeps, so the page is
   still signed in. "Unload Page", a new board session and Quit forget it.
5. **A page sleeps, it is not refused.** A page that is not on screen sleeps after 20 minutes. Above 6 live pages in a
   window, the least recently used page that is not on screen sleeps. A page with sound sleeps last, and never for age.
   Under memory pressure each hidden silent page sleeps at once. A page on screen never sleeps, so more than 6 can be
   live when all of them show.
6. **A restored card loads nothing by itself.** The user loads it.
7. **It is not a browser.** No downloads, uploads, new windows, camera, microphone, sign-in window for HTTP, bookmarks,
   history or script bridge. "Open in Browser" is always in the bar.

## Reasons

- An agent that could open any site could send workspace text in an address, with the user's network position. The
  loopback rule removes that path.
- The bar shows the address of the page that is there (the committed page), not of a load that waits. A slow site
  cannot show itself under another name. An international host shows in its `xn--` form.
- `NSAllowsArbitraryLoadsInWebContent` in the app's Info.plist lets web views use `http`. It does not change the
  network rules for the rest of Rafu. `NSAllowsArbitraryLoads` stays absent.

## Consequences

- An outside page can send requests to a server on this Mac, as in each browser. Development servers must not trust
  a request because it is local.
- A board and an exported `.rafuensemble` file contain the full typed address, with its query. The export of a picture
  shows only the site. A user who shares a file must know this.
- A page that sleeps loses form text and scroll position. It loads its last address again.
- A card that scrolls out of view, or that is too small to show content, counts as not on screen.

## Rejected

- One store for all cards, or a store on disk: sign-in data would mix or stay on disk.
- A favicon: WebKit does not give one. It needs a script or a second request. The mark is the first letter of the host
  or the port.
- A visible limit with an error, as before.

## Open

Hand checks: a large site with video and sign-in, VoiceOver in the bar, a second window, macOS 15, and memory in a
Release build.
