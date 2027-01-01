import AppKit
import Carbon.HIToolbox
import DiveCore

/// The only place that sends mouse and keyboard events. Every event re-checks the stop counter.
final class Hands: @unchecked Sendable {
    static let tag: Int64 = 0x564456
    private let q = DispatchQueue(label: "hands", qos: .userInteractive)
    private let lock = NSLock()
    private var epoch = 0
    private var held: Set<CGKeyCode> = []
    private let src = CGEventSource(stateID: .combinedSessionState)
    let apps: AppIndex
    /// When set, actions are only reported here and nothing is sent to the system.
    var rehearse: (@Sendable (Action) -> Void)?
    /// Lets a click through this app's own floating window and, with false, makes the window solid again. Without it a click meant for something underneath
    /// once pressed the microphone button, and the app was mute from then on.
    var stepAside: (@Sendable (Bool) -> Void)?
    init(apps: AppIndex) { self.apps = apps }

    var current: Int { lock.withLock { epoch } }
    /// Everything queued before this call is dropped.
    func stop() {
        lock.withLock { epoch += 1 }
        for k in lock.withLock({ held }) { post(CGEvent(keyboardEventSource: src, virtualKey: k, keyDown: false)) }
        lock.withLock { held.removeAll() }
    }
    private func live(_ e: Int) -> Bool { lock.withLock { epoch == e } }
    private var _pointer: CGPoint?
    /// Where this app last put the pointer.
    var pointer: CGPoint? { lock.withLock { _pointer } }
    private func post(_ e: CGEvent?) { if let e, [.mouseMoved, .leftMouseDown, .leftMouseUp].contains(e.type) { lock.withLock { _pointer = e.location } }; e?.setIntegerValueField(.eventSourceUserData, value: Self.tag); e?.post(tap: .cghidEventTap) }

    func perform(_ a: Action, epoch e: Int) async -> Bool {
        if let r = rehearse { guard live(e) else { return false }; r(a); return true }
        return await withCheckedContinuation { c in q.async { c.resume(returning: self.live(e) && self.run(a, e)) } }
    }

