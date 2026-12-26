import SwiftUI

/// The check mark of a commit, sewn with two stitches. It shows once after a
/// commit that Git made, only in Fun mode.
nonisolated enum CommitStitch {
    /// The two stitches draw in this time (the table in `effort.html`).
    static let drawSeconds = 0.2
    static let holdSeconds = 1.4
    static let fadeSeconds = 0.25
    static let size: CGFloat = 28

    /// Only a new commit sews. A failed one does not change the count.
    static func sews(funMode: Bool, oldCount: Int, newCount: Int) -> Bool {
        funMode && newCount > oldCount
    }
}

/// The chip with its needle holes, and the thread up to `progress`.
struct CommitSewnCheck: View {
    let progress: Double
    @Environment(\.rafuTheme) private var theme

    var body: some View {
        ZStack(alignment: .topLeading) {
            Circle()
                .fill(theme.palette.cardBackground)
                .stroke(theme.palette.borderStrong.opacity(0.6), lineWidth: 1)
            ForEach(Array(CommitCheckStitches.holes.enumerated()), id: \.offset) { _, hole in
                Circle()
                    .fill(theme.palette.textSecondary)
                    .frame(width: 2.4, height: 2.4)
                    .position(hole)
            }
            CommitCheckStitches()
                .trim(from: 0, to: progress)
                .stroke(
                    theme.palette.accent,
                    style: StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round))
        }
        .frame(width: CommitStitch.size, height: CommitStitch.size)
    }
}

/// Two stitches with a small gap at the corner, so that each shows as a stitch.
nonisolated struct CommitCheckStitches: Shape {
    static let holes = [
        CGPoint(x: 7, y: 14), CGPoint(x: 12, y: 19), CGPoint(x: 21, y: 9),
    ]

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.move(to: CGPoint(x: 8, y: 15))
            path.addLine(to: CGPoint(x: 11, y: 18))
            path.move(to: CGPoint(x: 13.2, y: 17.7))
            path.addLine(to: CGPoint(x: 20, y: 10))
        }
    }
}
