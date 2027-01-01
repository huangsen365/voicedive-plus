import AppKit
import ScreenCaptureKit
import SwiftUI
import DiveCore

/// Draws every state of the interface with made-up content and saves pictures, for `--gallery <folder>`. Used to check the design and for the README.
/// The windows sit underneath the desktop picture, so nothing shows on the screen and nothing of the screen gets into the pictures.
@MainActor enum Gallery {
    static func run(_ dir: String, only: String?) async {
        let agent = Agent(), out = URL(fileURLWithPath: dir); try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        agent.mouth.enabled = false
        func hud(_ name: String, dark: Bool = false, right: Bool = true, typing: Bool = false, over: Bool = false, _ set: () -> Void) async {
            guard only == nil || name.contains(only!) else { return }
            agent.heard = ""; agent.reply = ""; agent.question = nil; agent.missing = []; agent.muted = false; agent.quiet = false; agent.hints = false; agent.keyless = false; agent.deaf = false; agent.silent = false; agent.used = Usage(); agent.mouth.enabled = false; agent.mode = .listening; set()
            let place = HUD.Place(); place.typing = typing; place.over = over; place.room = over; var size = CGSize(width: Panel.wide, height: 60); place.fit = { size = $0; if over { size.width += Panel.slot } }
            // The first pass finds the size, the second is the picture.
            let v = { HUD(agent: agent, place: place, start: {}, setUp: {}) }
            let probe = NSHostingView(rootView: v()); probe.frame = CGRect(x: 0, y: 0, width: 380, height: 400); let w = under(probe, dark); try? await Task.sleep(for: .milliseconds(250)); w.orderOut(nil)
            await shoot(name, out, dark, v().frame(width: size.width, height: size.height).shadow(color: .black.opacity(0.22), radius: 16, y: 8).padding(36).background { Backdrop(dark: dark) })
        }
        let hint = { agent.hints = true; agent.reply = L("说吧，我在听", "Go ahead, I'm listening") }
        await hud("hud-idle") { agent.mode = .off }
        await hud("hud-used-idle") { agent.mode = .off; agent.used = Usage(tokens: 48_210, cost: 0.0063, seconds: 754, sessions: 1) }
        for d in [false, true] { await hud(d ? "hud-over-dark" : "hud-over", dark: d, over: true) { agent.mode = .off; agent.used = Usage(tokens: 48_210, cost: 0.0063, seconds: 754, sessions: 1) } }
        await hud("hud-used-hints") { hint(); agent.used = Usage(seconds: 7, sessions: 1) }
        for d in [false, true] { await hud(d ? "hud-used-dark" : "hud-used", dark: d) { agent.heard = L("他刚才说了什么？", "What did Emma just say?"); agent.reply = L("张伟说周五的评审改到下午三点，还问你材料准备好了没有。", "Emma moved Friday's review to 3 pm and asks if your slides are ready."); agent.used = Usage(tokens: 48_210, cost: 0.0063, seconds: 754, sessions: 1) } }
        await hud("hud-start") { agent.mode = .starting; agent.reply = L("正在准备…", "Getting ready…") }
        await hud("hud-hints", hint); await hud("hud-hints-dark", dark: true, hint)
        await hud("hud-think") { agent.heard = L("把这封邮件的重点整理进备忘录", "Put the key points of this email in Notes"); agent.reply = "…"; agent.mode = .thinking }
        await hud("hud-act") { agent.heard = L("打开张伟的聊天", "Open my chat with Emma"); agent.reply = L("点会话 张伟", "Click chat Emma"); agent.mode = .acting }
        await hud("hud-relay") { agent.heard = L("让 Claude 把测试跑一遍，有错就修好", "Tell Claude to run the tests and fix what fails"); agent.reply = L("跟 Claude 说了", "Told Claude") }
        await hud("hud-answer") { agent.heard = L("他刚才说了什么？", "What did Emma just say?"); agent.reply = L("张伟说周五的评审改到下午三点，还问你材料准备好了没有。", "Emma moved Friday's review to 3 pm and asks if your slides are ready.") }
        await hud("hud-answer-dark", dark: true) { agent.heard = L("他刚才说了什么？", "What did Emma just say?"); agent.reply = L("张伟说周五的评审改到下午三点，还问你材料准备好了没有。", "Emma moved Friday's review to 3 pm and asks if your slides are ready.") }
        await hud("hud-ask") { agent.heard = L("回复他说材料下午给，发出去", "Reply that they come this afternoon, and send it"); agent.question = L("点按钮 发送", "Click button Send"); agent.mode = .asking }
        await hud("hud-quiet") { agent.quiet = true; agent.heard = L("他刚才说了什么？", "What did Emma just say?"); agent.reply = L("张伟说周五的评审改到下午三点，还问你材料准备好了没有。", "Emma moved Friday's review to 3 pm and asks if your slides are ready.") }
        await hud("hud-muted") { agent.muted = true; agent.reply = L("已静音，点麦克风图标恢复", "Muted. Click the microphone to go on") }
        await hud("hud-silent") { agent.silent = true; agent.heard = L("打开微信", "Open WhatsApp"); agent.reply = L("微信打开了", "WhatsApp is open") }
        await hud("hud-silent-idle") { agent.silent = true; agent.mode = .off }
        await hud("hud-missing", typing: true) { agent.missing = [.screen, .control]; agent.reply = L("说吧，我在听", "Go ahead, I'm listening") }
        let setup = Setup(agent.brain), icons = WelcomeWindow.icons(agent), was = UserDefaults.standard.integer(forKey: "setupPage")
        for (i, p) in Setup.Page.allCases.enumerated() where only == nil || "welcome-\(i)".contains(only!) {
            setup.page = p; setup.missing = p == .permissions ? [.screen, .control] : []; setup.asked = [.screen]
            await shoot("welcome-\(i)", out, WelcomeWindow(Welcome(setup: setup, link: setup.link, agents: icons, example: { agent.example }, done: {})))
        }
        if only == nil || "welcome-2".contains(only!) {
            let now = Provider.current; defer { Provider.current = now }
            for p in Provider.allCases {
                let b = Brain(); b.use(p); let empty = Setup(b); empty.page = .model; await shoot("welcome-2-\(p.rawValue)", out, WelcomeWindow(Welcome(setup: empty, link: empty.link, agents: icons, example: { "" }, done: {})))
                b.key = "x"; let full = Setup(b); full.page = .model; await shoot("welcome-2-\(p.rawValue)-connected", out, WelcomeWindow(Welcome(setup: full, link: full.link, agents: icons, example: { "" }, done: {})))
            }
        }
        UserDefaults.standard.set(was, forKey: "setupPage")
        guard only == nil || "poster".contains(only!) else { return }
        let lines: [(String, String, Agent.Mode)] = [(L("往下滑到评论区", "Scroll down to the comments"), L("往下滚动", "Scroll down"), .acting), (L("让 Claude 把测试跑一遍，有错就修好", "Tell Claude to run the tests and fix what fails"), L("跟 Claude 说了", "Told Claude"), .listening), (L("他刚才说了什么？", "What did Emma just say?"), L("张伟说周五的评审改到下午三点，还问你材料准备好了没有。", "Emma moved Friday's review to 3 pm and asks if your slides are ready."), .listening)]
        let agents = lines.map { l in let a = Agent(); a.mouth.enabled = false; a.heard = l.0; a.reply = l.1; a.mode = l.2; return a }
        await shoot("poster", out, false, Poster(agents: agents))
    }
    /// Something with light, dark and detail in it, to see what the glass does.
    private struct Backdrop: View {
        let dark: Bool
        var body: some View {
            LinearGradient(colors: dark ? [Color(white: 0.16), Color(red: 0.05, green: 0.1, blue: 0.2)] : [Color(red: 0.86, green: 0.93, blue: 0.98), Color(red: 0.62, green: 0.8, blue: 0.93)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
    /// The picture at the top of the README.
    private struct Poster: View {
        let agents: [Agent]
        var body: some View {
            HStack(spacing: 64) {
                VStack(alignment: .leading, spacing: 18) {
                    Wave(motion: .still, white: true).frame(width: 96, height: 96).shadow(color: .black.opacity(0.2), radius: 14, y: 8).padding(.leading, -8).padding(.bottom, 14)
                    Text("VoiceDive").font(.system(size: 60, weight: .bold))
                    Text(L("说句话，Mac 就动起来", "Say it. Your Mac does it.")).font(.system(size: 26, weight: .medium))
                    HStack(spacing: 8) { Key(name: "Q"); Key(name: L("空格", "Space")); Text(L("按一次，之后不用再碰键盘", "Press once, then just talk")).font(.system(size: 15)).opacity(0.8) }.padding(.top, 6)
                }.foregroundStyle(.white).environment(\.colorScheme, .dark)
                VStack(alignment: .leading, spacing: 26) { ForEach(agents.indices, id: \.self) { i in Row(agent: agents[i]) } }
            }.frame(width: 1160, height: 600).background { Ocean() }
        }
        private struct Row: View {
            let agent: Agent; @State private var h: CGFloat = 80; @StateObject private var place = HUD.Place()
            var body: some View { let _ = place.fit = { h = $0.height }; HUD(agent: agent, place: place, start: {}, setUp: {}).frame(width: Panel.wide, height: h).shadow(color: .black.opacity(0.28), radius: 22, y: 12).scaleEffect(1.18).frame(width: Panel.wide * 1.18, height: h * 1.18) }
        }
    }
    private static func under(_ v: NSView, _ dark: Bool) -> NSWindow {
        let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false; w.appearance = NSAppearance(named: dark ? .darkAqua : .aqua); w.contentView = v; sink(w); return w
    }
    static func sink(_ w: NSWindow) {
        w.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1); w.ignoresMouseEvents = true; w.setFrameOrigin(NSScreen.screens[0].frame.origin); w.orderFrontRegardless()
    }
    private static func shoot(_ name: String, _ dir: URL, _ dark: Bool, _ v: some View) async {
        let h = NSHostingView(rootView: v); h.frame = CGRect(origin: .zero, size: h.fittingSize)
        await shoot(name, dir, under(h, dark))
    }
    /// A picture of a window that is on the screen, without anything around it. A menu comes out empty that way, so that one is cut out of the screen.
    static func keep(_ w: NSWindow, as name: String, fromScreen: Bool = false) async {
        let dir = FileManager.default.temporaryDirectory
        guard fromScreen else { await picture(name, dir, w); return }
        guard let d = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true).displays.first(where: { $0.displayID == CGMainDisplayID() }) else { return }
        let c = SCStreamConfiguration(), f = w.frame, top = NSScreen.screens[0].frame.maxY
        c.sourceRect = CGRect(x: f.minX, y: top - f.maxY, width: f.width, height: f.height); c.width = Int(f.width * 2); c.height = Int(f.height * 2); c.showsCursor = false
        guard let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: d, excludingWindows: []), configuration: c) else { return }
        try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: dir.appending(path: "\(name).png"))
    }
    private static func shoot(_ name: String, _ dir: URL, _ w: NSWindow) async {
        sink(w); defer { w.orderOut(nil) }
        try? await Task.sleep(for: .milliseconds(1100)); await picture(name, dir, w)
    }
    private static func picture(_ name: String, _ dir: URL, _ w: NSWindow) async {
        guard let s = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false).windows.first(where: { $0.windowID == CGWindowID(w.windowNumber) }) else {
            // Without the screen recording permission, as over ssh, the window draws itself. Glass and shadows are missing then.
            guard let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { print("\(name): window not found"); return }
            v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "\(name).png")); print("\(name)  drawn by itself"); return
        }
        let c = SCStreamConfiguration(); c.width = Int(w.frame.width * 2); c.height = Int(w.frame.height * 2); c.showsCursor = false; c.ignoreShadowsSingleWindow = true; c.captureResolution = .best
        guard let i = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(desktopIndependentWindow: s), configuration: c), let d = NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:]) else { print("\(name): no picture"); return }
        try? d.write(to: dir.appending(path: "\(name).png")); print("\(name)  \(Int(w.frame.width))×\(Int(w.frame.height))")
    }
}
