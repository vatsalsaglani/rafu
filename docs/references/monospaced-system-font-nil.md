# The monospaced system font from AppKit can be nil

- Applies to: each `NSFont` for code, terminal or badge text in `Sources/RafuApp`.
- Last verified: 2026-12-27, macOS 27.3 only.

## Rule

Use `NSFont.rafuMonospaced(ofSize:weight:)` (`Sources/RafuApp/Support/SystemMonospacedFont.swift`), never
`NSFont.monospacedSystemFont(ofSize:weight:)`. The AppKit call can return nil, although its Swift type says that it
cannot. A nil font in text attributes raises `NSInvalidArgumentException` ("attempt to insert nil object") and ends the
process.

## Why it happens

After a text is measured, a CoreText queue can release the last font of a face on another thread. A request for the same
face at that moment gets nil. The release on another thread was observed. That AppKit finds a face that is about to go
away is an inference from the disassembly. While a view holds a font of the same face, the fault does not occur, so it
shows mostly in a process with few open views.

## Evidence

- Stack of all three recorded aborts: `PreviewFit.init`, `sizeWithAttributes:`, `CTLineCreateWithAttributedString`,
  `TAttributes::ApplyFont`, `initWithDictionary:copyItems:`.
- A small program with fonts only on the main thread: nil 15,751 times in 470,101 calls; 0 in about 667,000 calls while
  it held one font of the face.
- The two preview exit tests, 6 copies at a time: 4 of 60 runs aborted before the change, 0 of 60 after it.
- That the app itself can stop in this way is an inference. No abort of the app from this cause is recorded.

## Diagnosis

An abort with SIGABRT in an exit test can leave no crash report. `/usr/bin/log show` has the exception text and the stack,
one frame for each line.

## Open

SwiftTerm (its default font) and the Mermaid library still make the AppKit call. Other macOS versions are not tested.

## Verification

```bash
swift test --filter "SystemMonospacedFontTests|RafuTypeScaleSourceTests"
```

The source test fails when a file in `Sources/RafuApp` makes the AppKit call.
