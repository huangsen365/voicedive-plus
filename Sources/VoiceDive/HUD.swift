import AppKit
import SwiftUI
import DiveCore

/// The small window: a thin strip between sessions, and what was heard and done during one.
struct HUD: View {
    @ObservedObject var agent: Agent
    @ObservedObject var place: Place
    let start: () -> Void, setUp: () -> Void
    var quit: () -> Void = {}
    @State private var typed = ""
    @FocusState private var field: Bool

    /// Which side of the window stays where it is when the width changes, and the size the content asks for. `over`: the mouse is there; `room`: the window has space for the cross at its left, whether it is shown already or not. `solid`: where the controls are.
    final class Place: ObservableObject { @Published var right = true; @Published var typing = false; @Published var dark = false; @Published var over = false; @Published var room = false; var solid: [CGRect] = []; var fit: (CGSize) -> Void = { _ in } }

    private var on: Bool { agent.mode != .off }
    private var busy: Bool { agent.mode == .thinking || agent.mode == .acting }
    private var motion: Wave.Motion { switch agent.mode { case .off: .still; case .starting: .run; case .listening: agent.muted ? .flat : .voice; case .thinking: .run; case .acting: .work; case .asking: .calm } }
    private var word: String { switch agent.mode { case .off: L("未开启", "Off"); case .starting: L("正在准备", "Getting ready"); case .listening: agent.muted ? L("已静音", "Muted") : L("在听", "Listening"); case .thinking: L("在想", "Thinking"); case .acting: L("在做", "Working"); case .asking: L("等你点头", "Waiting for your OK") } }

    var body: some View {
        Group { if on { session } else { strip } }
            .fixedSize(horizontal: !on, vertical: true)
            // When a session starts in the same moment as the window appears, the size of the strip is reported last although it is already gone.
            .onGeometryChange(for: CGSize.self) { $0.size } action: { [agent, place] s in if (s.width >= Panel.wide) == (agent.mode != .off) { place.fit(s) } }
            .padding(.leading, room && place.over && !place.right ? Panel.slot : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: place.right ? .topTrailing : .topLeading)
            .glassEffect(.regular, in: .rect(cornerRadius: 22))
            .padding(.leading, room && !place.over ? Panel.slot : 0)
            .tint(Look.blue)
            .onPreferenceChange(Solid.self) { [place] r in MainActor.assumeIsolated { place.solid = r } }
            .id(place.dark)
    }

