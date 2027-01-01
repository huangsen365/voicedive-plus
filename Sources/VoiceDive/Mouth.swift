import AVFoundation
import DiveCore

/// Spoken replies with the system voice; warmed up at launch so the first sound is immediate.
final class Mouth: NSObject, AVSpeechSynthesizerDelegate {
    private let synth = AVSpeechSynthesizer()
    private let zh: AVSpeechSynthesisVoice?, en: AVSpeechSynthesisVoice?
    private(set) var recent = ""
    private var quietSince = Date.distantPast, asked: [ObjectIdentifier: Date] = [:]
    var enabled = true
    var onSay: ((String) -> Void)?
    var isSpeaking: Bool { synth.isSpeaking }

    override init() {
        func best(_ l: String) -> AVSpeechSynthesisVoice? {
            AVSpeechSynthesisVoice.speechVoices().filter { $0.language == l }.max { $0.quality.rawValue < $1.quality.rawValue } ?? AVSpeechSynthesisVoice(language: l)
        }
        zh = best("zh-CN"); en = best(Lang.en.speech()) ?? best("en-US")
        super.init()
        synth.delegate = self
        let u = AVSpeechUtterance(string: L("好", "OK")); u.volume = 0; u.voice = L("zh", "en") == "zh" ? zh : en; synth.speak(u)
    }
    func say(_ s: String, interrupt: Bool = false) {
        guard !s.isEmpty else { return }
        onSay?(s)
        guard enabled else { return }
        if interrupt { stop() }
        recent = String((synth.isSpeaking ? recent : "") .suffix(200)) + " " + s
        let u = AVSpeechUtterance(string: s)
        u.voice = Self.chinese(s) ? zh : en
        u.rate = 0.55
        asked[ObjectIdentifier(u)] = Date()
        synth.speak(u)
    }
    /// A sentence spoken into memory instead of aloud, to test the recogniser with.
    static func recording(_ s: String) async -> (samples: [Float], rate: Double) {
        /// Collects the pieces. The end comes as a message to the delegate; older systems send an empty piece.
        final class Tape: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
            let lock = NSLock(), synth = AVSpeechSynthesizer(); var samples: [Float] = [], rate = 0.0, done: CheckedContinuation<Void, Never>?
            func add(_ p: AVAudioPCMBuffer) {
                let n = Int(p.frameLength); if n == 0 { finish(); return }
                lock.withLock {
                    rate = p.format.sampleRate
                    if let f = p.floatChannelData { samples += UnsafeBufferPointer(start: f[0], count: n) } else if let i = p.int16ChannelData { samples += UnsafeBufferPointer(start: i[0], count: n).map { Float($0) / 32768 } }
                }
            }
            func finish() { let k = lock.withLock { let k = done; done = nil; return k }; k?.resume() }
            func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finish() }
            func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) { finish() }
        }
        let t = Tape(), voice = AVSpeechSynthesisVoice(language: L("zh-CN", "en-US"))
        return await within(6, else: ([], 0)) {
            await withCheckedContinuation { k in
                t.done = k; t.synth.delegate = t; let u = AVSpeechUtterance(string: s); u.voice = voice
                t.synth.write(u) { b in if let p = b as? AVAudioPCMBuffer { t.add(p) } }
            }
            let r = t.lock.withLock { (t.samples, t.rate) }; t.synth.delegate = nil; return r
        }
    }
    func stop() { synth.stopSpeaking(at: .immediate); quietSince = Date(); asked = [:]; ended() }
    /// What was said lately, and from when to when.
    private var said: [(text: String, from: Double, to: Double)] = []
    func began(_ s: String) { let now = CACurrentMediaTime(); ended(); said = said.filter { now - $0.to < 30 } + [(s, now, .infinity)] }
    func ended() { let now = CACurrentMediaTime(); for i in said.indices where said[i].to == .infinity { said[i].to = now } }
    /// Everything that was being said between these two moments, with a little time for the sound to fade in the room.
    func spoken(from a: Double, to b: Double) -> String? { let s = said.filter { $0.from - 0.2 < b && $0.to + 0.8 > a }.map(\.text); return s.isEmpty ? nil : s.joined(separator: " ") }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didStart u: AVSpeechUtterance) { began(u.speechString); if let t = asked.removeValue(forKey: ObjectIdentifier(u)) { Log.note("speaking \(u.speechString.count) characters, \(Int(Date().timeIntervalSince(t) * 1000)) ms after asked to") } }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { quietSince = Date(); ended() }

    /// True when the microphone most likely picked up our own voice.
    func isEcho(_ heard: String) -> Bool {
        guard synth.isSpeaking || Date().timeIntervalSince(quietSince) < 1.2, !recent.isEmpty else { return false }
        return Echo.matches(heard, said: recent)
    }
    /// The Chinese voice reads English names as well; the English one skips Chinese, so it is only for sentences that are mostly English.
    private static func chinese(_ s: String) -> Bool {
        let han = s.unicodeScalars.lazy.filter { $0.value > 0x2E80 }.count
        return Lang.current == .zh ? han > 0 : han * 2 > s.count
    }
}
