import Foundation

/// HPACK (RFC 7541) for the Grok daemon client.
///
/// - The request encoder writes each field as a literal without indexing,
///   with a new name and no Huffman coding. It never adds to the server's
///   table.
/// - The decoder is complete: the server (Node's HTTP/2 stack) sends
///   Huffman strings and indexes fields in its dynamic table, so reading
///   `grpc-status` needs the static table, the dynamic table (at most 4,096
///   bytes, the protocol default; Rafu never changes it) and the Huffman
///   code of Appendix B.
nonisolated enum GrokHPACK {
    struct Header: Equatable, Sendable {
        var name: String
        var value: String

        init(_ name: String, _ value: String) {
            self.name = name
            self.value = value
        }
    }

    enum DecodeError: Error, Equatable {
        case truncated
        case integerOverflow
        case badIndex
        case badHuffman
        case tableSizeUpdate
        case tooLarge
    }

    /// The protocol default for `SETTINGS_HEADER_TABLE_SIZE`.
    static let defaultTableSize = 4_096

    // MARK: Encoding

    /// Literal fields without indexing, new names, raw strings.
    static func encode(_ headers: [Header]) -> [UInt8] {
        var bytes: [UInt8] = []
        for header in headers {
            bytes.append(0x00)
            appendString(Array(header.name.utf8), to: &bytes)
            appendString(Array(header.value.utf8), to: &bytes)
        }
        return bytes
    }

    static func appendString(_ string: [UInt8], to bytes: inout [UInt8]) {
        appendInteger(string.count, prefixBits: 7, flags: 0x00, to: &bytes)
        bytes.append(contentsOf: string)
    }

    /// RFC 7541 section 5.1.
    static func appendInteger(_ value: Int, prefixBits: Int, flags: UInt8, to bytes: inout [UInt8])
    {
        let limit = (1 << prefixBits) - 1
        guard value >= limit else {
            bytes.append(flags | UInt8(value))
            return
        }
        bytes.append(flags | UInt8(limit))
        var rest = value - limit
        while rest >= 0x80 {
            bytes.append(UInt8(rest & 0x7F) | 0x80)
            rest >>= 7
        }
        bytes.append(UInt8(rest))
    }

    // MARK: Decoding

    /// One connection's decoding context: the dynamic table lives as long as
    /// the connection and is shared by all its header blocks.
    struct Decoder {
        /// The largest table the peer may ask for (the SETTINGS value).
        let maximumTableSize: Int
        /// The size the peer chose with a table size update.
        private(set) var tableSize: Int
        /// Newest first, as indexed from 62 on.
        private var entries: [(name: [UInt8], value: [UInt8])] = []
        private var usedSize = 0

        /// A header list holds at most this many fields and bytes.
        static let maximumHeaders = 64
        static let maximumListBytes = 16_384

        init(maximumTableSize: Int = GrokHPACK.defaultTableSize) {
            self.maximumTableSize = maximumTableSize
            tableSize = maximumTableSize
        }

        var dynamicEntryCount: Int { entries.count }

        mutating func decode(_ block: ArraySlice<UInt8>) throws(DecodeError) -> [Header] {
            var index = block.startIndex
            var headers: [Header] = []
            var listBytes = 0
            while index < block.endIndex {
                let first = block[index]
                let field: (name: [UInt8], value: [UInt8])
                if first & 0x80 != 0 {
                    let position = try GrokHPACK.integer(block, at: &index, prefixBits: 7)
                    field = try entry(at: position)
                } else if first & 0xC0 == 0x40 {
                    field = try literal(block, at: &index, prefixBits: 6)
                    insert(field)
                } else if first & 0xE0 == 0x20 {
                    // Only before the first field of a block (section 4.2).
                    guard headers.isEmpty else { throw .tableSizeUpdate }
                    let size = try GrokHPACK.integer(block, at: &index, prefixBits: 5)
                    guard size <= maximumTableSize else { throw .tableSizeUpdate }
                    tableSize = size
                    evict(toFit: 0)
                    continue
                } else {
                    // 0000xxxx without indexing, 0001xxxx never indexed.
                    field = try literal(block, at: &index, prefixBits: 4)
                }
                listBytes += field.name.count + field.value.count + 32
                guard headers.count < Self.maximumHeaders, listBytes <= Self.maximumListBytes else {
                    throw .tooLarge
                }
                headers.append(
                    Header(
                        String(decoding: field.name, as: UTF8.self),
                        String(decoding: field.value, as: UTF8.self)))
            }
            return headers
        }

        private func entry(at position: Int) throws(DecodeError) -> (name: [UInt8], value: [UInt8])
        {
            guard position >= 1 else { throw .badIndex }
            if position <= GrokHPACK.staticTable.count {
                let item = GrokHPACK.staticTable[position - 1]
                return (Array(item.name.utf8), Array(item.value.utf8))
            }
            let dynamic = position - GrokHPACK.staticTable.count - 1
            guard dynamic < entries.count else { throw .badIndex }
            return entries[dynamic]
        }

        private func literal(_ block: ArraySlice<UInt8>, at index: inout Int, prefixBits: Int)
            throws(DecodeError) -> (name: [UInt8], value: [UInt8])
        {
            let nameIndex = try GrokHPACK.integer(block, at: &index, prefixBits: prefixBits)
            let name =
                nameIndex == 0
                ? try GrokHPACK.string(block, at: &index) : try entry(at: nameIndex).name
            let value = try GrokHPACK.string(block, at: &index)
            return (name, value)
        }

        /// Section 4.4: an entry larger than the table empties it and is not
        /// added.
        private mutating func insert(_ field: (name: [UInt8], value: [UInt8])) {
            let size = field.name.count + field.value.count + 32
            guard size <= tableSize else {
                entries.removeAll()
                usedSize = 0
                return
            }
            evict(toFit: size)
            entries.insert(field, at: 0)
            usedSize += size
        }

        private mutating func evict(toFit size: Int) {
            while usedSize + size > tableSize, let last = entries.popLast() {
                usedSize -= last.name.count + last.value.count + 32
            }
        }
    }

    /// RFC 7541 section 5.1, bounded to values below 2^24.
    static func integer(_ block: ArraySlice<UInt8>, at index: inout Int, prefixBits: Int)
        throws(DecodeError) -> Int
    {
        guard index < block.endIndex else { throw .truncated }
        let limit = (1 << prefixBits) - 1
        var value = Int(block[index]) & limit
        index += 1
        guard value == limit else { return value }
        var shift = 0
        while true {
            guard index < block.endIndex else { throw .truncated }
            let byte = block[index]
            index += 1
            value += Int(byte & 0x7F) << shift
            guard value < 1 << 24 else { throw .integerOverflow }
            if byte & 0x80 == 0 { return value }
            shift += 7
            guard shift <= 21 else { throw .integerOverflow }
        }
    }

    /// Section 5.2: a raw or a Huffman string.
    static func string(_ block: ArraySlice<UInt8>, at index: inout Int) throws(DecodeError)
        -> [UInt8]
    {
        guard index < block.endIndex else { throw .truncated }
        let huffman = block[index] & 0x80 != 0
        let length = try integer(block, at: &index, prefixBits: 7)
        guard length <= block.endIndex - index else { throw .truncated }
        let bytes = block[index..<(index + length)]
        index += length
        return huffman ? try Huffman.decode(bytes) : Array(bytes)
    }

    // MARK: Huffman

    /// The canonical Huffman code of RFC 7541 Appendix B. The code is
    /// canonical (codes of one length are consecutive, in symbol order), so
    /// the 257 code lengths define it; `codes` is rebuilt from them and the
    /// tests compare it with the appendix.
    enum Huffman {
        /// The code length of each symbol, 0 to 255, then EOS (256).
        static let codeLengths: [UInt8] = [
            13, 23, 28, 28, 28, 28, 28, 28, 28, 24, 30, 28, 28, 30, 28, 28,
            28, 28, 28, 28, 28, 28, 30, 28, 28, 28, 28, 28, 28, 28, 28, 28,
            6, 10, 10, 12, 13, 6, 8, 11, 10, 10, 8, 11, 8, 6, 6, 6,
            5, 5, 5, 6, 6, 6, 6, 6, 6, 6, 7, 8, 15, 6, 12, 10,
            13, 6, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7, 7,
            7, 7, 7, 7, 7, 7, 7, 7, 8, 7, 8, 13, 19, 13, 14, 6,
            15, 5, 6, 5, 6, 5, 6, 6, 6, 5, 7, 7, 6, 6, 6, 5,
            6, 7, 6, 5, 5, 6, 7, 7, 7, 7, 7, 15, 11, 14, 13, 28,
            20, 22, 20, 20, 22, 22, 22, 23, 22, 23, 23, 23, 23, 23, 24, 23,
            24, 24, 22, 23, 24, 23, 23, 23, 23, 21, 22, 23, 22, 23, 23, 24,
            22, 21, 20, 22, 22, 23, 23, 21, 23, 22, 22, 24, 21, 22, 23, 23,
            21, 21, 22, 21, 23, 22, 23, 23, 20, 22, 22, 22, 23, 22, 22, 23,
            26, 26, 20, 19, 22, 23, 22, 25, 26, 26, 26, 27, 27, 26, 24, 25,
            19, 21, 26, 27, 27, 26, 27, 24, 21, 21, 26, 26, 28, 27, 27, 27,
            20, 24, 20, 21, 22, 21, 21, 23, 22, 22, 25, 25, 24, 24, 26, 23,
            26, 27, 26, 26, 27, 27, 27, 27, 27, 28, 27, 27, 27, 27, 27, 26,
            30,
        ]

        static let endOfString = 256
        static let maximumLength = 30

        /// The symbols ordered by (length, symbol), and for each length the
        /// first code and the position of its first symbol in that order.
        private struct Canonical {
            var symbols: [Int] = []
            var firstCode = [UInt32](repeating: 0, count: maximumLength + 2)
            var firstIndex = [Int](repeating: 0, count: maximumLength + 2)
            var count = [Int](repeating: 0, count: maximumLength + 2)
            var codes = [UInt32](repeating: 0, count: 257)
        }

        private static let canonical: Canonical = {
            var table = Canonical()
            table.symbols = (0...256).sorted {
                (codeLengths[$0], $0) < (codeLengths[$1], $1)
            }
            var code: UInt32 = 0
            var previous = Int(codeLengths[table.symbols[0]])
            for (position, symbol) in table.symbols.enumerated() {
                let length = Int(codeLengths[symbol])
                if position > 0 { code = (code + 1) << UInt32(length - previous) }
                previous = length
                if table.count[length] == 0 {
                    table.firstCode[length] = code
                    table.firstIndex[length] = position
                }
                table.count[length] += 1
                table.codes[symbol] = code
            }
            return table
        }()

        /// The code of each symbol, 0 to 256.
        static var codes: [UInt32] { canonical.codes }

        static func decode(_ bytes: ArraySlice<UInt8>) throws(DecodeError) -> [UInt8] {
            let table = canonical
            var output: [UInt8] = []
            output.reserveCapacity(bytes.count * 8 / 5)
            var code: UInt32 = 0
            var length = 0
            // Bits of the current code that are all ones (possible padding).
            var allOnes = true
            for byte in bytes {
                for bit in stride(from: 7, through: 0, by: -1) {
                    let value = UInt32((byte >> UInt8(bit)) & 1)
                    code = code << 1 | value
                    length += 1
                    allOnes = allOnes && value == 1
                    guard length <= maximumLength else { throw .badHuffman }
                    let count = table.count[length]
                    guard count > 0, code >= table.firstCode[length],
                        code - table.firstCode[length] < UInt32(count)
                    else { continue }
                    let symbol = table.symbols[
                        table.firstIndex[length] + Int(code - table.firstCode[length])]
                    // Section 5.2: EOS inside a string is an error.
                    guard symbol != endOfString else { throw .badHuffman }
                    output.append(UInt8(symbol))
                    code = 0
                    length = 0
                    allOnes = true
                }
            }
            // Padding: fewer than 8 bits, all ones (the start of EOS).
            guard length < 8, allOnes else { throw .badHuffman }
            return output
        }

        /// Huffman coding, for tests and the fake daemon only: the request
        /// encoder sends raw strings.
        static func encode(_ bytes: [UInt8]) -> [UInt8] {
            var output: [UInt8] = []
            var buffer: UInt64 = 0
            var bits = 0
            for byte in bytes {
                let length = Int(codeLengths[Int(byte)])
                buffer = buffer << UInt64(length) | UInt64(codes[Int(byte)])
                bits += length
                while bits >= 8 {
                    bits -= 8
                    output.append(UInt8(truncatingIfNeeded: buffer >> UInt64(bits)))
                }
                buffer &= (1 << UInt64(bits)) - 1
            }
            if bits > 0 {
                let padding = 8 - bits
                output.append(
                    UInt8(
                        truncatingIfNeeded: buffer << UInt64(padding) | ((1 << UInt64(padding)) - 1)
                    ))
            }
            return output
        }
    }

    // MARK: Static table

    /// RFC 7541 Appendix A, indexes 1 to 61.
    static let staticTable: [(name: String, value: String)] = [
        (":authority", ""), (":method", "GET"), (":method", "POST"), (":path", "/"),
        (":path", "/index.html"), (":scheme", "http"), (":scheme", "https"), (":status", "200"),
        (":status", "204"), (":status", "206"), (":status", "304"), (":status", "400"),
        (":status", "404"), (":status", "500"), ("accept-charset", ""),
        ("accept-encoding", "gzip, deflate"), ("accept-language", ""), ("accept-ranges", ""),
        ("accept", ""), ("access-control-allow-origin", ""), ("age", ""), ("allow", ""),
        ("authorization", ""), ("cache-control", ""), ("content-disposition", ""),
        ("content-encoding", ""), ("content-language", ""), ("content-length", ""),
        ("content-location", ""), ("content-range", ""), ("content-type", ""), ("cookie", ""),
        ("date", ""), ("etag", ""), ("expect", ""), ("expires", ""), ("from", ""), ("host", ""),
        ("if-match", ""), ("if-modified-since", ""), ("if-none-match", ""), ("if-range", ""),
        ("if-unmodified-since", ""), ("last-modified", ""), ("link", ""), ("location", ""),
        ("max-forwards", ""), ("proxy-authenticate", ""), ("proxy-authorization", ""),
        ("range", ""), ("referer", ""), ("refresh", ""), ("retry-after", ""), ("server", ""),
        ("set-cookie", ""), ("strict-transport-security", ""), ("transfer-encoding", ""),
        ("user-agent", ""), ("vary", ""), ("via", ""), ("www-authenticate", ""),
    ]
}
