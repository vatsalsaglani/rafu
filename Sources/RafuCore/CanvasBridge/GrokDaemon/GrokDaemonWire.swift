import Foundation

/// The protobuf wire format, only as far as the two Grok daemon messages
/// need it: varints and length-delimited fields. Decoding is bounded and
/// skips unknown fields of wire types 0, 1, 2 and 5. Pure values, so every
/// byte has a test.
nonisolated enum GrokProtobuf {
    enum DecodeError: Error, Equatable {
        /// The input ends inside a tag, a varint or a field.
        case truncated
        /// A varint longer than 10 bytes, field number 0, a group wire type,
        /// or a known field with the wrong wire type.
        case malformed
        /// More fields than the bound.
        case tooLarge
    }

    /// Builds a message. A tag is a varint, so field 1000 takes two bytes
    /// (`0xC2 0x3E` for a length-delimited field).
    struct Writer {
        private(set) var bytes: [UInt8] = []

        mutating func varint(_ value: UInt64) {
            var value = value
            while value >= 0x80 {
                bytes.append(UInt8(value & 0x7F) | 0x80)
                value >>= 7
            }
            bytes.append(UInt8(value))
        }

        mutating func field(_ number: Int, varint value: UInt64) {
            varint(UInt64(number) << 3)
            varint(value)
        }

        mutating func field(_ number: Int, bytes value: [UInt8]) {
            varint(UInt64(number) << 3 | 2)
            varint(UInt64(value.count))
            bytes.append(contentsOf: value)
        }

        mutating func field(_ number: Int, string value: String) {
            field(number, bytes: Array(value.utf8))
        }
    }

    /// One decoded field. Fixed-width values (wire types 1 and 5) are
    /// skipped: no field Rafu reads has them.
    struct Field: Equatable {
        enum Value: Equatable {
            case varint(UInt64)
            case bytes(ArraySlice<UInt8>)
            case fixed
        }

        let number: Int
        let value: Value

        var varint: UInt64? {
            if case .varint(let value) = value { return value }
            return nil
        }

        var bytes: ArraySlice<UInt8>? {
            if case .bytes(let value) = value { return value }
            return nil
        }
    }

    static let maximumFields = 4_096

    /// All fields of one message, in order.
    static func fields(_ data: ArraySlice<UInt8>, maximumFields: Int = maximumFields)
        throws(DecodeError) -> [Field]
    {
        var index = data.startIndex
        var result: [Field] = []
        while index < data.endIndex {
            guard result.count < maximumFields else { throw .tooLarge }
            let tag = try readVarint(data, at: &index)
            let number = tag >> 3
            guard number >= 1, number <= 0x1FFF_FFFF else { throw .malformed }
            switch tag & 7 {
            case 0:
                result.append(
                    Field(number: Int(number), value: .varint(try readVarint(data, at: &index))))
            case 1, 5:
                let width = tag & 7 == 1 ? 8 : 4
                guard data.endIndex - index >= width else { throw .truncated }
                index += width
                result.append(Field(number: Int(number), value: .fixed))
            case 2:
                let length = try readVarint(data, at: &index)
                guard length <= UInt64(data.endIndex - index) else { throw .truncated }
                let end = index + Int(length)
                result.append(Field(number: Int(number), value: .bytes(data[index..<end])))
                index = end
            default:
                throw .malformed
            }
        }
        return result
    }

    /// One varint of at most 10 bytes.
    static func readVarint(_ data: ArraySlice<UInt8>, at index: inout Int) throws(DecodeError)
        -> UInt64
    {
        var value: UInt64 = 0
        for shift in stride(from: 0, to: 70, by: 7) {
            guard index < data.endIndex else { throw .truncated }
            let byte = data[index]
            index += 1
            if shift == 63, byte > 1 { throw .malformed }
            value |= UInt64(byte & 0x7F) << UInt64(shift)
            if byte < 0x80 { return value }
        }
        throw .malformed
    }
}

/// One row of a `ListSessions` response: only the id, the status, the event
/// counter and the turn ids. No title, no path.
public nonisolated struct GrokDaemonSessionRow: Equatable, Sendable {
    public var id: String
    public var status: UInt64
    /// Above 0 only when this daemon has the session loaded.
    public var lastEventID: UInt64
    public var hasRunningTurn: Bool
    public var queuedTurns: Int

    public init(
        id: String, status: UInt64, lastEventID: UInt64, hasRunningTurn: Bool = false,
        queuedTurns: Int = 0
    ) {
        self.id = id
        self.status = status
        self.lastEventID = lastEventID
        self.hasRunningTurn = hasRunningTurn
        self.queuedTurns = queuedTurns
    }
}

