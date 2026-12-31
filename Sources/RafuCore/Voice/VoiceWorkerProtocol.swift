import Foundation

// The wire between the app and the `RafuMeetingsWorker --mode voice` helper
// (protocol 1; one helper for the voice, for the ears, or for both). Pure
// types only: the helper and the
// app share them, and `RafuCoreTests` tests them with no process.
//
// - Arguments: `--mode voice --protocol 1`, checked in `main.swift` before
//   `MeetingWorkerArguments.parse`, so the Meetings contract never changes.
// - Standard input, line 1: one JSON request (`VoiceWorkerRequest`, at most
//   `maximumRequestBytes`). Then binary frames both ways: 1 byte type,
//   4 bytes little-endian payload length, the payload (at most
//   `maximumPayloadBytes`). End of input ends the session, exit 0. An
//   unknown type or an over-size length ends the connection.
// - Standard error is discarded by the app. Text never goes to a log, in
//   either direction.

/// Limits and constants of the voice worker protocol.
public enum VoiceWorkerProtocol {
    public static let version = 1
    /// The sound that the helper sends: Float32, mono, in Hz.
    public static let speakSampleRate = 44_100
    /// The sound that the helper hears: PCM16, mono, in Hz.
    public static let hearSampleRate = 16_000
    /// The largest request line, newline not counted.
    public static let maximumRequestBytes = 16 * 1_024
    /// The largest payload after the 1-byte type and 4-byte length.
    public static let maximumPayloadBytes = 64 * 1_024
    /// The most characters of one `speak` text.
    public static let maximumSpeakCharacters = 300
    /// The most bytes of one utterance text (`partialText`/`finalText`): about
    /// 40 minutes of speech with a held key.
    public static let maximumUtteranceTextBytes = 32 * 1_024
    /// The most samples of one `utteranceSound` frame (100 ms at 16 kHz).
    public static let maximumHearFrameSamples = 1_600
    /// The most samples of one `sound` frame (0.25 s at 44,100 Hz).
    public static let maximumSpeakFrameSamples = 11_025
}

/// The argument list of the helper in voice mode.
public enum VoiceWorkerArguments {
    public static func make() -> [String] {
        ["--mode", "voice", "--protocol", String(VoiceWorkerProtocol.version)]
    }

    /// True for an argument list that names voice mode, whatever its
    /// protocol version. `main.swift` checks this before
    /// `MeetingWorkerArguments.parse`, so a Meetings argument list is never
    /// read as voice mode and the reverse.
    public static func isVoiceMode(_ arguments: [String]) -> Bool {
        arguments.count >= 2 && arguments[0] == "--mode" && arguments[1] == "voice"
    }

    /// Parses the arguments after the executable name. Each other shape is
    /// refused.
    public static func parse(_ arguments: [String]) throws(MeetingWorkerUsageError) {
        guard arguments.count == 4, arguments[0] == "--mode", arguments[1] == "voice",
            arguments[2] == "--protocol"
        else { throw .wrongArguments }
        guard arguments[3] == String(VoiceWorkerProtocol.version) else {
            throw .unsupportedProtocol
        }
    }
}

/// Request line 1: at least one of `speak`, `hear`.
public struct VoiceWorkerRequest: Codable, Equatable, Sendable {
    public var protocolVersion: Int
    public var speak: VoiceWorkerSpeakRequest?
    public var hear: VoiceWorkerHearRequest?

    public init(
        protocolVersion: Int = VoiceWorkerProtocol.version,
        speak: VoiceWorkerSpeakRequest? = nil, hear: VoiceWorkerHearRequest? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.speak = speak
        self.hear = hear
    }
}

/// The `speak` part of the request: where the Supertonic 3 files are, and
/// how to use them.
public struct VoiceWorkerSpeakRequest: Codable, Equatable, Sendable {
    public var modelFolder: String
    public var voice: String
    public var language: String
    public var steps: Int
    public var speed: Double

    public init(
        modelFolder: String, voice: String, language: String = "en", steps: Int = 8,
        speed: Double = 1.05
    ) {
        self.modelFolder = modelFolder
        self.voice = voice
        self.language = language
        self.steps = steps
        self.speed = speed
    }
}

/// The `hear` part of the request: where the Nemotron English files
/// are, and the chunk tier.
public struct VoiceWorkerHearRequest: Codable, Equatable, Sendable {
    public var modelFolder: String
    public var chunkMilliseconds: Int

    public init(modelFolder: String, chunkMilliseconds: Int = 1_120) {
        self.modelFolder = modelFolder
        self.chunkMilliseconds = chunkMilliseconds
    }
}

/// Why a request line was refused.
public enum VoiceWorkerRequestError: Error, Equatable, Sendable {
    case neitherPartPresent
    case badProtocolVersion
    case badModelFolder
    case badVoice
    case badSteps
    case badSpeed
    case badLanguage
    case badChunkMilliseconds
    case notAFolder
    case symbolicLinkInPath
    /// A file the catalog needs is not in the model folder: never a library
    /// call that might start a download.
    case modelMissing

