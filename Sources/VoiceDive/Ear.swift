import AVFoundation
import Speech
import DiveCore

/// Open microphone plus on-device streaming recognition. Audio never leaves this Mac.
final class Ear: @unchecked Sendable {
    /// `loud` is the loudest moment under these words, `latest` that of the last 0.8 s; `from` and `to` say when the words were spoken.
    struct Heard: Sendable { var text = ""; var changedAt = 0.0; var voiceAt = 0.0; var settled = false; var loud: Float = 0; var latest: Float = 0; var from = 0.0; var to = 0.0 }
    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var transcriber: SpeechTranscriber?
    private var feed: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private let lock = NSLock()
    private var finals = "", volatile = "", volatileEnd = 0.0, changedAt = 0.0, voiceAt = 0.0, floor: Float = 0.002, peak: Float = 0
    private var samples = 0.0, rate = 16000.0, cutoff = 0.0, flushedFor = 0.0
    /// The loudest moment of every 50 ms, from number `trackFrom` on, and the part of the sound that the present words come from, in seconds of it.
    private var track: [Float] = [], trackFrom = 0, words: (from: Double, to: Double)?, pushedAt = 0.0
    private func loudest(_ a: Double, _ b: Double) -> Float {
        let i = max(0, Int(a * 20) - trackFrom), j = min(track.count - 1, Int(b * 20) - trackFrom); return i <= j ? track[i...j].max() ?? 0 : 0
    }
    private(set) var running = false
    private var unheardFor = 0.0, devices: NSObjectProtocol?
    /// Seconds of clear sound since the last word was recognised. Much of it means that the recogniser has gone deaf, or that the sound is no speech.
    var unheard: Double { lock.withLock { unheardFor } }
    #if DEBUG
    nonisolated(unsafe) static var pretendDeaf = false
    #endif
    private static let pause = ProcessInfo.processInfo.environment["VOICEDIVE_PAUSE"].flatMap(Double.init) ?? 0.18
    var muted = false
    private(set) var echoCancelling = false
    /// The user's own words, which the recogniser should expect.
    var expected: [String] = [] { didSet { if expected != oldValue, let a = analyzer { Task { await self.hint(a) } } } }
    private func hint(_ a: SpeechAnalyzer) async {
        let c = AnalysisContext(); c.contextualStrings[.general] = (Lang.current == .zh ? ["往下翻", "往上翻", "退下", "访达", "备忘录", "系统设置", "飞书", "微信", "抢红包", "让 Claude", "豆包"] : ["scroll down", "scroll up", "Ask Claude", "Tell Claude", "Tell Codex", "Claude Code", "Tell Grok Bot", "Grok Bot", "Ask Gemini", "Tell Gemini", "Write an email", "Write a reply", "Write a"]) + ["Codex", "ChatGPT", "Cursor", "Gemini", "Grok", "Kimi", "DeepSeek"] + expected
        try? await a.setContext(c)
    }

    var heard: Heard { lock.withLock {
        let now = samples / rate, w = words ?? (now, now)
        return Heard(text: Punctuation.tidy(String((finals + volatile).drop { $0.isPunctuation || $0.isWhitespace })), changedAt: changedAt, voiceAt: voiceAt, settled: volatile.isEmpty && !finals.isEmpty,
                     loud: loudest(max(cutoff, w.from - 0.15), w.to + 0.15), latest: loudest(now - 0.8, now), from: pushedAt - now + w.from, to: pushedAt - now + w.to)
    } }

    enum Failure: LocalizedError {
        case mic, language, format
        var errorDescription: String? { switch self { case .mic: L("没有麦克风权限", "no microphone permission"); case .language: L("这台 Mac 不支持中文本机识别", "this Mac cannot recognise English by itself"); case .format: L("音频格式不可用", "unusable audio format") } }
    }

