import Foundation

/// The short name of a rich view, for example `k7m2q-9xdp4`. Rafu makes it at
/// random (about 50 bits). A name alone gives no access: the store also needs
/// the terminal and the conversation.
///
/// A value always has the strict form, so it is safe as the name of a file.
public struct ChatViewName: RawRepresentable, Codable, Hashable, Sendable,
    CustomStringConvertible
{
    private static let alphabet = Array("abcdefghijklmnopqrstuvwxyz23456789".utf8)
    private static let hyphen = UInt8(ascii: "-")

    public let rawValue: String

    /// Nil when the text is not exactly `[a-z2-9]{5}-[a-z2-9]{5}`.
    public init?(rawValue: String) {
        let bytes = Array(rawValue.utf8)
        guard bytes.count == 11,
            bytes.indices.allSatisfy({
                $0 == 5 ? bytes[$0] == Self.hyphen : Self.alphabet.contains(bytes[$0])
            })
        else { return nil }
        self.rawValue = rawValue
    }

    private init(bytes: [UInt8]) { rawValue = String(decoding: bytes, as: UTF8.self) }

    public static func random(using generator: inout some RandomNumberGenerator) -> ChatViewName {
        ChatViewName(
            bytes: (0..<11).map { index in
                index == 5
                    ? hyphen : alphabet[Int.random(in: alphabet.indices, using: &generator)]
            })
    }

    public var description: String { rawValue }
}
