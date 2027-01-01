import AppKit
import DiveCore

/// Where the small window can be taken hold of, and whether it stays under the mouse and where it was put, for `--probe-drag`. The first part needs no mouse; with `real` the real one drags the window about, and only while nobody is at the Mac.
@MainActor enum ProbeDrag {
    static func run(real: Bool) async -> Bool {
        var good = true; func check(_ what: String, _ ok: Bool, _ more: String = "") { good = good && ok; print("\(ok ? "ok  " : "FAIL") \(what)  \(more)"); fflush(stdout) }
        final class Count { var start = 0, quit = 0 }; let c = Count(), keep = ["panelAt", "panelRight"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defer { for (k, v) in keep { UserDefaults.standard.set(v, forKey: k) } }   // the real window keeps its place
        let agent = Agent(), p = Panel { HUD(agent: agent, place: $0, start: { c.start += 1 }, setUp: {}, quit: { c.quit += 1 }) }; agent.mouth.enabled = false
        let level = p.level; p.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1); p.pretend = false; p.show()
        func rest(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        await rest(400); agent.used = Usage(tokens: 48_210, cost: 0.0063, seconds: 754, sessions: 1); await rest(500)
        func map(_ y: Double) -> String { stride(from: 1.0, to: Double(p.frame.width), by: 2).map { p.grabs(NSPoint(x: $0, y: y)) ? "D" : "." }.joined() }
        func runs(_ m: String) -> String { var o: [(Character, Int)] = []; for ch in m { if o.last?.0 == ch { o[o.count - 1].1 += 1 } else { o.append((ch, 1)) } }; return o.map { "\($0.0 == "D" ? "drag" : "button") \($0.1 * 2)" }.joined(separator: ", ") }
        // MARK: without the mouse
        p.pretend = true; p.hover(); await rest(500)
        for y in [4.0, 22, 40] { let m = map(y); check("strip, height \(Int(y)): one piece between its two ends", runs(m).components(separatedBy: "drag").count == 2 && m.filter { $0 == "D" }.count * 2 > 220, runs(m) + " of \(Int(p.frame.width)) pt") }
        agent.silent = true; await rest(400); let m = map(22); check("with the loudspeaker in it", runs(m).hasPrefix("button") && runs(m).components(separatedBy: "drag").count == 2, runs(m)); agent.silent = false; await rest(400)
        func click(_ x: Double) async { for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: p.frame.height / 2), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0) { p.sendEvent(e) }; await rest(60) } }
        await click(21); await click(Double(p.frame.width) - 21); check("both buttons still work", c.quit == 1 && c.start == 1, "cross \(c.quit), play \(c.start)")
        p.pretend = false; p.hover(); await rest(500); agent.heard = "他刚才说了什么"; agent.reply = "评审改到下午三点"; agent.mode = .listening; await rest(700)
        let h = Double(p.frame.height), b = p.place.solid
        check("session: all but the three buttons", b.count == 3 && b.allSatisfy { !p.grabs(NSPoint(x: $0.midX, y: h - $0.midY)) } && [60.0, 100, 150].allSatisfy { x in [20.0, 36, 52, 70].allSatisfy { p.grabs(NSPoint(x: x, y: h - $0)) } } && p.grabs(NSPoint(x: 340, y: 14)), "\(b.count) controls")
        p.place.typing = true; await rest(500); let t = p.place.solid.max { $0.width < $1.width } ?? .zero; check("session: not the text field", p.place.solid.count == 4 && t.width > 300 && !p.grabs(NSPoint(x: t.midX, y: Double(p.frame.height) - t.midY)), "\(Int(t.width)) pt wide"); p.place.typing = false
        agent.mode = .off; agent.heard = ""; agent.reply = ""; await rest(700)
        guard real else { p.orderOut(nil); return good }

        // MARK: with the mouse
        let any = [CGEventType.mouseMoved, .leftMouseDown, .keyDown, .scrollWheel]; func idle() -> Double { any.map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? 0 }
        guard AXIsProcessTrusted(), idle() > 30 else { print("NOT TESTED with the mouse: \(AXIsProcessTrusted() ? "somebody is at the Mac" : "no permission")"); p.orderOut(nil); return false }
        let top = NSScreen.screens[0].frame.maxY, v = NSScreen.screens[0].visibleFrame, home = CGEvent(source: nil)?.location; defer { if let home { CGWarpMouseCursorPosition(home) } }
        p.level = level; p.pretend = nil; p.orderFrontRegardless(); p.hover()
        func post(_ t: CGEventType, _ q: NSPoint) { let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: CGPoint(x: q.x, y: top - q.y), mouseButton: .left); e?.setIntegerValueField(.mouseEventClickState, value: 1); e?.post(tap: .cghidEventTap) }
        func put(_ x: Double, _ y: Double) async { post(.mouseMoved, NSPoint(x: 300, y: 120)); await rest(300); p.setFrameOrigin(NSPoint(x: x, y: y)); await rest(80) }
        /// Takes hold at a distance from the left end, drags, and reports how far the window was behind the mouse and whether it changed on the way.
        func drag(_ x: Double, _ y: Double = 22, by d: CGVector, steps: Int, flung: Bool = false) async -> (moved: CGVector, behind: Double, changes: Int) {
            post(.mouseMoved, NSPoint(x: p.frame.maxX - 60, y: p.frame.midY)); await rest(330); let f = p.frame, from = NSPoint(x: f.minX + x, y: f.minY + y); post(.mouseMoved, from); await rest(40); post(.leftMouseDown, from); await rest(40)
            var behind = 0.0, changes = 0
            for i in 1...steps { let q = NSPoint(x: from.x + d.dx * Double(i) / Double(steps), y: from.y + d.dy * Double(i) / Double(steps)); post(.leftMouseDragged, q); await rest(16); if let w = p.onScreen { behind = max(behind, hypot(w.x - f.minX - (q.x - from.x), w.y - f.maxY - (q.y - from.y))) }; if p.frame.size != f.size || !p.place.over { changes += 1 } }
            if !flung { await rest(40) }; let a = p.onScreen ?? .zero; post(.leftMouseUp, NSPoint(x: from.x + d.dx, y: from.y + d.dy)); await rest(60); return (CGVector(dx: a.x - f.minX, dy: a.y - f.maxY), behind, changes)
        }
        await put(700, 560); var spots = ""
        for x in stride(from: 3.0, to: 300, by: 9) where idle() < 5 { let r = await drag(x, by: CGVector(dx: 0, dy: -40), steps: 5); spots += abs(r.moved.dy + 40) < 3 ? "D" : abs(r.moved.dy) < 1 ? "." : "?"; if abs(r.moved.dy) > 1 { await put(700, 560) } }
        check("taken hold of every 9 pt", spots.hasPrefix("....D") && spots.hasSuffix("D....") && !spots.dropFirst(4).dropLast(4).contains { $0 != "D" }, spots + "  cross \(c.quit), play \(c.start)")
        for (name, x, y, d, n) in [("slowly", 150.0, 560.0, CGVector(dx: 260, dy: -120), 40), ("fast", 800, 300, CGVector(dx: -500, dy: 200), 5), ("flung over the middle", 700, 400, CGVector(dx: -420, dy: 0), 3), ("flung back", 120, 300, CGVector(dx: 600, dy: 150), 2), ("out at the right", 850, 400, CGVector(dx: 260, dy: 0), 8), ("out at the left", 120, 400, CGVector(dx: -250, dy: 0), 8), ("out at the top", 600, 600, CGVector(dx: 30, dy: 185), 8), ("out at the bottom", 600, 200, CGVector(dx: 30, dy: -185), 8)] {
            await put(x, y); let w = p.frame, r = await drag(170, by: d, steps: n, flung: name.hasPrefix("flung")), free = w.offsetBy(dx: d.dx, dy: d.dy); await rest(450); let a = p.frame; post(.mouseMoved, NSPoint(x: 300, y: 120)); await rest(600); let b = p.frame
            let inside = v.insetBy(dx: -1, dy: -1).contains(a), stays = abs(a.maxX - b.maxX) < 1.5 && abs(a.maxY - b.maxY) < 1.5 || a.minX < v.minX + 2 && abs(b.minX - a.minX) < 28 && abs(a.maxY - b.maxY) < 1.5, held = r.changes == 0
            let exact = !v.contains(free.insetBy(dx: -30, dy: -2)) || abs(b.maxX - free.maxX) < 2 && abs(b.maxY - free.maxY) < 2
            check("dragged \(name)", inside && stays && held && exact, "moved \(Int(r.moved.dx)),\(Int(r.moved.dy)) of \(Int(d.dx)),\(Int(d.dy)), at most \(Int(r.behind)) pt behind, changed \(r.changes)x on the way, let go \(a), mouse away \(b)")
        }
        await put(500, 400); agent.heard = "他刚才说了什么"; agent.reply = "评审改到下午三点"; agent.mode = .listening; await rest(700); let s = await drag(90, 20, by: CGVector(dx: 60, dy: -80), steps: 10); check("session: by its words", abs(s.moved.dy + 80) < 3 && abs(s.moved.dx - 60) < 3, "\(s.moved)")
        agent.mode = .off; await rest(300); p.orderOut(nil); return good
    }
}
