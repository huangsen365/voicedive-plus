import AppKit
import CoreML
import Vision
import DiveCore

/// Whether this process can read text from pictures. The system prepares its model the first time, which can take half a minute,
/// and has been seen to give up for good right afterwards: every later look then finds nothing. Only another processor or a fresh process helps.
enum Sight {
    enum State: Equatable { case unknown, preparing, ready, broken }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _state = State.unknown, checkedAt = 0.0, _device: String?
    /// Called once when nothing helped.
    nonisolated(unsafe) static var lost: (@Sendable () -> Void)?
    #if DEBUG
    nonisolated(unsafe) static var pretendBroken = false
    #endif
    static var state: State { lock.withLock { _state } }

    /// Gets the model ready ahead of time, so that no session has to wait for it. Until then the screen is read without text from pictures.
    static func prepare(_ done: @escaping @Sendable () -> Void = {}) {
        guard lock.withLock({ if _state == .unknown { _state = .preparing; return true }; return false }) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let c = CACurrentMediaTime(); _ = reads(0); Log.note("text reading prepared in \(Int((CACurrentMediaTime() - c) * 1000)) ms"); settle(patience); done()
        }
    }
    /// A look that found nothing may mean an empty window or a broken reader; a picture with known text tells which.
    static func doubt() {
        guard lock.withLock({ if _state == .ready, CACurrentMediaTime() - checkedAt > 20 { checkedAt = CACurrentMediaTime(); return true }; return false }) else { return }
        guard !(reads(1) || reads(2)) else { return }
        Log.note("text reading stopped working"); lock.withLock { _state = .preparing }
        DispatchQueue.global(qos: .userInitiated).async { settle(patience) }
    }
    /// Seconds to wait before each new attempt. One is enough: where it did not help, 45 seconds and other processors did not help either, only a new process did.
    nonisolated(unsafe) static var patience: [Double] = [5]
    private static func settle(_ waits: [Double]) {
        for w in [0] + waits {
            Thread.sleep(forTimeInterval: w)
            for d in [nil, "cpu", "gpu"] as [String?] {
                lock.withLock { _device = d }
                if (1...3).allSatisfy(reads) { lock.withLock { _state = .ready; checkedAt = CACurrentMediaTime(); failures = 0 }; Log.note("text reading works" + (d.map { " on the \($0)" } ?? "")); return }
            }
        }
        lock.withLock { _state = .broken; _device = nil }; Log.note("text reading is broken in this process"); lost?()
    }
    nonisolated(unsafe) private static var failures = 0
    /// Notes the first of a row of failures; they can come several times a second.
    static func failed(_ e: Error) { let n = lock.withLock { () -> Int in failures += 1; return failures }; if n == 1 || n % 100 == 0 { Log.note("text not read (\(n)): \((e as NSError).domain) \((e as NSError).code)") } }
    static func apply(to r: VNRecognizeTextRequest) {
        guard let want = lock.withLock({ _device }), let all = try? r.supportedComputeStageDevices else { return }
        for (stage, devices) in all { for d in devices { switch d { case .cpu where want == "cpu", .gpu where want == "gpu": r.setComputeDevice(d, for: stage); default: break } } }
    }

    private static func reads(_ n: Int) -> Bool {
        #if DEBUG
        if pretendBroken { return false }
        #endif
        let all = CGRect(x: 0, y: 0, width: 640, height: 200)
        guard let px = sample(n, 1280, 400, lines: 3) else { return true }
        return !Eyes.recognise(px, all.insetBy(dx: CGFloat(n) * 6, dy: CGFloat(n) * 3), all).isEmpty
    }
    /// A page with known text.
    static func sample(_ n: Int, _ w: Int, _ h: Int, lines: Int) -> CVPixelBuffer? {
        var px: CVPixelBuffer?
        CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:], kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &px)
        guard let px else { return nil }
        CVPixelBufferLockBaseAddress(px, []); defer { CVPixelBufferUnlockBaseAddress(px, []) }
        guard let c = CGContext(data: CVPixelBufferGetBaseAddress(px), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(px), space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.setFillColor(.white); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false); defer { NSGraphicsContext.restoreGraphicsState() }
        for i in 0..<lines { NSString(string: "第 \(n) 页 第 \(i) 行 周五的评审改到下午三点 Review \(n * 37 + i)").draw(at: CGPoint(x: 120, y: 60 + i * 90), withAttributes: [.font: NSFont.systemFont(ofSize: 34), .foregroundColor: NSColor.black]) }
        return px
    }
}

/// Takes the first answer and ignores any other.
private final class Once<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock(); private var k: CheckedContinuation<T, Never>?
    init(_ k: CheckedContinuation<T, Never>) { self.k = k }
    func give(_ v: T) { let c = lock.withLock { let c = k; k = nil; return c }; c?.resume(returning: v) }
}
/// The answer, or `fallback` if it takes longer than so many seconds. What is late goes on by itself and is ignored.
func within<T: Sendable>(_ seconds: Double, else fallback: T, _ f: @escaping @Sendable () async -> T) async -> T {
    return await withCheckedContinuation { k in
        let o = Once(k)
        Task.detached { o.give(await f()) }
        Task.detached { try? await Task.sleep(for: .seconds(seconds)); o.give(fallback) }
    }
}
