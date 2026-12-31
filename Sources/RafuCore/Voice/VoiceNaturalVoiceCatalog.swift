import Foundation

// The Supertonic 3 catalog: data only. A pinned Hugging Face revision, so
// its bytes cannot change; the BigScience Open RAIL-M licence name and
// where its text is published; the ten named voices Settings shows in the
// menu (the maker gives no name, only F1...F5, M1...M5; these names and
// descriptions are Rafu's own, after the maker's `voices.md`).
//
// Where the values come from (a developer step on 2026-12-31, not run by
// the app): the Hugging Face tree API at the pinned revision gives each
// file's size and, for a large (LFS) file, its `lfs.oid`, which already is
// the SHA-256. For a small file with no `lfs.oid`, its git blob id from the
// same tree API was checked against the file already cached on this Mac by
// the spike (`~/.cache/fluidaudio/Models/supertonic-3/`, the folder name
// `ModelNames.Repo.supertonic3.folderName` gives), or, for the one file the
// Rafu catalogue needs that FluidAudio itself never downloads (`LICENSE`,
// kept so Settings can show the full licence text with no network call),
// downloaded once into a scratch folder; only then was its own SHA-256
// taken. 37 files, 171,674,825 bytes total, matching the plan's own CHECKED
// figure byte for byte. `Tests/RafuCoreTests/Meetings/Models/Support/CatalogHashesScript.swift`
// is the general form of this same process.
//
// `MeetingModelFile` (repository/revision/remote and local path/size/sha256)
// is reused as is: Meetings and this catalogue describe the exact same kind
// of pinned download, and `MeetingModelVerifier` now has an overload that
// checks a plain file list, so neither catalogue needs a shared "entry" type.

/// One of Supertonic 3's ten voices, as Settings shows it.
public struct VoiceNaturalVoice: Hashable, Sendable, Identifiable {
    /// The id on the wire and in `voice.local.voiceID` (`supertonic3:F1`):
    /// `F1`...`F5`, `M1`...`M5`.
    public var id: String
    /// The name in the menu, chosen by Rafu (the maker names none).
    public var name: String
    /// The short description beside the name, after the maker's `voices.md`.
    public var voiceDescription: String

    public init(id: String, name: String, voiceDescription: String) {
        self.id = id
        self.name = name
        self.voiceDescription = voiceDescription
    }
}

public enum VoiceNaturalVoiceCatalog {
    public static let displayName = "Supertonic 3"
    public static let repository = "FluidInference/supertonic-3-coreml"
    public static let revision = "2b5b939dfa1bca362c5212dcafeb8aadde90b1bc"
    public static let licenseName = "BigScience Open RAIL-M"
    public static let licenseURL =
        "https://huggingface.co/FluidInference/supertonic-3-coreml/blob/\(revision)/LICENSE"
    public static let attribution =
        "Supertonic 3 by Supertone Inc.; Core ML files by Fluid Inference, "
        + "under the BigScience Open RAIL-M Licence"

    /// The local folder name FluidAudio itself uses
    /// (`ModelNames.Repo.supertonic3.folderName`, checked by source and by
    /// the already-downloaded cache on this Mac): `supertonic-3`, not the
    /// repository name.
    public static let localFolderName = "supertonic-3"

    /// All ten voices, F1 to F5 then M1 to M5.
    public static let voices: [VoiceNaturalVoice] = [
        VoiceNaturalVoice(id: "F1", name: "Mira", voiceDescription: "Calm, slightly low"),
        VoiceNaturalVoice(id: "F2", name: "Zoe", voiceDescription: "Bright, playful"),
        VoiceNaturalVoice(id: "F3", name: "Clara", voiceDescription: "Clear, like an announcer"),
        VoiceNaturalVoice(id: "F4", name: "Nina", voiceDescription: "Crisp, confident"),
        VoiceNaturalVoice(id: "F5", name: "Asha", voiceDescription: "Kind, gentle"),
        VoiceNaturalVoice(id: "M1", name: "Leo", voiceDescription: "Lively, upbeat"),
        VoiceNaturalVoice(id: "M2", name: "Marcus", voiceDescription: "Deep, calm"),
        VoiceNaturalVoice(id: "M3", name: "Adrian", voiceDescription: "Polished, confident"),
        VoiceNaturalVoice(id: "M4", name: "Finn", voiceDescription: "Soft, youthful"),
        VoiceNaturalVoice(id: "M5", name: "Kabir", voiceDescription: "Warm, soft-spoken"),
    ]

