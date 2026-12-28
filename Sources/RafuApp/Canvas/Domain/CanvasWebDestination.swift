import Foundation
import RafuCore

/// The address a web card keeps.
///
/// `.localApp` is the address of a web app on this Mac. `.open` comes from the
/// address bar, so the user can send a card to any site. An agent makes a local
/// app, or a page on the one site that the user approved (`staysOnSite`).
nonisolated struct CanvasWebDestination: Equatable, Sendable {
    enum Access: String, Codable, Sendable {
        case localApp
        case open
    }

    /// Empty for a new card that waits for its first address.
    let address: String
    let access: Access
    /// The user approved this address for an agent. The page stays on its site
    /// until the user types another address.
    let staysOnSite: Bool

    /// A new web card: no address yet, and the address bar has the focus.
    static let blank = CanvasWebDestination(address: "", access: .open)
    static let blankTitle = "Web Page"

    private static let localBytes = 2_048
    private static let openBytes = 4_096

    private init(address: String, access: Access, staysOnSite: Bool = false) {
        self.address = address
        self.access = access
        self.staysOnSite = staysOnSite
    }

    /// The address that the user approved for an agent.
    init(approved outside: CanvasAgentWebAddress) throws {
        self.init(address: outside.address, access: .open, staysOnSite: true)
        try validate()
    }

    /// An app on this Mac. The query and the fragment are not kept.
    init(_ input: String) throws {
        guard
            var parts = URLComponents(
                string: input.trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = parts.host?.lowercased(), Self.isLoopback(host: host),
            parts.user == nil, parts.password == nil,
            parts.port.map({ (1...65_535).contains($0) }) ?? true
        else { throw CanvasError.invalidURL }
        parts.scheme = scheme
        parts.host = host
        parts.query = nil
        parts.fragment = nil
        if parts.path.isEmpty { parts.path = "/" }
        guard let url = parts.url, url.absoluteString.utf8.count <= Self.localBytes else {
            throw CanvasError.invalidURL
        }
        address = url.absoluteString
        access = .localApp
        staysOnSite = false
    }

    /// What the user typed in the address bar. A name with no scheme gets
    /// `https`, and one on this Mac gets `http`. The query stays, because many
    /// pages need it. The fragment and a user name or password do not.
    init(typed input: String) throws {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else {
            throw CanvasError.invalidWebAddress
        }
        let hasScheme = text.contains("://")
        guard hasScheme || !Self.namesAnotherScheme(text),
            var parts = URLComponents(string: hasScheme ? text : "https://" + text),
            let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
            let host = parts.encodedHost?.lowercased(), !host.isEmpty,
            hasScheme || Self.isLoopback(host: host) || Self.isDotted(host),
            parts.port.map({ (1...65_535).contains($0) }) ?? true
        else { throw CanvasError.invalidWebAddress }
        parts.scheme = !hasScheme && Self.isLoopback(host: host) ? "http" : scheme
        parts.encodedHost = host
        parts.user = nil
        parts.password = nil
        parts.fragment = nil
        if parts.path.isEmpty { parts.path = "/" }
        guard let url = parts.url, url.absoluteString.utf8.count <= Self.openBytes else {
            throw CanvasError.invalidWebAddress
        }
        address = url.absoluteString
        access = .open
        staysOnSite = false
    }

    var url: URL? { address.isEmpty ? nil : URL(string: address) }
    var isBlank: Bool { address.isEmpty }

    /// "example.com" (with no "www."), or "localhost:3000" with a port.
    var siteLabel: String { url.flatMap(Self.siteLabel) ?? Self.blankTitle }

    /// What agents and exports get. An address that the user typed can hold
    /// private data in its path and its query, so only its site goes out.
    var sharedAddress: String {
        guard access == .open, !staysOnSite else { return address }
        guard let url, let scheme = url.scheme, let site = Self.authority(url) else { return "" }
        return "\(scheme)://\(site)"
    }

    /// Whether a card still has the name that Rafu gave it for this address.
    func isAutomaticTitle(_ title: String) -> Bool {
        title == address || title == siteLabel || title == Self.blankTitle
            || title == String(address.prefix(120))
    }

    /// Whether the card's page may go to `candidate`.
    func permitsNavigation(to candidate: URL) -> Bool {
        switch access {
        case .open where staysOnSite:
            return candidate.scheme?.lowercased() == "https" && Self.isWebAddress(candidate)
                && url.flatMap(Self.siteLabel) == Self.siteLabel(candidate)
        case .open:
            return Self.isWebAddress(candidate)
        case .localApp:
            guard let url, let other = try? Self(candidate.absoluteString).url else { return false }
            let a = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let b = URLComponents(url: other, resolvingAgainstBaseURL: false)
            let defaultPort = url.scheme == "https" ? 443 : 80
            return a?.scheme == b?.scheme && a?.host == b?.host
                && (a?.port ?? defaultPort) == (b?.port ?? defaultPort)
        }
    }

    func validate() throws {
        switch access {
        case .localApp:
            guard try Self(address).address == address else { throw CanvasError.invalidURL }
        case .open where staysOnSite:
            guard try CanvasAgentWebAddress.outside(address)?.address == address else {
                throw CanvasError.invalidWebAddress
            }
        case .open:
            guard !isBlank else { return }
            guard try Self(typed: address).address == address else {
                throw CanvasError.invalidWebAddress
            }
        }
    }

    // MARK: Addresses

    /// An http or https address with a host and no credentials.
    static func isWebAddress(_ url: URL) -> Bool {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return false
        }
        return ["http", "https"].contains(parts.scheme?.lowercased() ?? "")
            && parts.encodedHost?.isEmpty == false && parts.user == nil && parts.password == nil
    }

    static func isLoopback(host: String) -> Bool {
        ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host.lowercased())
    }

    static func isLoopback(_ url: URL) -> Bool { url.host().map(isLoopback(host:)) ?? false }

    static func siteLabel(_ url: URL) -> String? {
        guard let site = authority(url) else { return nil }
        let short = site.dropFirst(4)
        return site.hasPrefix("www.") && short.contains(".") ? String(short) : site
    }

    /// The host as it goes on the network (an international name in its
    /// `xn--` form, so it cannot look like another site), with the port.
    private static func authority(_ url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            let host = parts.encodedHost, !host.isEmpty
        else { return nil }
        let name = host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
        return parts.port.map { "\(name):\($0)" } ?? name
    }

    private static func isDotted(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count >= 2 && parts.allSatisfy { !$0.isEmpty }
    }

    /// "javascript:…" and "mailto:…" name a scheme. "localhost:3000" and
    /// "example.com:8080/x" name a port.
    private static func namesAnotherScheme(_ text: String) -> Bool {
        guard !text.hasPrefix("["), let colon = text.firstIndex(of: ":") else { return false }
        let before = text[..<colon]
        guard !before.contains(where: { "/?#".contains($0) }) else { return false }
        let port = text[text.index(after: colon)...].prefix { !"/?#".contains($0) }
        return port.isEmpty || !port.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

/// A board saved before the address bar has no `access`: it stays a local app,
/// with the same bytes when it is saved again.
nonisolated extension CanvasWebDestination: Codable {
    private enum CodingKeys: String, CodingKey { case address, access, staysOnSite }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            address: try values.decode(String.self, forKey: .address),
            access: try values.decodeIfPresent(Access.self, forKey: .access) ?? .localApp,
            staysOnSite: try values.decodeIfPresent(Bool.self, forKey: .staysOnSite) ?? false)
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(address, forKey: .address)
        if access != .localApp { try values.encode(access, forKey: .access) }
        if staysOnSite { try values.encode(true, forKey: .staysOnSite) }
    }
}

