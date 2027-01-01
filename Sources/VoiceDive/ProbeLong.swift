import AppKit
import AVFoundation
import DiveCore
import SwiftUI

/// Hears a recording and reads a made-up screen at the same time, the way a real session does, and reports when either of them falls silent. For `--probe-long <file> [both|ears|eyes]`. Uses no microphone and no real screen.
@MainActor enum ProbeLong {
    static func run(_ path: String, _ what: String) async throws {
        let t0 = CACurrentMediaTime(); func at() -> String { String(format: "%5.1fs", CACurrentMediaTime() - t0) }
        var looks = 0, blind = 0, worst = 0.0, sentences = 0
        let eyes = Task.detached { () -> (Int, Int, Double) in
            var n = 0, none = 0, slow = 0.0
            while !Task.isCancelled, what != "ears" {
                let px = Sight.sample(n, 2560, 1440, lines: 14)!, c = CACurrentMediaTime(), all = CGRect(x: 0, y: 0, width: 1280, height: 720)
                let k = Eyes.recognise(px, CGRect(x: 20 + n % 5 * 10, y: 10 + n % 7 * 10, width: 1100 - n % 9 * 20, height: 640 - n % 4 * 30), all).count, ms = (CACurrentMediaTime() - c) * 1000
                n += 1; slow = max(slow, ms); if k == 0 { none += 1 }
                if n <= 3 || k == 0 || ms > 1500 { print(String(format: "%5.1fs  OCR #%d: %d lines, %.0f ms", CACurrentMediaTime() - t0, n, k, ms)); fflush(stdout) }
                try? await Task.sleep(for: .milliseconds(500))
            }
            return (n, none, slow)
        }
        if what != "eyes" {
            let ear = Ear(), f = try await ear.prepare { print($0) }
            let file = try AVAudioFile(forReading: URL(fileURLWithPath: path)), mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: file.fileFormat.sampleRate, channels: 1, interleaved: false)!, conv = AVAudioConverter(from: mono, to: f)!
            let step = AVAudioFrameCount(mono.sampleRate * 0.02), start = CACurrentMediaTime(); var n = 0
            while file.framePosition < file.length {
                let b = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: step)!; try file.read(into: b, frameCount: step); ear.push(b, conv, f); n += 1
                let h = ear.heard, now = CACurrentMediaTime()
                if !h.text.isEmpty, now - h.voiceAt > 0.9, now - h.changedAt > 0.6 { sentences += 1; print("\(at())  heard #\(sentences): \(h.text)"); fflush(stdout); ear.consume() }
                try await Task.sleep(for: .seconds(max(0, start + Double(n) * 0.02 - CACurrentMediaTime())))
            }
            try await Task.sleep(for: .seconds(1)); ear.stop()
        } else { try await Task.sleep(for: .seconds(Double(ProcessInfo.processInfo.environment["VOICEDIVE_SECONDS"] ?? "") ?? 30)) }
        eyes.cancel(); (looks, blind, worst) = await eyes.value
        print("\(at())  \(what): \(sentences) sentences heard, \(looks) looks, \(blind) without any text, slowest \(Int(worst)) ms")
    }

    #if DEBUG
    /// Makes the recogniser deaf and the reader blind on purpose and checks that both are noticed and put right, for `--probe-heal`.
    static func heal(_ part: String) async -> Bool {
        var good = true; func check(_ what: String, _ ok: Bool, _ more: String = "") { good = good && ok; print("\(ok ? "ok  " : "FAIL") \(what)  \(more)"); fflush(stdout) }
        func timed<T>(_ f: () async -> T) async -> (T, String) { let c = CACurrentMediaTime(); let r = await f(); return (r, "\(Int((CACurrentMediaTime() - c) * 1000)) ms") }
        if part == "eyes" { return await eyes() }
        let well = await timed { await Ear.works() }; check("a healthy recogniser passes its test", well.0, well.1)
        let long = await Mouth.recording("帮我打开备忘录，写上明天早上要去超市买牛奶和鸡蛋，再顺便看一下今天下午的会议安排")
        check("a sentence can be spoken into memory", long.samples.count > 50_000, "\(long.samples.count) samples")
        let ear = Ear(); guard let f = try? await ear.prepare(status: { _ in }) else { check("prepared", false); return false }
        _ = await ear.play(long.samples, long.rate, into: f, live: true); check("speech that is understood raises no alarm", ear.unheard < 2.5 && !ear.heard.text.isEmpty, String(format: "%.1f s unheard, ", ear.unheard) + ear.heard.text)
        ear.consume(); Ear.pretendDeaf = true
        _ = await ear.play(long.samples, long.rate, into: f, live: true); check("speech without words raises the alarm", ear.unheard > 2.5, String(format: "%.1f s unheard", ear.unheard))
        let deaf = await timed { await Ear.works() }; check("a deaf recogniser fails its test", !deaf.0, deaf.1)
        Ear.pretendDeaf = false; let renewed = await timed { await ear.renew() }; check("the alarm is over with a new recogniser", ear.unheard == 0, renewed.1)
        _ = await ear.play(long.samples, long.rate, into: f, live: true); check("the new recogniser understands", ear.heard.text.contains("备忘录"), ear.heard.text)
        ear.stop(); let quiet = Ear(); _ = try? await quiet.prepare(status: { _ in })
        _ = await quiet.play((0..<96_000).map { $0 % 24_000 < 400 ? Float.random(in: -0.3...0.3) : Float.random(in: -0.001...0.001) }, 24_000, into: f, live: true); check("clicks raise no alarm", quiet.unheard < 1, String(format: "%.2f s", quiet.unheard)); quiet.stop()
        return good
        func eyes() async -> Bool {
        final class Flag: @unchecked Sendable { var lost = 0 }; let flag = Flag(); Sight.lost = { flag.lost += 1 }
        let ready = await timed { await withCheckedContinuation { k in Sight.prepare { k.resume() } } }; check("text reading gets ready", Sight.state == .ready && flag.lost == 0, ready.1)
        Sight.pretendBroken = true; Sight.patience = [0.1]; try? await Task.sleep(for: .seconds(1)); Sight.doubt(); check("one empty look right after a good one is no fault", Sight.state == .ready)
        try? await Task.sleep(for: .seconds(20)); Sight.doubt(); try? await Task.sleep(for: .seconds(1)); check("a broken reader is noticed and reported once", Sight.state == .broken && flag.lost == 1)
        return good
        }
    }
    #endif

    /// Waits until nobody uses the Mac.
    private static func nobody(_ name: String) async -> Bool {
        func idle() -> Double { [CGEventType.mouseMoved, .leftMouseDown, .keyDown, .scrollWheel].map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }.min() ?? 0 }
        for _ in 0..<50 where idle() < 4 { try? await Task.sleep(for: .seconds(1)) }
        guard idle() >= 4, AXIsProcessTrusted() else { Log.note("\(name): not tested, \(AXIsProcessTrusted() ? "the Mac is in use" : "no permission")"); return false }
        return true
    }
    private static var home: CGPoint?
    /// Counts the clicks on the cross instead of ending the app, while the probe tries it many times.
    static var crossed: Int?
    static func goHome() { if let h = home { CGWarpMouseCursorPosition(h); home = nil } }
    /// Moves the real mouse over the real window, opens its menu with a right click and ends the app with the cross, for `--probe-hover`. Saves a picture of the window, and of nothing else, in the temporary folder.
    static func hover(_ panel: Panel) async {
        guard await nobody("hover") else { NSApp.terminate(nil); return }
        try? await Task.sleep(for: .seconds(1))   // the window has its size only after it was laid out
        home = CGEvent(source: nil)?.location
        let top = NSScreen.screens[0].frame.maxY, f = panel.frame, mid = CGPoint(x: f.midX, y: top - f.midY), cross = CGPoint(x: f.minX - Panel.slot + 21, y: top - f.midY), away = CGPoint(x: f.midX, y: top - f.minY + 70)
        let mark: Int64 = 0x564458
        func post(_ t: CGEventType, _ p: CGPoint, _ b: CGMouseButton = .left) { let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: b); e?.setIntegerValueField(.eventSourceUserData, value: mark); e?.post(tap: .cghidEventTap) }
        func move(_ p: CGPoint, _ ms: Int = 400) async { post(.mouseMoved, p); try? await Task.sleep(for: .milliseconds(ms)) }
        func own() -> Int { (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []).filter { $0[kCGWindowOwnerPID as String] as? Int32 == getpid() }.count }
        func check(_ what: String, _ ok: Bool, _ more: String = "") { Log.note("hover: \(ok ? "ok    " : "FAILED") \(what) \(more)") }
        Log.note("hover: in front is \(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "?"), this app active \(NSApp.isActive)")
        await move(away); check("no cross while the mouse is elsewhere", !panel.place.over)
        await move(mid); check("cross while the mouse is over the window", panel.place.over); check("grows to the left only", panel.frame == NSRect(x: f.minX - Panel.slot, y: f.minY, width: f.width + Panel.slot, height: f.height), "\(f) → \(panel.frame)")
        let before = own(); await move(cross, 2800); check("tooltip", own() > before, "\(before) → \(own()) windows")
        await Gallery.keep(panel, as: "hover")
        await move(mid)
        var names: [String] = []; let m = panel.menu
        let o = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: m, queue: nil) { _ in
            // Read while it is open: the titles are only filled in after this notice. The picture is of the menu alone.
            RunLoop.main.add(Timer(timeInterval: 1.5, repeats: false) { _ in MainActor.assumeIsolated { names = m?.items.filter { !$0.isSeparatorItem && !$0.title.isEmpty }.map(\.title) ?? []; m?.cancelTracking() } }, forMode: .common)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(500))
                if let w = NSApp.windows.first(where: { $0.isVisible && $0 !== panel && $0.frame.height > 150 }) { await Gallery.keep(w, as: "menu", fromScreen: true) } else { Log.note("hover: no window of the menu to take a picture of") }
            }
        }
        post(.rightMouseDown, mid, .right); post(.rightMouseUp, mid, .right); try? await Task.sleep(for: .milliseconds(2200)); NotificationCenter.default.removeObserver(o)
        check("right click opens the menu", names.count > 8, names.joined(separator: " | "))
        await move(away); check("cross goes away with the mouse", !panel.place.over && panel.frame == f, "\(panel.frame)")
        // Again and again, with and without the menu before it and after shorter and longer stops, because once is no proof. Stops as soon as a person touches the mouse.
        var log: [String] = [], person = 0
        let kinds: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseUp, .leftMouseDragged, .mouseMoved, .rightMouseDown, .scrollWheel], note: (NSEvent, String) -> Void = { e, where_ in
            let mine = e.cgEvent?.getIntegerValueField(.eventSourceUserData) == mark || (e.type == .mouseMoved && [mid, cross, away].contains { let q = NSEvent.mouseLocation; return hypot(q.x - $0.x, top - q.y - $0.y) < 3 }); if !mine { person += 1 }   // the system adds a move of its own when a menu closes
            if !mine || e.type == .leftMouseDown || e.type == .leftMouseUp { log.append("\(where_) type \(e.type.rawValue)\(mine ? "" : " by a person") cross \(panel.place.over)") }
        }
        let seen = [NSEvent.addLocalMonitorForEvents(matching: kinds) { e in note(e, "here"); return e }, NSEvent.addGlobalMonitorForEvents(matching: kinds) { e in note(e, "elsewhere") }]
        var tried = 0, hit = 0; let long = CommandLine.arguments.contains("--long")
        for i in 0..<(long ? 10 : 6) where person == 0 {
            let wait = long ? 400 : [60, 150, 400][i % 3], menu = long || i % 3 == 2; log = []; crossed = 0
            if menu {
                let c = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: m, queue: nil) { _ in RunLoop.main.add(Timer(timeInterval: long ? 1.5 : 0.3, repeats: false) { _ in MainActor.assumeIsolated { m?.cancelTracking() } }, forMode: .common) }
                await move(mid, 100); post(.rightMouseDown, mid, .right); post(.rightMouseUp, mid, .right); try? await Task.sleep(for: .milliseconds(long ? 2200 : 700)); NotificationCenter.default.removeObserver(c)
            }
            await move(away, long ? 400 : 150); await move(mid, i % 2 == 0 ? 80 : 400); await move(cross, wait)   // now and then while it is still growing
            post(.leftMouseDown, cross); try? await Task.sleep(for: .milliseconds(60)); post(.leftMouseUp, cross); try? await Task.sleep(for: .milliseconds(300))
            if person > 0 { Log.note("hover: a person uses the mouse, click \(i + 1) does not count (\(crossed ?? 0) hits): \(log.joined(separator: "; "))"); break }
            tried += 1; if crossed == 1 { hit += 1 } else { Log.note("hover: FAILED click \(i + 1) after \(wait) ms, menu \(menu), hits \(crossed ?? 0): \(log.joined(separator: "; "))") }
        }
        check("\(hit) of \(tried) clicks on the cross arrived", hit == tried && tried > 0)
        if person > 0 { crossed = nil; NSApp.terminate(nil); return }
        crossed = nil; for o in seen { if let o { NSEvent.removeMonitor(o) } }
        await move(away, 400); await move(mid); await move(cross)
        guard let p = CGEvent(source: nil)?.location, hypot(p.x - cross.x, p.y - cross.y) < 3 else { check("click on the cross", false, "someone moved the mouse"); NSApp.terminate(nil); return }
        post(.leftMouseDown, cross); try? await Task.sleep(for: .milliseconds(60)); post(.leftMouseUp, cross); try? await Task.sleep(for: .seconds(2))
        check("click on the cross ends the app", false, "still running"); NSApp.terminate(nil)
    }
    /// Clicks, with the real mouse, on a button under the floating window: first the way it used to be, then with the window out of the way, for `--probe-aside`.
    static func aside() async {
        guard await nobody("aside") else { return }
        let place = Dictionary(uniqueKeysWithValues: ["panelAt", "panelRight"].map { ($0, UserDefaults.standard.object(forKey: $0)) })
        final class Count: NSObject, ObservableObject { var own = 0, under = 0; @objc func hit() { under += 1 } }
        let n = Count(), panel = Panel { _ in Button { n.own += 1 } label: { Color.blue.frame(width: 200, height: 44) }.buttonStyle(.plain) }
        panel.show(); let w = NSWindow(contentRect: panel.frame.insetBy(dx: -30, dy: -30), styleMask: .borderless, backing: .buffered, defer: false); w.isReleasedWhenClosed = false
        let b = NSButton(title: "VoiceDive test", target: n, action: #selector(Count.hit)); w.contentView = b; w.level = .floating; w.orderFrontRegardless(); panel.orderFrontRegardless()
        let hands = Hands(apps: AppIndex()), top = NSScreen.screens[0].frame.maxY, f = panel.frame, home = CGEvent(source: nil)?.location
        hands.stepAside = { on in DispatchQueue.main.async { MainActor.assumeIsolated { panel.step(aside: on) } } }
        let target = ScreenItem(kind: "按钮", name: "test", frame: CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height))
        for on in [false, true] {
            Panel.shielded = on; n.own = 0; n.under = 0; try? await Task.sleep(for: .milliseconds(300))
            _ = await hands.perform(.click(target), epoch: hands.current); try? await Task.sleep(for: .milliseconds(400))
            Log.note("aside: \(on ? "fixed" : "as it was"): own window hit \(n.own), target underneath hit \(n.under), window solid again \(!panel.ignoresMouseEvents)")
        }
        for k in ["panelAt", "panelRight"] { UserDefaults.standard.set(place[k] ?? nil, forKey: k) }   // the real window keeps its place
        panel.orderOut(nil); w.orderOut(nil); if let home { CGWarpMouseCursorPosition(home) }
    }
    /// Reads at once, while the system may still be busy with the model for another process, and then lets `Sight` sort it out, for `--probe-sight`.
    static func sight() async {
        let t0 = CACurrentMediaTime(); var bad = 0, n = 0; let all = CGRect(x: 0, y: 0, width: 640, height: 200)
        while CACurrentMediaTime() - t0 < 3 { n += 1; if let px = Sight.sample(n, 1280, 400, lines: 3), Eyes.recognise(px, all, all).isEmpty { bad += 1 }; try? await Task.sleep(for: .milliseconds(100)) }
        Log.note("sight: \(bad) of \(n) early looks failed"); await withCheckedContinuation { k in Sight.prepare { k.resume() } }
        Log.note("sight: \(Sight.state) after \(Int(CACurrentMediaTime() - t0)) s")
    }

    /// Asks DeepSeek the same unclear question in several ways and notes how sure it claims to be, for `--probe-sure`. The screen is made up; the key stays in the keychain.
    static func sure() async {
        guard let key = Keychain.read(.deepseek) else { Log.note("sure: no key"); return }
        var s = ScreenState(); s.app = "微信"; s.windowTitle = "微信"
        let names = ["张伟", "张薇", "产品讨论群", "设计讨论群", "文件传输助手", "发送", "表情"]
        let acts = names.enumerated().map { Action.click(ScreenItem(kind: $0 < 5 ? "会话" : "按钮", name: $1, frame: CGRect(x: 20, y: 20 + $0 * 40, width: 160, height: 30))) } + [.scroll(6), .scroll(-6)]
        for (said, t) in [("打开张伟的聊天", 0.0), ("打开张伟的聊天", 1.0), ("打开那个讨论群", 0.0), ("打开那个讨论群", 1.0), ("点一下那个", 0.0), ("点一下那个", 1.0)] {
            let q = DecisionRequest(heard: said, state: s, actions: acts)
            guard var j = try? JSONSerialization.jsonObject(with: DeepSeek.body(q)) as? [String: Any] else { return }
            j["temperature"] = t; j["top_logprobs"] = 4
            var r = URLRequest(url: Provider.deepseek.base.appending(path: "chat/completions"), timeoutInterval: 15); r.httpMethod = "POST"; r.httpBody = try? JSONSerialization.data(withJSONObject: j)
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization"); r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            guard let (d, a) = try? await URLSession.shared.data(for: r), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let c = (o["choices"] as? [[String: Any]])?.first else { Log.note("sure: no answer"); continue }
            let l = ((c["logprobs"] as? [String: Any])?["content"] as? [[String: Any]] ?? []).prefix(4).map { k in "\(k["token"] ?? "")=\(k["logprob"] ?? "")" + " [" + ((k["top_logprobs"] as? [[String: Any]]) ?? []).map { "\($0["token"] ?? ""):\($0["logprob"] ?? "")" }.joined(separator: " ") + "]" }
            Log.note("sure: \(said) t=\(t) http \((a as? HTTPURLResponse)?.statusCode ?? 0) → \(((c["message"] as? [String: Any])?["content"] as? String) ?? "") | " + l.joined(separator: " | "))
        }
    }

    /// The app was opened and the session starts in the same moment: the window has to have the size of what it shows, from the first second on. Without the microphone, and underneath the desktop picture.
    static func launch(_ p: Panel, _ agent: Agent) {
        p.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1); p.ignoresMouseEvents = true; agent.mouth.enabled = false; agent.hints = false
        var asked: [CGSize] = [], good = true; let fit = p.place.fit; p.place.fit = { asked.append($0); fit($0) }
        func session(_ on: Bool) { agent.used = Usage(sessions: 1); agent.mode = on ? .starting : .off; agent.reply = on ? L("正在准备…", "Getting ready…") : ""; agent.heard = "" }
        session(true)
        Task { @MainActor in
            @MainActor func look(_ what: String, wide: Bool, after ms: Int = 700) async {
                try? await Task.sleep(for: .milliseconds(ms)); let f = p.frame.size, a = asked.last ?? .zero
                let ok = (f.width == Panel.wide) == wide && abs(f.width - a.width) < 1 && abs(f.height - a.height) < 1; good = good && ok
                print("\(ok ? "ok  " : "FAIL") \(what)  window \(Int(f.width))×\(Int(f.height)), asked for \(asked.map { "\(Int($0.width))×\(Int($0.height))" }.joined(separator: " "))"); fflush(stdout); asked = asked.suffix(1)
            }
            await look("just opened", wide: true)
            agent.mode = .listening; agent.reply = L("说吧，我在听", "Go ahead, I'm listening"); await look("listening", wide: true)
            agent.heard = "你好"; agent.reply = "你好，有什么可以帮你"; await look("heard something", wide: true)
            session(false); await look("session over", wide: false)
            session(true); await look("second session", wide: true)
            session(false); await look("over again", wide: false)
            session(true); session(false); await look("started and ended at once", wide: false)
            session(true); try? await Task.sleep(for: .milliseconds(20)); session(false); await look("ended after 20 ms", wide: false)
            session(false); try? await Task.sleep(for: .milliseconds(20)); session(true); await look("started after 20 ms", wide: true)
            exit(good ? 0 : 1)
        }
    }
}