    /// `voice.local.voiceID` holds this until the user picks another one.
    /// One constant, read everywhere a default is needed.
    public static let defaultVoiceID = "F1"

    public static func voice(id: String) -> VoiceNaturalVoice? {
        voices.first { $0.id == id }
    }

    /// The start of a natural voice in `voice.local.voiceID`. The identifiers of
    /// Apple start with `com.apple.`, so the two never meet.
    public static let savedIDPrefix = "supertonic3:"

    public static func savedID(_ voice: VoiceNaturalVoice) -> String { savedIDPrefix + voice.id }

    /// True also for a natural voice that this version of Rafu does not know.
    public static func isNatural(savedID: String?) -> Bool {
        savedID?.hasPrefix(savedIDPrefix) == true
    }

    /// The natural voice in `voice.local.voiceID`, or nil for a voice of macOS.
    public static func voice(savedID: String?) -> VoiceNaturalVoice? {
        guard let savedID, isNatural(savedID: savedID) else { return nil }
        return voice(id: String(savedID.dropFirst(savedIDPrefix.count)))
    }

    public static var totalBytes: Int64 { files.reduce(0) { $0 + $1.bytes } }

    /// The size in the decimal form that macOS shows (example: "172 MB").
    public static var totalSizeText: String {
        ByteCountFormatter.string(fromByteCount: totalBytes, countStyle: .file)
    }

    /// One catalog file, under `localFolderName` locally (the layout
    /// `Supertonic3Manager(directory:...)` needs), at its repo-root remote
    /// path.
    private static func file(_ path: String, _ bytes: Int64, _ sha256: String) -> MeetingModelFile {
        MeetingModelFile(
            repository: repository, revision: revision, remotePath: path,
            localPath: "\(localFolderName)/\(path)", bytes: bytes, sha256: sha256)
    }