    /// Downloads the speech model ahead of time.
    static func fetch() async {
        guard let loc = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: Lang.current.speech())) else { return }
        let t = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        do { if let r = try await AssetInventory.assetInstallationRequest(supporting: [t]) { Log.note("speech model: downloading"); try await r.downloadAndInstall(); Log.note("speech model: ready") } } catch { Log.note("speech model failed \(error.localizedDescription)") }
    }

    func prepare(status: @escaping @Sendable (String) -> Void) async throws -> AVAudioFormat {
        guard let loc = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: Lang.current.speech())) else { throw Failure.language }
        let t = SpeechTranscriber(locale: loc, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        if let r = try await AssetInventory.assetInstallationRequest(supporting: [t]) {
            let late = Task { try await Task.sleep(for: .seconds(1.5)); status(L("正在下载中文识别模型…", "Downloading the English speech model…")) }   // usually it is there already and this takes no time
            defer { late.cancel() }
            try await r.downloadAndInstall()
        }
        guard let f = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t]) else { throw Failure.format }
        let a = SpeechAnalyzer(modules: [t], options: .init(priority: .userInitiated, modelRetention: .processLifetime))
        await hint(a)
        try await a.prepareToAnalyze(in: f)
        transcriber = t; analyzer = a; rate = f.sampleRate
        let (s, k) = AsyncStream<AnalyzerInput>.makeStream()
        lock.withLock { finals = ""; volatile = ""; volatileEnd = 0; samples = 0; cutoff = 0; unheardFor = 0; track = []; trackFrom = 0; words = nil }   // the recogniser counts time from its first sound
        feed = k
        results = Task { [weak self] in
            do { for try await r in t.results { self?.take(String(r.text.characters), final: r.isFinal, start: r.range.start.seconds, end: r.range.end.seconds) } }
            catch { Log.note("recogniser stopped: \(error.localizedDescription)") }
        }
        try await a.start(inputSequence: s)
        return f
    }

    private func take(_ s: String, final: Bool, start: Double, end: Double) {
        #if DEBUG
        if Self.pretendDeaf { return }
        #endif
        lock.withLock {
            if s.contains(where: { $0.isLetter || $0.isNumber }) { unheardFor = 0 }
            guard end > cutoff + 0.02 else { return }   // belongs to an utterance already handled
            let before = finals + volatile
            // At a forced end the recogniser sometimes answers "..." for words it had already reported: then those words stand.
            var s = final && !s.contains(where: { $0.isLetter || $0.isNumber }) && end >= volatileEnd - 0.1 && volatile.contains(where: \.isLetter) ? volatile : s
            if let a = finals.last, let b = s.first, a.isASCII, b.isASCII, !a.isWhitespace, b.isLetter || b.isNumber { s = " " + s }
            if final { finals += s; volatile = "" } else { volatile = s; volatileEnd = end }
            if !(finals + volatile).contains(where: { $0.isLetter || $0.isNumber }) { words = nil } else if start.isFinite, end.isFinite { words = (min(words?.from ?? start, start), max(words?.to ?? end, end)) }
            if finals + volatile != before { changedAt = CACurrentMediaTime() }
        }
    }
    private var _loud: Float = 0
    /// How loud it is right now, from 0 to 1, for the moving bars.
    var loud: Float { lock.withLock { running && !muted ? _loud : 0 } }
    /// Loudest input since the last utterance and the noise floor, for the log.
    var level: (peak: Float, floor: Float) { lock.withLock { (peak, floor) } }
    /// Forget the current utterance; later results for the same audio are ignored.
    func consume() {
        lock.withLock { finals = ""; volatile = ""; words = nil; cutoff = samples / rate; changedAt = CACurrentMediaTime(); peak = 0 }
        let a = analyzer; Task { try? await a?.finalize(through: nil) }
    }

    func start(status: @escaping @Sendable (String) -> Void) async throws {
        guard !running else { return }
        #if DEBUG || FILM
        if Film.folder != nil { let f = try await prepare(status: status); running = true; Film.play(into: self, f) { [weak self] in self?.running == true }; return }
        #endif
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Failure.mic }
        let f = try await prepare(status: status)
        try Task.checkCancellation()   // closed meanwhile: do not switch the microphone on at all
        try open(f); running = true
        // Plugging in headphones or changing the microphone stops the engine without a word.
        devices = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in self?.reopen(f, tries: 4) }
        Log.note("mic on, echo cancelling \(echoCancelling)")
    }
    private func reopen(_ f: AVAudioFormat, tries: Int) {
        guard running, !engine.isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        do { try open(f); Log.note("audio device changed, mic on again") } catch {
            Log.note("audio device changed, mic not available: \((error as NSError).code)")
            if tries > 1 { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.reopen(f, tries: tries - 1) } }
        }
    }
    private func open(_ f: AVAudioFormat) throws {
        let input = engine.inputNode
        do {
            try input.setVoiceProcessingEnabled(true); echoCancelling = true
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        } catch { Log.note("voice processing unavailable") }
        let native = input.outputFormat(forBus: 0)
        guard native.sampleRate > 0, let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: native.sampleRate, channels: 1, interleaved: false), let conv = AVAudioConverter(from: mono, to: f) else { throw Failure.format }
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(native.sampleRate * 0.02), format: native) { [weak self] b, _ in
            guard let self, !self.muted, let src = b.floatChannelData, let m = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: b.frameLength) else { return }
            m.frameLength = b.frameLength; memcpy(m.floatChannelData![0], src[0], Int(b.frameLength) * 4)
            self.push(m, conv, f)
        }
        engine.prepare()
        do { try engine.start() } catch { input.removeTap(onBus: 0); throw error }
    }

    func push(_ m: AVAudioPCMBuffer, _ conv: AVAudioConverter, _ f: AVAudioFormat) {
        let n = Int(m.frameLength), p = m.floatChannelData![0]; var e: Float = 0
        for i in 0..<n { e += p[i] * p[i] }
        let rms = sqrt(e / Float(max(1, n)))
        guard let out = AVAudioPCMBuffer(pcmFormat: f, frameCapacity: AVAudioFrameCount(Double(n) * f.sampleRate / m.format.sampleRate) + 32) else { return }
        var given = false
        conv.convert(to: out, error: nil) { _, st in if given { st.pointee = .noDataNow; return nil }; given = true; st.pointee = .haveData; return m }
        // The recogniser reports about once a second; asking it to finalise at a pause gets the words out sooner.
        let flush = lock.withLock { () -> Bool in
            floor = rms < floor ? floor * 0.9 + rms * 0.1 : floor * 0.9998 + rms * 0.0002   // slow, so long speech does not raise its own bar
            let now = CACurrentMediaTime()
            peak = max(peak, rms)
            let now01 = min(1, max(0, (20 * log10(max(rms, 1e-6)) + 52) / 34))   // quiet room to clear speech
            _loud += (now01 - _loud) * (now01 > _loud ? 0.6 : 0.18)
            if rms > max(0.01, floor * 6) { unheardFor = (now - voiceAt > 3 ? 0 : unheardFor) + Double(n) / m.format.sampleRate }   // a click now and then does not add up
            if rms > max(0.0025, floor * 3) { voiceAt = now }
            let i = Int(samples / rate * 20) - trackFrom
            while track.count <= i { track.append(0) }
            if i >= 0 { track[i] = max(track[i], rms) }
            if track.count > 2400 { track.removeFirst(1200); trackFrom += 1200 }   // a minute is more than any sentence takes
            samples += Double(out.frameLength); pushedAt = now
            // Words can arrive from speech too quiet for the level check; then their arrival marks the voice.
            let last = !volatile.isEmpty && changedAt > voiceAt + 1 ? changedAt : voiceAt
            guard last > flushedFor, now - last > Self.pause else { return false }
            flushedFor = last; return true
        }
        if out.frameLength > 0 { feed?.yield(AnalyzerInput(buffer: out)) }
        if flush { let a = analyzer; Task { try? await a?.finalize(through: nil) } }
    }

    func stop() {
        guard running || analyzer != nil else { return }
        if let d = devices { NotificationCenter.default.removeObserver(d); devices = nil }
        let was = running
        if running { engine.inputNode.removeTap(onBus: 0); engine.stop(); running = false }   // the tap goes even if the engine stopped by itself: a second one on top of it would end the app
        drop()
        lock.withLock { finals = ""; volatile = ""; volatileEnd = 0; samples = 0; cutoff = 0; unheardFor = 0; track = []; trackFrom = 0; words = nil }
        if was { Log.note("mic off") }
    }
    private func drop() {
        feed?.finish(); feed = nil; results?.cancel(); results = nil
        let a = analyzer; analyzer = nil; transcriber = nil
        Task { await a?.cancelAndFinishNow() }
    }

    /// A new recogniser for a microphone that stays on.
    func renew() async {
        guard analyzer != nil else { return }
        drop()
        do { _ = try await prepare { _ in } } catch { Log.note("recogniser not renewed: \(error.localizedDescription)") }
    }
    /// Whether this process can still turn speech into words: a sentence spoken into memory goes to a recogniser of its own.
    static func works() async -> Bool {
        let said = await Mouth.recording(L("往下滑一点，打开备忘录", "Scroll down and open Notes"))
        guard said.samples.count > 1000 else { Log.note("self-test: no voice to test with"); return true }
        return await within(10, else: false) { await hears(said.samples, said.rate) }
    }
    private static func hears(_ s: [Float], _ rate: Double) async -> Bool {
        let ear = Ear(); defer { ear.stop() }
        guard let f = try? await ear.prepare(status: { _ in }), await ear.play(s, rate, into: f) else { return false }
        for i in 0..<120 {
            if !ear.heard.text.isEmpty { return true }
            if i % 20 == 0 { try? await ear.analyzer?.finalize(through: nil) }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }
    /// Gives sound to the recogniser as if it came from the microphone; `live` keeps to real time.
    func play(_ s: [Float], _ rate: Double, into f: AVAudioFormat, live: Bool = false) async -> Bool {
        guard rate > 0, let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false), let conv = AVAudioConverter(from: mono, to: f) else { return false }
        let step = Int(rate * 0.02), all = s + [Float](repeating: 0, count: Int(rate * 0.8)), t0 = CACurrentMediaTime()
        for (n, at) in stride(from: 0, to: all.count - step, by: step).enumerated() {
            guard let b = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(step)) else { return false }
            b.frameLength = AVAudioFrameCount(step); for i in 0..<step { b.floatChannelData![0][i] = all[at + i] }
            push(b, conv, f)
            if live { try? await Task.sleep(for: .seconds(max(0, t0 + Double(n + 1) * 0.02 - CACurrentMediaTime()))) }
        }
        return true
    }

    /// Plays a recording through the recogniser in real time and reports when each text arrived. Used by `--probe-asr`.
    static func probe(_ path: String, expecting: [String] = []) async throws {
        let ear = Ear(); ear.expected = expecting; let f = try await ear.prepare { print($0) }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: path)), mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: file.fileFormat.sampleRate, channels: 1, interleaved: false)!
        guard let conv = AVAudioConverter(from: mono, to: f) else { throw Failure.format }
        let step = AVAudioFrameCount(mono.sampleRate * 0.02), t0 = CACurrentMediaTime(); var seen = "", n = 0, voiceEnd = 0.0
        let ends = Endpointer(); var over: [Double?: Double] = [:]   // when the sentence would be taken as finished, by the model's opinion
        let total = Int(Double(file.length) / Double(step)) + 100
        while n < total {
            let b = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: step)!
            if file.framePosition < file.length { try file.read(into: b, frameCount: step) } else { b.frameLength = step }
            ear.push(b, conv, f); n += 1
            let h = ear.heard
            if h.voiceAt > 0 { voiceEnd = h.voiceAt - t0 }
            for f in [nil, 0.95] as [Double?] where over[f] == nil && !h.text.isEmpty {
                let now = CACurrentMediaTime(), quiet = now - h.voiceAt
                if ends.judge(h.text, stable: now - h.changedAt + (h.settled && quiet > 0.15 ? 0.12 : 0), silence: quiet, finished: f) == .commit { over[f] = now - t0; print(String(format: "%.2fs  taken as finished (model says %@): %@", now - t0, f == nil ? "nothing" : "finished", h.text)) }
            }
            if h.text != seen { seen = h.text; print(String(format: "%.2fs  %@", CACurrentMediaTime() - t0, seen)) }
            try await Task.sleep(for: .seconds(max(0, t0 + Double(n) * 0.02 - CACurrentMediaTime())))
        }
        print(String(format: "voice ended %.2fs, last text %.2fs, lag %.0f ms", voiceEnd, ear.heard.changedAt - t0, (ear.heard.changedAt - t0 - voiceEnd) * 1000)); ear.stop()
    }
}
