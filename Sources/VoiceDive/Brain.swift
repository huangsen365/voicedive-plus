import Foundation
import DiveCore

/// Talks to the models. Keeps connections warm and uses whichever network route answers first.
final class Brain: @unchecked Sendable {
    /// Tried in order; one that refuses (for example because it is not offered in this region) is skipped for the rest of the run.
    static let fastModels = UserDefaults.standard.stringArray(forKey: "fastModels") ?? ["perplexity/guardian-1-decider", "nvidia/nemotron-3.5-decision-8b", "cloudflare/clef-flash", "subquadratic/subq-snap-1.3"]
    static let slow = UserDefaults.standard.string(forKey: "slowModel") ?? "qwen/qwen3.8-flash"
    private let system: URLSession, direct: URLSession
    private let lock = NSLock()
    private var _session: URLSession
    private var _used = Usage()
    private var _key: String?
    private var _provider = Provider.current
    var provider: Provider { lock.withLock { _provider } }
    /// Changes over to another provider and its key.
    func use(_ p: Provider) {
        Provider.current = p; let k = Keychain.read(p).flatMap { $0.isEmpty ? nil : $0 }
        lock.withLock { _provider = p; _key = k; _problem = ""; refused = [] }
    }
    private var refused: Set<String> = []
    private var _problem = ""
    /// Why the last request failed, in words for the user.
    var problem: String { lock.withLock { _problem } }
    var key: String? { get { lock.withLock { _key } } set { lock.withLock { _key = newValue } } }
    /// Everything used since the app was opened.
    var used: Usage { lock.withLock { _used } }
    /// Called after every answer with what it took.
    var onUse: (@Sendable (Usage) -> Void)?
    private func count(_ u: Usage) { guard u != Usage() else { return }; lock.withLock { _used += u }; onUse?(u) }
    private var session: URLSession { lock.withLock { _session } }

