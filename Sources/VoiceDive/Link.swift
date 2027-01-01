import AppKit
import CryptoKit
import Network
import DiveCore

/// Gets a key for the provider in use. DeepSeek's is pasted.
/// Signs in to OpenRouter in the browser and gets a key for this Mac, so nobody has to copy one.
/// The browser comes back to a one-time address on this Mac; only this app knows the verifier that turns the code into a key.
@MainActor final class Link: ObservableObject {
    enum Step: Equatable { case idle, waiting, checking, done, failed(String) }
    @Published private(set) var step = Step.idle
    private let brain: Brain
    private var listener: NWListener?, verifier = "", state = "", giveUp: Task<Void, Never>?
    init(_ b: Brain) { brain = b; if b.key != nil { step = .done } }
    var provider: Provider { brain.provider }
    func use(_ p: Provider) { guard p != brain.provider else { return }; close(); brain.use(p); step = brain.key == nil ? .idle : .done; if brain.key != nil { Task { await brain.warm() } } }
    /// Makes room for another key; the old one stays until the new one is accepted.
    func replace() { close(); step = .idle }

    static func random() -> String { Data((0..<32).map { _ in UInt8.random(in: 0...255) }).urlSafe }
    static func challenge(_ v: String) -> String { Data(SHA256.hash(data: Data(v.utf8))).urlSafe }
    static func page(port: UInt16, challenge: String, state: String) -> URL {
        var u = URLComponents(string: "https://openrouter.ai/auth")!
        u.queryItems = [.init(name: "callback_url", value: "http://localhost:\(port)/callback"), .init(name: "code_challenge", value: challenge), .init(name: "code_challenge_method", value: "S256"), .init(name: "state", value: state)]
        return u.url!
    }
    /// The code in the browser's request, if it answers our own question.
    static func code(in request: String, state: String) -> String? {
        let w = request.split(separator: "\r\n").first?.split(separator: " ") ?? []
        guard w.count >= 2, w[0] == "GET", let u = URLComponents(string: "http://localhost\(w[1])"), u.path == "/callback" else { return nil }
        func v(_ n: String) -> String? { u.queryItems?.first { $0.name == n }?.value }
        guard v("state") == state, let c = v("code"), !c.isEmpty else { return nil }
        return c
    }

    func start(open: @escaping (URL) -> Void = { NSWorkspace.shared.open($0) }) {
        cancel(); verifier = Self.random(); state = Self.random(); step = .waiting
        let p = NWParameters.tcp; p.requiredInterfaceType = .loopback
        guard let l = try? NWListener(using: p) else { step = .failed(L("没能打开本机的回传地址，可以改用粘贴密钥", "Could not open the return address on this Mac. You can paste a key instead")); return }
        listener = l
        l.stateUpdateHandler = { [weak self, weak l] s in MainActor.assumeIsolated {
            guard let self, let l, l === self.listener else { return }
            switch s {
            case .ready: if let port = l.port?.rawValue { open(Self.page(port: port, challenge: Self.challenge(self.verifier), state: self.state)) }
            case .failed: self.close(); self.step = .failed(L("没能打开本机的回传地址，可以改用粘贴密钥", "Could not open the return address on this Mac. You can paste a key instead"))
            default: break
            }
        } }
        l.newConnectionHandler = { [weak self] c in MainActor.assumeIsolated { c.start(queue: .main); self?.serve(c) } }
        l.start(queue: .main)
        giveUp = Task { try? await Task.sleep(for: .seconds(600)); if !Task.isCancelled { cancel(); step = .failed(L("等太久了，再点一次", "That took too long. Click once more")) } }   // the code is good for ten minutes
    }
    func cancel() { close(); if step == .waiting { step = brain.key == nil ? .idle : .done } }
    private func close() { giveUp?.cancel(); giveUp = nil; listener?.cancel(); listener = nil }

    private func serve(_ c: NWConnection) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] d, _, _, _ in MainActor.assumeIsolated {
            guard let self, let d else { c.cancel(); return }
            let code = self.listener == nil ? nil : Self.code(in: String(decoding: d, as: UTF8.self), state: self.state)
            let body = Data(Self.html(ok: code != nil).utf8)
            let head = "HTTP/1.1 \(code == nil ? "404 Not Found" : "200 OK")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n"
            c.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in c.cancel() })
            if let code { self.close(); self.step = .checking; NSApp.activate(); let v = self.verifier; Task { await self.trade(code, v) } }
        } }
    }
    private func trade(_ code: String, _ v: String) async {
        if let k = await brain.redeem(code: code, verifier: v), Keychain.write(k, .openrouter) { accept() } else { step = .failed(L("OpenRouter 没有给出密钥，再试一次，或者粘贴密钥", "OpenRouter gave no key. Try again, or paste one")) }
    }
    /// Checks a pasted key with the provider before keeping it.
    func paste(_ s: String) {
        let k = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        close(); step = .checking; let p = brain.provider
        Task {
            let ok = await brain.accepts(k, p)
            guard p == brain.provider else { return }   // changed over in the meantime
            switch ok {
            case false: step = .failed(L("这个密钥 \(p.name) 不认，检查一下是否复制完整", "\(p.name) does not know this key. Was all of it copied?"))
            case nil: step = .failed(L("连不上 \(p.name)，检查一下网络", "\(p.name) cannot be reached. Check the network"))
            default: if Keychain.write(k, p) { accept() } else { step = .failed(L("没能存进钥匙串", "The key could not be saved in the keychain")) }
            }
        }
    }
    private func accept() { brain.key = Keychain.read(brain.provider); step = .done; Task { await brain.warm() } }

    private static func html(ok: Bool) -> String {
        """
        <!doctype html><html lang="\(Lang.current.rawValue)"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>VoiceDive</title>
        <style>body{margin:0;height:100vh;display:grid;place-items:center;color:#fff;font:17px -apple-system,sans-serif;text-align:center;background:radial-gradient(120% 90% at 50% 0,#2aa7de,#0b4f8c 45%,#041c38)}h1{font-size:34px;font-weight:600;margin:0 0 10px}p{opacity:.75;margin:0}</style>
        <main><h1>\(ok ? L("连接好了", "Connected") : L("这个链接已经失效", "This link no longer works"))</h1><p>\(ok ? L("可以关掉这一页，回到 VoiceDive。", "You can close this page and go back to VoiceDive.") : L("请回到 VoiceDive 再点一次连接。", "Please go back to VoiceDive and click Connect again."))</p></main></html>
        """
    }
}

private extension Data {
    var urlSafe: String { base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "") }
}
