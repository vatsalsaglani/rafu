import Foundation
import Testing

@testable import RafuCore

@Suite("Voice engine problems")
struct VoiceEngineProblemTests {
    @Test("Status and code decide; the message of the server never shows")
    func mapping() {
        // The two recorded answers of 2026-12-31. The real message of a wrong
        // key repeats a part of the key.
        let badKey = Data(
            #"{"error":{"message":"Incorrect API key provided: PART-OF-KEY. You can find your API key at https://platform.openai.com/account/api-keys.","type":"invalid_request_error","code":"invalid_api_key","param":null},"status":401}"#
                .utf8)
        let badModel = Data(
            #"{"error":{"message":"The model `gpt-no-such-model` does not exist or you do not have access to it.","type":"invalid_request_error","param":null,"code":"model_not_found"}}"#
                .utf8)
        let refused = VoiceEngineProblem(status: 401, body: badKey)
        #expect(refused == .keyRefused)
        #expect(refused.closesSession)
        #expect(!refused.words.contains("PART-OF-KEY"))
        #expect(!String(reflecting: refused).contains("PART-OF-KEY"))
        #expect(VoiceEngineProblem(status: 404, body: badModel) == .modelNotFound)
        // The code alone and the status alone are each enough.
        #expect(VoiceEngineProblem(status: 400, body: badModel) == .modelNotFound)
        #expect(VoiceEngineProblem(status: 401, body: Data("<html>".utf8)) == .keyRefused)
        #expect(VoiceEngineProblem(status: 429, body: Data()) == .rateLimited)
        #expect(VoiceEngineProblem(status: 408, body: Data()) == .timeout)
        #expect(VoiceEngineProblem(status: 503, body: Data()) == .serverError)
        #expect(VoiceEngineProblem(status: 400, body: Data()) == .serverError)
    }

    @Test("A request with no HTTP answer")
    func transport() {
        #expect(VoiceEngineProblem(transport: .timedOut) == .timeout)
        #expect(VoiceEngineProblem(transport: .notConnectedToInternet) == .offline)
        #expect(VoiceEngineProblem(transport: .badServerResponse) == .serverError)
    }

    @Test("Only a refused key ends the session, and a tip is no failure")
    func kinds() {
        #expect(VoiceEngineProblem.allCases.filter(\.closesSession) == [.keyRefused])
        #expect(VoiceEngineProblem.allCases.filter { !$0.isFailure } == [.noWords, .answerCard])
    }

    @Test("The two events of the local engine never come from the socket")
    func neverDecoded() {
        for type in ["local.token_usage", "local.output_cleared"] {
            #expect(VoiceLiveServerEvent.decode(#"{"type":"\#(type)"}"#) == .other(type))
        }
    }
}