    private var room: Bool { place.room && !on }
    /// With the mouse over it the glass grows to the left by `Panel.slot` and a cross appears there. It lies on top and takes part in no measuring, so everything else stays exactly where it is.
    private var strip: some View {
        talk.overlay(alignment: .leading) {
            // Always there and only invisible: one that is put in while the glass grows would travel with its edge, across the wave mark.
            Button(action: quit) { Image(systemName: "xmark") }.buttonStyle(Dot()).help(L("退出 VoiceDive Plus", "Quit VoiceDive Plus")).accessibilityLabel(L("退出 VoiceDive Plus", "Quit VoiceDive Plus"))
                .animation(place.over ? .easeOut(duration: 0.14).delay(0.07) : .easeOut(duration: 0.06)) { $0.opacity(place.over ? 1 : 0) }   // only this: its place follows the glass, and so stands still
                .allowsHitTesting(place.over).accessibilityHidden(!place.over).offset(x: 8 - Panel.slot)
        }
    }
    private var talk: some View {
        HStack(spacing: 9) {
            Wave(motion: .still).frame(width: 19, height: 20)
            HStack(spacing: 4) { Key(name: "Q"); Key(name: L("空格", "Space")); Text(L("说话", "Talk")).font(.system(size: 13)).foregroundStyle(.secondary).padding(.leading, 2) }
            if agent.used.sessions > 0 { Text(agent.used.tokens > 0 ? "\(agent.used.clock) · \(agent.used.money)" : agent.used.clock).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).help(L("上次会话：", "Last session: ") + agent.used.text) }
            if agent.silent { loudspeaker }
            Button(action: start) { Image(systemName: "play.fill").font(.system(size: 11)) }.buttonStyle(Dot(tint: Look.blue)).help(L("开始", "Start"))
        }.padding(.leading, 14).padding(.trailing, 8).frame(height: 44)
    }

    private var session: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .top, spacing: 12) {
                    Wave(motion: motion, loud: { [ear = agent.ear] in ear.loud }).frame(width: 25, height: 26).accessibilityElement().accessibilityLabel(word)
                    Text(agent.heard.isEmpty ? agent.reply.isEmpty || agent.reply == "…" ? word : agent.reply : agent.heard)
                        .font(.system(size: 15, weight: .medium)).lineLimit(agent.heard.isEmpty ? 5 : 3).truncationMode(.head).padding(.vertical, 4)
                        .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 0) {
                        if busy { Button { agent.halt(); agent.reply = L("停了", "Stopped") } label: { Image(systemName: "stop.fill") }.buttonStyle(Dot(tint: Look.blue)).help(L("停止", "Stop")) }
                        else { Button { place.typing.toggle(); field = place.typing } label: { Image(systemName: "keyboard") }.buttonStyle(Dot(tint: place.typing ? Look.blue : nil)).help(L("打字", "Type")) }
                        if agent.silent { loudspeaker }
                        Button { agent.muted.toggle() } label: { Image(systemName: agent.muted ? "mic.slash.fill" : "mic.fill") }.buttonStyle(Dot(tint: agent.muted ? .red : nil)).help(agent.muted ? L("恢复收音", "Unmute") : L("静音", "Mute"))
                        Button { agent.end() } label: { Image(systemName: "xmark") }.buttonStyle(Dot()).help(L("结束会话", "End session"))
                    }
                }
                Group {
                    if let q = agent.question { asking(q) }
                    else if !agent.heard.isEmpty, !agent.reply.isEmpty { answer }
                    else if agent.hints, agent.heard.isEmpty, agent.mode == .listening, !agent.muted { Text(L("试着说：往下滑 · 打开备忘录 · \(agent.example)", "Try: Scroll down · Open Notes · \(agent.example)")).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }.padding(.leading, 37).padding(.trailing, 8).padding(.bottom, 2)
            }
            TimelineView(.periodic(from: .now, by: 1)) { _ in Text(agent.usedNow.text).font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .trailing).overlay(alignment: .leading) { if agent.quiet { Text(L("声音太小，没听清", "Too faint to make out")).font(.system(size: 11)).foregroundStyle(.secondary).padding(.leading, 37) } }.padding(.trailing, 8).padding(.top, -4).help(L("这次会话的时长、token 和花费。合计在右键菜单的“用量统计”里", "Time, tokens and money of this session. Right-click for the totals, under Statistics")) }
            if !agent.missing.isEmpty || agent.keyless {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    Text(agent.missing.isEmpty ? L("还没连接模型，只听得懂固定口令", "No model connected, so only fixed phrases work") : L("还差权限：", "Still needs: ") + agent.missing.map(\.pane).joined(separator: L("、", ", "))).font(.system(size: 12)); Spacer(minLength: 0)
                    Button(agent.missing.isEmpty ? L("去连接", "Connect") : L("去打开", "Turn on"), action: setUp).buttonStyle(Chip(strong: true))
                }
            }
            if place.typing || agent.deaf {
                TextField(L("打字也行，回车发送", "Type instead, Return to send"), text: $typed).textFieldStyle(.plain).font(.system(size: 13)).focused($field)
                    .padding(.horizontal, 11).frame(height: 30).background(.primary.opacity(0.07), in: .rect(cornerRadius: 10)).solid()
                    .onSubmit { let t = typed; typed = ""; if !t.isEmpty { agent.submit(t) } }.onAppear { field = true }
            }
        }.padding(.leading, 15).padding(.trailing, 9).padding(.vertical, 11).frame(width: Panel.wide)
    }

    /// Only there while spoken replies are off, so that silence is never a riddle.
    private var loudspeaker: some View { Button { agent.speak(true) } label: { Image(systemName: "speaker.slash.fill") }.buttonStyle(Dot(tint: .red)).help(L("语音回复关着，点一下打开", "Spoken replies are off. Click to turn them on")) }

    @ViewBuilder private var answer: some View {
        if agent.reply == "…" {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .bold)).foregroundStyle(Look.blue).symbolEffect(.variableColor.iterative.reversing).frame(height: 16).accessibilityLabel(L("在想", "Thinking"))
        } else {
            Text(agent.reply).font(.system(size: 13)).foregroundStyle(agent.mode == .acting ? AnyShapeStyle(Look.blue) : AnyShapeStyle(.secondary)).lineLimit(6).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func asking(_ q: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("要\(q)吗？也可以直接说", "\(q)? You can also just say it")).font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack { Button(L("确认", "Yes")) { agent.settle(true) }.buttonStyle(Chip(strong: true)); Button(L("取消", "No")) { agent.settle(false) }.buttonStyle(Chip()) }
        }
    }
}

