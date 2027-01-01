import AppKit
import Carbon.HIToolbox
import DiveCore
import SwiftUI

/// Checks that need a window, the keyboard or the network, run by hand: `--probe-panel`, `--probe-link`, `--probe-keys`.
@MainActor enum Probe {
    private static func check(_ what: String, _ ok: Bool, _ more: String = "") -> Bool { print("\(ok ? "ok  " : "FAIL") \(what)  \(more)"); fflush(stdout); return ok }

    /// The small window has to come back to exactly where it was, however often it grows and shrinks. It is kept underneath the desktop picture.
    static func panel() async -> Bool {
        let agent = Agent(), p = Panel { HUD(agent: agent, place: $0, start: {}, setUp: {}) }; agent.mouth.enabled = false; var good = true; p.pretend = false   // wherever the real mouse is
        p.show(); p.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1); p.ignoresMouseEvents = true
        try? await Task.sleep(for: .milliseconds(500)); let s = NSScreen.screens[0].visibleFrame
        let places = [("top right", NSPoint(x: s.maxX - p.frame.width - 16, y: s.maxY - 60), true), ("top left", NSPoint(x: s.minX + 20, y: s.maxY - 60), false), ("bottom right", NSPoint(x: s.maxX - p.frame.width, y: s.minY), true),
                      ("middle left", NSPoint(x: s.midX - p.frame.width / 2 - 30, y: s.midY), false), ("middle right", NSPoint(x: s.midX - p.frame.width / 2 + 30, y: s.midY), true)]
        for (name, at, right) in places {
            p.setFrameOrigin(at); try? await Task.sleep(for: .milliseconds(60)); let was = p.frame; var ok = p.place.right == right, wide = NSRect.zero
            for long in [false, true] {
                agent.mode = .listening; agent.reply = "说吧，我在听"; try? await Task.sleep(for: .milliseconds(420)); wide = p.frame
                ok = ok && wide.width == Panel.wide && s.insetBy(dx: -1, dy: -1).contains(wide)
                if name != "bottom right" { ok = ok && abs(wide.maxY - was.maxY) < 1.5 }   // grows downwards
                if name.hasPrefix("top") { ok = ok && abs(right ? wide.maxX - was.maxX : wide.minX - was.minX) < 1.5 }
                if long { agent.heard = "把这封邮件的重点整理进备忘录"; agent.reply = String(repeating: "这是一段比较长的回答。", count: 9); try? await Task.sleep(for: .milliseconds(420)); ok = ok && p.frame.height > wide.height + 20 && s.insetBy(dx: -1, dy: -1).contains(p.frame) }
                agent.mode = .off; agent.heard = ""; agent.reply = ""; try? await Task.sleep(for: .milliseconds(420)); ok = ok && abs(p.frame.minX - was.minX) < 1.5 && abs(p.frame.maxY - was.maxY) < 1.5
            }
            good = check(name, ok, "\(was) → \(wide) → \(p.frame)") && good
        }
        // The figures of the last session make the strip wider, and not by whole points. It is dragged, and has to come back to that place.
        agent.used = Usage(tokens: 48_210, cost: 0.0063, seconds: 754, sessions: 1); try? await Task.sleep(for: .milliseconds(500))
        for (name, at, _) in places.prefix(2) {
            p.setFrameOrigin(NSPoint(x: at.x - (name == "top right" ? 120 : 0), y: at.y)); try? await Task.sleep(for: .milliseconds(60)); let was = p.frame
            agent.mode = .listening; try? await Task.sleep(for: .milliseconds(500)); agent.mode = .off; try? await Task.sleep(for: .milliseconds(500))
            good = check("with figures, \(name)", abs(p.frame.minX - was.minX) < 1.5 && abs(p.frame.maxY - was.maxY) < 1.5 && abs(was.minX - at.x + (name == "top right" ? 120 : 0)) < 1.5, "\(was) → \(p.frame)") && good
        }
        agent.used = Usage(); try? await Task.sleep(for: .milliseconds(500))
        // The cross: the strip grows to the left and nothing else moves, also after it was dragged with the mouse on it.
        for (name, at, right) in places {
            p.pretend = false; p.hover(); try? await Task.sleep(for: .milliseconds(360)); p.setFrameOrigin(at); try? await Task.sleep(for: .milliseconds(60)); let was = p.frame
            p.pretend = true; p.hover(); try? await Task.sleep(for: .milliseconds(420)); let grown = p.frame, short = max(0, s.minX - (was.minX - Panel.slot))
            var ok = p.place.right == right && abs(grown.width - was.width - Panel.slot) < 1 && abs(grown.maxX - was.maxX - short) < 1.5 && abs(grown.maxY - was.maxY) < 1.5
            let dx: CGFloat = name.hasSuffix("left") ? 40 : -40; p.setFrameOrigin(NSPoint(x: grown.minX + dx, y: grown.minY)); try? await Task.sleep(for: .milliseconds(60))
            p.pretend = false; p.hover(); try? await Task.sleep(for: .milliseconds(420)); let after = p.frame
            ok = ok && abs(after.width - was.width) < 1 && abs(after.maxX - was.maxX - short - dx) < 1.5
            agent.mode = .listening; try? await Task.sleep(for: .milliseconds(420)); agent.mode = .off; try? await Task.sleep(for: .milliseconds(420)); ok = ok && abs(p.frame.minX - after.minX) < 1.5
            good = check("cross, \(name)", ok, "\(was) → \(grown) → dragged by \(dx) \(after) → after a session \(p.frame)") && good
        }
        p.orderOut(nil); return good
    }

    /// The browser sign-in without a browser: the right challenge, only our own answer accepted, and a made-up code refused by OpenRouter.
    static func link() async -> Bool {
        var good = check("challenge", Link.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")   // the example in RFC 7636
        let l = Link(Brain()); var page: URL?
        good = check("starts idle", l.step == .idle) && good
        l.start { page = $0 }
        for _ in 0..<50 where page == nil { try? await Task.sleep(for: .milliseconds(20)) }
        guard let q = page.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false)?.queryItems }), let back = q.first(where: { $0.name == "callback_url" })?.value, let state = q.first(where: { $0.name == "state" })?.value else { return check("opens the page", false) }
        good = check("waits for the browser", l.step == .waiting) && good
        func get(_ s: String) async -> Int { ((try? await URLSession.shared.data(from: URL(string: s)!))?.1 as? HTTPURLResponse)?.statusCode ?? 0 }
        let a = await get("\(back)?code=x&state=wrong"), b = await get(back.replacingOccurrences(of: "/callback", with: "/favicon.ico"))
        good = check("strangers are turned away", a == 404 && b == 404 && l.step == .waiting, "\(a) \(b)") && good
        let c = await get("\(back)?code=made-up&state=\(state)")
        good = check("our own answer is taken", c == 200, "\(c)") && good
        for _ in 0..<120 where l.step == .checking { try? await Task.sleep(for: .milliseconds(100)) }
        if case .failed(let why) = l.step { good = check("a made-up code gives no key", true, why) && good } else { good = check("a made-up code gives no key", false, "\(l.step)") }
        good = check("the address is closed afterwards", await get(back) == 0) && good
        l.paste("sk-or-made-up"); for _ in 0..<120 where l.step == .checking { try? await Task.sleep(for: .milliseconds(100)) }
        if case .failed(let why) = l.step { good = check("a made-up key is refused", why.contains("不认"), why) && good } else { good = check("a made-up key is refused", false, "\(l.step)") }
        l.start { _ in }; l.cancel(); good = check("can be cancelled", l.step == .idle) && good
        return good
    }

    /// The shortcut with real key events. A second look at the end of the line catches everything this process sends, so nothing is typed into any app.
    static func keys() async -> Bool {
        final class Sink: @unchecked Sendable { let lock = NSLock(); var got: [String] = []; var fired: [Double] = []; func take() -> ([String], [Double]) { lock.withLock { defer { got = []; fired = [] }; return (got, fired) } } }
        let sink = Sink(), mine = Int64(getpid()), names = [kVK_ANSI_Q: "q", kVK_Space: "_", kVK_ANSI_A: "a", kVK_F20: "f20"]
        guard AXIsProcessTrusted() else { return check("accessibility permission", false) }
        let hot = Hotkey { sink.lock.withLock { sink.fired.append(CACurrentMediaTime()) } }
        try? await Task.sleep(for: .milliseconds(400))
        final class Box { let sink: Sink, mine: Int64, names: [Int: String]; init(_ s: Sink, _ m: Int64, _ n: [Int: String]) { sink = s; mine = m; names = n } }
        let box = Unmanaged.passRetained(Box(sink, mine, names))
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap, eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue), callback: { _, type, e, me in
            let b = Unmanaged<Box>.fromOpaque(me!).takeUnretainedValue()
            guard e.getIntegerValueField(.eventSourceUnixProcessID) == b.mine else { return Unmanaged.passUnretained(e) }
            b.sink.lock.withLock { b.sink.got.append((type == .keyDown ? "+" : "-") + (b.names[Int(e.getIntegerValueField(.keyboardEventKeycode))] ?? "?")) }
            return nil
        }, userInfo: box.toOpaque()) else { return check("second look", false) }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        let src = CGEventSource(stateID: .privateState)
        func send(_ k: Int, _ down: Bool, _ f: CGEventFlags = []) { let e = CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(k), keyDown: down); e?.flags = f; e?.post(tap: .cgSessionEventTap) }
        send(kVK_F20, true); send(kVK_F20, false); try? await Task.sleep(for: .milliseconds(300))
        guard sink.take().0 == ["+f20", "-f20"] else { return check("nothing gets past the second look", false, "stopped here, before any letter was sent") }
        var good = true
        let q = kVK_ANSI_Q, s = kVK_Space, a = kVK_ANSI_A
        let cases: [(String, [(Int, Bool, Int)], fires: Bool)] = [
            ("together", [(q, true, 0), (s, true, 40), (q, false, 250), (s, false, 260)], true), ("Q held, Space tapped", [(q, true, 0), (s, true, 300), (s, false, 360), (q, false, 450)], true),
            ("q, then a space", [(q, true, 0), (q, false, 80), (s, true, 160), (s, false, 230)], false), ("rolling from q to space", [(q, true, 0), (s, true, 90), (q, false, 130), (s, false, 190)], false),
            ("in the middle of a word", [(a, true, 0), (a, false, 70), (q, true, 150), (s, true, 200), (q, false, 400), (s, false, 420)], false), ("q held for long", [(q, true, 0), (q, false, 1100)], false),
            ("together again", [(q, true, 0), (s, true, 40), (s, false, 200), (q, false, 260)], true),
        ]
        for (name, keys, fires) in cases {
            try? await Task.sleep(for: .milliseconds(700)); let t0 = CACurrentMediaTime(); var second = 0.0
            for (k, down, ms) in keys { let left = t0 + Double(ms) / 1000 - CACurrentMediaTime(); if left > 0 { try? await Task.sleep(for: .seconds(left)) }; if down, k == s { second = CACurrentMediaTime() }; send(k, down) }
            try? await Task.sleep(for: .milliseconds(150)); let (got, fired) = sink.take(), all = keys.map { ($0.1 ? "+" : "-") + names[$0.0]! }
            good = check(name, fires ? got.isEmpty && fired.count == 1 : got == all && fired.isEmpty, fires ? "started \(fired.first.map { Int(($0 - second) * 1000) } ?? -1) ms after Space, typed: \(got)" : "typed: \(got.joined(separator: " "))") && good
        }
        withExtendedLifetime(hot) {}; return good
    }
}