/// What the address bar says about the connection. Each case has a word and a
/// glyph.
nonisolated enum CanvasWebConnection: Equatable, Sendable {
    case local
    case secure
    case notSecure

    init(url: URL, hasOnlySecureContent: Bool) {
        self =
            if CanvasWebDestination.isLoopback(url) {
                .local
            } else if url.scheme == "https", hasOnlySecureContent {
                .secure
            } else {
                .notSecure
            }
    }

    var word: String {
        switch self {
        case .local: "Local"
        case .secure: "Secure"
        case .notSecure: "Not secure"
        }
    }

    var symbol: String {
        switch self {
        case .local: "laptopcomputer"
        case .secure: "lock.fill"
        case .notSecure: "exclamationmark.triangle"
        }
    }

    var help: String {
        switch self {
        case .local: "This page is on your Mac."
        case .secure: "The connection to this site is encrypted."
        case .notSecure: "Other people on the network can read or change this page."
        }
    }
}

/// The small mark that identifies a site: its first letter, or the port of an
/// app on this Mac, where each host has the same name.
nonisolated enum CanvasWebSiteMark: Equatable, Sendable {
    case letter(String)
    case port(String)
    case none

    init(_ url: URL?) {
        guard let url, let host = URLComponents(url: url, resolvingAgainstBaseURL: false)?.host
        else {
            self = .none
            return
        }
        if CanvasWebDestination.isLoopback(url) {
            self = url.port.map { .port(String($0)) } ?? .letter("L")
            return
        }
        let name = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        self = name.first { $0.isLetter || $0.isNumber }.map { .letter($0.uppercased()) } ?? .none
    }
}