    /// The four required bundles, the two companion files, the ten voice
    /// styles, and the upstream `LICENSE` text (for the "Show the full
    /// licence" button, with no network call once installed).
    public static let files: [MeetingModelFile] = [
        file(
            "DurationPredictor_v2.mlmodelc/analytics/coremldata.bin", 243,
            "d8bfa7996e1b4c0e26c9c1edc3861f28726bbd30f74d4a7519e69ef78c1b2d1c"),
        file(
            "DurationPredictor_v2.mlmodelc/coremldata.bin", 426,
            "f4f1630670632dd149787fb6ea4f934ab915c390a88d87a4e825ca58f041b4b2"),
        file(
            "DurationPredictor_v2.mlmodelc/model.mil", 105_229,
            "0c9c67236d575b2b8f0077815e0b57a30cc7d770dead3ad068fc060c68e33920"),
        file(
            "DurationPredictor_v2.mlmodelc/weights/weight.bin", 1_797_952,
            "7f709c544087966d6b2538ac50b7a4014d6e1049e21d713cf3bc71c4c5b9307c"),
        file(
            "LICENSE", 15_007,
            "0d944a9110fed9a9602d60e0423a272903e7bd21ab060490774efc77c2275e9f"),
        file(
            "TextEncoder_v2.mlmodelc/analytics/coremldata.bin", 243,
            "973b90afda5d837c037cef2dcbbda275f005eeeb55f2712ca6fbcfa68220f5b5"),
        file(
            "TextEncoder_v2.mlmodelc/coremldata.bin", 432,
            "c1177e3e03cc4130e5dca18eb007f20573bf95d3938abf62ab2d3470b04cbe7f"),
        file(
            "TextEncoder_v2.mlmodelc/model.mil", 158_547,
            "b0fd5d9a34a301221194a90aa2ba9133b34ed981209f5e6c7b89733c1491074b"),
        file(
            "TextEncoder_v2.mlmodelc/weights/weight.bin", 18_022_016,
            "7c7afa5d02426a8a363c9cef0e27ce64a5c57a67d1a59f60aac0ac58ffb9877f"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L128_int4.mlmodelc/analytics/coremldata.bin",
            243, "d86b6a6763b342d1e4921ea055e6dfbad082f76643d1a403cce66d2aa2974a2c"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L128_int4.mlmodelc/coremldata.bin", 553,
            "2e3b78de95e365609e870fe6af76c5f5e87c1a6787871cf3954d445af085f85f"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L128_int4.mlmodelc/model.mil", 373_376,
            "889e69177fea30c276cbff98e752275fddb2a80085a5b30db128b20cad8773a7"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L128_int4.mlmodelc/weights/weight.bin",
            32_166_112, "c6173731642fd2eb40f759a970d4cdea459c0368cc37a29d0b4c1d19fd1ca90a"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L256_int4.mlmodelc/analytics/coremldata.bin",
            243, "80775fe9f4b06a17dd7ac9454daf62181ac260df24f4e197bd1a9914d0ba24db"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L256_int4.mlmodelc/coremldata.bin", 553,
            "7cb6db0a28a0efa6e50248f9ecdb07b4ae8a7e078873eadb2a87f476a310d758"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L256_int4.mlmodelc/model.mil", 373_595,
            "750a25ff6939e27506348a62b8ef14e34495356fb73ba4925f1f7be8d6b953fe"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L256_int4.mlmodelc/weights/weight.bin",
            32_167_200, "e9574dcce25fd7d3f4a68b2257f74fea5227ccd9e6843d53f0e9f5476aa8dc87"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L512_int4.mlmodelc/analytics/coremldata.bin",
            243, "439f6850aff99365baae7651e0859e65fde08280fbb6ddb18a7d6fc5cc905d31"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L512_int4.mlmodelc/coremldata.bin", 553,
            "d8f370e473dafa80fdb00ba827eb87b46b123e5fab8c7c41f7e014140c4d9fce"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L512_int4.mlmodelc/model.mil", 373_595,
            "9173a49f4489ac5317e750cc565a4919786052375031284c4216a55fc523c621"),
        file(
            "VectorEstimatorVariants/VectorEstimator_v2_L512_int4.mlmodelc/weights/weight.bin",
            32_168_224, "75621d8dcab2fb486fcf7424bf44f472c84f55fdabe5b9b9a5fa781447c7a860"),
        file(
            "Vocoder.mlmodelc/analytics/coremldata.bin", 243,
            "4fe1b825137629a96dc58a1339bc4ece32041b755f99d638f21a153f2e7faed6"),
        file(
            "Vocoder.mlmodelc/coremldata.bin", 388,
            "dbf54fc98879ee1c9a213452e16d09367f3c34ad489b175bcae7ef5f74f8d121"),
        file(
            "Vocoder.mlmodelc/model.mil", 75_626,
            "5f57d6b16a4ee7237e046a423c265aa2c487857eb0003bba1c89fa66e577353f"),
        file(
            "Vocoder.mlmodelc/weights/weight.bin", 50_672_512,
            "b45e4c17a45cc4de30dcedae9f662548aa35f8f9763632c342b8bbef3089fcee"),
        file(
            "tts.json", 8_253,
            "42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09"),
        file(
            "unicode_indexer.json", 277_676,
            "9bf7346e43883a81f8645c81224f786d43c5b57f3641f6e7671a7d6c493cb24f"),
        file(
            "voice_styles/F1.json", 292_046,
            "bbdec6ee00231c2c742ad05483df5334cab3b52fda3ba38e6a07059c4563dbc2"),
        file(
            "voice_styles/F2.json", 292_423,
            "7c722c6a72707b1a77f035d67f0d1351ba187738e06f7683e8c72b1df3477fc6"),
        file(
            "voice_styles/F3.json", 290_794,
            "12f6ef2573baa2defa1128069cb59f203e3ab67c92af77b42df8a0e3a2f7c6ab"),
        file(
            "voice_styles/F4.json", 291_808,
            "c2fa764c1225a76dfc3e2c73e8aa4f70d9ee48793860eb34c295fff01c2e032b"),
        file(
            "voice_styles/F5.json", 291_479,
            "45966e73316415626cf41a7d1c6f3b4c70dbc1ba2bee5c1978ef0ce33244fc8d"),
        file(
            "voice_styles/M1.json", 291_748,
            "e35604687f5d23694b8e91593a93eec0e4eca6c0b02bb8ed69139ab2ea6b0a5b"),
        file(
            "voice_styles/M2.json", 292_055,
            "b76cbf62bac707c710cf0ae5aba5e31eea1a6339a9734bfae33ab98499534a50"),
        file(
            "voice_styles/M3.json", 290_198,
            "ea1ac35ccb91b0d7ecad533a2fbd0eec10c91513d8951e3b25fbba99954e159b"),
        file(
            "voice_styles/M4.json", 291_522,
            "ca8eefad4fcd989c9379032ff3e50738adc547eeb5e221b82593a6d7b3bac303"),
        file(
            "voice_styles/M5.json", 291_469,
            "dd22b92740314321f8ae11c5e87f8dd60d060f15dd3a632b5adf77f471f77af2"),
    ]
}
