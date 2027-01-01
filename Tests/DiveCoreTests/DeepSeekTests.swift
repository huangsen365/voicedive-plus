import Testing
import Foundation
@testable import DiveCore

@Suite struct DeepSeekTests {
    private func request() -> DecisionRequest {
        var s = ScreenState(); s.app = "微信"
        return DecisionRequest(heard: "打开张伟的聊天", state: s, actions: [.click(ScreenItem(kind: "会话", name: "张伟", frame: CGRect(x: 1, y: 1, width: 9, height: 9))), .scroll(6)])
    }
    private func reply(_ tokens: [(String, Double)], probabilities: Bool = true) -> Data {
        var c: [String: Any] = ["message": ["role": "assistant", "content": tokens.map(\.0).joined()]]
        if probabilities { c["logprobs"] = ["content": tokens.map { ["token": $0.0, "logprob": log($0.1)] as [String: Any] }] }
        return try! JSONSerialization.data(withJSONObject: ["choices": [c], "usage": ["prompt_tokens": 1000, "prompt_cache_hit_tokens": 400, "prompt_cache_miss_tokens": 600, "completion_tokens": 8, "total_tokens": 1008]])
    }
    private let quiet = Date(timeIntervalSince1970: 1_798_891_200)   // Saturday 2027-01-02 12:00 UTC

    @Test func asksAChatModel() throws {
        let q = request(), j = try #require(try JSONSerialization.jsonObject(with: DeepSeek.body(q)) as? [String: Any])
        #expect(j["model"] as? String == "deepseek-flash" && j["logprobs"] as? Bool == true && (j["thinking"] as? [String: String])?["type"] == "disabled")
        #expect((j["temperature"] as? NSNumber)?.doubleValue == 1)   // at 0 the probabilities are made up
        let m = try #require(j["messages"] as? [[String: String]])
        #expect(m.map { $0["role"] } == ["system", "user"] && m[1]["content"] == q.text && q.text.contains("打开张伟的聊天"))
        #expect(!m[0]["content"]!.contains("张伟"))   // the same for every request, or the cache is of no use
        for e in DecisionRequest.exits { #expect(m[0]["content"]!.contains(e.id)) }
    }
    @Test func readsChoiceAndCertainty() throws {
        let q = request(), id = try #require(q.actions.first { if case .click = $0.value { true } else { false } }?.key)
        let d = try #require(DeepSeek.decision(reply([("c", 0.9), (String(id.dropFirst()), 0.8), (" N", 0.95), (" Y", 0.9), (" ", 1), ("N", 0.7)]), actions: q.actions, at: quiet))
        #expect(d.choice == .act(q.actions[id]!))
        #expect(abs(d.confidence - 0.72) < 1e-6 && abs(d.risky - 0.05) < 1e-6 && abs(d.finished - 0.9) < 1e-6 && abs(d.single - 0.3) < 1e-6)
        #expect(d.usage.tokens == 1008)
    }
    @Test func wordsAndMistakes() throws {
        let q = request()
        #expect(DeepSeek.decision(reply([("answer", 0.97), (" N Y Y", 0.9)]), actions: q.actions)?.choice == .answer)
        #expect(DeepSeek.decision(reply([("`plan`", 0.6)]), actions: q.actions)?.choice == .plan)
        #expect(DeepSeek.decision(reply([("c99", 0.9)]), actions: q.actions) == nil)
        #expect(DeepSeek.decision(reply([("   ", 1)]), actions: q.actions) == nil)
        #expect(DeepSeek.decision(Data("{}".utf8), actions: q.actions) == nil)
        let blind = try #require(DeepSeek.decision(reply([("c1 N Y Y", 0.9)], probabilities: false), actions: q.actions))
        #expect(blind.confidence == 0 && blind.single == 0)   // nothing known about certainty: left to the slow brain
    }
    @Test func picturesGoToFlash() {
        #expect(DeepSeek.model(DeepSeek.pro, picture: false) == "deepseek-v4-pro" && DeepSeek.model(DeepSeek.pro, picture: true) == "deepseek-flash" && DeepSeek.model(DeepSeek.flash, picture: false) == "deepseek-flash")
    }
    @Test func costs() {
        let u: [String: Any] = ["usage": ["prompt_tokens": 1_000_000, "prompt_cache_hit_tokens": 500_000, "completion_tokens": 100_000, "total_tokens": 1_100_000]]
        #expect(abs(DeepSeek.usage(u, model: DeepSeek.flash, at: quiet).cost - 0.1365) < 1e-9)
        #expect(abs(DeepSeek.usage(u, model: DeepSeek.pro, at: quiet).cost - 0.539) < 1e-9)
        let monday = Date(timeIntervalSince1970: 1_799_028_000)   // 2027-01-04 02:00 UTC
        #expect(DeepSeek.isPeak(monday) && !DeepSeek.isPeak(quiet) && !DeepSeek.isPeak(monday.addingTimeInterval(3 * 3600)) && DeepSeek.isPeak(monday.addingTimeInterval(5 * 3600)))
        #expect(abs(DeepSeek.usage(u, model: DeepSeek.flash, at: monday).cost - 0.273) < 1e-9)
        #expect(DeepSeek.usage([:], model: DeepSeek.flash) == Usage())
    }
}
