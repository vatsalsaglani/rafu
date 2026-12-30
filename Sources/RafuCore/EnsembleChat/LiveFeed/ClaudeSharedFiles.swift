import Foundation

/// The record of the Claude Code tool `SendUserFile` (124 calls examined on
/// 2026-12-30, Claude Code 2.1.358):
/// - The call has the input `{files: [path], caption, status, display}`.
/// - The result has `toolUseResult` = `{caption, display, attachments: [{path,
///   isImage, media_type, size, image_width, image_height, content_sha256, …}]}`.
///   About half of the results have no `toolUseResult`. Then only the paths of
///   the call are known.
/// - Not seen: a file that is not a PNG picture, and a call that failed.
enum ClaudeSharedFiles {
    static let toolName = "SendUserFile"

    /// The files that the call names, with no sizes. Nil when `block` is another
    /// call.
    static func call(_ block: [String: Any]) -> ChatSharedFiles? {
        guard AgentHistoryJSON.string(block["name"]) == toolName,
            let callID = AgentHistoryJSON.nonEmptyString(block["id"]),
            let input = AgentHistoryJSON.dictionary(block["input"]),
            let paths = AgentHistoryJSON.array(input["files"])
        else { return nil }
        return files(callID: callID, caption: input["caption"], of: paths) { path in
            AgentHistoryJSON.string(path).flatMap { file($0) }
        }
    }

    /// `call` with what its result says about the files. Nil when no file is left.
    static func result(_ call: ChatSharedFiles, _ result: Any?) -> ChatSharedFiles? {
        let result = AgentHistoryJSON.dictionary(result)
        guard let attachments = AgentHistoryJSON.array(result?["attachments"]),
            !attachments.isEmpty
        else { return call.files.isEmpty ? nil : call }
        let shared = files(
            callID: call.callID, caption: result?["caption"] ?? call.caption, of: attachments
        ) { value in
            guard let entry = AgentHistoryJSON.dictionary(value),
                let path = AgentHistoryJSON.string(entry["path"])
            else { return nil }
            return file(path, entry)
        }
        return shared.files.isEmpty ? nil : shared
    }

    private static func files(
        callID: String?, caption: Any?, of values: [Any], _ file: (Any) -> ChatSharedFile?
    ) -> ChatSharedFiles {
        // A list with no end must not become work.
        let files = values.prefix(ChatSharedFileLimits.files).compactMap(file)
        return ChatSharedFiles(
            callID: callID, caption: AgentHistoryJSON.nonEmptyString(caption), files: files,
            droppedCount: values.count - files.count)
    }

    private static func file(_ path: String, _ entry: [String: Any] = [:]) -> ChatSharedFile? {
        // The name decides too: an SVG file is never a picture here.
        let isPicture = entry["isImage"] == nil || AgentHistoryJSON.bool(entry["isImage"])
        return ChatSharedFile(
            path: AgentHistoryJSON.native(path),
            kind: isPicture ? ChatAttachmentRef.kind(ofPath: path) : .file,
            byteCount: AgentHistoryJSON.int(entry["size"]).map(Int64.init),
            width: AgentHistoryJSON.int(entry["image_width"]),
            height: AgentHistoryJSON.int(entry["image_height"]),
            checksum: AgentHistoryJSON.string(entry["content_sha256"]))
    }
}
