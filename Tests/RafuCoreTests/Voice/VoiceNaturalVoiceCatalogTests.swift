import Testing

@testable import RafuCore

@Suite("The Supertonic 3 catalog")
struct VoiceNaturalVoiceCatalogTests {
    @Test("37 files, 171,674,825 bytes, matching the plan's own CHECKED figure")
    func totalSize() {
        #expect(VoiceNaturalVoiceCatalog.files.count == 37)
        #expect(VoiceNaturalVoiceCatalog.totalBytes == 171_674_825)
    }

    @Test("Each file's path and revision pass the Meetings path rule, with no duplicate")
    func pathsAreSafe() throws {
        try MeetingModelVerifier.checkCatalogPaths(VoiceNaturalVoiceCatalog.files)
        for file in VoiceNaturalVoiceCatalog.files {
            #expect(file.repository == VoiceNaturalVoiceCatalog.repository)
            #expect(file.revision == VoiceNaturalVoiceCatalog.revision)
            #expect(file.localPath.hasPrefix("\(VoiceNaturalVoiceCatalog.localFolderName)/"))
            #expect(file.sha256.count == 64)
            #expect(file.bytes > 0)
        }
    }

    @Test("Ten voices, F1 to F5 and M1 to M5, each with a name and a description")
    func voices() {
        #expect(
            VoiceNaturalVoiceCatalog.voices.map(\.id) == [
                "F1", "F2", "F3", "F4", "F5", "M1", "M2", "M3", "M4", "M5",
            ])
        #expect(Set(VoiceNaturalVoiceCatalog.voices.map(\.name)).count == 10)
        for voice in VoiceNaturalVoiceCatalog.voices {
            #expect(!voice.name.isEmpty)
            #expect(!voice.voiceDescription.isEmpty)
        }
    }

    @Test("The default voice is F1, one constant, and it names a real voice")
    func defaultVoice() throws {
        #expect(VoiceNaturalVoiceCatalog.defaultVoiceID == "F1")
        let voice = try #require(
            VoiceNaturalVoiceCatalog.voice(id: VoiceNaturalVoiceCatalog.defaultVoiceID))
        #expect(voice.name == "Mira")
    }

    @Test("A name that is not one of the ten gives no voice")
    func unknownVoice() {
        #expect(VoiceNaturalVoiceCatalog.voice(id: "F6") == nil)
        #expect(VoiceNaturalVoiceCatalog.voice(id: "") == nil)
    }

    @Test("The size text is the decimal MB form, not raw bytes")
    func sizeText() {
        #expect(VoiceNaturalVoiceCatalog.totalSizeText.contains("MB"))
    }

    @Test("The saved form of a voice is not the identifier of an Apple voice")
    func savedID() {
        for voice in VoiceNaturalVoiceCatalog.voices {
            #expect(
                VoiceNaturalVoiceCatalog.voice(savedID: VoiceNaturalVoiceCatalog.savedID(voice))
                    == voice)
        }
        #expect(VoiceNaturalVoiceCatalog.voice(savedID: "supertonic3:F1")?.name == "Mira")
        for other in [nil, "", "F1", "com.apple.voice.compact.en-US.Samantha"] {
            #expect(!VoiceNaturalVoiceCatalog.isNatural(savedID: other))
            #expect(VoiceNaturalVoiceCatalog.voice(savedID: other) == nil)
        }
        #expect(VoiceNaturalVoiceCatalog.isNatural(savedID: "supertonic3:F9"))
        #expect(VoiceNaturalVoiceCatalog.voice(savedID: "supertonic3:F9") == nil)
    }
}
