import Foundation

/// The pages of one or more versions as one tour, for an update over more than
/// one version. The newest version comes first. In a version the order of the
/// file is the order of importance, because an older version gives only its
/// first pages.
public struct WhatsNewTour: Equatable, Sendable {
    /// All pages together: one row of icons in the smallest window.
    public static let maximumPages = 12
    /// `script/release_checks.py check-whats-new` has this limit too.
    public static let maximumPagesOfVersion = 8
    public static let pagesOfOlderVersion = 4

    public struct Page: Equatable, Sendable, Identifiable {
        public let version: String
        public let feature: WhatsNewContent.Feature
        /// The first page of each version but the newest one.
        public let startsVersion: Bool

        /// One id is on one page only: see `init(releases:)`.
        public var id: String { feature.id }
    }

    public let pages: [Page]
    /// The versions that gave a page, the newest first.
    public let versions: [String]
    /// The line about the smaller changes, by version.
    public let also: [String: String]

    /// Nil when there is no page. A name that is not a version is left out. A
    /// feature that a newer version has too is left out: the newer page tells
    /// the user what is true now.
    public init?(releases: [(version: String, content: WhatsNewContent)]) {
        let releases = releases.compactMap { release in
            SemanticVersion(release.version).map { (order: $0, release: release) }
        }
        .sorted { $0.order > $1.order }
        .map(\.release)

        var pages: [Page] = []
        var versions: [String] = []
        var also: [String: String] = [:]
        var known: Set<String> = []
        for (version, content) in releases {
            let features = content.features.filter { known.insert($0.id).inserted }
            let limit = versions.isEmpty ? Self.maximumPagesOfVersion : Self.pagesOfOlderVersion
            let taken = features.prefix(min(limit, Self.maximumPages - pages.count))
            guard !taken.isEmpty else { continue }
            pages += taken.enumerated().map { place, feature in
                Page(
                    version: version, feature: feature,
                    startsVersion: place == 0 && !versions.isEmpty)
            }
            versions.append(version)
            also[version] = content.also
        }
        guard !pages.isEmpty else { return nil }
        self.pages = pages
        self.versions = versions
        self.also = also
    }
}
