import Foundation

/// The height of the sound list and the shape of the video tile, from the width
/// and the recorded lengths only. Pure, so a row never changes its height by
/// itself: the chat column must know it before a waveform or a still picture
/// loads.
public enum ChatMediaLayout {
    /// The border of the sound list sits this far from its first and its last
    /// row, on every side.
    public static let listPadding: Double = 3

    /// The space between two rows of the sound list.
    public static let rowGap: Double = 2

    /// A list with one sound is not wider than this.
    public static let singleSoundWidth: Double = 420

    /// One row of the sound list: 40 pt, or 50 pt when the chat is narrow (the
    /// name then has its own line above a shorter waveform). Both have room for
    /// their two lines at the largest interface text size.
    public static func soundRowHeight(width: Double) -> Double {
        width < ChatSharedFileLayout.narrowWidth ? 50 : 40
    }

    /// The waveform of a narrow row: shorter than the wide row's, so its line
    /// of the two-line layout still fits inside `soundRowHeight`.
    public static let narrowWaveformHeight = 18.0

    /// The space for the name in a wide row, so that all waveforms of a list start
    /// at one place.
    public static func soundNameWidth(rowWidth: Double) -> Double { max(84, rowWidth * 0.32) }

    /// The height of a list of `count` sounds: the rows, the space between them,
    /// and `listPadding` above the first and below the last.
    public static func soundListHeight(count: Int, width: Double) -> Double {
        guard count > 0 else { return 0 }
        return soundRowHeight(width: width) * Double(count) + rowGap * Double(count - 1)
            + listPadding * 2
    }

    /// The width of the waveform of a sound against the longest sound of its
    /// block: at least 38% of the space, so a short sample still shows a shape.
    public static func waveWidth(length: Double, longest: Double, available: Double) -> Double {
        guard available > 0 else { return 0 }
        guard longest > 0, length > 0 else { return available * 0.38 }
        return available * min(max(length / longest, 0.38), 1)
    }

    /// 16∶9, at most 360 pt wide.
    public static func videoTile(width: Double, maxWidth: Double = 360) -> (
        width: Double, height: Double
    ) {
        let side = min(max(width, 0), maxWidth)
        return (side, (side * 9 / 16).rounded())
    }

    /// The lines below a video tile: the name, and the caption when the agent wrote
    /// one. Each is one line, so a long caption changes no height.
    ///
    /// - Parameter scale: The interface text size.
    public static func videoTextHeight(hasCaption: Bool, scale: Double = 1) -> Double {
        ((hasCaption ? 41 : 17) * scale).rounded(.up)
    }

    /// One video tile and its lines of text.
    public static func videoRowHeight(width: Double, hasCaption: Bool, scale: Double = 1)
        -> Double
    {
        videoTile(width: width).height + 6 + videoTextHeight(hasCaption: hasCaption, scale: scale)
    }

    /// The height of video tiles below each other, with the gap of the shared grid.
    ///
    /// - Parameter captions: For each video, whether it has a caption.
    public static func videoListHeight(captions: [Bool], width: Double, scale: Double = 1)
        -> Double
    {
        captions.reduce(0) {
            $0 + videoRowHeight(width: width, hasCaption: $1, scale: scale)
        } + ChatSharedFileLayout.gap * Double(max(captions.count - 1, 0))
    }

    /// The number of each sound among `files`, in the order of the block; nil for
    /// a picture, a video or another file. A file that `ChatMediaKind` does not
    /// know as a sound keeps no number, even when its extension is a video's.
    public static func numbers(of files: [ChatSharedFile]) -> [Int?] {
        var next = 1
        return files.map { file in
            guard ChatMediaKind(path: file.path) == .sound else { return nil }
            defer { next += 1 }
            return next
        }
    }
}
