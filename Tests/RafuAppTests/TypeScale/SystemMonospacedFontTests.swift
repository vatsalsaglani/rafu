import AppKit
import Synchronization
import Testing

@testable import RafuApp

/// `NSFont.monospacedSystemFont` can return nil when no other font of the same
/// face is in use. Each test that needs this state has its own process: a text
/// view of another suite would keep the face.
@Suite("Monospaced system font")
@MainActor
struct SystemMonospacedFontTests {
    @Test("The font has the name and the sizes of the one from AppKit")
    func isTheSystemFont() {
        for weight in [NSFont.Weight.regular, .medium, .semibold, .bold] {
            for size in [9.35, 10.5, 12, 13.755, 18] as [CGFloat] {
                let ours = NSFont.rafuMonospaced(ofSize: size, weight: weight)
                let system = NSFont.monospacedSystemFont(ofSize: size, weight: weight)
                #expect(ours.fontName == system.fontName)
                #expect(ours.pointSize == size && ours.isFixedPitch)
                #expect(ours.ascender == system.ascender && ours.descender == system.descender)
                #expect(ours.leading == system.leading)
                #expect(ours.maximumAdvancement == system.maximumAdvancement)
            }
        }
    }

    @Test("The font is there while another thread releases the last one of its face")
    func isNeverNil() async {
        await #expect(processExitsWith: .success) {
            let missing = Atomic(0)
            DispatchQueue.concurrentPerform(iterations: 2) { _ in
                for _ in 0..<20_000 {
                    autoreleasepool {
                        let font = NSFont.rafuMonospaced(ofSize: 10.5, weight: .semibold)
                        // The type says that it is never nil, so the check needs the pointer.
                        if unsafeBitCast(font, to: UnsafeRawPointer?.self) == nil {
                            missing.add(1, ordering: .relaxed)
                        }
                    }
                }
            }
            #expect(missing.load(ordering: .relaxed) == 0)
        }
    }

    @Test("The preview measures its rows many times and does not stop the app")
    func previewFitMeasures() async {
        await #expect(processExitsWith: .success) {
            await MainActor.run {
                for _ in 0..<3_000 {
                    autoreleasepool {
                        let fit = PreviewFit(
                            listSize: CGSize(width: 236, height: 400), rows: PreviewFiles.rows,
                            rowHeight: 24, scale: 1)
                        #expect(fit != nil)
                    }
                }
            }
        }
    }
}