    private static var browsers: [URL] { NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!) }
    static func isBrowser(_ id: String) -> Bool { !id.isEmpty && browsers.contains { Bundle(url: $0)?.bundleIdentifier == id } }
    /// Opens an address in the browser the user has in front, otherwise in the usual one.
    private func open(_ u: URL) -> Bool {
        if u.scheme?.hasPrefix("http") == true, let front = NSWorkspace.shared.frontmostApplication?.bundleURL?.resolvingSymlinksInPath().path, let browser = Self.browsers.first(where: { $0.resolvingSymlinksInPath().path == front }) {
            let c = NSWorkspace.OpenConfiguration(); c.activates = true
            NSWorkspace.shared.open([u], withApplicationAt: browser, configuration: c); return true
        }
        return NSWorkspace.shared.open(u)
    }
    private func run(_ a: Action, _ e: Int) -> Bool {
        switch a {
        case .click(let i): return click(i.center, e, toggle: i.kind == "开关")
        case .openApp(let n):
            guard let u = apps.url(n) else { return false }
            let c = NSWorkspace.OpenConfiguration(); c.activates = true
            NSWorkspace.shared.openApplication(at: u, configuration: c); return true
        case .focusWindow(let w):
            guard let app = NSRunningApplication(processIdentifier: w.pid) else { return false }
            let ax = AXUIElementCreateApplication(w.pid); var v: CFTypeRef?
            if !w.title.isEmpty, AXUIElementCopyAttributeValue(ax, kAXWindowsAttribute as CFString, &v) == .success, let ws = v as? [AXUIElement] {
                // Chrome adds its own name to this title: "News - Google Chrome - Ann".
                for x in ws { var t: CFTypeRef?; if AXUIElementCopyAttributeValue(x, kAXTitleAttribute as CFString, &t) == .success, let s = t as? String, s == w.title || s.hasPrefix(w.title + " - ") { AXUIElementPerformAction(x, kAXRaiseAction as CFString) } }
            }
            return app.activate(options: [.activateAllWindows])
        case .openURL(let s): guard let u = Page.url(s) else { return false }; return open(u)
        case .key(let k): return key(k, e)
        case .type(let t): return type(t, e)
        case .scroll(let n): return wheel(n, at: CGEvent(source: nil)?.location ?? .zero, page: 700, e)
        case .appearance(let dark): return Self.look(dark: dark)
        case .volume(let d):
            var err: NSDictionary?
            NSAppleScript(source: "set volume output volume ((output volume of (get volume settings)) + (\(d)))")?.executeAndReturnError(&err)
            return err == nil
        }
    }

    /// Switches the whole Mac between light and dark at once. System Events could do it too, but only after one more permission prompt.
    private static func look(dark: Bool) -> Bool {
        guard let set = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY).flatMap({ dlsym($0, "SLSSetAppearanceThemeLegacy") }) else { return false }
        let f = unsafeBitCast(set, to: (@convention(c) (Bool) -> Void).self)
        DispatchQueue.main.async { f(dark) }
        return true
    }

    /// Wheel events go to whatever is under the pointer, so the pointer has to be over the thing that should move.
    func scroll(_ n: Int, at p: CGPoint, page: CGFloat, epoch e: Int) async -> Bool {
        await withCheckedContinuation { c in q.async { c.resume(returning: self.wheel(n, at: p, page: page, e)) } }
    }
    private func wheel(_ n: Int, at p: CGPoint, page: CGFloat, _ e: Int) -> Bool {
        guard live(e) else { return false }
        if let c = CGEvent(source: nil)?.location, hypot(c.x - p.x, c.y - p.y) > 1 {
            post(CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)); usleep(25_000)
        }
        let total = page * 0.75 * CGFloat(abs(n)) / 6, steps = min(40, max(4, abs(n) + 2))
        for _ in 0..<steps {
            guard live(e) else { return false }
            let ev = CGEvent(scrollWheelEvent2Source: src, units: .pixel, wheelCount: 1, wheel1: Int32((n > 0 ? -total : total) / CGFloat(steps)), wheel2: 0, wheel3: 0)
            ev?.location = p; post(ev); usleep(12_000)
        }
        return true
    }

    private func click(_ p: CGPoint, _ e: Int, toggle: Bool) -> Bool {
        stepAside?(true); defer { if let stepAside { q.asyncAfter(deadline: .now() + 0.08) { stepAside(false) } } }   // the click needs a moment to arrive
        let from = CGEvent(source: nil)?.location ?? p
        for s in 1...6 {   // a short glide, so the person sees where it goes
            guard live(e) else { return false }
            let t = 1 - pow(1 - Double(s) / 6, 3)
            post(CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: from.x + (p.x - from.x) * t, y: from.y + (p.y - from.y) * t), mouseButton: .left)); usleep(9_000)
        }
        guard live(e) else { return false }
        if toggle {   // a switch's frame often includes its label, so press the control itself
            var hit: AXUIElement?
            if AXUIElementCopyElementAtPosition(AXUIElementCreateSystemWide(), Float(p.x), Float(p.y), &hit) == .success, let hit {
                var r: CFTypeRef?; AXUIElementCopyAttributeValue(hit, kAXRoleAttribute as CFString, &r)
                if ["AXCheckBox", "AXSwitch"].contains(r as? String ?? ""), AXUIElementPerformAction(hit, kAXPressAction as CFString) == .success { return true }
            }
        }
        // Without this a click can inherit ⌘ from a key combination just before it, and a link would open in a tab behind the page.
        for t in [CGEventType.leftMouseDown, .leftMouseUp] { let c = CGEvent(mouseEventSource: src, mouseType: t, mouseCursorPosition: p, mouseButton: .left); c?.flags = []; post(c); if t == .leftMouseDown { usleep(18_000) } }
        return true
    }

    static let codes: [String: Int] = [
        "return": kVK_Return, "tab": kVK_Tab, "space": kVK_Space, "delete": kVK_Delete, "backspace": kVK_Delete, "escape": kVK_Escape, "esc": kVK_Escape, "up": kVK_UpArrow, "down": kVK_DownArrow,
        "left": kVK_LeftArrow, "right": kVK_RightArrow, "pageup": kVK_PageUp, "pagedown": kVK_PageDown, "home": kVK_Home, "end": kVK_End, "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket, "=": kVK_ANSI_Equal,
        "-": kVK_ANSI_Minus, ",": kVK_ANSI_Comma, ".": kVK_ANSI_Period, "/": kVK_ANSI_Slash, "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "f": kVK_ANSI_F, "g": kVK_ANSI_G,
        "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J, "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O, "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S,
        "t": kVK_ANSI_T, "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y, "z": kVK_ANSI_Z, "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
        "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9, "f5": kVK_F5, "f11": kVK_F11,
    ]
    private func key(_ k: KeyCombo, _ e: Int) -> Bool {
        guard let c = Self.codes[k.key], live(e) else { return false }
        let code = CGKeyCode(c); var f: CGEventFlags = []
        for m in k.mods { switch m { case "cmd": f.insert(.maskCommand); case "shift": f.insert(.maskShift); case "alt": f.insert(.maskAlternate); case "ctrl": f.insert(.maskControl); default: return false } }
        lock.withLock { _ = held.insert(code) }
        let d = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true); d?.flags = f; post(d); usleep(12_000)
        let u = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false); u?.flags = f; post(u)
        lock.withLock { _ = held.remove(code) }
        return true
    }

    /// Types through Unicode events with a plain keyboard layout active, so a pinyin input method cannot intercept.
    private func type(_ t: String, _ e: Int) -> Bool {
        // Nothing to switch when a plain layout is on already; switching would only flash its badge beside the cursor.
        let old = DispatchQueue.main.sync { () -> TISInputSource? in
            guard let o = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(), let a = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue() else { return nil }
            if let t = TISGetInputSourceProperty(o, kTISPropertyInputSourceType), Unmanaged<CFString>.fromOpaque(t).takeUnretainedValue() == kTISTypeKeyboardLayout, CFEqual(o, a) { return nil }
            TISSelectInputSource(a); return o
        }
        defer { if let old { DispatchQueue.main.async { TISSelectInputSource(old) } } }
        if old != nil { usleep(30_000) }
        for (n, line) in t.components(separatedBy: "\n").enumerated() {
            if n > 0, !key(KeyCombo("return", ["shift"]), e) { return false }
            var chunk: [UniChar] = []
            func flush() {
                guard !chunk.isEmpty else { return }
                for down in [true, false] { let ev = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down); ev?.flags = []; ev?.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: chunk); post(ev) }
                chunk = []; usleep(8_000)
            }
            for ch in line { guard live(e) else { return false }; let u = Array(String(ch).utf16); if chunk.count + u.count > 16 { flush() }; chunk += u }
            flush()
        }
        return true
    }
}