    init() {
        let a = URLSessionConfiguration.ephemeral; a.timeoutIntervalForRequest = 20
        let b = URLSessionConfiguration.ephemeral; b.timeoutIntervalForRequest = 20; b.connectionProxyDictionary = [:]
        system = URLSession(configuration: a); direct = URLSession(configuration: b); _session = system
        _key = Keychain.read(_provider).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Opens connections and picks the faster of the system proxy and a direct route.
    func warm() async {
        guard key != nil else { return }
        let best = await withTaskGroup(of: (URLSession, Double)?.self) { g -> (URLSession, Double)? in
            for s in [system, direct] {
                g.addTask {
                    var t = 0.0
                    for i in 0..<3 {
                        let c = ContinuousClock.now
                        guard let (_, r) = try? await s.data(for: self.request(self.provider.check, nil, timeout: 4)), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
                        if i > 0 { t += (ContinuousClock.now - c) / .milliseconds(1) }
                    }
                    return (s, t / 2)
                }
            }
            var b: (URLSession, Double)?
            for await r in g { if let r, r.1 < (b?.1 ?? .infinity) { b = r; lock.withLock { _session = r.0 } } }   // the first route that works is used at once; a dead one can take seconds to give up
            return b
        }
        if let best { Log.note("network \(best.0 === direct ? "direct" : "system proxy"), round trip \(Int(best.1)) ms") } else { Log.note("network unreachable") }
    }

    /// Keeps both connections open between commands, so none of them pays for a new handshake.
    func keepWarm() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled, key != nil else { continue }
            async let a = try? system.data(for: request(provider.check, nil, timeout: 4))
            async let b = try? direct.data(for: request(provider.check, nil, timeout: 4))
            _ = await (a, b)
        }
    }

    private func request(_ path: String, _ body: Data?, timeout: Double, of p: Provider? = nil) -> URLRequest {
        var r = URLRequest(url: (p ?? provider).base.appending(path: path), timeoutInterval: timeout)
        r.httpMethod = body == nil ? "GET" : "POST"; r.httpBody = body
        r.setValue("Bearer \(key ?? "")", forHTTPHeaderField: "Authorization"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return r
    }

    /// What the provider says to a key, over whichever route answers first; nil when neither does.
    private func answer(to k: String, of p: Provider) async -> (code: Int, by: URLSession)? {
        await withTaskGroup(of: (Int, URLSession)?.self) { g in
            for s in [system, direct] {
                g.addTask {
                    var r = self.request(p.check, nil, timeout: 10, of: p); r.setValue("Bearer \(k)", forHTTPHeaderField: "Authorization")
                    return ((try? await s.data(for: r))?.1 as? HTTPURLResponse).map { ($0.statusCode, s) }
                }
            }
            for await a in g { if let a, a.0 < 500 { g.cancelAll(); return (a.0, a.1) } }
            return nil
        }
    }
    /// Whether the provider knows this key; nil when it cannot be reached.
    func accepts(_ k: String, _ p: Provider) async -> Bool? { await answer(to: k, of: p).map { $0.code == 200 } }
    /// Turns the code from the browser sign-in into a key. The code works once, so it is sent once, over a route that is known to work.
    func redeem(code: String, verifier: String) async -> String? {
        guard let route = await answer(to: "none", of: .openrouter)?.by, let body = try? JSONSerialization.data(withJSONObject: ["code": code, "code_verifier": verifier, "code_challenge_method": "S256"]) else { Log.note("sign-in: network unreachable"); return nil }
        var r = request("auth/keys", body, timeout: 15, of: .openrouter); r.setValue(nil, forHTTPHeaderField: "Authorization")
        guard let (d, a) = try? await route.data(for: r), let c = (a as? HTTPURLResponse)?.statusCode else { Log.note("sign-in: no answer"); return nil }
        Log.note("sign-in answered: http \(c)")
        return c == 200 ? (try? JSONSerialization.jsonObject(with: d) as? [String: Any])?["key"] as? String : nil
    }

    /// Asks the decision model. If it is slow or refuses, the next model is asked too, and the earliest answer wins.
    func decide(_ q: DecisionRequest) async -> Decision? {
        let c = ContinuousClock.now
        let p = provider
        var models = Self.fastModels.filter { m in lock.withLock { !refused.contains(m) } }
        if models.isEmpty { models = Self.fastModels }
        // OpenRouter's first model is asked over both routes at once. Two routes cost twice as much, so DeepSeek gets the second only if the first is slow or fails.
        let later: [(String, Bool)] = p == .deepseek ? [(DeepSeek.flash, true)] : models.dropFirst().map { ($0, false) }
        let d = await withTaskGroup(of: Decision?.self) { g -> Decision? in
            var next = later.makeIterator(), open = 0
            func send(_ m: (String, Bool)?) { if let m { open += 1; g.addTask { await self.ask(m.0, q, p, otherRoute: m.1) } } }
            if p == .deepseek { send((DeepSeek.flash, false)) } else { send((models[0], false)); send((models[0], true)) }
            g.addTask { try? await Task.sleep(for: .milliseconds(900)); return nil }; open += 1
            while open > 0, let r = await g.next() {
                open -= 1
                if let r { g.cancelAll(); return r }
                if Task.isCancelled { return nil }
                send(next.next())
            }
            return nil
        }
        if let d { count(d.usage) }
        Log.note("fast brain \(Int((ContinuousClock.now - c) / .milliseconds(1))) ms, confidence \(d.map { String(format: "%.2f", $0.confidence) } ?? "-")")
        return d
    }

    private func ask(_ model: String, _ q: DecisionRequest, _ p: Provider, otherRoute: Bool) async -> Decision? {
        let now = session, s = otherRoute ? (now === direct ? system : direct) : now
        do {
            let (data, r) = try await s.data(for: p == .deepseek ? request("chat/completions", DeepSeek.body(q), timeout: 4, of: p) : request("decisions", q.body(model: model), timeout: 3, of: p))
            let code = (r as? HTTPURLResponse)?.statusCode ?? 0
            if code == 200 {
                if otherRoute, !Task.isCancelled { lock.withLock { _session = s } }
                let d = p == .deepseek ? DeepSeek.decision(data, actions: q.actions) : Decision(data: data, actions: q.actions)
                if d == nil { Log.note("\(model): answer not understood") }
                return d
            }
            Log.note("\(model) refused: http \(code)")
            lock.withLock { if [400, 403, 404, 422].contains(code) { refused.insert(model) }; _problem = code == 403 ? L("判断模型在当前地区不可用", "The decision model is not offered in this region") : Failure.http(code).localizedDescription }
        } catch { if !Task.isCancelled { Log.note("\(model) \(s === direct ? "direct" : "system proxy") failed: \((error as? URLError)?.code.rawValue ?? 0)"); lock.withLock { _problem = (error as? URLError)?.code == .timedOut ? L("模型超时没回话", "The model took too long") : L("网络不通", "No network") } } }
        return nil
    }

    enum Failure: LocalizedError { case http(Int); var errorDescription: String? { switch self { case .http(let c): c == 401 ? L("密钥无效", "the key is not valid") : c == 402 ? L("余额不足", "the balance is used up") : c == 429 ? L("请求太频繁，稍等一下", "too many requests, wait a moment") : L("模型服务出错 \(c)", "model service error \(c)") } } }

    /// A reply that starts arriving at once and is kept until somebody reads it or cancels it.
    struct Talk: Sendable { let pieces: AsyncThrowingStream<String, Error>; let cancel: @Sendable () -> Void }

    /// Streams text from the language model.
    func stream(system s: String, user: String, picture: Data? = nil, maxTokens: Int = 700) -> Talk {
        var content: Any = user
        if let jpeg = picture { content = [["type": "text", "text": user], ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(jpeg.base64EncodedString())"]]] }
        let p = provider, model = p == .deepseek ? DeepSeek.model(Provider.deepseekModel, picture: picture != nil) : Self.slow
        var ask: [String: Any] = ["model": model, "stream": true, "max_tokens": maxTokens, "temperature": 0.2, "messages": [["role": "system", "content": s], ["role": "user", "content": content]]]
        if p == .deepseek { ask["thinking"] = ["type": "disabled"]; ask["stream_options"] = ["include_usage": true] } else { ask["reasoning"] = ["enabled": false]; ask["usage"] = ["include": true] }
        let body = try? JSONSerialization.data(withJSONObject: ask)
        let (pieces, k) = AsyncThrowingStream<String, Error>.makeStream()
        let t = Task {
            let c = ContinuousClock.now; var first = true
            let now = self.session
            for s in [now, now === self.direct ? self.system : self.direct] {   // the other route takes over if this one says nothing
                do {
                    let (bytes, r) = try await s.bytes(for: self.request("chat/completions", body, timeout: p == .deepseek ? 12 : 7, of: p))
                    let code = (r as? HTTPURLResponse)?.statusCode ?? 0
                    guard code == 200 else { throw Failure.http(code) }
                    for try await line in bytes.lines where line.hasPrefix("data: {") {
                        guard let j = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(6).utf8)) as? [String: Any] else { continue }
                        self.count(p == .deepseek ? DeepSeek.usage(j, model: model) : Usage(answer: j))
                        if let d = ((j["choices"] as? [[String: Any]])?.first?["delta"] as? [String: Any])?["content"] as? String, !d.isEmpty {
                            if first { first = false; Log.note("slow brain \(model) first token \(Int((ContinuousClock.now - c) / .milliseconds(1))) ms") }
                            k.yield(d)
                        }
                    }
                    k.finish(); return
                } catch {
                    if Task.isCancelled || !first || error is Failure || s !== now { k.finish(throwing: error); return }
                }
            }
        }
        k.onTermination = { _ in t.cancel() }
        return Talk(pieces: pieces) { t.cancel() }
    }
}
