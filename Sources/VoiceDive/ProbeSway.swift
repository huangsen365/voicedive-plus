import AppKit
import ScreenCaptureKit
import DiveCore

/// Films the small window, and nothing else, while the cross comes and goes, and measures in every frame where things are, for `--probe-sway [folder for pictures]`.
/// The window sits underneath the desktop picture, and nobody has to move the mouse.
@MainActor enum ProbeSway {
    private struct Frame { var at = 0.0, wave = -1, play = -1, edge = -1, far = -1, light = 0.0, rim = 0.0, mark = 0.0, cross = -1 }
    private final class Camera: NSObject, SCStreamOutput, @unchecked Sendable {
        let lock = NSLock(); var frames: [Frame] = [], pictures: [(Double, CGImage)] = [], keep = false
        func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of t: SCStreamOutputType) {
            guard t == .screen, let px = CMSampleBufferGetImageBuffer(b) else { return }
            CVPixelBufferLockBaseAddress(px, .readOnly); defer { CVPixelBufferUnlockBaseAddress(px, .readOnly) }
            let w = CVPixelBufferGetWidth(px), h = CVPixelBufferGetHeight(px), row = CVPixelBufferGetBytesPerRow(px); guard let base = CVPixelBufferGetBaseAddress(px)?.assumingMemoryBound(to: UInt8.self) else { return }
            var f = Frame(at: CMSampleBufferGetPresentationTimeStamp(b).seconds); let mid = h / 2
            // Blue is only in the wave mark at the left and in the button at the right.
            for x in 0..<w { for y in stride(from: mid - 16, to: mid + 16, by: 2) { let p = base + y * row + x * 4; if Int(p[0]) > Int(p[2]) + 70, p[0] > 140 { if f.wave < 0 { f.wave = x }; f.play = x; break } } }
            for x in 0..<w where (base + mid * row + x * 4)[3] > 200 { if f.edge < 0 { f.edge = x }; f.far = x }
            if f.wave > 40 { for x in max(0, f.wave - 62)..<f.wave - 6 where f.cross < 0 { for y in mid - 10..<mid + 10 { let p = base + y * row + x * 4; if p[0] > 90, p[1] > 90, p[2] > 90, p[3] > 200, x > f.edge + 12 { f.cross = x; break } } } }
            if f.wave >= 0 {   // brightness of a strip right above the words, and of the shadow under them
                func mean(_ y: Int, _ c: Int?) -> Double { var n = 0.0; for x in f.wave..<max(f.wave + 1, f.play) { let p = base + y * row + x * 4; n += c.map { Double(p[$0]) } ?? Double(Int(p[0]) + Int(p[1]) + Int(p[2])) / 3 }; return n / Double(max(1, f.play - f.wave)) }
                var n = 0.0; for y in mid - 24..<mid + 24 { for x in f.wave..<min(w, f.wave + 44) { let p = base + y * row + x * 4; n += Double(Int(p[0]) + Int(p[1]) + Int(p[2])) / 3 } }; f.mark = n / (48 * 44)
                f.light = mean(mid - 34, nil); f.rim = mean(min(h - 1, mid + 52), 3)
            }
            var c: CGImage?; if keep { let i = CIImage(cvPixelBuffer: px); c = CIContext().createCGImage(i, from: i.extent) }
            lock.withLock { frames.append(f); if let c { pictures.append((f.at, c)) } }
        }
    }
    static func run(_ dir: String?) async -> Bool {
        final class Count { var n = 0 }
        let left = Count(), agent = Agent(), p = Panel { HUD(agent: agent, place: $0, start: {}, setUp: {}, quit: { left.n += 1 }) }; agent.mouth.enabled = false; var good = true
        p.pretend = false
        p.show(); p.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1); p.ignoresMouseEvents = true; try? await Task.sleep(for: .milliseconds(500))
        agent.used = Usage(tokens: 48_210, cost: 0.0063, seconds: 754, sessions: 1); try? await Task.sleep(for: .milliseconds(700))
        let was = p.frame, top = NSScreen.screens[0].frame.maxY
        guard let all = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false), let w = all.windows.first(where: { $0.windowID == CGWindowID(p.windowNumber) }), let d = all.displays.first(where: { $0.displayID == CGMainDisplayID() }) else { print("FAIL no permission to film"); return false }
        let c = SCStreamConfiguration(), area = CGRect(x: was.minX - 60, y: top - was.maxY - 20, width: was.width + 100, height: was.height + 40)
        c.sourceRect = area; c.width = Int(area.width * 2); c.height = Int(area.height * 2); c.minimumFrameInterval = CMTime(value: 1, timescale: 120); c.showsCursor = false; c.queueDepth = 8; c.pixelFormat = kCVPixelFormatType_32BGRA; c.backgroundColor = .clear
        let cam = Camera(); cam.keep = dir != nil; let s = SCStream(filter: SCContentFilter(display: d, including: [w]), configuration: c, delegate: nil)
        do { try s.addStreamOutput(cam, type: .screen, sampleHandlerQueue: DispatchQueue(label: "camera")); try await s.startCapture() } catch { print("FAIL \(error.localizedDescription)"); return false }
        var starts: [Double] = []
        for (name, on) in [("comes", true), ("goes", false), ("comes again", true), ("goes again", false)] {
            let n = cam.lock.withLock { cam.frames.count }, t0 = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            starts.append(t0); p.pretend = on; p.hover(); try? await Task.sleep(for: .milliseconds(600))
            let f = cam.lock.withLock { Array(cam.frames.dropFirst(max(0, n - 1))) }.filter { $0.wave >= 0 }
            func spread(_ k: (Frame) -> Int) -> Double { Double((f.map(k).max() ?? 0) - (f.map(k).min() ?? 0)) / 2 }
            let seen = f.map(\.cross).filter { $0 >= 0 }, cross = Double((seen.max() ?? 0) - (seen.min() ?? 0)) / 2
            let wave = spread(\.wave), play = spread(\.play), light = (f.map(\.light).max() ?? 0) - (f.map(\.light).min() ?? 0), mark = (f.map(\.mark).max() ?? 0) - (f.map(\.mark).min() ?? 0), ok = f.count > 3 && wave < 1 && play < 1 && light < 1 && mark < 0.3 && cross < 1.5 && !seen.isEmpty; good = good && ok
            print("\(ok ? "ok  " : "FAIL") \(name): \(f.count) frames, wave moved \(wave) pt, button \(play) pt, light changed by \(String(format: "%.1f", light)) of 255, the wave mark itself by \(String(format: "%.2f", mark)), cross seen in \(seen.count) frames and moved \(cross) pt")
            for x in f { print(String(format: "      %4.0f ms  edge %6.1f  wave %6.1f  button %6.1f  right %6.1f  light %5.1f  rim %5.1f  mark %6.2f  cross %6.1f", (x.at - t0) * 1000, Double(x.edge) / 2, Double(x.wave) / 2, Double(x.play) / 2, Double(x.far) / 2, x.light, x.rim, x.mark, Double(x.cross) / 2)) }; fflush(stdout)
        }
        try? await s.stopCapture()
        // Clicks handed to the window itself; the mouse of the person at this Mac stays where it is.
        func click(_ x: CGFloat) async {
            for t in [NSEvent.EventType.leftMouseDown, .leftMouseUp] { if let e = NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: p.frame.height / 2), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: p.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: t == .leftMouseDown ? 1 : 0) { p.sendEvent(e) }; try? await Task.sleep(for: .milliseconds(50)) }
        }
        await click(6); let before = left.n; var arrived: [String] = []
        for wait in [0, 60, 120, 300, 300, 300] { let n = left.n; p.pretend = true; p.hover(); try? await Task.sleep(for: .milliseconds(wait + 30)); await click(21); arrived.append("\(wait + 30) ms \(left.n > n ? "yes" : "no")"); p.pretend = false; p.hover(); try? await Task.sleep(for: .milliseconds(400)) }
        let back = p.frame == was || abs(p.frame.maxX - was.maxX) < 1 && !p.place.room, hits = left.n - before; good = good && before == 0 && hits >= 5 && back
        print("\(before == 0 && hits >= 5 && back ? "ok  " : "FAIL") clicks: \(before) without the cross, \(hits) of 6 on it (\(arrived.joined(separator: ", ")) after the mouse came), the window is back \(back)"); fflush(stdout); p.orderOut(nil)
        if let dir {   // one sheet for each time, the frames from top to bottom
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            for (k, a) in starts.enumerated() {
                let some = cam.pictures.filter { $0.0 > a - 0.02 && $0.0 < a + 0.34 }.prefix(20); guard let f = some.first?.1 else { continue }
                guard let g = CGContext(data: nil, width: f.width, height: f.height * some.count, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { continue }
                for (n, i) in some.enumerated() { g.draw(i.1, in: CGRect(x: 0, y: f.height * (some.count - 1 - n), width: f.width, height: f.height)) }
                if let i = g.makeImage() { try? NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appending(path: "\(k + 1).png")) }
            }
        }
        return good
    }
}
