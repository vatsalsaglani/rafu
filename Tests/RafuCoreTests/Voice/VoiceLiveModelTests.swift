import Foundation
import Testing

@testable import RafuCore

@Suite("Voice live models")
struct VoiceLiveModelTests {
    private func models(_ body: String) throws -> [String] {
        try VoiceLiveModelAnswer.liveModels(in: Data(body.utf8)).map(\.rawValue)
    }

    @Test("Only the ID of a live model is a live model")
    func ids() {
        let long = "gpt-live-1-" + String(repeating: "a", count: 49)
        #expect(long.count == VoiceLiveModel.maximumIDLength)
        for id in [
            "gpt-live-1", "gpt-live-1.2", "gpt-live-12.34", "gpt-live-1.3-mini",
            "gpt-live-2-2027-01-05", long,
        ] {
            #expect(VoiceLiveModel(rawValue: id)?.rawValue == id, Comment(rawValue: id))
        }
        for id in [
            "", "gpt-live", "gpt-live-", "gpt-live-transcribe", "gpt-live-1.", "gpt-live-1.2.3",
            "gpt-live-1 ", "gpt-live-1\n", " gpt-live-1", "gpt-live-1-", "gpt-live-1.2-Mini",
            "gpt-live-1-<b>", "gpt-6.1-terra", "xgpt-live-1", "gpt-live-१", long + "a",
        ] {
            #expect(VoiceLiveModel(rawValue: id) == nil, Comment(rawValue: id))
        }
    }

    @Test("A title comes from the ID")
    func titles() {
        for (id, title) in [
            ("gpt-live-1", "GPT-Live 1"), ("gpt-live-1.3", "GPT-Live 1.3"),
            ("gpt-live-1.3-mini", "GPT-Live 1.3 mini"),
            ("gpt-live-1.3-mini-2027-01-05", "GPT-Live 1.3 mini 2027-01-05"),
            ("gpt-live-2-2027-01-05", "GPT-Live 2 2027-01-05"),
        ] {
            #expect(VoiceLiveModel(rawValue: id)?.title == title)
        }
    }

    @Test("Newest first: 1.10 is newer than 1.9, and the plain name comes first")
    func order() throws {
        let body = #"""
            {"data":[{"id":"gpt-live-1"},{"id":"gpt-live-1.9"},{"id":"gpt-live-1.10-mini"},
            {"id":"gpt-live-2"},{"id":"gpt-live-1.10"},{"id":"gpt-live-1.9"}]}
            """#
        #expect(
            try models(body) == [
                "gpt-live-2", "gpt-live-1.10", "gpt-live-1.10-mini", "gpt-live-1.9", "gpt-live-1",
            ])
    }

    @Test("The answer of OpenAI is reduced to its live models")
    func answer() throws {
        let body = #"""
            {"object":"list","data":[
              {"id":"gpt-6.1-terra","object":"model","created":1,"owned_by":"system"},
              {"id":"gpt-live-1.2","object":"model","created":2,"owned_by":"system"},
              {"id":"gpt-live-transcribe","created":3},
              {"id":"gpt-live-1.3-\#(String(repeating: "x", count: 80))","created":4},
              {"id":17},{"created":5},"text",
              {"id":"gpt-live-1","created":"bad"}]}
            """#
        #expect(try models(body) == ["gpt-live-1.2", "gpt-live-1"])
        #expect(try models(#"{"data":[]}"#).isEmpty)
        #expect(try models(#"{"data":[{"id":"gpt-live-transcribe"}]}"#).isEmpty)
        let many = (1...90).map { #"{"id":"gpt-live-\#($0)"}"# }.joined(separator: ",")
        #expect(try models("{\"data\":[\(many)]}").count == VoiceLiveModelAnswer.maximumModels)
        for bad in ["", "<html>", "[]", #"{"error":{"code":"x"}}"#] {
            #expect(throws: (any Error).self) { try models(bad) }
        }
    }

    @Test("A stored model must have a good ID")
    func codable() throws {
        let data = try JSONEncoder().encode([VoiceLiveModel.live12])
        #expect(String(decoding: data, as: UTF8.self) == #"["gpt-live-1.2"]"#)
        #expect(throws: (any Error).self) {
            try JSONDecoder().decode([VoiceLiveModel].self, from: Data(#"["other"]"#.utf8))
        }
    }
}