    /// The exit code the helper uses for this error.
    public var exitCode: MeetingWorkerExitCode {
        switch self {
        case .modelMissing: .modelMissing
        default: .badRequest
        }
    }

    /// The short, stable code in an `error` line (never user text).
    public var wireCode: Int {
        switch self {
        case .neitherPartPresent: 1
        case .badProtocolVersion: 2
        case .badModelFolder: 3
        case .badVoice: 4
        case .badSteps: 5
        case .badLanguage: 6
        case .badChunkMilliseconds: 7
        case .notAFolder: 8
        case .symbolicLinkInPath: 9
        case .modelMissing: 10
        case .badSpeed: 11
        }
    }
}

extension VoiceWorkerRequest {
    /// The shape of the path only (no file I/O, so this stays pure): an
    /// absolute path with no `.` or `..` component. The helper's own file
    /// check (step 4 of the plan, `MeetingWorkerPathCheck.check`, already
    /// proven for Meetings) refuses a symbolic link in any part; that needs
    /// `lstat` and so cannot live in this pure request type.
    static func isValidModelFolder(_ path: String) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let components = path.split(separator: "/")
        return !components.contains(where: { $0 == "." || $0 == ".." })
    }

    /// Checked once by the helper before it loads anything: `voice` matches
    /// `^[FM][1-5]$`, `steps` is 2 to 16, `speed` is 0.7 to 1.5,
    /// `chunkMilliseconds` is 1,120 (the only tier Rafu's catalogue pins),
    /// each model folder is an absolute path with no `.`/`..` component
    /// (the symbolic-link check is the helper's own file check, see
    /// `isValidModelFolder`).
    public func validated() throws(VoiceWorkerRequestError) -> VoiceWorkerRequest {
        guard protocolVersion == VoiceWorkerProtocol.version else { throw .badProtocolVersion }
        guard speak != nil || hear != nil else { throw .neitherPartPresent }
        if let speak {
            guard Self.isValidModelFolder(speak.modelFolder) else { throw .badModelFolder }
            guard Self.isVoiceCode(speak.voice) else { throw .badVoice }
            guard (2...16).contains(speak.steps) else { throw .badSteps }
            guard (0.7...1.5).contains(speak.speed) else { throw .badSpeed }
            guard speak.language == "en" else { throw .badLanguage }
        }
        if let hear {
            guard Self.isValidModelFolder(hear.modelFolder) else { throw .badModelFolder }
            guard hear.chunkMilliseconds == 1_120 else { throw .badChunkMilliseconds }
        }
        return self
    }

    /// `F1`...`F5`, `M1`...`M5`.
    static func isVoiceCode(_ code: String) -> Bool {
        guard code.count == 2, let first = code.first, let last = code.last,
            let digit = last.wholeNumberValue
        else { return false }
        return (first == "F" || first == "M") && (1...5).contains(digit)
    }

    /// Checks the shape and then the file system: each model folder is a real
    /// folder, no part of its path is a symbolic link, and the files are all
    /// there. Never a library call that might start a download: a missing file
    /// is refused here, first.
    ///
    /// A part that fails is not in the result, and the other part goes on. With
    /// no part left it throws the reason.
    public func validate() throws(VoiceWorkerRequestError) -> VoiceWorkerRequest {
        var request = try validated()
        var problem = VoiceWorkerRequestError.modelMissing
        if let speak {
            do {
                try Self.check(speak.modelFolder, missing: VoiceModelLayout.missingEntries)
            } catch {
                request.speak = nil
                problem = error
            }
        }
        if let hear {
            do {
                try Self.check(hear.modelFolder) {
                    MeetingWorkerModelLayout.missingEntries(for: .nemotronEnglish, in: $0)
                }
            } catch {
                request.hear = nil
                problem = error
            }
        }
        guard request.speak != nil || request.hear != nil else { throw problem }
        return request
    }

    private static func check(
        _ path: String, missing: (URL) -> [String]
    ) throws(VoiceWorkerRequestError) {
        do {
            try MeetingWorkerPathCheck.check(path: path, expect: .folder)
        } catch {
            switch error {
            case .symbolicLinkInPath: throw .symbolicLinkInPath
            case .modelMissing: throw .modelMissing
            case .notAFolder: throw .notAFolder
            default: throw .badModelFolder
            }
        }
        guard missing(URL(fileURLWithPath: path, isDirectory: true)).isEmpty else {
            throw .modelMissing
        }
    }
}

/// The Supertonic 3 files that `Supertonic3Manager` needs, checked before
/// the helper loads anything. `VoiceNaturalVoiceCatalog.files` already
/// gives the layout FluidAudio itself expects (each `localPath` under
/// `VoiceNaturalVoiceCatalog.localFolderName`, which FluidAudio appends to
/// the folder Rafu passes as `directory:`).
public enum VoiceModelLayout {
    public static func requiredEntries() -> [String] {
        VoiceNaturalVoiceCatalog.files.map(\.localPath)
    }

    /// The required entries that are not in `folder`.
    public static func missingEntries(in folder: URL) -> [String] {
        requiredEntries().filter { entry in
            !FileManager.default.fileExists(atPath: folder.appendingPathComponent(entry).path)
        }
    }
}