/// What `SendAction` answered.
public nonisolated struct GrokDaemonSendResult: Equatable, Sendable {
    public var turnID: String
    public var deliveredAs: UInt64

    public init(turnID: String, deliveredAs: UInt64) {
        self.turnID = turnID
        self.deliveredAs = deliveredAs
    }
}

/// The two requests and their two responses.
nonisolated enum GrokDaemonMessages {
    typealias Schema = GrokDaemonSchema
    static let maximumRows = 64

    /// `ListSessions` as a lookup of one id: `limit` 8, `all_workspaces`,
    /// an empty `local` filter and `session_id`. The daemon refuses a list
    /// with no scope (gRPC status 3).
    static func lookupRequest(sessionID: String) -> [UInt8] {
        var writer = GrokProtobuf.Writer()
        writer.field(Schema.ListSessionsField.limit, varint: Schema.lookupLimit)
        writer.field(Schema.ListSessionsField.allWorkspaces, varint: 1)
        writer.field(Schema.ListSessionsField.local, bytes: [])
        writer.field(Schema.ListSessionsField.sessionID, string: sessionID)
        return writer.bytes
    }

    /// `SendAction` with one user message, delivery QUEUE and a new client
    /// instance id.
    static func sendActionRequest(
        sessionID: String, text: String, messageID: String, clientInstanceID: String
    ) -> [UInt8] {
        typealias Field = Schema.SendActionField
        var message = GrokProtobuf.Writer()
        message.field(Field.text, string: text)
        message.field(Field.messageID, string: messageID)
        var userAction = GrokProtobuf.Writer()
        userAction.field(Field.userMessage, bytes: message.bytes)
        var action = GrokProtobuf.Writer()
        action.field(Field.userMessageAction, bytes: userAction.bytes)
        var request = GrokProtobuf.Writer()
        request.field(Field.sessionID, string: sessionID)
        request.field(Field.action, bytes: action.bytes)
        request.field(Field.delivery, varint: Schema.queueDelivery)
        request.field(Field.clientInstanceID, string: clientInstanceID)
        return request.bytes
    }

    static func sessionRows(_ data: ArraySlice<UInt8>) throws(GrokProtobuf.DecodeError)
        -> [GrokDaemonSessionRow]
    {
        var rows: [GrokDaemonSessionRow] = []
        for field in try GrokProtobuf.fields(data)
        where field.number == Schema.SessionField.sessions {
            guard let bytes = field.bytes else { throw .malformed }
            guard rows.count < maximumRows else { throw .tooLarge }
            rows.append(try sessionRow(bytes))
        }
        return rows
    }

    private static func sessionRow(_ data: ArraySlice<UInt8>) throws(GrokProtobuf.DecodeError)
        -> GrokDaemonSessionRow
    {
        typealias Field = Schema.SessionField
        var row = GrokDaemonSessionRow(id: "", status: 0, lastEventID: 0)
        for field in try GrokProtobuf.fields(data) {
            switch field.number {
            case Field.sessionID:
                row.id = try string(field)
            case Field.status:
                guard let value = field.varint else { throw .malformed }
                row.status = value
            case Field.lastEventID:
                guard let value = field.varint else { throw .malformed }
                row.lastEventID = value
            case Field.runningTurnID:
                guard field.bytes != nil else { throw .malformed }
                row.hasRunningTurn = true
            case Field.queuedTurnIDs:
                guard field.bytes != nil else { throw .malformed }
                row.queuedTurns += 1
            default:
                continue
            }
        }
        return row
    }

    static func sendResult(_ data: ArraySlice<UInt8>) throws(GrokProtobuf.DecodeError)
        -> GrokDaemonSendResult
    {
        typealias Field = Schema.SendResponseField
        var result = GrokDaemonSendResult(turnID: "", deliveredAs: 0)
        for field in try GrokProtobuf.fields(data) {
            switch field.number {
            case Field.turnID:
                result.turnID = try string(field)
            case Field.deliveredAs:
                guard let value = field.varint else { throw .malformed }
                result.deliveredAs = value
            default:
                continue
            }
        }
        return result
    }

    private static func string(_ field: GrokProtobuf.Field) throws(GrokProtobuf.DecodeError)
        -> String
    {
        guard let bytes = field.bytes, let value = String(bytes: bytes, encoding: .utf8) else {
            throw .malformed
        }
        return value
    }
}