final class Panel: NSPanel {
    static let wide: CGFloat = 380
    /// How much the strip grows for the cross.
    static let slot: CGFloat = 26
    let place = HUD.Place()
    override var canBecomeKey: Bool { true }
    /// Off only in a test that shows what happens without it.
    static var shielded = true
    /// For `Hands.stepAside`; several clicks may overlap.
    private var aside = 0
    func step(aside on: Bool) { guard Self.shielded else { return }; aside = max(0, aside + (on ? 1 : -1)); ignoresMouseEvents = aside > 0 }
    /// The buttons here are for people. A click of this app that still ends up here is dropped.
    override func sendEvent(_ e: NSEvent) {
        if Self.shielded, [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(e.type), e.cgEvent?.getIntegerValueField(.eventSourceUserData) == Hands.tag { Log.note("own click on the own window dropped"); return }
        // The menu of the menu bar icon opens here as well, because macOS hides that icon when the menu bar is full. A text field keeps its own menu.
        if e.type == .rightMouseDown || (e.type == .leftMouseDown && e.modifierFlags.contains(.control)), let m = menu, let v = contentView, !(v.hitTest(e.locationInWindow).map { $0 is NSText || $0 is NSTextField } ?? false) {
            NSMenu.popUpContextMenu(m, with: e, for: v); hover(); return
        }
        if e.type == .leftMouseDown, grabs(e.locationInWindow) { drag(e); return }
        super.sendEvent(e)
    }
    /// SwiftUI's own hovering is not reliable while another app is in front, and here another app always is.
    override func mouseEntered(with e: NSEvent) { hover() }
    override func mouseExited(with e: NSEvent) { hover() }
    /// The window takes its new width in one step, while the glass still looks as before; only then the glass grows inside it, and the other way round when the mouse leaves. A window that changes its width little by little
    /// draws glass and shadow anew each time, and while it is narrower than its content everything in it is off centre.
    func hover() {
        guard !dragging else { return }   // in a quick drag the mouse is outside now and then; nothing may change under the hand
        var seen = frame; if place.room, !place.over { seen.origin.x += Self.slot; seen.size.width -= Self.slot }   // the part that is empty by now does not count
        let now = pretend ?? (isVisible && seen.contains(NSEvent.mouseLocation))
        guard there != now else { return }
        there = now
        guard isVisible, size.width < Self.wide else { place.over = now; return }   // nothing to see of it during a session
        if now, !place.room { place.room = true; if placing == 0 { jump() } }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { place.over = now; settle(); return }
        // One turn later, or the new width of the window would become part of the animation.
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated {
            guard let self, self.there == now, self.place.over != now else { return }
            withAnimation(.timingCurve(0.2, 0.9, 0.25, 1, duration: 0.22)) { self.place.over = now } completion: { [weak self] in MainActor.assumeIsolated { self?.settle() } }
        } }
    }

    /// A press anywhere but on a control takes hold of the window. AppKit's own way leaves out every piece of text, and that is most of the strip. At both ends of the strip the whole end belongs to its button.
    func grabs(_ at: NSPoint) -> Bool {
        guard let v = contentView else { return false }
        let p = v.convert(at, from: nil); guard v.bounds.contains(p) else { return false }
        if size.width >= Self.wide { return !place.solid.contains { $0.insetBy(dx: -3, dy: -3).contains(p) } }
        let cross = place.room ? place.solid.filter { $0.minX < 40 }.map(\.maxX).max().map { $0 + 2 } ?? 0 : 0, others = place.solid.filter { $0.minX >= 40 }.map(\.minX).min().map { $0 - 2 } ?? v.bounds.maxX
        return p.x > cross && p.x < others
    }
    private(set) var dragging = false
    private func drag(_ e: NSEvent) {
        guard !dragging else { return }
        dragging = true
        if placing > 0 { let f = frame; NSAnimationContext.runAnimationGroup { c in c.duration = 0; animator().setFrame(f, display: true) } }   // taken hold of while it is still on its way
        performDrag(with: e)
        // The system moves the window, which keeps it right under the mouse, but does not say when it is let go, and `frame` learns of the last steps about 0.1 s late.
        var late = 0
        let t = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] t in MainActor.assumeIsolated {
            guard let self else { t.invalidate(); return }
            guard NSEvent.pressedMouseButtons & 1 == 0 else { late = 0; return }
            late += 1; if late > 1, late > 20 || self.onScreen.map({ abs($0.x - self.frame.minX) < 1 && abs($0.y - self.frame.maxY) < 1 }) ?? true { t.invalidate(); self.land() }
        } }
        RunLoop.main.add(t, forMode: .common)
    }
    /// The top left corner where the window really is at this moment.
    var onScreen: NSPoint? {
        guard let w = (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(windowNumber)) as? [[String: Any]])?.first?[kCGWindowBounds as String] as? [String: Double], let x = w["X"], let y = w["Y"], let s = NSScreen.screens.first else { return nil }
        return NSPoint(x: x, y: s.frame.maxY - y)
    }
    /// Let go: at once back into the screen where the mouse is, as far as needed, and that is its place from now on.
    private func land() {
        dragging = false
        let s = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? screen ?? NSScreen.screens.first
        guard let v = s?.visibleFrame else { return }
        let n = full, t = NSRect(x: min(max(frame.minX, v.minX), v.maxX - n.width), y: min(max(frame.maxY, v.minY + n.height), v.maxY) - n.height, width: n.width, height: n.height)
        keep(t, s); if t != frame { glide(t) } else { hover() }
    }
    /// Where the mouse was last; `place.over` follows a moment later.
    private var there = false
    private func settle() {
        if place.room, !place.over, !there { place.room = false; if placing == 0 { jump() }; hover() }   // the mouse may have come back meanwhile
        invalidateShadow()
    }
    private func jump() { guard let t = target else { return }; placing += 1; setFrame(t, display: true); contentView?.layoutSubtreeIfNeeded(); placing -= 1 }
    /// In a test, where the mouse is said to be.
    var pretend: Bool?
    init(_ v: (HUD.Place) -> some View) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 200, height: 44), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        isFloatingPanel = true; level = .statusBar; backgroundColor = .clear; isOpaque = false; hasShadow = true; becomesKeyOnlyIfNeeded = true
        isMovableByWindowBackground = false; hidesOnDeactivate = false; collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        spot = UserDefaults.standard.string(forKey: "panelAt").map(NSPointFromString)
        if let p = spot { place.right = UserDefaults.standard.object(forKey: "panelRight") as? Bool ?? (screen(of: p).map { p.x + Self.wide / 2 > $0.frame.midX } ?? true) }
        let h = NSHostingView(rootView: v(place)); h.sizingOptions = []; contentView = h; allowsToolTipsWhenApplicationIsInactive = true
        h.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        place.fit = { [weak self] s in self?.fit(s) }
        // Glass keeps the light or dark look it first had when the Mac changes over during a session, so it is made anew then.
        look = NSApp.observe(\.effectiveAppearance, options: [.initial]) { [place] a, _ in MainActor.assumeIsolated { place.dark = a.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua } }
        let c = NotificationCenter.default
        c.addObserver(self, selector: #selector(moved), name: NSWindow.didMoveNotification, object: self)
        c.addObserver(self, selector: #selector(pin), name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    /// Top left corner of the window at its full width, where the user last dragged it to; remembered across launches.
    /// The thin strip keeps to the side of that place which is nearer to the edge of the screen.
    private var spot: NSPoint?
    private var look: NSKeyValueObservation?
    private var placing = 0, size = NSSize(width: 200, height: 44)
    /// The part of the present width that is for the cross.
    private var lead: CGFloat { place.room ? Self.slot : 0 }
    private var full: NSSize { NSSize(width: size.width + lead, height: size.height) }
    private func screen(of p: NSPoint) -> NSScreen? { NSScreen.screens.first { $0.frame.insetBy(dx: -1, dy: -1).contains(p) } }
    @objc private func moved() {
        guard !dragging, placing == 0, frame.size == full else { return }   // growing text moves the window as well; that is not the user
        keep(frame, screen)
    }
    private func keep(_ f: NSRect, _ s: NSScreen?) {
        let right = s.map { f.midX > $0.frame.midX } ?? true; if place.right != right { place.right = right }
        spot = NSPoint(x: place.right ? f.maxX - Self.wide : f.minX + lead, y: f.maxY)
        UserDefaults.standard.set(NSStringFromPoint(spot!), forKey: "panelAt"); UserDefaults.standard.set(place.right, forKey: "panelRight")
    }
    /// Its place on the screen for the present size, shifted only as far as needed to stay visible.
    private var target: NSRect? {
        let there = spot.flatMap { p in screen(of: p) ?? screen(of: NSPoint(x: p.x + Self.wide, y: p.y)) }
        guard let s = (there ?? NSScreen.screens.first)?.visibleFrame else { return nil }
        let p = there == nil ? NSPoint(x: s.maxX - Self.wide - 16, y: s.maxY - 14) : spot!, n = full, x = place.right ? p.x + Self.wide - n.width : p.x - lead
        return NSRect(x: min(max(x, s.minX), s.maxX - n.width), y: min(max(p.y, s.minY + n.height), s.maxY) - n.height, width: n.width, height: n.height)
    }
    private func fit(_ asked: CGSize) {
        let s = NSSize(width: asked.width.rounded(.up), height: asked.height.rounded(.up))   // a window has whole points; with half ones `moved` would never recognise its own size
        guard s.width > 1, s.height > 1, s != size else { return }
        size = s; let room = there && s.width < Self.wide; if place.room != room { place.room = room }
        if dragging || NSEvent.pressedMouseButtons & 1 == 1 && frame.contains(NSEvent.mouseLocation) {   // not out from under the user's hand
            placing += 1; setFrame(NSRect(x: place.right ? frame.maxX - full.width : frame.minX, y: frame.maxY - s.height, width: full.width, height: s.height), display: true); placing -= 1; hover(); return
        }
        guard let t = target else { return }
        glide(t)
    }
    private func glide(_ t: NSRect) {
        guard isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { pin(); return }
        placing += 1
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.26; c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1); c.allowsImplicitAnimation = true
            animator().setFrame(t, display: true)
        } completionHandler: { [weak self] in MainActor.assumeIsolated { guard let self else { return }; self.placing -= 1; if self.placing == 0 { self.pin(); self.invalidateShadow() } } }
    }
    @objc func pin() { guard !dragging, let t = target else { return }; placing += 1; setFrame(t, display: true); placing -= 1; hover() }
    func show() { pin(); orderFrontRegardless(); hover() }
}
