// Sulehri — a friendly AI tutor that lives next to your cursor.
// Hold the talk keys (default fn + Control), ask out loud, let go.
// Sulehri looks at your screen, explains slowly in simple English,
// draws on your screen live, and builds a diagram on the board.
// Runs through the `claude` command (Claude Code) or an OpenCode session — pick in the ✨ menu.
// Voice: ElevenLabs (key ELEVEN_LABS in ~/Sulehri/.env), with Kokoro on your Mac as backup.

import Cocoa
import AVFoundation
import Speech
import WebKit

// MARK: - Settings

let defaults = UserDefaults.standard
func setting<T>(_ key: String, _ fallback: T) -> T { defaults.object(forKey: key) as? T ?? fallback }
var backendChoice: String { get { setting("backend", "claude") } set { defaults.set(newValue, forKey: "backend") } }
var modelChoice: String { get { setting("model", "sonnet") } set { defaults.set(newValue, forKey: "model") } }
var openCodeModel: String { get { setting("ocModel", "opencode/big-pickle") } set { defaults.set(newValue, forKey: "ocModel") } }
var voiceChoice: String { get { setting("voice", "af_heart") } set { defaults.set(newValue, forKey: "voice") } }
/// Until you pick one, use the ElevenLabs voice closest to your old Kokoro choice.
let elDefaults = ["af_heart": "EXAVITQu4vr4xnSDxMaL", "af_bella": "hpp4J3VqNfWAUOO0d1Us", "af_nicole": "XrExE9yKIg1WjnnlVkGX",
                  "bf_emma": "Xb7hH8MSUJpSbSDYk0k2", "am_michael": "iP95p4xoKVk53GoZ742B", "am_fenrir": "nPczCjzI2devNBz1zQrb",
                  "am_puck": "TX3LPaxmHKxFdv7VOQHJ", "bm_george": "JBFqnCBsd6RMkjVDRZzb"]
var elVoice: String { get { setting("elVoice", elDefaults[voiceChoice] ?? "EXAVITQu4vr4xnSDxMaL") } set { defaults.set(newValue, forKey: "elVoice") } }
/// The ElevenLabs voices that come with the account.
let elevenVoices: [(String, [(String, String)])] = [
    ("Female", [("Sarah — warm, reassuring", "EXAVITQu4vr4xnSDxMaL"), ("Jessica — playful, warm", "cgSgspJ2msm6clMCkdW9"),
                ("Bella — bright", "hpp4J3VqNfWAUOO0d1Us"), ("Matilda — professional", "XrExE9yKIg1WjnnlVkGX"),
                ("Laura — lively", "FGY2WhTYpPnrIDTdsKH5"), ("Alice — British teacher", "Xb7hH8MSUJpSbSDYk0k2"),
                ("Lily — British, soft", "pFZP5JQG7iQjIQuC4Bku")]),
    ("Male", [("Chris — friendly", "iP95p4xoKVk53GoZ742B"), ("Will — relaxed", "bIHbv24MWmeRgasZH58o"),
              ("Eric — smooth", "cjVigY5qzO86Huf0OWal"), ("Brian — deep, calm", "nPczCjzI2devNBz1zQrb"),
              ("Roger — laid-back", "CwhRBWXzGAHq8TQ4Fs17"), ("Liam — energetic", "TX3LPaxmHKxFdv7VOQHJ"),
              ("Bill — wise", "pqHfZKP75CvOlQylNhV4"), ("Adam — firm", "pNInz6obpgDQGcFmaJgB"),
              ("Callum — husky", "N2lVS1w4EtoT3dr4eOWO"), ("Harry — bold", "SOYHLrjzK2X1ezoPC6cr"),
              ("George — British storyteller", "JBFqnCBsd6RMkjVDRZzb"), ("Daniel — British broadcaster", "onwK4e9ZLuTAKqWW03F9"),
              ("Charlie — Australian", "IKne3meq5aSn9XLyUdCD")]),
    ("Neutral", [("River — relaxed, clear", "SAz9YHcvj6GT2YYXdXww")]),
]
var speedChoice: Double { get { setting("speed", 0.85) } set { defaults.set(newValue, forKey: "speed") } }
var autoBoard: Bool { get { setting("autoBoard", true) } set { defaults.set(newValue, forKey: "autoBoard") } }

/// The keys you hold to talk. Only these modifier keys count; any other key pressed during the hold cancels it.
let talkModifierMask: CGEventFlags = [.maskSecondaryFn, .maskControl, .maskAlternate, .maskCommand, .maskShift]
var talkKeys: CGEventFlags {
    get { CGEventFlags(rawValue: UInt64(setting("talkKeys", Int(CGEventFlags([.maskSecondaryFn, .maskControl]).rawValue)))) }
    set { defaults.set(Int(newValue.intersection(talkModifierMask).rawValue), forKey: "talkKeys") }
}
func keysLabel(_ f: CGEventFlags) -> String {
    var parts: [String] = []
    if f.contains(.maskSecondaryFn) { parts.append("fn") }
    if f.contains(.maskControl) { parts.append("⌃ Control") }
    if f.contains(.maskAlternate) { parts.append("⌥ Option") }
    if f.contains(.maskShift) { parts.append("⇧ Shift") }
    if f.contains(.maskCommand) { parts.append("⌘ Command") }
    return parts.joined(separator: " + ")
}
var talkLabel: String { keysLabel(talkKeys) }
/// "wallpaper" = colors come from the desktop wallpaper. "topic" = a color theme per subject.
var colorMode: String { get { setting("colorMode", "wallpaper") } set { defaults.set(newValue, forKey: "colorMode") } }
var deepThink: Bool { get { setting("deepThink", false) } set { defaults.set(newValue, forKey: "deepThink") } }
var soundsOn: Bool { get { setting("sounds", true) } set { defaults.set(newValue, forKey: "sounds") } }

let home = FileManager.default.homeDirectoryForCurrentUser.path
let supportDir = URL(fileURLWithPath: "\(home)/Library/Application Support/Sulehri", isDirectory: true)
let shotsDir: URL = {
    let u = supportDir.appendingPathComponent("shots", isDirectory: true)
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}()

func findExecutable(_ names: [String], _ command: String) -> String? {
    for c in names where FileManager.default.isExecutableFile(atPath: c) { return c }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/bin/zsh")
    p.arguments = ["-lc", "command -v \(command)"]
    let pipe = Pipe(); p.standardOutput = pipe
    try? p.run(); p.waitUntilExit()
    let s = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return s.isEmpty ? nil : s
}

func findClaude() -> String? {
    findExecutable(["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
                    "\(home)/.claude/local/claude"], "claude")
}

func findOpenCode() -> String? {
    findExecutable(["\(home)/.local/bin/opencode", "/opt/homebrew/bin/opencode", "/usr/local/bin/opencode"], "opencode")
}

/// Fresh OpenCode session id (the CLI only accepts ids starting with `ses`).
func newOpenCodeSession() -> String { "ses_" + UUID().uuidString.replacingOccurrences(of: "-", with: "") }

/// Models OpenCode can use right now. Models on the free tier are marked FREE.
func loadOpenCodeModels() -> [(String, String)] {
    guard let exe = findOpenCode() else { return [("Big Pickle — FREE", "opencode/big-pickle")] }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = ["models"]
    let out = Pipe(); p.standardOutput = out; p.standardError = Pipe()
    try? p.run(); p.waitUntilExit()
    let raw = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    var seen = Set<String>()
    var result: [(String, String)] = []
    for line in raw.split(separator: "\n") {
        let id = String(line).trimmingCharacters(in: .whitespacesAndNewlines)
        guard id.contains("/"), !id.contains(" "), !seen.contains(id) else { continue }
        seen.insert(id)
        let free = id.hasSuffix("-free") || id == "opencode/big-pickle" || id.hasPrefix("opencode/")
        let name = free ? "\(id)  · FREE" : id
        result.append((name, id))
    }
    return result.isEmpty ? [("Big Pickle — FREE", "opencode/big-pickle")] : result
}

var openCodeModelCache: [(String, String)]?

// MARK: - Palette

extension NSColor {
    convenience init(hex: UInt32, a: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: a)
    }
}
enum Palette {
    // Defaults from the user's palettes (Riviera Blue, Soft Ivory, Morning Sky, Olive Grove, Buttercream, Canyon).
    // In "match my wallpaper" mode these are replaced by colors read from the wallpaper.
    static var bg = NSColor(hex: 0x183451, a: 0.97)
    static var line = NSColor(hex: 0x2C4C70)
    static var text = NSColor(hex: 0xF3ECDE)
    static var muted = NSColor(hex: 0xB8C2CF)
    static var blue = NSColor(hex: 0x8DA6CC)       // idle
    static var green = NSColor(hex: 0xAAA648)      // listening
    static var yellow = NSColor(hex: 0xF7D89A)     // thinking
    static var purple = NSColor(hex: 0xDF6D41)     // speaking
    static var ink = NSColor(hex: 0xDF6D41)        // drawings on the screen
    static var note = NSColor(hex: 0xF7D89A)       // label pills and marker highlight
    static var noteText = NSColor(hex: 0x183451)
    static let laser = NSColor(hex: 0xFF4B3A)

    static func reset() {
        bg = NSColor(hex: 0x183451, a: 0.97); line = NSColor(hex: 0x2C4C70); text = NSColor(hex: 0xF3ECDE)
        muted = NSColor(hex: 0xB8C2CF); blue = NSColor(hex: 0x8DA6CC); green = NSColor(hex: 0xAAA648)
        yellow = NSColor(hex: 0xF7D89A); purple = NSColor(hex: 0xDF6D41); ink = NSColor(hex: 0xDF6D41)
        note = NSColor(hex: 0xF7D89A); noteText = NSColor(hex: 0x183451)
    }
    static func apply(_ t: WallTheme) {
        bg = t.bg.color.withAlphaComponent(0.97); line = t.line.color; text = t.text.color; muted = t.muted.color
        blue = t.idle.color; green = t.listening.color; yellow = t.thinking.color; purple = t.speaking.color
        ink = t.ink.color; note = t.note.color; noteText = t.noteText.color
    }
}

// MARK: - Timeline log (to find pauses): ~/Library/Application Support/Sulehri/timeline.log

var tlogStart = Date()
func tlog(_ msg: String, reset: Bool = false) {
    let url = supportDir.appendingPathComponent("timeline.log")
    if reset { tlogStart = Date(); try? "".write(to: url, atomically: true, encoding: .utf8) }
    let line = String(format: "%6.2f  %@\n", Date().timeIntervalSince(tlogStart), msg)
    if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    else { try? line.write(to: url, atomically: true, encoding: .utf8) }
}

// MARK: - History (saved lessons, all local)

let historyDir: URL = {
    let u = supportDir.appendingPathComponent("history", isDirectory: true)
    try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
    return u
}()

enum History {
    static func file(_ id: String) -> URL { historyDir.appendingPathComponent("\(id).json") }
    static func load(_ id: String) -> [String: Any]? {
        guard let d = try? Data(contentsOf: file(id)) else { return nil }
        return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
    }
    static func append(lesson id: String, session: String?, answer: [String: Any]) {
        var l = load(id) ?? ["id": id, "started": Date().timeIntervalSince1970, "answers": []]
        var answers = l["answers"] as? [[String: Any]] ?? []
        answers.append(answer)
        l["answers"] = answers
        l["updated"] = Date().timeIntervalSince1970
        if let s = session { l["session"] = s }
        if (l["title"] as? String ?? "").isEmpty { l["title"] = (answer["title"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? answer["question"] }
        if let d = try? JSONSerialization.data(withJSONObject: l) { try? d.write(to: file(id)) }
    }
    static func list() -> [[String: Any]] {
        let files = (try? FileManager.default.contentsOfDirectory(at: historyDir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.compactMap { u -> [String: Any]? in
            guard let l = load(u.deletingPathExtension().lastPathComponent) else { return nil }
            let answers = l["answers"] as? [[String: Any]] ?? []
            return ["id": l["id"] ?? "", "title": l["title"] ?? "Lesson", "updated": l["updated"] ?? l["started"] ?? 0,
                    "count": answers.count, "theme": answers.last?["theme"] ?? "spring",
                    "questions": answers.compactMap { $0["question"] as? String }.joined(separator: " · ")]
        }.sorted { ($0["updated"] as? Double ?? 0) > ($1["updated"] as? Double ?? 0) }
    }
    static func delete(_ id: String) { try? FileManager.default.removeItem(at: file(id)) }
}

// MARK: - Rules (SULEHRI.md)

/// Sulehri's rules live in SULEHRI.md. Edit /Users/apple/sulehri/SULEHRI.md (or the copy inside the app) any time.
let rulesSourcePath = "\(home)/sulehri/SULEHRI.md"
func rulesPath() -> String {
    if FileManager.default.fileExists(atPath: rulesSourcePath) { return rulesSourcePath }
    return Bundle.main.path(forResource: "SULEHRI", ofType: "md") ?? rulesSourcePath
}
func loadRules() -> String { (try? String(contentsOfFile: rulesPath(), encoding: .utf8)) ?? "" }

// MARK: - Sounds (small soft tones made in code, so there are no sound files to ship)

enum Sfx: CaseIterable {
    case listen, sent, done, stop, error, erase, pop, tuck, grab, drop, hover
    /// Each note: (pitch in Hz, when it starts in seconds, how long it rings, how loud 0...1)
    var notes: [(Double, Double, Double, Double)] {
        // Notes under 260 Hz are "bass bubbles": they start higher and drop fast, for a soft bouncy thump.
        switch self {
        case .listen: return [(146.83, 0, 0.18, 0.7), (587.33, 0.03, 0.16, 0.38), (880.0, 0.1, 0.24, 0.38)]   // rising: "I'm listening"
        case .sent:   return [(880.0, 0, 0.14, 0.32), (659.25, 0.07, 0.22, 0.3), (130.81, 0.09, 0.2, 0.65)]   // falling: "got it"
        case .done:   return [(130.81, 0, 0.3, 0.6), (659.25, 0.02, 0.26, 0.3), (783.99, 0.12, 0.26, 0.3), (1046.5, 0.22, 0.5, 0.34)]
        case .stop:   return [(196.0, 0, 0.16, 0.65), (110.0, 0.08, 0.24, 0.7)]                              // low and short: stopped
        case .error:  return [(155.56, 0, 0.2, 0.6), (138.59, 0.15, 0.32, 0.6)]                              // dull: something went wrong
        case .erase:  return [(1318.5, 0, 0.05, 0.3)]                                                        // tiny tick
        case .pop:    return [(164.81, 0, 0.22, 0.85), (659.25, 0.05, 0.14, 0.2), (987.77, 0.1, 0.2, 0.18)]   // bubbles open
        case .tuck:   return [(246.94, 0, 0.1, 0.45), (123.47, 0.07, 0.22, 0.75)]                            // folds away
        case .grab:   return [(220.0, 0, 0.1, 0.55)]
        case .drop:   return [(110.0, 0, 0.24, 0.85), (440.0, 0.02, 0.08, 0.14)]
        case .hover:  return [(246.94, 0, 0.06, 0.3)]
        }
    }
}

final class Sounds {
    static let shared = Sounds()
    private var data: [Sfx: Data] = [:]
    private var live: [AVAudioPlayer] = []
    private var lastPlayed: [Sfx: Date] = [:]
    private init() { for s in Sfx.allCases { data[s] = Sounds.render(s.notes) } }

    /// A soft, marimba-like tone for each note (a pure tone plus two quiet overtones that die away fast), as a WAV file in memory.
    static func render(_ notes: [(Double, Double, Double, Double)]) -> Data {
        let rate = 44100.0
        let total = (notes.map { $0.1 + $0.2 }.max() ?? 0.1) + 0.03
        var samples = [Double](repeating: 0, count: Int(total * rate))
        for (freq, start, len, loud) in notes {
            let first = Int(start * rate), count = Int(len * rate)
            for i in 0..<count where first + i < samples.count {
                let t = Double(i) / rate
                let attack = min(1, t / 0.004)                      // 4 ms fade in, so there is no click
                let release = min(1, (len - t) / 0.01)              // and a short fade out at the very end
                let env = attack * release * exp(-t * 5.5 / len)
                // Bass notes glide down into their pitch (the "bubble" feel).
                let glide = freq < 260 ? 0.9 * (1 - exp(-t * 38)) / 38 : 0
                let w = 2 * Double.pi * freq * (t + glide)
                let tone = sin(w) + 0.32 * sin(2 * w) * exp(-t * 18) + 0.1 * sin(3 * w) * exp(-t * 30)
                samples[first + i] += loud * env * tone
            }
        }
        var pcm = Data(capacity: samples.count * 2)
        for v in samples {
            var x = Int16(max(-1, min(1, v * 0.7)) * 32767).littleEndian
            withUnsafeBytes(of: &x) { pcm.append(contentsOf: $0) }
        }
        func le32(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 24) & 0xFF)] }
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8((v >> 8) & 0xFF)] }
        var wav = Data()
        wav.append(contentsOf: Array("RIFF".utf8) + le32(36 + pcm.count) + Array("WAVEfmt ".utf8))
        wav.append(contentsOf: le32(16) + le16(1) + le16(1) + le32(Int(rate)) + le32(Int(rate) * 2) + le16(2) + le16(16))
        wav.append(contentsOf: Array("data".utf8) + le32(pcm.count))
        wav.append(pcm)
        return wav
    }

    /// `gap` = don't repeat this sound more often than that (for the eraser tick).
    func play(_ s: Sfx, volume: Float = 0.55, gap: Double = 0) {
        guard soundsOn, let d = data[s] else { return }
        if gap > 0, let last = lastPlayed[s], Date().timeIntervalSince(last) < gap { return }
        lastPlayed[s] = Date()
        guard let p = try? AVAudioPlayer(data: d) else { return }
        p.volume = volume
        live.removeAll { !$0.isPlaying }
        live.append(p)
        p.play()
    }
}

// MARK: - Speech to text

final class Listener {
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
    private(set) var transcript = ""
    var onPartial: ((String) -> Void)?
    private(set) var isRunning = false
    /// How loud the microphone is right now (0 = silence). Drives the little meter in the top bar.
    private(set) var level: Float = 0
    private var session = 0
    private var finalWaiter: ((String) -> Void)?

    func start() throws {
        guard let recognizer = recognizer, recognizer.isAvailable else {
            throw NSError(domain: "Sulehri", code: 1, userInfo: [NSLocalizedDescriptionKey: "Speech recognition isn't available."])
        }
        transcript = ""
        session += 1
        let ses = session
        finalWaiter = nil; level = 0
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        request = req
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { [weak self] buf, _ in
            req.append(buf)
            guard let ch = buf.floatChannelData?[0] else { return }
            let n = Int(buf.frameLength)
            var sum: Float = 0, i = 0
            while i < n { sum += ch[i] * ch[i]; i += 4 }
            let rms = (sum / Float(max(1, n / 4))).squareRoot()
            DispatchQueue.main.async { if let self = self, self.isRunning, ses == self.session { self.level = rms } }
        }
        engine.prepare()
        try engine.start()
        isRunning = true
        task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            DispatchQueue.main.async {
                guard let self = self, ses == self.session else { return }
                if let text = text {
                    self.transcript = text
                    if self.isRunning { self.onPartial?(text) }
                }
                // After you let go: hand the words over the moment the last ones are in, without waiting any longer.
                if isFinal || (text == nil && error != nil) { self.deliverFinal() }
            }
        }
    }

    private func deliverFinal() {
        guard let w = finalWaiter else { return }
        finalWaiter = nil
        task?.cancel(); task = nil
        w(transcript.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func stop(_ done: @escaping (String) -> Void) {
        guard isRunning else { done(transcript); return }
        isRunning = false; level = 0
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        request?.endAudio()
        finalWaiter = done
        let ses = session
        // The last words usually arrive within a fraction of a second. Never wait longer than this for them.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { if ses == self.session { self.deliverFinal() } }
    }

    func cancel() { if isRunning { stop { _ in } } }
}

// MARK: - Voice (ElevenLabs, then Kokoro, then Apple voice as last backup)

final class Voice: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
    let port = 51723
    private var server: Process?
    private(set) var ready = false
    /// Which voice engine the server is using ("elevenlabs" or "kokoro"). Keeps the saved short phrases apart.
    private(set) var engine = "kokoro"
    private var player: AVAudioPlayer?
    private let backup = AVSpeechSynthesizer()
    private var onDone: (() -> Void)?
    var onReady: (() -> Void)?
    private var ackCache: [String: Data] = [:]
    // Audio that was started early (while Claude was still writing the rest of the step).
    private var pre: [String: Data] = [:]
    private var preWaiting: [String: [(Data?) -> Void]] = [:]
    private func preKey(_ t: String) -> String { "\(elVoice)|\(voiceChoice)|\(speedChoice)|\(t)" }
    /// How loud the voice is right now (0...1). Drives the little meter in the top bar.
    var level: Float {
        guard let p = player, p.isPlaying else { return 0 }
        p.updateMeters()
        return pow(10, p.averagePower(forChannel: 0) / 20)
    }
    // Said right after you stop talking. "Good question" only when you really asked a question.
    static let questionAcks = ["Good question. One second.", "Hmm, let me look.", "Ooh, okay. Let me see."]
    static let neutralAcks = ["Okay, let me see.", "Mm, okay.", "Alright, one moment.", "Hmm, okay."]
    static var ackPhrases: [String] { questionAcks + neutralAcks }

    override init() { super.init(); backup.delegate = self }

    private func markReady() { if !ready { ready = true; onReady?() } }

    /// Make the short "thinking" phrases ahead of time so they play instantly.
    func warmAcks() {
        let dir = supportDir.appendingPathComponent("phrases", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for p in Voice.ackPhrases {
            let key = "\(elVoice)|\(voiceChoice)|\(speedChoice)|\(p)"
            if ackCache[key] != nil { continue }
            func file(_ eng: String) -> URL {
                let tag = eng == "kokoro" ? "" : "\(eng)-\(elVoice)-"   // Kokoro keeps its old file names
                return dir.appendingPathComponent("\(tag)\(voiceChoice)-\(Int(speedChoice * 100))-\(p.filter { $0.isLetter }).wav")
            }
            if let d = try? Data(contentsOf: file(engine)) { ackCache[key] = d; continue }   // made on an earlier launch
            synth(p, urgent: false) { d in
                if let d = d { self.ackCache[key] = d; try? d.write(to: file(self.engine)) }
            }
        }
    }

    func playAck(isQuestion: Bool, _ done: @escaping () -> Void) {
        let pool = isQuestion ? Voice.questionAcks : Voice.neutralAcks
        let ready = pool.compactMap { ackCache["\(elVoice)|\(voiceChoice)|\(speedChoice)|\($0)"] }
        guard let d = ready.randomElement() else { done(); warmAcks(); return }
        play(d, text: "", done: done)
    }

    func start() {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!)
        req.timeoutInterval = 1
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            DispatchQueue.main.async {
                if (resp as? HTTPURLResponse)?.statusCode == 200 {
                    if let b = data.flatMap({ String(data: $0, encoding: .utf8) }), b != "ok" { self.engine = b }
                    self.markReady()
                } else { self.launch() }
            }
        }.resume()
    }

    private func launch() {
        let py = supportDir.appendingPathComponent("tts-env/bin/python").path
        let models = supportDir.appendingPathComponent("models").path
        guard let script = Bundle.main.path(forResource: "tts_server", ofType: "py"),
              FileManager.default.isExecutableFile(atPath: py) else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: py)
        p.arguments = [script, models, "\(port)"]
        p.qualityOfService = .userInteractive   // the voice must never be slowed down
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        out.fileHandleForReading.readabilityHandler = { h in
            if let s = String(data: h.availableData, encoding: .utf8), s.contains("READY") {
                let eng = s.contains("elevenlabs") ? "elevenlabs" : "kokoro"
                DispatchQueue.main.async { self.engine = eng; self.markReady() }
                h.readabilityHandler = nil
            }
        }
        try? p.run()
        server = p
    }

    func shutdown() { server?.terminate() }

    /// Turn text into audio. Gives nil when the voice model isn't ready (then the backup voice is used).
    func synth(_ text: String, urgent: Bool = true, _ cb: @escaping (Data?) -> Void) {
        guard ready else { cb(nil); return }
        let k = preKey(text)
        if let d = pre.removeValue(forKey: k) { cb(d); return }            // already made ahead of time
        if preWaiting[k] != nil { preWaiting[k]!.append(cb); return }      // being made right now: wait for that one
        request(text, urgent: urgent, cb)
    }

    /// Start making the audio for a sentence before it is needed. A later `synth` of the same text gets it at once.
    func prefetch(_ text: String) {
        let k = preKey(text)
        guard ready, pre[k] == nil, preWaiting[k] == nil else { return }
        preWaiting[k] = []
        request(text, urgent: true) { d in
            let waiters = self.preWaiting.removeValue(forKey: k) ?? []
            if waiters.isEmpty { if let d = d { self.pre[k] = d } } else { waiters.forEach { $0(d) } }
        }
    }
    /// Forget audio that was made ahead for an answer that was stopped.
    func clearPrefetch() { pre = [:] }

    private func request(_ text: String, urgent: Bool, _ cb: @escaping (Data?) -> Void) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["text": text, "voice": voiceChoice, "el_voice": elVoice, "speed": speedChoice, "urgent": urgent])
        URLSession.shared.dataTask(with: req) { data, resp, _ in
            let r = resp as? HTTPURLResponse
            let ok = r?.statusCode == 200
            let eng = r?.value(forHTTPHeaderField: "X-Engine")
            DispatchQueue.main.async { if let e = eng { self.engine = e }; cb(ok ? data : nil) }
        }.resume()
    }

    func play(_ audio: Data?, text: String, done: @escaping () -> Void) {
        stop()
        onDone = done
        if let a = audio, let p = try? AVAudioPlayer(data: a) {
            player = p; p.delegate = self; p.isMeteringEnabled = true; p.play()
        } else {
            let u = AVSpeechUtterance(string: text)
            u.voice = AVSpeechSynthesisVoice.speechVoices().first { $0.language == "en-US" && $0.quality == .premium }
                ?? AVSpeechSynthesisVoice.speechVoices().first { $0.language == "en-US" && $0.quality == .enhanced }
                ?? AVSpeechSynthesisVoice(language: "en-US")
            u.rate = 0.42
            backup.speak(u)
        }
    }

    func stop() {
        onDone = nil
        player?.stop(); player = nil
        if backup.isSpeaking { backup.stopSpeaking(at: .immediate) }
    }

    private func finished() { let d = onDone; onDone = nil; d?() }
    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully: Bool) { finished() }
    func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) { finished() }
}

// MARK: - Screenshot

struct Shot {
    let path: String
    let width: Int, height: Int     // pixels
    let screenFrame: NSRect         // global points
    let cursorPx: (Int, Int)

    var scale: CGFloat { screenFrame.width / CGFloat(width) }   // points per pixel
    func toScreen(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: screenFrame.minX + x * scale, y: screenFrame.maxY - y * (screenFrame.height / CGFloat(height)))
    }
}

func runTool(_ exe: String, _ args: [String]) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
    try? p.run(); p.waitUntilExit()
}

func takeScreenshot() -> Shot? {
    let mouse = NSEvent.mouseLocation
    var screen = NSScreen.main ?? NSScreen.screens[0]
    var index = 1
    for (i, s) in NSScreen.screens.enumerated() where NSMouseInRect(mouse, s.frame, false) { screen = s; index = i + 1 }
    if let files = try? FileManager.default.contentsOfDirectory(atPath: shotsDir.path) {
        for f in files { try? FileManager.default.removeItem(at: shotsDir.appendingPathComponent(f)) }
    }
    let path = shotsDir.appendingPathComponent("screen-\(Int(Date().timeIntervalSince1970)).jpg").path
    runTool("/usr/sbin/screencapture", ["-x", "-t", "jpg", "-D", "\(index)", path])
    runTool("/usr/bin/sips", ["-Z", "1568", path])
    guard let data = FileManager.default.contents(atPath: path), let rep = NSBitmapImageRep(data: data) else { return nil }
    let w = rep.pixelsWide, h = rep.pixelsHigh, f = screen.frame
    // Tell the `mac` helper how screenshot pixels map to screen points (top-left origin).
    let primaryH = NSScreen.screens[0].frame.height
    let state: [String: Any] = ["display": index, "x": f.minX, "y": primaryH - f.maxY, "w": f.width, "h": f.height, "iw": w, "ih": h]
    if let d = try? JSONSerialization.data(withJSONObject: state) {
        try? d.write(to: supportDir.appendingPathComponent("screen.json"))
    }
    return Shot(path: path, width: w, height: h, screenFrame: f,
                cursorPx: (Int((mouse.x - f.minX) / f.width * CGFloat(w)), Int((f.maxY - mouse.y) / f.height * CGFloat(h))))
}

/// Draws the user's laser trail onto a copy of the screenshot so Claude can see where they pointed.
func laserImage(_ shot: Shot, trail: [NSPoint]) -> (String, String)? {
    guard trail.count > 3, let img = NSImage(contentsOfFile: shot.path),
          let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
    let w = shot.width, h = shot.height
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
    let sx = CGFloat(w) / shot.screenFrame.width, sy = CGFloat(h) / shot.screenFrame.height
    let px = trail.map { CGPoint(x: ($0.x - shot.screenFrame.minX) * sx, y: ($0.y - shot.screenFrame.minY) * sy) }
    ctx.setStrokeColor(Palette.laser.withAlphaComponent(0.85).cgColor)
    ctx.setLineWidth(4); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    ctx.addLines(between: px); ctx.strokePath()
    guard let out = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: out)
    guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
    let path = shotsDir.appendingPathComponent("laser-\(Int(Date().timeIntervalSince1970)).jpg").path
    try? data.write(to: URL(fileURLWithPath: path))
    // A few points along the trail, in image pixels (top-left origin), for the text prompt.
    let n = min(10, px.count)
    let picks = (0..<n).map { px[$0 * (px.count - 1) / max(n - 1, 1)] }
    let desc = picks.map { "(\(Int($0.x)), \(h - Int($0.y)))" }.joined(separator: " → ")
    return (path, desc)
}

// MARK: - Reading Claude's answer as it streams in

struct Mark { var shape: String; var x, y, w, h: CGFloat; var label: String; var text: String = ""; var keep = false; var at = 1 }
/// sync: "after" = speak, then act (default). "with" = act while speaking.
/// (To act first and speak after, Claude simply acts before writing the step.)
struct Step { var say: String; var marks: [Mark]; var sync: String = "after"; var draw: String = "" }

enum ReplyEvent { case title(String), theme(String), step(Step), visual(String), useBoard, canvas(CGFloat, CGFloat, CGFloat)
                  /// The words of a step whose drawing is still being written (so the voice can be made early).
                  case earlySay(String) }

final class ReplyParser {
    private var sentSteps = 0, sentTitle = false, sentVisual = false, sentTheme = false
    private var sentBoard = false, sentCanvas = false
    private var earlySent = -1
    private static let canvasRe = re(#"<canvas\b([^>]*?)/?>"#)
    private(set) var totalSteps = 0
    /// Claude can write text, use a tool, then write more. Each message is parsed on its own.
    func newMessage() { sentSteps = 0; earlySent = -1 }
    private static func re(_ p: String) -> NSRegularExpression { try! NSRegularExpression(pattern: p) }
    private static let titleRe = re(#"<title>([\s\S]*?)</title>"#)
    private static let stepRe = re(#"<step\b([^>]*)>([\s\S]*?)</step>"#)
    private static let sayRe = re(#"<say>([\s\S]*?)</say>"#)
    private static let markRe = re(#"<mark\b([^>]*?)/?>"#)
    private static let attrRe = re(#"(\w+)\s*=\s*"([^"]*)""#)
    private static let visualRe = re(#"<visual>([\s\S]*?)</visual>"#)
    private static let themeRe = re(#"<theme>\s*(\w+)\s*</theme>"#)
    private static let drawRe = re(#"<draw>([\s\S]*?)</draw>"#)

    private func groups(_ r: NSRegularExpression, _ s: String) -> [String] {
        let ns = s as NSString
        return r.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
    }

    func feed(_ text: String) -> [ReplyEvent] {
        var out: [ReplyEvent] = []
        if !sentTitle, let t = groups(Self.titleRe, text).first {
            sentTitle = true; out.append(.title(t.trimmingCharacters(in: .whitespacesAndNewlines)))
        }
        if !sentTheme, let t = groups(Self.themeRe, text).first { sentTheme = true; out.append(.theme(t.lowercased())) }
        // <board/> = this lesson is too complex for the screen, use the board window.
        if !sentBoard, text.range(of: #"<board\s*/?>"#, options: .regularExpression) != nil { sentBoard = true; out.append(.useBoard) }
        // <canvas x= y= w=/> = where on the screen the sketch should go (screenshot pixels).
        if !sentCanvas, let attrs = groups(Self.canvasRe, text).first {
            sentCanvas = true
            var a: [String: CGFloat] = [:]
            let ns = attrs as NSString
            for m in Self.attrRe.matches(in: attrs, range: NSRange(location: 0, length: ns.length)) {
                a[ns.substring(with: m.range(at: 1)).lowercased()] = CGFloat(Double(ns.substring(with: m.range(at: 2))) ?? 0)
            }
            if let x = a["x"], let y = a["y"] { out.append(.canvas(x, y, a["w"] ?? 0)) }
        }
        let nsText = text as NSString
        let stepMatches = Self.stepRe.matches(in: text, range: NSRange(location: 0, length: nsText.length))
        let steps: [(attrs: String, body: String)] = stepMatches
            .map { (nsText.substring(with: $0.range(at: 1)), nsText.substring(with: $0.range(at: 2))) }
        while sentSteps < steps.count {
            let body = steps[sentSteps].body
            let sync = steps[sentSteps].attrs.lowercased().contains("with") ? "with" : "after"
            sentSteps += 1
            let say = clean(groups(Self.sayRe, body).joined(separator: " "))
                .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            var marks: [Mark] = []
            let bodyNoDraw = body.replacingOccurrences(of: #"<draw>[\s\S]*?</draw>"#, with: "", options: .regularExpression)
            for attrs in groups(Self.markRe, bodyNoDraw) {
                var a: [String: String] = [:]
                let ns = attrs as NSString
                for m in Self.attrRe.matches(in: attrs, range: NSRange(location: 0, length: ns.length)) {
                    a[ns.substring(with: m.range(at: 1)).lowercased()] = ns.substring(with: m.range(at: 2))
                }
                func n(_ k: String, _ d: CGFloat) -> CGFloat { CGFloat(Double(a[k] ?? "") ?? Double(d)) }
                if a["x"] != nil, a["y"] != nil {
                    marks.append(Mark(shape: a["shape"] ?? "circle", x: n("x", 0), y: n("y", 0),
                                      w: n("w", 80), h: n("h", 40), label: a["label"] ?? "", text: a["text"] ?? "",
                                      keep: (a["keep"] ?? "").lowercased() == "true", at: Int(a["at"] ?? "") ?? 1))
                }
            }
            if !say.isEmpty || !marks.isEmpty { totalSteps += 1; out.append(.step(Step(say: say, marks: marks, sync: sync,
                                                                                         draw: groups(Self.drawRe, body).joined(separator: "\n")))) }
        }
        // A step that is still being written (usually its drawing): its words are already complete, pass them on.
        if earlySent < steps.count {
            let tailFrom = stepMatches.last.map { $0.range.location + $0.range.length } ?? 0
            let tail = nsText.substring(from: tailFrom)
            if tail.contains("<step"), let say = groups(Self.sayRe, tail).first {
                earlySent = steps.count
                let words = clean(say).replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
                if !words.isEmpty { out.append(.earlySay(words)) }
            }
        }
        if !sentVisual, var v = groups(Self.visualRe, text).first {
            sentVisual = true
            v = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if v.hasPrefix("```") { v = v.components(separatedBy: "\n").dropFirst().joined(separator: "\n") }
            if v.hasSuffix("```") { v = String(v.dropLast(3)) }
            out.append(.visual(v))
        }
        return out
    }

    /// When Claude didn't use the format at all, speak the plain text in small pieces.
    func fallback(_ text: String) -> [ReplyEvent] {
        guard totalSteps == 0 else { return [] }
        let plain = clean(text.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression))
        guard !plain.isEmpty else { return [] }
        var sentences: [String] = []
        plain.enumerateSubstrings(in: plain.startIndex..., options: .bySentences) { s, _, _, _ in
            if let s = s?.trimmingCharacters(in: .whitespaces), !s.isEmpty { sentences.append(s) }
        }
        var events: [ReplyEvent] = []
        stride(from: 0, to: sentences.count, by: 2).forEach { i in
            events.append(.step(Step(say: sentences[i..<min(i + 2, sentences.count)].joined(separator: " "), marks: [])))
        }
        sentSteps = events.count; totalSteps = events.count
        return events
    }

    private func clean(_ s: String) -> String {
        s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// One interface for both brains (Claude Code and OpenCode).
protocol BrainBridge: AnyObject {
    var sessionId: String? { get }
    var isAvailable: Bool { get }
    func warm()
    func ask(_ question: String, shot: Shot?, laser: (String, String)?, web: String?,
             onEvent: @escaping (ReplyEvent) -> Void, onStatus: @escaping (String) -> Void,
             onDone: @escaping (String?) -> Void)
    func cancel()
    func switchSession(_ sid: String?)
    func shutdown()
}

/// Keeps one Claude Code session warm, so each question starts answering right away.
/// The screenshot and quick web results are sent together with the question (no extra tool steps).
final class ClaudeBridge: BrainBridge {
    let exe = findClaude()
    var isAvailable: Bool { exe != nil }
    var sessionId: String?
    private var proc: Process?
    private var input: FileHandle?
    private var config = ""
    private var pending = Data()
    private var errText = Data()

    // The question being answered right now
    private var active = false
    private var parser = ReplyParser()
    private var text = ""
    private var onEvent: ((ReplyEvent) -> Void)?
    private var onStatus: ((String) -> Void)?
    private var onDone: ((String?) -> Void)?

    private func wantedConfig() -> String { "\(modelChoice)|\(deepThink)|\(loadRules().hashValue)" }

    /// Start (or restart) Claude in the background if it isn't ready.
    func warm() {
        guard !active else { return }
        if proc == nil || config != wantedConfig() { spawn() }
    }

    private func spawn() {
        stopProcess()
        guard let exe = exe else { return }
        config = wantedConfig()
        // Tools: read `mac see` screenshots, search the web, and run ONLY the `mac` helper.
        // No general shell access, so text on screen can't make Sulehri run other commands.
        var args = ["-p", "--input-format", "stream-json", "--output-format", "stream-json", "--verbose",
                    "--include-partial-messages", "--model", modelChoice, "--append-system-prompt", loadRules(),
                    "--effort", deepThink ? "high" : "low",   // low = starts talking in ~3 s; "Think deeper" for hard problems
                    "--allowedTools", "Read", "WebSearch", "WebFetch", "Bash(mac:*)",
                    "--add-dir", shotsDir.path, "--strict-mcp-config"]
        if let sid = sessionId { args += ["--resume", sid] }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        p.currentDirectoryURL = shotsDir
        p.qualityOfService = .userInitiated
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        if !deepThink { env["MAX_THINKING_TOKENS"] = "0" }   // answer right away; "Think deeper" turns this off
        env["ENABLE_TOOL_SEARCH"] = "false"                  // keep WebSearch ready without an extra lookup step
        p.environment = env
        let inPipe = Pipe(), out = Pipe(), err = Pipe()
        p.standardInput = inPipe; p.standardOutput = out; p.standardError = err
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            DispatchQueue.main.async {
                guard let self = self, self.proc === p else { return }
                self.pending.append(chunk)
                while let nl = self.pending.firstIndex(of: 0x0A) {
                    let line = Data(self.pending[self.pending.startIndex..<nl])
                    self.pending.removeSubrange(self.pending.startIndex...nl)
                    self.handle(line)
                }
            }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            DispatchQueue.main.async { if let self = self, self.errText.count < 4000 { self.errText.append(chunk) } }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self, self.proc === p else { return }
                self.proc = nil; self.input = nil
                if self.active {
                    let msg = String(data: self.errText, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    self.finish(msg.isEmpty ? "Claude stopped unexpectedly. Please try again." : String(msg.prefix(300)))
                }
            }
        }
        pending = Data(); errText = Data()
        do { try p.run() } catch { return }
        proc = p
        input = inPipe.fileHandleForWriting
    }

    private func stopProcess() {
        if let p = proc {
            proc = nil; input = nil
            let pid = p.processIdentifier
            p.terminate()
            // Also stop any clicking/typing it started (child processes of this Claude session).
            let k = Process()
            k.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            k.arguments = ["-TERM", "-P", "\(pid)"]
            try? k.run()
            let m = Process()
            m.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
            m.arguments = ["-f", "cliclick|\\.local/bin/mac "]
            try? m.run()
        }
    }

    func shutdown() { active = false; stopProcess() }

    /// Stop the current answer. The session is restarted in the background for the next question.
    func cancel() {
        guard active else { return }
        active = false; onEvent = nil; onStatus = nil; onDone = nil
        stopProcess()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.warm() }
    }

    /// Start a new conversation (nil) or continue a saved one.
    func switchSession(_ sid: String?) {
        cancel(); stopProcess()
        sessionId = sid
        warm()
    }

    func ask(_ question: String, shot: Shot?, laser: (String, String)?, web: String?,
             onEvent: @escaping (ReplyEvent) -> Void, onStatus: @escaping (String) -> Void,
             onDone: @escaping (String?) -> Void) {
        guard exe != nil else { onDone("I can't find Claude Code. Install it and run `claude` once to log in."); return }
        if proc == nil || config != wantedConfig() { spawn() }
        guard let input = input else { onDone("Couldn't start Claude. Please try again."); return }

        var content: [[String: Any]] = []
        var prompt = ""
        if let s = shot {
            let imagePath = laser?.0 ?? s.path
            if let data = FileManager.default.contents(atPath: imagePath) {
                content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg",
                                                            "data": data.base64EncodedString()]])
            }
            prompt += "Above is a screenshot of my screen right now (\(s.width)x\(s.height) pixels). It is already attached, no need to Read it. "
            prompt += "My mouse is at about (\(s.cursorPx.0), \(s.cursorPx.1)).\n"
            if let l = laser {
                prompt += "The red line on it is my laser pointer trail while I was talking. It went through: \(l.1). That is what I was pointing at.\n"
            }
        }
        if let w = web, !w.isEmpty {
            prompt += "\nFresh web results for my question (already searched for you; use them, and only search again if they are not enough):\n\(w)\n"
        }
        prompt += "\nI said: \"\(question)\""
        content.append(["type": "text", "text": prompt])

        let msg: [String: Any] = ["type": "user", "message": ["role": "user", "content": content]]
        guard var line = try? JSONSerialization.data(withJSONObject: msg) else { onDone("Couldn't send the question."); return }
        line.append(0x0A)

        active = true
        parser = ReplyParser(); text = ""; errText = Data()
        self.onEvent = onEvent; self.onStatus = onStatus; self.onDone = onDone
        do { try input.write(contentsOf: line) } catch { finish("Couldn't reach Claude. Please try again."); stopProcess() }
    }

    private func finish(_ err: String?) {
        guard active else { return }
        active = false
        let d = onDone
        onEvent = nil; onStatus = nil; onDone = nil
        d?(err)
    }

    private func handle(_ line: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        if let sid = obj["session_id"] as? String { sessionId = sid }
        guard active else { return }
        switch obj["type"] as? String {
        case "stream_event":
            guard let ev = obj["event"] as? [String: Any] else { return }
            let type = ev["type"] as? String
            if type == "message_start" { text = ""; parser.newMessage() }
            if type == "content_block_start", let b = ev["content_block"] as? [String: Any],
               let kind = b["type"] as? String, kind.hasSuffix("tool_use") {
                switch b["name"] as? String ?? "" {
                case "Read": onStatus?("Looking closer…")
                case "WebSearch", "web_search": onStatus?("Searching the internet…")
                case "WebFetch", "web_fetch": onStatus?("Reading a web page…")
                case "Bash": onStatus?("Working on your Mac…")
                default: onStatus?("Working…")
                }
            }
            if type == "content_block_delta", let d = ev["delta"] as? [String: Any],
               d["type"] as? String == "text_delta", let t = d["text"] as? String {
                text += t
                parser.feed(text).forEach { onEvent?($0) }
            }
        case "result":
            let final = obj["result"] as? String ?? ""
            if (obj["is_error"] as? Bool) == true { finish(final.isEmpty ? "Claude returned an error." : final); return }
            parser.feed(final).forEach { onEvent?($0) }
            parser.fallback(final).forEach { onEvent?($0) }
            finish(nil)
        default: break
        }
    }
}

/// Runs each question in an OpenCode session. Its JSON events feed the same lesson parser.
final class OpenCodeBridge: BrainBridge {
    let exe = findOpenCode()
    var isAvailable: Bool { exe != nil }
    var sessionId: String? = newOpenCodeSession()
    private var proc: Process?
    private var pending = Data()
    private var errText = Data()
    private var active = false
    private var parser = ReplyParser()
    private var text = ""
    private var onEvent: ((ReplyEvent) -> Void)?
    private var onStatus: ((String) -> Void)?
    private var onDone: ((String?) -> Void)?

    func warm() {}   // OpenCode starts a session only when there is a question

    /// A private agent keeps Sulehri's rules as the system prompt and blocks every tool except
    /// reading screenshots, web search/fetch, and the `mac` helper (no general shell access).
    private func writeAgent() {
        let dir = shotsDir.appendingPathComponent(".opencode/agents", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let header = """
        ---
        description: Sulehri, the friendly tutor next to your mouse
        mode: primary
        permissions:
          - action: "*"
            resource: "*"
            effect: deny
          - action: read
            resource: "\(shotsDir.path)/**"
            effect: allow
          - action: webfetch
            resource: "*"
            effect: allow
          - action: websearch
            resource: "*"
            effect: allow
          - action: shell
            resource: "mac *"
            effect: allow
        ---

        """
        let extra = deepThink ? "\n\nThink carefully before each short step." : ""
        try? (header + loadRules() + extra + "\n").write(to: dir.appendingPathComponent("sulehri.md"),
                                                         atomically: true, encoding: .utf8)
    }

    func ask(_ question: String, shot: Shot?, laser: (String, String)?, web: String?,
             onEvent: @escaping (ReplyEvent) -> Void, onStatus: @escaping (String) -> Void,
             onDone: @escaping (String?) -> Void) {
        guard exe != nil else { onDone("I can't find OpenCode. Install it from opencode.ai and sign in once."); return }
        guard !active else { onDone("I'm still answering the last question."); return }
        writeAgent()
        if sessionId == nil || !(sessionId!.hasPrefix("ses_")) { sessionId = newOpenCodeSession() }
        let sid = sessionId!

        var prompt = ""
        var imagePath: String?
        if let s = shot {
            imagePath = laser?.0 ?? s.path
            prompt += "A screenshot of my screen is attached (\(s.width)x\(s.height) pixels). It is already attached — no need to Read it. "
            prompt += "My mouse is at about (\(s.cursorPx.0), \(s.cursorPx.1)).\n"
            if let l = laser {
                prompt += "The red line is my laser pointer trail while I was talking. It went through: \(l.1). That is what I was pointing at.\n"
            }
        }
        if let w = web, !w.isEmpty {
            prompt += "\nFresh web results for my question (already searched for you; use them, and only search again if they are not enough):\n\(w)\n"
        }
        prompt += "\nI said: \"\(question)\""

        var args = ["run", "--format", "json", "--agent", "sulehri", "--model", openCodeModel,
                    "--session", sid, "--auto"]
        if let path = imagePath { args += ["--file", path] }
        args.append(prompt)

        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe!)
        p.arguments = args
        p.currentDirectoryURL = shotsDir
        p.qualityOfService = .userInitiated
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "\(home)/.local/bin:/usr/local/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            DispatchQueue.main.async {
                guard let self = self, self.proc === p else { return }
                self.pending.append(chunk)
                while let nl = self.pending.firstIndex(of: 0x0A) {
                    let line = Data(self.pending[self.pending.startIndex..<nl])
                    self.pending.removeSubrange(self.pending.startIndex...nl)
                    self.handle(line)
                }
            }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let chunk = h.availableData
            DispatchQueue.main.async { if let self = self, self.errText.count < 4000 { self.errText.append(chunk) } }
        }
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self = self, self.proc === p else { return }
                self.proc = nil
                if self.active {
                    if !self.pending.isEmpty {
                        let line = self.pending; self.pending = Data(); self.handle(line)
                    }
                    self.parser.fallback(self.text).forEach { self.onEvent?($0) }
                    let msg = String(data: self.errText, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    self.finish(msg.isEmpty ? nil : String(msg.prefix(300)))
                }
            }
        }
        pending = Data(); errText = Data(); text = ""
        parser = ReplyParser()
        do { try p.run() } catch { onDone("Couldn't start OpenCode. Please try again."); return }
        proc = p
        active = true
        self.onEvent = onEvent; self.onStatus = onStatus; self.onDone = onDone
    }

    private func finish(_ err: String?) {
        guard active else { return }
        active = false
        let d = onDone
        onEvent = nil; onStatus = nil; onDone = nil
        stopProcess()
        d?(err)
    }

    private func handle(_ line: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
        if let sid = obj["sessionID"] as? String, sid.hasPrefix("ses_") { sessionId = sid }
        guard active else { return }
        switch obj["type"] as? String {
        case "text":
            guard let part = obj["part"] as? [String: Any], let t = part["text"] as? String else { return }
            text += t
            parser.feed(text).forEach { onEvent?($0) }
        case "tool_use":
            let tool = ((obj["part"] as? [String: Any])?["tool"] as? String) ?? ""
            switch tool {
            case "websearch": onStatus?("Searching the internet…")
            case "webfetch": onStatus?("Reading a web page…")
            case "bash": onStatus?("Working on your Mac…")
            default: onStatus?("Working…")
            }
        case "error":
            let e = (obj["error"] as? [String: Any]) ?? [:]
            let msg = (e["message"] as? String)
                ?? ((e["data"] as? [String: Any])?["message"] as? String)
                ?? "OpenCode returned an error."
            let friendly = msg.localizedCaseInsensitiveContains("free usage limit")
                ? "OpenCode's free models are out of quota right now. Try later or connect another provider."
                : msg
            finish(friendly)
        default: break
        }
    }

    private func stopProcess() {
        guard let p = proc else { return }
        proc = nil
        let pid = p.processIdentifier
        p.terminate()
        let k = Process()
        k.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        k.arguments = ["-TERM", "-P", "\(pid)"]
        try? k.run()
        let m = Process()
        m.executableURL = URL(fileURLWithPath: "/usr/bin/pkill")
        m.arguments = ["-f", "cliclick|\\.local/bin/mac "]
        try? m.run()
    }

    func shutdown() { active = false; stopProcess() }

    func cancel() {
        guard active else { return }
        active = false; onEvent = nil; onStatus = nil; onDone = nil
        stopProcess()
    }

    func switchSession(_ sid: String?) {
        cancel(); stopProcess()
        sessionId = (sid?.hasPrefix("ses_") == true) ? sid : newOpenCodeSession()
    }
}

/// Quick web results from the local server (Google + Wikipedia, about 1-2 seconds).
func quickSearch(_ q: String, _ cb: @escaping (String?) -> Void) {
    var c = URLComponents(string: "http://127.0.0.1:51723/search")!
    c.queryItems = [URLQueryItem(name: "q", value: q)]
    var req = URLRequest(url: c.url!)
    req.timeoutInterval = 3.5
    URLSession.shared.dataTask(with: req) { data, _, _ in
        var out: String?
        if let d = data, let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let rs = obj["results"] as? [[String: Any]], !rs.isEmpty {
            out = rs.map { "- \($0["title"] as? String ?? "") (\($0["url"] as? String ?? "")): \($0["text"] as? String ?? "")" }
                .joined(separator: "\n")
        }
        DispatchQueue.main.async { cb(out) }
    }.resume()
}

/// Is this a real question (not an answer like "yes" or "q one", and not a command)?
func isQuestion(_ q: String) -> Bool {
    let s = q.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    if s.hasSuffix("?") { return true }
    let starters = ["what", "why", "how", "when", "where", "which", "who", "can ", "could ", "is ", "are ", "does ",
                    "do ", "should ", "will ", "would ", "explain", "tell me", "teach me", "what's", "whats"]
    let words = s.split(separator: " ")
    return words.count >= 3 && starters.contains { s.hasPrefix($0) }
}

/// Mac actions and small talk don't need a web search.
func needsSearch(_ q: String) -> Bool {
    let s = q.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    if s.split(separator: " ").count < 3 || !isQuestion(q) && s.split(separator: " ").count < 8 { return false }
    let actions = ["open ", "close ", "click ", "type ", "send ", "play ", "pause ", "go to ", "scroll ", "message ",
                   "call ", "launch ", "quit ", "message ", "reply ", "turn ", "set ", "find my ", "show me my "]
    if actions.contains(where: { s.hasPrefix($0) || s.hasPrefix("please " + $0) || s.hasPrefix("can you " + $0) }) { return false }
    let onScreen = ["this ", "this?", "that ", "here", "on my screen", "on the screen", "this line", "this code"]
    // Questions only about what's on screen ("what does this line do") still benefit from search less; keep it light.
    if onScreen.contains(where: { s.contains($0) }) && s.split(separator: " ").count < 6 { return false }
    return true
}

// MARK: - The little cursor buddy

enum Mode { case idle, listening, thinking, speaking }

func modeColor(_ m: Mode) -> NSColor {
    switch m {
    case .idle: return Palette.blue
    case .listening: return Palette.green
    case .thinking: return Palette.yellow
    case .speaking: return Palette.purple
    }
}

final class CursorView: NSView {
    var mode: Mode = .idle { didSet { needsDisplay = true } }
    var phase: CGFloat = 0
    override var isFlipped: Bool { true }
    static let tip = NSPoint(x: 14, y: 14)

    override func draw(_ dirty: NSRect) {
        let c = modeColor(mode)
        let t = CursorView.tip
        if mode == .listening {
            let r = 15 + 4 * sin(phase * 2.2)
            let ring = NSBezierPath(ovalIn: NSRect(x: t.x + 9 - r, y: t.y + 9 - r, width: r * 2, height: r * 2))
            c.withAlphaComponent(0.45).setStroke(); ring.lineWidth = 2; ring.stroke()
        }
        if mode == .thinking {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: NSPoint(x: t.x + 9, y: t.y + 9), radius: 16,
                          startAngle: phase * 120, endAngle: phase * 120 + 100)
            c.setStroke(); arc.lineWidth = 2.2; arc.lineCapStyle = .round; arc.stroke()
        }
        let tri = NSBezierPath()
        tri.move(to: t)
        tri.line(to: NSPoint(x: t.x + 19, y: t.y + 7))
        tri.line(to: NSPoint(x: t.x + 10, y: t.y + 10))
        tri.line(to: NSPoint(x: t.x + 7, y: t.y + 19))
        tri.close()
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = c; sh.shadowBlurRadius = 9; sh.set()
        c.setFill(); tri.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSColor.white.withAlphaComponent(0.95).setStroke(); tri.lineWidth = 1.2; tri.stroke()
    }
}

final class CursorWindow: NSPanel {
    let view = CursorView(frame: NSRect(x: 0, y: 0, width: 56, height: 56))
    init() {
        super.init(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = .screenSaver
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        sharingType = .none
        contentView = view
    }
    func place(tip p: NSPoint) {
        setFrameOrigin(NSPoint(x: round(p.x - CursorView.tip.x), y: round(p.y + CursorView.tip.y - frame.height)))
    }
}

// MARK: - Eraser (hold Control)

final class EraserView: NSView {
    static let radius: CGFloat = 17
    override func draw(_ dirty: NSRect) {
        let r = EraserView.radius
        let ring = NSBezierPath(ovalIn: NSRect(x: bounds.midX - r, y: bounds.midY - r, width: r * 2, height: r * 2))
        NSColor(white: 1, alpha: 0.22).setFill(); ring.fill()
        NSColor(white: 0, alpha: 0.55).setStroke(); ring.lineWidth = 3.5; ring.stroke()
        NSColor(white: 1, alpha: 0.95).setStroke(); ring.lineWidth = 1.6; ring.stroke()
    }
}

final class EraserWindow: NSPanel {
    init() {
        let size: CGFloat = 44
        super.init(contentRect: NSRect(x: 0, y: 0, width: size, height: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = .screenSaver
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        sharingType = .none
        contentView = EraserView(frame: NSRect(x: 0, y: 0, width: size, height: size))
    }
    func follow(_ p: NSPoint) {
        setFrameOrigin(NSPoint(x: round(p.x - frame.width / 2), y: round(p.y - frame.height / 2)))
        if !isVisible { orderFrontRegardless() }
    }
}

// MARK: - Top caption bar

final class TopBarView: NSView {
    var mode: Mode = .idle
    var text = ""
    var counter = ""
    var onClick: (() -> Void)?
    var onBoard: (() -> Void)?
    var onTuck: (() -> Void)?
    var onPop: (() -> Void)?
    var onDrag: ((NSPoint) -> Void)?      // new bottom-left corner of the window while dragging
    var onDrop: (() -> Void)?
    /// true = folded into the little tab at the top of the screen.
    var tucked = false
    /// true = stuck to the top edge of the screen (flat on top, round below).
    var docked = true
    var hovering = false { didSet { needsDisplay = true } }
    static let tabSize = NSSize(width: 92, height: 26)
    private var downMouse = NSPoint.zero, downOrigin = NSPoint.zero
    private var dragging = false
    private var boardChip = NSRect.zero, tuckChip = NSRect.zero, quitChip = NSRect.zero
    var phase: CGFloat = 0
    override var isFlipped: Bool { true }
    static let maxTextW: CGFloat = 640

    /// How loud the microphone (while you talk) or the voice (while Sulehri talks) is right now, 0...1.
    var level: CGFloat = 0
    /// Read-along: how many characters of `text` have been spoken so far (-1 = show all the text the same).
    var spoken = -1
    private var shift = 0            // characters cut from the start when the text was too long
    /// Room for the meter on the left, and for the counter + stop button on the right when they are shown.
    var sideW: CGFloat { (mode == .thinking || mode == .speaking || !counter.isEmpty) ? 184 : (mode == .idle ? 205 : 72) }
    static let textX: CGFloat = 50

    var attributed: NSAttributedString {
        let p = NSMutableParagraphStyle(); p.lineSpacing = 2
        let a = NSMutableAttributedString(string: text, attributes: [
            .font: roundFont(15, .medium), .foregroundColor: Palette.text, .paragraphStyle: p])
        if mode == .speaking, spoken >= 0 {
            // Words already spoken are bright, the words still to come are dim, so you can read along.
            let ns = text as NSString
            var n = min(max(0, spoken - shift), ns.length)
            if n > 0, n < ns.length {        // light up whole words
                let r = ns.range(of: " ", options: [], range: NSRange(location: n, length: ns.length - n))
                n = r.location == NSNotFound ? ns.length : r.location
            }
            if n < ns.length {
                a.addAttribute(.foregroundColor, value: Palette.text.withAlphaComponent(0.45), range: NSRange(location: n, length: ns.length - n))
            }
        }
        return a
    }
    static let maxTextH: CGFloat = 210     // about 10 lines; after that the oldest words scroll away
    private func height(_ str: String) -> NSRect {
        let p = NSMutableParagraphStyle(); p.lineSpacing = 2
        return NSAttributedString(string: str, attributes: [.font: roundFont(15, .medium), .paragraphStyle: p])
            .boundingRect(with: NSSize(width: TopBarView.maxTextW, height: 5000), options: [.usesLineFragmentOrigin, .usesFontLeading])
    }
    /// Sizes the bar to fit the whole text. If it is very long, keeps the newest words visible.
    func fit() -> NSSize {
        var r = height(text)
        let fullLength = (text as NSString).length
        shift = 0
        if r.height > TopBarView.maxTextH {
            let words = text.split(separator: " ")
            var lo = 1, hi = words.count - 1          // how many of the oldest words to drop
            while lo < hi {
                let mid = (lo + hi) / 2
                if height("… " + words[mid...].joined(separator: " ")).height <= TopBarView.maxTextH { hi = mid } else { lo = mid + 1 }
            }
            text = "… " + words[lo...].joined(separator: " ")
            r = height(text)
            shift = fullLength - (text as NSString).length
        }
        return NSSize(width: min(TopBarView.maxTextW, ceil(r.width) + 2) + sideW, height: max(48, ceil(r.height) + 26))
    }

    /// A round little face. It blinks, and its mouth follows the voice.
    private func drawBuddy(center: NSPoint, r: CGFloat, color c: NSColor) {
        let bob = mode == .thinking ? 1.6 * sin(phase * 2.4) : 0
        let at = NSPoint(x: center.x, y: center.y + bob)
        let lv = (mode == .listening || mode == .speaking) ? max(0, min(1, level)) : 0
        let rr = r * (1 + 0.14 * lv)
        NSGraphicsContext.saveGraphicsState()
        let sh = NSShadow(); sh.shadowColor = c.withAlphaComponent(0.8); sh.shadowBlurRadius = 5 + 8 * lv; sh.set()
        c.setFill()
        NSBezierPath(ovalIn: NSRect(x: at.x - rr, y: at.y - rr, width: rr * 2, height: rr * 2)).fill()
        NSGraphicsContext.restoreGraphicsState()
        Palette.bg.withAlphaComponent(1).setFill()
        let blink = phase.truncatingRemainder(dividingBy: 11) > 10.6
        let eyeH: CGFloat = blink ? rr * 0.09 : rr * 0.36
        for side in [CGFloat(-1), 1] {
            NSBezierPath(ovalIn: NSRect(x: at.x + side * rr * 0.36 - rr * 0.13, y: at.y - rr * 0.14 - eyeH / 2,
                                        width: rr * 0.26, height: eyeH)).fill()
        }
        if lv > 0.12 && mode == .speaking {
            NSBezierPath(ovalIn: NSRect(x: at.x - rr * 0.2, y: at.y + rr * 0.22, width: rr * 0.4, height: rr * 0.5 * lv)).fill()
        } else {
            let smile = NSBezierPath()
            smile.move(to: NSPoint(x: at.x - rr * 0.28, y: at.y + rr * 0.3))
            smile.curve(to: NSPoint(x: at.x + rr * 0.28, y: at.y + rr * 0.3),
                        controlPoint1: NSPoint(x: at.x - rr * 0.14, y: at.y + rr * 0.56),
                        controlPoint2: NSPoint(x: at.x + rr * 0.14, y: at.y + rr * 0.56))
            smile.lineWidth = max(1, rr * 0.13); smile.lineCapStyle = .round
            Palette.bg.withAlphaComponent(1).setStroke(); smile.stroke()
        }
    }

    private func chevron(center: NSPoint, up: Bool, color: NSColor) {
        let d: CGFloat = up ? -1 : 1
        let p = NSBezierPath()
        p.move(to: NSPoint(x: center.x - 5, y: center.y - 2.5 * d))
        p.line(to: NSPoint(x: center.x, y: center.y + 2.5 * d))
        p.line(to: NSPoint(x: center.x + 5, y: center.y - 2.5 * d))
        p.lineWidth = 2.2; p.lineCapStyle = .round; p.lineJoinStyle = .round
        color.setStroke(); p.stroke()
    }

    private func fillCard(_ path: NSBezierPath) {
        // A soft top-to-bottom shine, so it looks round and not flat.
        let top = Palette.bg.blended(withFraction: 0.1, of: .white) ?? Palette.bg
        NSGradient(starting: top, ending: Palette.bg)?.draw(in: path, angle: 90)
    }

    private func hangingShape(width w: CGFloat, height h: CGFloat, radius r: CGFloat) -> NSBezierPath {
        // Starts a little above the view, so no line or gap shows along the top edge.
        let p = NSBezierPath()
        p.move(to: NSPoint(x: 1, y: -2))
        p.line(to: NSPoint(x: w - 1, y: -2))
        p.line(to: NSPoint(x: w - 1, y: h - 1 - r))
        p.appendArc(from: NSPoint(x: w - 1, y: h - 1), to: NSPoint(x: w - 1 - r, y: h - 1), radius: r)
        p.appendArc(from: NSPoint(x: 1, y: h - 1), to: NSPoint(x: 1, y: h - 1 - r), radius: r)
        p.close()
        return p
    }

    private func drawTab() {
        // Flat on top (it hangs from the top of the screen), very round below.
        let w = bounds.width, h = bounds.height - (hovering ? 0 : 3)
        let p = hangingShape(width: w, height: h, radius: 15)
        fillCard(p)
        Palette.line.setStroke(); p.lineWidth = 1.2; p.stroke()
        drawBuddy(center: NSPoint(x: 28, y: h / 2 - 0.5), r: 8, color: modeColor(.idle))
        chevron(center: NSPoint(x: w - 28, y: h / 2 + (hovering ? 1 : 0)), up: false, color: Palette.text.withAlphaComponent(hovering ? 1 : 0.75))
    }

    private func chip(_ rect: NSRect) {
        Palette.line.setFill()
        NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
    }

    override func draw(_ dirty: NSRect) {
        boardChip = .zero; tuckChip = .zero; quitChip = .zero
        if tucked { drawTab(); return }
        let box = bounds.insetBy(dx: 1.5, dy: 1.5)
        let radius = min(24, box.height / 2)
        let path = docked ? hangingShape(width: bounds.width, height: bounds.height, radius: radius)
                          : NSBezierPath(roundedRect: box, xRadius: radius, yRadius: radius)
        fillCard(path)
        let c = modeColor(mode)
        c.withAlphaComponent(0.55).setStroke(); path.lineWidth = 1.5; path.stroke()
        drawBuddy(center: NSPoint(x: 27, y: bounds.midY), r: 12, color: c)
        guard dirty.maxX > TopBarView.textX else { return }      // only the face needed a redraw
        let textH = bounds.height - 26
        attributed.draw(with: NSRect(x: TopBarView.textX, y: 13, width: bounds.width - sideW + 2, height: textH + 4),
                        options: [.usesLineFragmentOrigin, .usesFontLeading])
        var right = bounds.width - 12
        if mode == .idle {
            // Quit button (a small power sign).
            quitChip = NSRect(x: right - 28, y: bounds.midY - 14, width: 28, height: 28)
            chip(quitChip)
            let q = NSPoint(x: quitChip.midX, y: quitChip.midY + 0.5)
            let ring = NSBezierPath()
            ring.appendArc(withCenter: q, radius: 6, startAngle: -55, endAngle: 235)   // open at the top
            ring.move(to: NSPoint(x: q.x, y: q.y - 8)); ring.line(to: NSPoint(x: q.x, y: q.y - 1.5))
            ring.lineWidth = 2; ring.lineCapStyle = .round
            NSColor(hex: 0xFF8A75).setStroke(); ring.stroke()
            right = quitChip.minX - 7
            tuckChip = NSRect(x: right - 28, y: bounds.midY - 14, width: 28, height: 28)
            chip(tuckChip)
            chevron(center: NSPoint(x: tuckChip.midX, y: tuckChip.midY), up: true, color: Palette.text)
            right = tuckChip.minX - 7
            let a = NSAttributedString(string: "board", attributes: [
                .font: roundFont(11.5, .semibold), .foregroundColor: Palette.text.withAlphaComponent(0.9)])
            let sz = a.size()
            boardChip = NSRect(x: right - sz.width - 20, y: bounds.midY - 14, width: sz.width + 20, height: 28)
            chip(boardChip)
            a.draw(at: NSPoint(x: boardChip.minX + 10, y: boardChip.midY - sz.height / 2))
            right = boardChip.minX - 9
        }
        if mode == .thinking || mode == .speaking {
            // A small "stop" button (the whole bar is clickable).
            let a = NSAttributedString(string: "■ stop", attributes: [
                .font: roundFont(11.5, .semibold), .foregroundColor: Palette.text.withAlphaComponent(0.9)])
            let sz = a.size()
            let r = NSRect(x: right - sz.width - 20, y: bounds.midY - 13, width: sz.width + 20, height: 26)
            chip(r)
            a.draw(at: NSPoint(x: r.minX + 10, y: r.midY - sz.height / 2))
            right = r.minX - 9
        }
        if !counter.isEmpty {
            let a = NSAttributedString(string: counter, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold), .foregroundColor: Palette.muted])
            a.draw(at: NSPoint(x: right - a.size().width, y: bounds.midY - a.size().height / 2))
        }
    }

    // A click and a drag start the same way: it is a drag once the mouse moves a few points.
    override func mouseDown(with e: NSEvent) {
        downMouse = NSEvent.mouseLocation; downOrigin = window?.frame.origin ?? .zero; dragging = false
    }
    override func mouseDragged(with e: NSEvent) {
        let m = NSEvent.mouseLocation
        if !dragging, hypot(m.x - downMouse.x, m.y - downMouse.y) < 4 { return }
        if !dragging { dragging = true; NSCursor.closedHand.set(); Sounds.shared.play(.grab, volume: 0.4) }
        onDrag?(NSPoint(x: downOrigin.x + m.x - downMouse.x, y: downOrigin.y + m.y - downMouse.y))
    }
    override func mouseUp(with e: NSEvent) {
        if dragging {
            dragging = false; NSCursor.arrow.set(); Sounds.shared.play(.drop, volume: 0.45); onDrop?()
            return
        }
        let p = convert(e.locationInWindow, from: nil)
        if tucked { onPop?() }
        else if quitChip.contains(p) { NSApp.terminate(nil) }
        else if tuckChip.contains(p) { onTuck?() }
        else if boardChip.contains(p) { Sounds.shared.play(.hover, volume: 0.5); onBoard?() }
        else if mode != .idle { onClick?() }
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    override func mouseEntered(with e: NSEvent) {
        hovering = true
        if tucked { Sounds.shared.play(.hover, volume: 0.28, gap: 0.5) }
    }
    override func mouseExited(with e: NSEvent) { hovering = false }
    override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
}

func roundFont(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let base = NSFont.systemFont(ofSize: size, weight: weight)
    return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? base
}

final class TopBar: NSPanel {
    let view = TopBarView(frame: NSRect(x: 0, y: 0, width: 300, height: 48))
    private var hideToken = 0
    /// Gives the text to show when the little tab is clicked (the last answer).
    var recall: (() -> String)?
    private var lastText = ""
    // Where you dragged it: middle of the bar compared to the middle of the screen, and distance below the top.
    private var offX: CGFloat = CGFloat(setting("barX", 0.0))
    private var offTop: CGFloat = CGFloat(setting("barDrop", 0.0))   // 0 = stuck to the top

    init() {
        super.init(contentRect: view.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = true
        level = .screenSaver
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        sharingType = .none
        contentView = view
        alphaValue = 0
        view.onPop = { [weak self] in self?.popOut() }
        view.onTuck = { [weak self] in Sounds.shared.play(.tuck, volume: 0.5); self?.tuck() }
        view.onDrag = { [weak self] o in self?.drag(to: o) }
        view.onDrop = { [weak self] in self?.dropped() }
    }

    // macOS must not push the window down below the menu bar.
    override func constrainFrameRect(_ r: NSRect, to screen: NSScreen?) -> NSRect { r }

    private func screenNow() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main!
    }
    /// The place for a bar (or the tab) of this size, kept fully on the screen.
    private func place(_ size: NSSize, tab: Bool) -> NSRect {
        let vf = screenNow().visibleFrame
        let x = max(vf.minX + 4, min(vf.midX + offX - size.width / 2, vf.maxX - size.width - 4))
        let top = screenNow().frame.maxY            // the real top edge of the screen, over the menu bar
        let docked = tab || offTop <= 0
        view.docked = docked
        let y = docked ? top - size.height : max(vf.minY + 4, min(top - offTop - size.height, top - size.height))
        return NSRect(x: round(x), y: round(y), width: size.width, height: size.height)
    }
    /// A bouncy move: it goes a little past the target, then settles.
    private func spring(to f: NSRect) {
        NSAnimationContext.runAnimationGroup({
            $0.duration = 0.34
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.28, 1.45, 0.5, 1)
            animator().alphaValue = 1
            animator().setFrame(f, display: true)
        }, completionHandler: { self.invalidateShadow() })
    }

    private func drag(to origin: NSPoint) {
        hideToken += 1                              // don't fold away while you are holding it
        let vf = screenNow().visibleFrame
        if view.tucked {                            // the tab only slides along the top
            setFrameOrigin(NSPoint(x: max(vf.minX + 4, min(origin.x, vf.maxX - frame.width - 4)), y: screenNow().frame.maxY - frame.height))
        } else {
            setFrameOrigin(NSPoint(x: max(vf.minX + 4, min(origin.x, vf.maxX - frame.width - 4)),
                                   y: max(vf.minY + 4, min(origin.y, screenNow().frame.maxY - frame.height))))
            view.docked = screenNow().frame.maxY - frame.maxY < 2
            view.needsDisplay = true
        }
        offX = frame.midX - vf.midX
        if !view.tucked { offTop = screenNow().frame.maxY - frame.maxY }
    }
    private func dropped() {
        if abs(offX) < 28 { offX = 0 }              // snaps back to the middle
        if offTop < 40 { offTop = 0 }                // and sticks to the top
        defaults.set(Double(offX), forKey: "barX"); defaults.set(Double(offTop), forKey: "barDrop")
        spring(to: place(frame.size, tab: view.tucked))
        view.needsDisplay = true
    }

    func show(_ mode: Mode, _ text: String, counter: String = "") {
        hideToken += 1
        lastText = text
        let wasOpen = alphaValue > 0.01 && !view.tucked
        view.tucked = false
        view.mode = mode; view.text = text; view.counter = counter
        view.spoken = -1
        let newFrame = place(view.fit(), tab: false)
        view.needsDisplay = true
        orderFrontRegardless()
        if wasOpen {
            // No animation while it is already open: the text updates many times a second while you talk.
            setFrame(newFrame, display: true)
            invalidateShadow()
        } else {
            if alphaValue <= 0.01 { setFrame(newFrame.offsetBy(dx: 0, dy: view.docked ? 14 : 10), display: true) }
            spring(to: newFrame)
        }
    }

    /// Clicking the tab: bring the last answer back out. It stays until you fold it away.
    func popOut() {
        Sounds.shared.play(.pop, volume: 0.55)
        let remembered = recall?() ?? ""
        let keep = lastText
        show(.idle, remembered.isEmpty ? keep : remembered)
        lastText = keep
    }

    /// Fold into the little tab that hangs from the top of the screen.
    func tuck() {
        hideToken += 1
        view.tucked = true; view.mode = .idle; view.hovering = false
        view.needsDisplay = true
        orderFrontRegardless()
        spring(to: place(TopBarView.tabSize, tab: true))
    }

    func hide(after secs: Double = 0) {
        hideToken += 1
        let t = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + secs) {
            guard t == self.hideToken else { return }
            if self.view.hovering && secs > 0 { self.hide(after: 2); return }   // you are looking at it: wait
            self.tuck()
        }
    }
}

// MARK: - Live drawing on the real screen

final class InkWindow: NSPanel {
    init(screen: NSScreen) {
        super.init(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false; backgroundColor = .clear; hasShadow = false
        level = .statusBar
        ignoresMouseEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        sharingType = .none
        let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        v.wantsLayer = true
        contentView = v
        setFrame(screen.frame, display: false)
    }
    var root: CALayer { contentView!.layer! }
}

/// One stroke being drawn: the buddy flies to its start, then traces it.
final class Stroke {
    let layer = CAShapeLayer()
    let points: [NSPoint]          // global coordinates
    let labelLayer: CALayer?
    var start: Date
    let duration: Double
    var apply: ((CGFloat) -> Void)?   // custom drawing (handwritten notes)
    var step = 0
    init(points: [NSPoint], label: CALayer?, start: Date, duration: Double) {
        self.points = points; labelLayer = label; self.start = start; self.duration = duration
    }
}

final class Ink {
    private var windows: [NSRect: InkWindow] = [:]
    private struct Tagged { let layer: CALayer; let step: Int; let keep: Bool }
    private var layers: [Tagged] = []
    // The step and keep flag for the mark being made right now.
    private var tagStep = 0, tagKeep = false
    private func add(_ l: CALayer) { layers.append(Tagged(layer: l, step: tagStep, keep: tagKeep)) }

    private func window(for p: NSPoint) -> InkWindow? {
        guard let s = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) ?? NSScreen.main else { return nil }
        if let w = windows[s.frame] { return w }
        let w = InkWindow(screen: s); windows[s.frame] = w
        return w
    }

    /// Builds the path for a mark and adds its (still invisible) layer. Returns the stroke to animate.
    func make(_ m: Mark, shot: Shot, start: Date, step: Int) -> Stroke? {
        tagStep = step; tagKeep = m.keep
        let c = shot.toScreen(m.x, m.y)
        guard let win = window(for: c) else { return nil }
        win.orderFrontRegardless()
        let w = max(m.w * shot.scale, 16), h = max(m.h * shot.scale, 12)
        let kind = m.shape.lowercased()
        if kind == "note" || kind == "write" { return makeNote(m.text.isEmpty ? m.label : m.text, at: c, in: win, start: start) }
        var pts: [NSPoint] = []
        var labelAt = NSPoint(x: c.x, y: c.y + h / 2 + 22)
        switch m.shape.lowercased() {
        case "box", "rect", "rectangle":
            let r = NSRect(x: c.x - w / 2 - 8, y: c.y - h / 2 - 7, width: w + 16, height: h + 14)
            let corners = [NSPoint(x: r.minX, y: r.maxY), NSPoint(x: r.maxX, y: r.maxY), NSPoint(x: r.maxX, y: r.minY),
                           NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.minX, y: r.maxY + 4)]
            for i in 0..<(corners.count - 1) {
                for k in 0..<16 { let t = CGFloat(k) / 16
                    pts.append(NSPoint(x: corners[i].x + (corners[i + 1].x - corners[i].x) * t,
                                       y: corners[i].y + (corners[i + 1].y - corners[i].y) * t)) }
            }
            labelAt = NSPoint(x: c.x, y: r.maxY + 18)
        case "highlight", "marker":
            for k in 0...30 { let t = CGFloat(k) / 30
                pts.append(NSPoint(x: c.x - w / 2 - 4 + (w + 8) * t, y: c.y + 1.2 * sin(t * .pi * 2))) }
            labelAt = NSPoint(x: c.x, y: c.y + h / 2 + 18)
        case "underline", "line":
            let y = c.y - h / 2 - 5
            for k in 0...40 { let t = CGFloat(k) / 40
                pts.append(NSPoint(x: c.x - w / 2 - 4 + (w + 8) * t, y: y - 3 * sin(t * .pi))) }
            labelAt = NSPoint(x: c.x, y: y - 22)
        case "arrow":
            let screen = win.frame
            let dx: CGFloat = c.x - 150 < screen.minX ? 1 : -1
            let dy: CGFloat = c.y + 110 > screen.maxY ? -1 : 1
            let from = NSPoint(x: c.x + dx * 130, y: c.y + dy * 95)
            let gap = min(w, h) / 2 + 8
            let len = hypot(from.x - c.x, from.y - c.y)
            let to = NSPoint(x: c.x + (from.x - c.x) / len * gap, y: c.y + (from.y - c.y) / len * gap)
            let ctrl = NSPoint(x: (from.x + to.x) / 2 + dy * 25, y: (from.y + to.y) / 2 - dx * 25)
            for k in 0...40 { let t = CGFloat(k) / 40, u = 1 - t
                pts.append(NSPoint(x: u * u * from.x + 2 * u * t * ctrl.x + t * t * to.x,
                                   y: u * u * from.y + 2 * u * t * ctrl.y + t * t * to.y)) }
            let ang = atan2(to.y - ctrl.y, to.x - ctrl.x)
            for side in [CGFloat(0.5), -0.5] {
                let wing = NSPoint(x: to.x - 16 * cos(ang + side), y: to.y - 16 * sin(ang + side))
                for k in 1...6 { let t = CGFloat(k) / 6; pts.append(NSPoint(x: to.x + (wing.x - to.x) * t, y: to.y + (wing.y - to.y) * t)) }
                for k in 1...6 { let t = CGFloat(k) / 6; pts.append(NSPoint(x: wing.x + (to.x - wing.x) * t, y: wing.y + (to.y - wing.y) * t)) }
            }
            labelAt = NSPoint(x: from.x, y: from.y + dy * 20)
        default: // circle
            let rx = max(w / 2 + 14, 30), ry = max(h / 2 + 12, 22)
            for k in 0...90 {
                let t = CGFloat(k) / 90
                let a = .pi * 0.75 + t * .pi * 2.15
                let wob = 1 + 0.035 * sin(t * 9)
                pts.append(NSPoint(x: c.x + rx * wob * cos(a), y: c.y + ry * wob * sin(a)))
            }
            labelAt = NSPoint(x: c.x, y: c.y + ry + 18)
        }

        let origin = win.frame.origin
        let path = CGMutablePath()
        path.addLines(between: pts.map { CGPoint(x: $0.x - origin.x, y: $0.y - origin.y) })
        var label: CALayer?
        if !m.label.isEmpty { label = makeLabel(m.label, at: NSPoint(x: labelAt.x - origin.x, y: labelAt.y - origin.y), in: win) }
        let s = Stroke(points: pts, label: label, start: start, duration: min(1.4, max(0.6, Double(pts.count) / 70)))
        let L = s.layer
        L.path = path
        L.fillColor = nil
        L.strokeColor = Palette.ink.cgColor
        L.lineWidth = 4.5
        L.lineCap = .round; L.lineJoin = .round
        L.shadowColor = Palette.ink.cgColor; L.shadowRadius = 6; L.shadowOpacity = 0.7; L.shadowOffset = .zero
        L.strokeEnd = 0
        if kind == "highlight" || kind == "marker" {   // see-through marker pen over text
            L.strokeColor = Palette.note.withAlphaComponent(0.42).cgColor
            L.lineWidth = h + 6; L.lineCap = .butt; L.shadowOpacity = 0
        }
        win.root.addSublayer(L)
        add(L)
        return s
    }

    /// Handwritten note on the screen (like a tutor writing "i = 2" next to your code). Written left to right.
    private func makeNote(_ text: String, at c: NSPoint, in win: InkWindow, start: Date) -> Stroke? {
        guard !text.isEmpty else { return nil }
        let font = NSFont(name: "Noteworthy-Bold", size: 21) ?? NSFont.systemFont(ofSize: 19, weight: .semibold)
        let size = (text as NSString).size(withAttributes: [.font: font])
        let o = win.frame.origin
        var x = c.x - o.x
        x = min(x, win.frame.width - size.width - 30)
        let box = CGRect(x: x - 10, y: c.y - o.y - size.height / 2 - 4, width: size.width + 20, height: size.height + 8)
        let bg = CALayer()
        bg.frame = box
        bg.backgroundColor = NSColor(hex: 0xF3ECDE, a: 0.94).cgColor   // Soft Ivory
        bg.cornerRadius = 9
        bg.borderColor = Palette.ink.withAlphaComponent(0.6).cgColor; bg.borderWidth = 1
        bg.shadowColor = NSColor.black.cgColor; bg.shadowOpacity = 0.3; bg.shadowRadius = 6; bg.shadowOffset = .zero
        bg.opacity = 0
        let t = CATextLayer()
        t.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor(hex: 0xA9501C)])  // Terracotta ink
        t.contentsScale = win.backingScaleFactor
        t.frame = CGRect(x: 10, y: 2, width: size.width + 2, height: size.height + 2)
        let mask = CALayer()
        mask.backgroundColor = NSColor.black.cgColor
        mask.frame = CGRect(x: 0, y: 0, width: 0, height: t.frame.height)
        t.mask = mask
        bg.addSublayer(t)
        win.root.addSublayer(bg)
        add(bg)
        let y = c.y - 2
        let pts = (0...30).map { NSPoint(x: o.x + x + size.width * CGFloat($0) / 30, y: y + 4 * sin(CGFloat($0) * 1.7)) }
        let s = Stroke(points: pts, label: nil, start: start, duration: min(2.0, max(0.6, Double(text.count) * 0.07)))
        s.apply = { e in
            bg.opacity = 1
            mask.frame = CGRect(x: 0, y: 0, width: (size.width + 2) * e, height: t.frame.height)
        }
        return s
    }

    private func makeLabel(_ text: String, at p: NSPoint, in win: InkWindow) -> CALayer {
        let font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let size = (text as NSString).size(withAttributes: [.font: font])
        let bg = CALayer()
        let scale = win.backingScaleFactor
        bg.frame = CGRect(x: p.x - size.width / 2 - 11, y: p.y - size.height / 2 - 5, width: size.width + 22, height: size.height + 10)
        bg.backgroundColor = Palette.note.cgColor
        bg.borderColor = Palette.ink.cgColor; bg.borderWidth = 1.5
        bg.cornerRadius = bg.frame.height / 2
        bg.shadowColor = NSColor.black.cgColor; bg.shadowOpacity = 0.35; bg.shadowRadius = 6; bg.shadowOffset = .zero
        let t = CATextLayer()
        t.string = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: Palette.noteText])
        t.contentsScale = scale
        t.alignmentMode = .center
        t.frame = CGRect(x: 0, y: 4, width: bg.frame.width, height: size.height + 2)
        bg.addSublayer(t)
        bg.opacity = 0
        win.root.addSublayer(bg)
        add(bg)
        return bg
    }

    private var laserGlow: CAShapeLayer?
    private var laserCore: CAShapeLayer?
    private weak var laserWin: InkWindow?

    /// The laser pointer trail (like Excalidraw's laser): a glowing red line that fades behind the mouse.
    func laser(_ pts: [NSPoint], around mouse: NSPoint) {
        guard let win = window(for: mouse) else { return }
        if laserWin !== win {
            laserGlow?.removeFromSuperlayer(); laserCore?.removeFromSuperlayer()
            let g = CAShapeLayer(), c = CAShapeLayer()
            for l in [g, c] { l.fillColor = nil; l.lineCap = .round; l.lineJoin = .round; win.root.addSublayer(l) }
            g.strokeColor = Palette.laser.withAlphaComponent(0.55).cgColor; g.lineWidth = 9
            g.shadowColor = Palette.laser.cgColor; g.shadowRadius = 10; g.shadowOpacity = 1; g.shadowOffset = .zero
            c.strokeColor = NSColor(hex: 0xFFE4DC).cgColor; c.lineWidth = 2.6
            laserGlow = g; laserCore = c; laserWin = win
            win.orderFrontRegardless()
        }
        let o = win.frame.origin
        let path = CGMutablePath()
        if pts.count > 1 { path.addLines(between: pts.map { CGPoint(x: $0.x - o.x, y: $0.y - o.y) }) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        laserGlow?.path = path; laserCore?.path = path
        CATransaction.commit()
    }

    /// Fade out marks that are no longer needed, while new ones are drawn (keep="true" marks stay).
    var hasMarks: Bool { !layers.isEmpty }

    /// Eraser: remove every mark the point touches (within `radius`). Returns how many were erased.
    @discardableResult
    func erase(at p: NSPoint, radius: CGFloat) -> Int {
        var gone: [CALayer] = []
        for t in layers {
            guard let win = windows.values.first(where: { $0.root === t.layer.superlayer }) else { continue }
            let local = CGPoint(x: p.x - win.frame.minX, y: p.y - win.frame.minY)
            if let shape = t.layer as? CAShapeLayer, let path = shape.path {
                guard shape.strokeEnd > 0.02 else { continue }       // not drawn yet
                let fat = path.copy(strokingWithWidth: max(shape.lineWidth, radius * 2), lineCap: .round, lineJoin: .round, miterLimit: 1)
                if fat.contains(local) { gone.append(shape) }
            } else if t.layer.opacity > 0.05, t.layer.frame.insetBy(dx: -radius * 0.6, dy: -radius * 0.6).contains(local) {
                gone.append(t.layer)
            }
        }
        guard !gone.isEmpty else { return 0 }
        layers.removeAll { t in gone.contains { $0 === t.layer } }
        CATransaction.begin(); CATransaction.setAnimationDuration(0.18)
        gone.forEach { $0.opacity = 0 }
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { gone.forEach { $0.removeFromSuperlayer() } }
        return gone.count
    }

    func fadeOld(before step: Int, delay: Double = 0) {
        let old = layers.filter { !$0.keep && $0.step < step }
        guard !old.isEmpty else { return }
        layers.removeAll { t in old.contains { $0.layer === t.layer } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            CATransaction.begin(); CATransaction.setAnimationDuration(0.5)
            old.forEach { $0.layer.opacity = 0 }
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { old.forEach { $0.layer.removeFromSuperlayer() } }
        }
    }

    func clear(fade: Bool = true) {
        let old = layers.map { $0.layer }; layers = []
        if fade {
            CATransaction.begin(); CATransaction.setAnimationDuration(0.6)
            old.forEach { $0.opacity = 0 }
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { old.forEach { $0.removeFromSuperlayer() } }
        } else { old.forEach { $0.removeFromSuperlayer() } }
    }
}

// MARK: - The board (chat + live diagram)

final class Board: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    let panel: NSPanel
    let web: WKWebView
    let overlay: Bool
    private var loaded = false
    private var queue: [String] = []
    private var hideToken = 0
    var onMessage: (([String: Any]) -> Void)?

    /// overlay = true makes a see-through, click-through layer that shows only the drawing, right on the screen.
    init(overlay: Bool = false) {
        self.overlay = overlay
        let rect = NSRect(x: 0, y: 0, width: 900, height: 580)
        let cfg = WKWebViewConfiguration()
        web = WKWebView(frame: rect, configuration: cfg)
        panel = NSPanel(contentRect: rect,
                        styleMask: overlay ? [.borderless, .nonactivatingPanel]
                                           : [.titled, .closable, .resizable, .miniaturizable, .nonactivatingPanel, .fullSizeContentView],
                        backing: .buffered, defer: false)
        super.init()
        cfg.userContentController.add(self, name: "sulehri")
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none
        web.autoresizingMask = [.width, .height]
        web.setValue(false, forKey: "drawsBackground")
        web.navigationDelegate = self
        if overlay {
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.contentView = web
        } else {
            panel.title = "Sulehri"
            panel.titlebarAppearsTransparent = true
            panel.appearance = NSAppearance(named: .aqua)
            panel.backgroundColor = NSColor(hex: 0xFBF6EC)
            panel.level = .floating
            panel.isFloatingPanel = true
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.minSize = NSSize(width: 640, height: 420)
            let container = NSView(frame: rect)
            web.frame = NSRect(x: 0, y: 0, width: rect.width, height: rect.height - 28)
            container.addSubview(web)
            panel.contentView = container
        }
        if let url = Bundle.main.url(forResource: "board", withExtension: "html") {
            let page = overlay ? (URL(string: url.absoluteString + "#overlay") ?? url) : url
            web.loadFileURL(page, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    /// Show the sketch layer at a place on the screen (fades in).
    func showOverlay(in rect: NSRect) {
        hideToken += 1
        if panel.isVisible, panel.alphaValue > 0.05 {
            if panel.frame != rect { panel.setFrame(rect, display: true) }
            NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
            return
        }
        panel.setFrame(rect, display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.3; panel.animator().alphaValue = 1 }
    }
    func hideOverlay(after secs: Double = 0) {
        hideToken += 1
        let t = hideToken
        DispatchQueue.main.asyncAfter(deadline: .now() + secs) {
            guard t == self.hideToken, self.panel.isVisible else { return }
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.5; self.panel.animator().alphaValue = 0 }) {
                if t == self.hideToken { self.panel.orderOut(nil) }
            }
        }
    }

    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        guard let body = m.body as? [String: Any] else { return }
        if body["type"] as? String == "ready" {
            loaded = true
            queue.forEach { web.evaluateJavaScript($0) }
            queue = []
            return
        }
        onMessage?(body)
    }

    func call(_ fn: String, _ args: Any...) { callArgs(fn, args) }
    func callArgs(_ fn: String, _ args: [Any]) {
        let json = (try? JSONSerialization.data(withJSONObject: args)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
        let js = "\(fn).apply(null, \(json))"
        if loaded { web.evaluateJavaScript(js) } else { queue.append(js) }
    }

    var isVisible: Bool { panel.isVisible }

    func show() {
        guard !panel.isVisible else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main!
        let vf = screen.visibleFrame
        let w = min(900, vf.width * 0.62), h = min(580, vf.height * 0.72)
        // Open on the side away from the mouse so it doesn't cover what you're looking at.
        let x = mouse.x > vf.midX ? vf.minX + 20 : vf.maxX - w - 20
        panel.setFrame(NSRect(x: x, y: vf.minY + (vf.height - h) / 2, width: w, height: h), display: true)
        panel.orderFrontRegardless()
    }
    func toggle() { panel.isVisible ? panel.orderOut(nil) : show() }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate {
    var status: NSStatusItem!
    var napBlocker: NSObjectProtocol?
    let cursor = CursorWindow()
    let eraser = EraserWindow()
    var eraseStart: Date?
    var eraseBlocked = false
    var erasing = false
    let topBar = TopBar()
    let ink = Ink()
    let board = Board()
    let canvas = Board(overlay: true)     // drawings right on the screen, no window
    var useBoard = false                  // true when the lesson is too complex for the screen
    var canvasHint: (CGFloat, CGFloat, CGFloat)?
    /// Send a drawing command to both the board (keeps the full lesson) and the on-screen sketch layer.
    func draw(_ fn: String, _ args: Any...) { board.callArgs(fn, args); canvas.callArgs(fn, args) }

    /// Where the on-screen sketch goes: where Claude asked, or the side away from the mouse.
    func canvasRect() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { s in shot.map { $0.screenFrame == s.frame } ?? false }
            ?? NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main!
        var vf = screen.visibleFrame
        vf.size.height -= 70                       // stay clear of the caption bar at the top
        var w = min(max(vf.width * 0.5, 480), 860)
        var center: NSPoint?
        if let h = canvasHint, let s = shot {
            center = s.toScreen(h.0, h.1)
            if h.2 > 0 { w = min(max(h.2 * s.scale, 400), vf.width * 0.7) }
        }
        let h = min(w * 560 / 960 + 44, vf.height - 16)
        var x = center.map { $0.x - w / 2 } ?? (mouse.x > vf.midX ? vf.minX + 24 : vf.maxX - w - 24)
        var y = center.map { $0.y - h / 2 } ?? (vf.midY - h / 2)
        x = max(vf.minX + 8, min(x, vf.maxX - w - 8))
        y = max(vf.minY + 8, min(y, vf.maxY - h - 8))
        return NSRect(x: round(x), y: round(y), width: round(w), height: round(h))
    }
    let listener = Listener()
    let voice = Voice()
    let claude: BrainBridge = backendChoice == "opencode" ? OpenCodeBridge() : ClaudeBridge()

    // Cursor motion
    var pos = NSEvent.mouseLocation
    var pointTarget: NSPoint?
    var strokes: [Stroke] = []

    // Hotkey (hold the talk keys)
    var holdStart: Date?
    var holdBlocked = false

    // "Record my own shortcut…": remember the biggest set of keys held, save it when they're all let go.
    var recordingKeys = false
    var recordedKeys: CGEventFlags = []
    var recordStart = Date()
    @objc func startRecordingKeys() {
        holdStart = nil; if listener.isRunning { listener.cancel() }
        recordingKeys = true; recordedKeys = []; recordStart = Date()
        topBar.show(.idle, "Hold the keys you want for talking (for example fn + Control), then let go.")
    }
    func recordKeys(_ mods: CGEventFlags) {
        if mods.rawValue & ~recordedKeys.rawValue != 0 { recordedKeys.formUnion(mods) }
        if !mods.isEmpty { return }
        if recordedKeys.isEmpty {
            if Date().timeIntervalSince(recordStart) > 15 { recordingKeys = false; topBar.show(.idle, "Shortcut not changed."); topBar.hide(after: 3) }
            return
        }
        recordingKeys = false
        let count = [CGEventFlags.maskSecondaryFn, .maskControl, .maskAlternate, .maskShift, .maskCommand].filter { recordedKeys.contains($0) }.count
        if count < 2 {
            topBar.show(.idle, "Please use at least two keys together, like fn + Control. Shortcut not changed.")
        } else {
            talkKeys = recordedKeys
            rebuildMenu()
            topBar.show(.idle, "Done. Now hold \(talkLabel) to talk.")
        }
        topBar.hide(after: 4)
    }
    @objc func pickTalkKeys(_ s: NSMenuItem) {
        talkKeys = CGEventFlags(rawValue: s.representedObject as! UInt64)
        rebuildMenu()
        topBar.show(.idle, "Now hold \(talkLabel) to talk."); topBar.hide(after: 3)
    }

    // Laser pointer while you hold the keys
    var laserLive: [(NSPoint, Date)] = []
    var laserAll: [NSPoint] = []
    var listenShot: Shot?
    var listenGen = 0

    // History
    var lessonId = UUID().uuidString
    var record: [String: Any]?

    // A short "hmm, let me look" while thinking
    var ackPlaying = false
    var pendingPlay = false

    // Current answer
    var gen = 0
    var steps: [Step] = []
    var playIdx = 0
    var playing = false
    var streamDone = true
    var shot: Shot?
    /// A sentence inside a chunk of speech: its number in the step (1-based), and where it starts / how long it is (0...1).
    struct Cue { let k: Int; let start: Double; let part: Double }
    struct Utter { let step: Int; let text: String; let first: Bool; let cues: [Cue] }
    var utters: [Utter] = []
    var audio: [Int: Data?] = [:]
    var audioWaiters: [Int: (Data?) -> Void] = [:]
    var audioAsked: Set<Int> = []
    var busy = false
    /// The piece of speech playing right now: when it started, how long it is, and which characters of the step it covers.
    var speakInfo: (start: Date, secs: Double, offset: Int, length: Int)?
    var spokenEnd = 0

    func applicationDidFinishLaunching(_ n: Notification) {
        setupMenu()
        requestPermissions()
        signal(SIGPIPE, SIG_IGN)
        _ = Sounds.shared
        // Without this, macOS "App Nap" slows Sulehri and its voice down because it has no Dock icon.
        napBlocker = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleSystemSleepDisabled],
                                                           reason: "Sulehri speaks and draws in real time")
        // Testing hook (off unless `defaults write com.umer.sulehri testHook -bool true`):
        // post "com.umer.sulehri.ask" with {"text": ...} to ask a question without speaking.
        if setting("testHook", false) { DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.umer.sulehri.ask"), object: nil, queue: .main) { [weak self] n in
            if let t = n.userInfo?["text"] as? String { self?.ask(t) }
        }
        // Post "com.umer.sulehri.snap" with {"path": ...} to save a picture of the screen WITH Sulehri's own
        // drawings in it (they are normally hidden from screen capture). Used for portfolio screenshots.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.umer.sulehri.snap"), object: nil, queue: .main) { n in
            guard let path = n.userInfo?["path"] as? String else { return }
            tlog("snap: screen access \(CGPreflightScreenCaptureAccess()) -> \(path)")
            let wins = NSApp.windows.map { ($0, $0.sharingType) }
            wins.forEach { $0.0.sharingType = .readOnly }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                DispatchQueue.global().async {
                    // Optional {"rect": "x,y,w,h"} (points, from the top-left of the screen) captures only that part.
                    let rect = n.userInfo?["rect"] as? String
                    runTool("/usr/sbin/screencapture", ["-x"] + (rect.map { ["-R", $0] } ?? []) + ["-t", "png", path])
                    DispatchQueue.main.async { wins.forEach { $0.0.sharingType = $0.1 }; tlog("snap: saved \(FileManager.default.fileExists(atPath: path))") }
                }
            }
        }
        // Post "com.umer.sulehri.stop" to stop the current answer.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.umer.sulehri.stop"), object: nil, queue: .main) { [weak self] _ in
            self?.stopAnswer(); self?.topBar.hide()
        }
        // Post "com.umer.sulehri.listen" with {"on": "1"} / {"on": "0"} to start / stop listening, like holding the talk keys.
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("com.umer.sulehri.listen"), object: nil, queue: .main) { [weak self] n in
            guard let self = self else { return }
            if n.userInfo?["on"] as? String == "1" { if !self.listener.isRunning { self.startListening() } }
            else if self.listener.isRunning { self.stopListening() }
        } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.claude.warm() }   // ready before the first question
        voice.onReady = { [weak self] in self?.voice.warmAcks() }
        voice.start()
        listener.onPartial = { [weak self] t in
            self?.topBar.show(.listening, t.isEmpty ? "Listening…" : t)
            self?.earlySearch(t)
        }
        topBar.view.onClick = { [weak self] in
            guard let self = self else { return }
            if self.busy || self.playing { self.interrupt() }
        }
        topBar.view.onBoard = { [weak self] in self?.board.toggle() }
        topBar.recall = { [weak self] in self?.steps.map { $0.say }.joined(separator: " ") ?? "" }
        board.onMessage = { [weak self] m in self?.boardMessage(m) }
        board.call("setChat", setting("chatOpen", false))
        refreshColors(force: true)
        cursor.orderFrontRegardless()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)

        if !claude.isAvailable {
            topBar.show(.idle, backendChoice == "opencode"
                ? "I can't find OpenCode. Install it from opencode.ai and sign in once."
                : "I can't find Claude Code. Install it and run claude once to log in.")
        } else if !CGPreflightScreenCaptureAccess() {
            // macOS only applies Screen Recording after the app restarts.
            topBar.show(.idle, "Please allow Screen Recording for Sulehri in System Settings, then choose ✨ → Restart Sulehri.")
            topBar.hide(after: 15)
        } else {
            topBar.show(.idle, "Hi, I'm Sulehri. Hold \(talkLabel) and ask me anything.")
            topBar.hide(after: 6)
        }
    }

    func applicationWillTerminate(_ n: Notification) { saveRecord(); voice.shutdown(); claude.shutdown() }

    // MARK: Every frame

    /// While Sulehri still has words to say, the `mac` helper waits before clicking or typing,
    /// so you hear "I'll click Add" and then see it happen.
    let voiceState = supportDir.appendingPathComponent("voice.json")
    let actedFile = supportDir.appendingPathComponent("acted")
    var stepStarted = 0, stepFinished = 0     // 1-based step numbers
    var lastState = ""
    var frame = 0
    var lastActed: Date?
    var actedCheck = 0
    func updateSpeakingFlag() {
        // Tell the `mac` helper where the voice is, so it acts at the right moment:
        // "after" steps → act once the sentence is finished; "with" steps → act as soon as it starts.
        let mode = steps.last?.sync ?? "after"
        let st = "{\"busy\":\(busy),\"parsed\":\(steps.count),\"started\":\(stepStarted),\"finished\":\(stepFinished),\"mode\":\"\(mode)\"}"
        if st != lastState {
            lastState = st
            try? st.write(to: voiceState, atomically: true, encoding: .utf8)
        }
        // When Sulehri clicks or types, the screen changes: fade the old marks.
        actedCheck += 1
        if actedCheck % 6 == 0, let d = (try? FileManager.default.attributesOfItem(atPath: actedFile.path))?[.modificationDate] as? Date,
           d != lastActed {
            if lastActed != nil {
                strokes.removeAll { $0.step < stepStarted - 1 }
                ink.fadeOld(before: Int.max, delay: 0.7)
            }
            lastActed = d
        }
    }

    func tick() {
        let now = Date()
        checkHotkey(now)
        updateSpeakingFlag()

        // Live screen drawing: buddy flies to the stroke, then traces it.
        if let s = strokes.first {
            let fly = 0.45
            let t = now.timeIntervalSince(s.start)
            if t < fly {
                pointTarget = s.points.first
            } else {
                let k = min(1, (t - fly) / s.duration)
                let e = 1 - pow(1 - k, 2)
                CATransaction.begin(); CATransaction.setDisableActions(true)
                if let a = s.apply { a(CGFloat(e)) } else { s.layer.strokeEnd = CGFloat(e) }
                CATransaction.commit()
                let p = s.points[min(s.points.count - 1, Int(Double(s.points.count - 1) * e))]
                pointTarget = p
                pos = p
                if k >= 1 {
                    if let l = s.labelLayer { CATransaction.begin(); CATransaction.setAnimationDuration(0.3); l.opacity = 1; CATransaction.commit() }
                    strokes.removeFirst()
                    if let next = strokes.first { next.start = now.addingTimeInterval(0.15) }
                }
            }
        }

        let mouse = NSEvent.mouseLocation
        if listener.isRunning {
            if laserLive.last.map({ hypot($0.0.x - mouse.x, $0.0.y - mouse.y) > 1 }) ?? true {
                laserLive.append((mouse, now)); laserAll.append(mouse)
            }
        }
        if !laserLive.isEmpty {
            laserLive.removeAll { now.timeIntervalSince($0.1) > 0.9 }
            ink.laser(laserLive.map { $0.0 }, around: mouse)
        }
        let goal = pointTarget ?? NSPoint(x: mouse.x + 12, y: mouse.y - 14)
        let k: CGFloat = pointTarget == nil ? 0.45 : 0.16
        pos.x += (goal.x - pos.x) * k
        pos.y += (goal.y - pos.y) * k
        cursor.place(tip: pos)
        cursor.view.phase += 0.05
        topBar.view.phase += 0.05
        frame += 1
        if cursor.view.mode != .idle, frame % 2 == 0 { cursor.view.needsDisplay = true }
        // The meter in the top bar follows the microphone while you talk, and the voice while Sulehri talks.
        let tv = topBar.view
        if topBar.alphaValue > 0, tv.mode == .idle, frame % 8 == 0 { tv.needsDisplay = true }   // the face blinks
        if topBar.alphaValue > 0, tv.mode != .idle {
            let target = CGFloat(min(1, listener.isRunning ? listener.level * 9 : voice.level * 3.2))
            tv.level += (target - tv.level) * (target > tv.level ? 0.5 : 0.18)
            if let si = speakInfo, tv.mode == .speaking {
                let f = min(1, max(0, (now.timeIntervalSince(si.start) + 0.12) / max(0.2, si.secs)))
                tv.spoken = si.offset + Int(Double(si.length) * f)
            }
            if frame % 2 == 0 { tv.setNeedsDisplay(NSRect(x: 0, y: 0, width: TopBarView.textX, height: tv.bounds.height)) }
            if frame % 6 == 0, tv.mode == .speaking { tv.needsDisplay = true }
        }
    }

    // Hold the talk keys (default fn + Control, and nothing else) to talk. No extra permissions needed.
    func checkHotkey(_ now: Date) {
        let f = CGEventSource.flagsState(.combinedSessionState)
        let mods = f.intersection(talkModifierMask)
        if recordingKeys { recordKeys(mods); return }
        let held = mods == talkKeys
        let sinceKey = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown)
        if held {
            if holdStart == nil {
                holdStart = now; holdBlocked = false
                if busy || playing || ackPlaying { interrupt() }
            }
            let heldFor = now.timeIntervalSince(holdStart!)
            // A key was pressed during the hold: it's some other shortcut, not for us.
            if sinceKey < heldFor - 0.05 {
                if listener.isRunning { listener.cancel(); topBar.hide(); cursor.view.mode = busy ? .speaking : .idle }
                holdBlocked = true
                return
            }
            if !holdBlocked && !listener.isRunning && heldFor > 0.2 { startListening() }
        } else if holdStart != nil {
            holdStart = nil
            if listener.isRunning { stopListening() }
        }

        // Hold Control alone = eraser. Move it over any drawing on the screen to rub it out.
        let ctrlOnly = mods == .maskControl
        if ctrlOnly {
            if eraseStart == nil { eraseStart = now; eraseBlocked = false }
            let heldFor = now.timeIntervalSince(eraseStart!)
            if sinceKey < heldFor - 0.05 { eraseBlocked = true }          // Control+C and friends: not for us
            let somethingDrawn = ink.hasMarks || (canvas.panel.isVisible && canvas.panel.alphaValue > 0.3)
            erasing = !eraseBlocked && heldFor > 0.3 && somethingDrawn
        } else {
            eraseStart = nil; erasing = false
        }
        if erasing {
            let m = NSEvent.mouseLocation
            eraser.follow(m)
            if ink.erase(at: m, radius: EraserView.radius) > 0 { Sounds.shared.play(.erase, volume: 0.35, gap: 0.08) }
            let cf = canvas.panel.frame
            if canvas.panel.isVisible, frame % 2 == 0, cf.insetBy(dx: -EraserView.radius, dy: -EraserView.radius).contains(m) {
                canvas.call("eraseAt", m.x - cf.minX, cf.maxY - m.y, EraserView.radius)
            }
        } else if eraser.isVisible {
            eraser.orderOut(nil)
        }
    }

    /// Stop everything right away: talking, thinking, and any clicking/typing on the Mac.
    func interrupt() {
        stopAnswer()
        strokes = []
        topBar.show(.idle, "Stopped. Keep holding to tell me what to do instead.")
        topBar.hide(after: 3)
        Sounds.shared.play(.stop)
    }

    // MARK: Listening

    func startListening() {
        stopAnswer()
        // Take the screenshot now, while you're looking at the thing you're asking about.
        listenGen += 1
        let lg = listenGen
        listenShot = nil
        laserAll = []; laserLive = []
        DispatchQueue.global().async {
            let shot = takeScreenshot()
            DispatchQueue.main.async { if lg == self.listenGen { self.listenShot = shot } }
        }
        do {
            try listener.start()
            cursor.view.mode = .listening
            topBar.show(.listening, "Listening…")
            Sounds.shared.play(.listen)
        } catch {
            holdBlocked = true
            topBar.show(.idle, "I can't hear you. Allow Microphone and Speech Recognition in System Settings → Privacy & Security.")
            topBar.hide(after: 8)
        }
    }

    func stopListening() {
        topBar.show(.listening, listener.transcript.isEmpty ? "…" : listener.transcript)
        listener.stop { [weak self] text in
            guard let self = self else { return }
            if text.isEmpty {
                self.cursor.view.mode = .idle
                self.topBar.show(.idle, "I didn't hear anything. Hold \(talkLabel) while you talk.")
                self.topBar.hide(after: 3)
                Sounds.shared.play(.error, volume: 0.4)
            } else {
                Sounds.shared.play(.sent, volume: 0.45)
                self.ask(text, shot: self.listenShot, trail: self.laserAll)
            }
        }
    }

    // MARK: Colors from the wallpaper

    var wallTheme: WallTheme?
    var wallStamp = ""
    /// Reads the wallpaper's colors (again, if the wallpaper changed) and applies them everywhere.
    func refreshColors(force: Bool = false) {
        draw("setThemeMode", colorMode)
        guard colorMode == "wallpaper" else {
            if wallTheme != nil || force { wallTheme = nil; wallStamp = ""; Palette.reset(); repaint() }
            return
        }
        guard let url = currentWallpaperURL() else { return }
        let mod = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        let stamp = "\(url.path)|\(mod?.timeIntervalSince1970 ?? 0)"
        guard force || stamp != wallStamp else { return }
        wallStamp = stamp
        DispatchQueue.global(qos: .utility).async {
            guard let t = makeWallTheme(from: url) else { return }
            DispatchQueue.main.async {
                guard colorMode == "wallpaper", self.wallStamp == stamp else { return }
                self.wallTheme = t
                Palette.apply(t)
                tlog("colors from wallpaper \(url.lastPathComponent): accent \(t.vars["--acc"] ?? "?"), background \(t.vars["--bg"] ?? "?")")
                self.draw("applyWallTheme", ["vars": t.vars, "backdrop": t.backdrop, "dark": t.dark, "swatches": t.swatches])
                self.repaint()
            }
        }
    }
    func repaint() { cursor.view.needsDisplay = true; topBar.view.needsDisplay = true }

    // MARK: Early web search (starts while you are still talking)

    var early: (text: String, result: String?, done: Bool)?
    var earlyWaiter: ((String?) -> Void)?
    func earlySearch(_ partial: String) {
        guard partial.split(separator: " ").count >= 4, needsSearch(partial) else { return }
        if let e = early, !e.done { return }                     // one at a time
        if let e = early, partial.hasPrefix(e.text), e.result != nil { return }   // still the same question
        early = (partial, nil, false)
        tlog("early search: \(partial)")
        quickSearch(partial) { [weak self] r in
            guard let self = self, var e = self.early, e.text == partial else { return }
            e.result = r; e.done = true; self.early = e
            tlog("early search done (\(r == nil ? "no" : "has") results)")
            if let w = self.earlyWaiter { self.earlyWaiter = nil; w(r) }
        }
    }
    /// Use the early search if it was about the same question; otherwise search now.
    func searchFor(_ question: String, _ cb: @escaping (String?) -> Void) {
        if let e = early, question.lowercased().hasPrefix(e.text.lowercased().prefix(max(12, e.text.count * 2 / 3))) {
            early = nil
            if e.done, e.result != nil { cb(e.result); return }
            if !e.done {
                earlyWaiter = cb
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in   // don't wait forever
                    if let w = self?.earlyWaiter { self?.earlyWaiter = nil; w(nil) }
                }
                return
            }
        }
        early = nil
        quickSearch(question, cb)
    }

    // MARK: Asking

    func ask(_ question: String, shot given: Shot? = nil, trail: [NSPoint] = []) {
        refreshColors()   // follow the wallpaper if it changed
        stopAnswer()
        voice.clearPrefetch()
        gen += 1
        let g = gen
        busy = true
        steps = []; utters = []; playIdx = 0; playing = false; streamDone = false
        synthCursor = 0; synthBusy = false
        stepStarted = 0; stepFinished = 0
        audio = [:]; audioWaiters = [:]; audioAsked = []
        cursor.view.mode = .thinking
        topBar.show(.thinking, "Looking at your screen…")
        board.call("addUser", question)
        draw("newAnswer")
        useBoard = false; canvasHint = nil
        tlog("ask: \(question)", reset: true)
        record = ["question": question, "title": "", "theme": "", "steps": [String](), "visual": "",
                  "time": Date().timeIntervalSince1970]
        // Say a short "hmm, let me look" right away, like a person would.
        ackPlaying = true; pendingPlay = false
        voice.playAck(isQuestion: isQuestion(question)) { [weak self] in
            guard let self = self, g == self.gen else { return }
            self.ackPlaying = false
            if self.pendingPlay { self.pendingPlay = false; self.playNext() }
        }

        // The screenshot and a quick web search run at the same time.
        var web: String?
        var searching = needsSearch(question)
        var shotReady = false
        var shot: Shot?
        var laser: (String, String)?
        if searching { topBar.show(.thinking, "Checking the internet…") }
        func go() {
            guard g == self.gen, shotReady, !searching else { return }
            self.shot = shot
            self.topBar.show(.thinking, "Thinking about how to explain this…")
            self.send(question, shot: shot, laser: laser, web: web, g: g)
        }
        if searching { searchFor(question) { r in tlog("search done (\(r == nil ? "no" : "has") results)"); web = r; searching = false; go() } }
        DispatchQueue.global().async {
            let s = given ?? takeScreenshot()
            let l = s.flatMap { laserImage($0, trail: trail) }
            DispatchQueue.main.async { tlog("screenshot ready"); shot = s; laser = l; shotReady = true; go() }
        }
    }

    func send(_ question: String, shot: Shot?, laser: (String, String)?, web: String?, g: Int) {
        tlog("sent to Claude")
        claude.ask(question, shot: shot, laser: laser, web: web, onEvent: { ev in
            guard g == self.gen else { return }
            self.handle(ev)
        }, onStatus: { st in
            guard g == self.gen else { return }
            tlog("tool: \(st)")
            if !self.playing { self.topBar.show(.thinking, st) }
            self.board.call("status", st)
        }, onDone: { err in
            guard g == self.gen else { return }
            tlog("Claude finished\(err.map { ": " + $0 } ?? "")")
            self.streamDone = true
            if let err = err {
                self.board.call("sysMsg", err)
                if self.steps.isEmpty { self.fail(err); return }
            }
            if !self.playing { self.playNext() }
        })
    }

    func handle(_ ev: ReplyEvent) {
        switch ev {
        case .title(let t): board.call("setTitle", t); record?["title"] = t
        case .theme(let t): draw("setTheme", t); record?["theme"] = t
        case .useBoard:
            useBoard = true
            canvas.hideOverlay()
        case .canvas(let x, let y, let w):
            canvasHint = (x, y, w)
            if canvas.panel.isVisible { canvas.showOverlay(in: canvasRect()) }
        case .visual(let html):
            tlog("visual arrived (\(html.count) chars)")
            useBoard = true
            canvas.hideOverlay()
            board.call("setVisual", html); record?["visual"] = html
            if autoBoard { board.show() }
        case .earlySay(let t):
            // The words of the next step are complete but Claude is still writing its drawing: start making the voice now.
            guard !synthBusy, synthCursor >= utters.count,
                  let first = makeUtters(step: steps.count, say: t).first, !first.text.isEmpty else { break }
            tlog("early voice for step \(steps.count + 1)")
            voice.prefetch(first.text)
        case .step(let s):
            tlog("step \(steps.count + 1) arrived (\(s.say.split(separator: " ").count) words, \(s.marks.count) marks)")
            steps.append(s)
            record?["steps"] = steps.map { $0.say }
            if !s.draw.isEmpty { record?["visual"] = boardSVG() }
            board.call("addStep", steps.count, s.say)
            utters += makeUtters(step: steps.count - 1, say: s.say)
            if !s.draw.isEmpty {
                draw("addDraw", steps.count, s.draw)
            }
            pumpSynth()   // keep making audio ahead, in order, so there are no gaps
            if !playing { playNext() }
        }
    }

    /// Splits a step into sentences (for timing the drawing) and groups them into chunks of speech.
    /// A whole step is spoken as one piece of audio, so there are no pauses between its sentences.
    /// Only the very first sentence of the lesson is on its own, so Sulehri starts talking quickly.
    func makeUtters(step: Int, say: String) -> [Utter] {
        var sentences: [String] = []
        say.enumerateSubstrings(in: say.startIndex..., options: .bySentences) { sub, _, _, _ in
            if let t = sub?.trimmingCharacters(in: .whitespaces), !t.isEmpty { sentences.append(t) }
        }
        guard !sentences.isEmpty else { return [Utter(step: step, text: "", first: true, cues: [Cue(k: 1, start: 0, part: 1)])] }
        func words(_ t: String) -> Int { t.split(separator: " ").count }
        var groups: [[Int]] = [[]]
        var count = 0
        for (i, t) in sentences.enumerated() {
            let n = words(t)
            let quickStart = step == 0 && groups.count == 1 && count >= 4      // first words of the lesson: speak them right away
            if !groups[groups.count - 1].isEmpty, quickStart || count + n > 34 { groups.append([]); count = 0 }
            groups[groups.count - 1].append(i); count += n
        }
        return groups.enumerated().map { gi, idx in
            let texts = idx.map { sentences[$0] }
            let total = Double(max(1, texts.reduce(0) { $0 + $1.count }))
            var before = 0.0
            var cues: [Cue] = []
            for (j, t) in texts.enumerated() {
                cues.append(Cue(k: idx[j] + 1, start: before / total, part: Double(t.count) / total))
                before += Double(t.count)
            }
            return Utter(step: step, text: texts.joined(separator: " "), first: gi == 0, cues: cues)
        }
    }

    var synthCursor = 0
    var synthBusy = false
    /// Make audio for every sentence in order, one after another, as far ahead as possible.
    func pumpSynth() {
        guard !synthBusy, synthCursor < utters.count else { return }
        let i = synthCursor
        synthCursor += 1
        let g = gen
        let text = utters[i].text
        if text.isEmpty { deliver(i, nil); pumpSynth(); return }
        synthBusy = true
        tlog("  synth \(i) start")
        voice.synth(text) { data in
            guard g == self.gen else { return }
            tlog("  synth \(i) done")
            self.synthBusy = false
            self.deliver(i, data)
            self.pumpSynth()
        }
    }
    func deliver(_ i: Int, _ data: Data?) {
        audio[i] = .some(data)
        if let w = audioWaiters.removeValue(forKey: i) { w(data) }
    }
    func fetchAudio(_ i: Int) { pumpSynth() }

    func withAudio(_ i: Int, _ cb: @escaping (Data?) -> Void) {
        if let d = audio[i] { cb(d); return }
        audioWaiters[i] = cb
        fetchAudio(i)
    }

    func playNext() {
        if ackPlaying { pendingPlay = true; return }
        if playIdx < utters.count { playUtter(playIdx) }
        else if streamDone { finishAnswer() }
        else {
            tlog("WAITING for next step from Claude")
            playing = false
            cursor.view.mode = .thinking
            if steps.isEmpty { topBar.show(.thinking, "Thinking about how to explain this…") }
        }
    }

    func playUtter(_ i: Int) {
        playing = true
        let g = gen
        let u = utters[i]
        let s = steps[u.step]
        cursor.view.mode = .speaking
        if u.first {
            stepStarted = u.step + 1
            draw("speakStep", u.step + 1)
            topBar.show(.speaking, s.say, counter: "\(u.step + 1)/\(max(steps.count, u.step + 1))\(streamDone ? "" : "+")")
            topBar.view.spoken = 0; speakInfo = nil; spokenEnd = 0
            if s.marks.isEmpty, strokes.isEmpty { pointTarget = nil }
        }
        withAudio(i) { data in
            guard g == self.gen else { return }
            // Drawings go right on the screen. The board window opens only for very complex lessons.
            if u.first, !s.draw.isEmpty {
                if self.useBoard { if autoBoard { self.board.show() } } else { self.canvas.showOverlay(in: self.canvasRect()) }
            }
            let secs = data.map { Double(max(0, $0.count - 44)) / 48000.0 } ?? Double(u.text.split(separator: " ").count) * 0.45
            // Read-along: which part of the step's text this piece of speech covers.
            let sayNS = s.say as NSString
            let from = min(self.spokenEnd, sayNS.length)
            var part = sayNS.range(of: u.text, options: [], range: NSRange(location: from, length: sayNS.length - from))
            if part.location == NSNotFound { part = NSRange(location: from, length: min((u.text as NSString).length, sayNS.length - from)) }
            self.speakInfo = (Date(), secs, part.location, part.length)
            self.spokenEnd = part.location + part.length
            // While each sentence is being said, draw what it talks about (on the screen or the board) and make its marks.
            for c in u.cues {
                let fire = {
                    self.draw("cue", u.step + 1, c.k, Int(secs * c.part * 1000))
                    let marks = s.marks.filter { $0.at == c.k || (c.k == 1 && $0.at < 1) }
                    guard !marks.isEmpty else { return }
                    self.strokes.removeAll { $0.step < u.step }
                    self.ink.fadeOld(before: u.step)
                    guard let shot = self.shot else { return }
                    var start = Date().addingTimeInterval(0.05)
                    for m in marks {
                        if let st = self.ink.make(m, shot: shot, start: start, step: u.step) {
                            st.step = u.step
                            self.strokes.append(st); start = start.addingTimeInterval(0.4 + st.duration + 0.1)
                        }
                    }
                }
                if c.start < 0.01 { fire() } else {
                    DispatchQueue.main.asyncAfter(deadline: .now() + secs * c.start) {
                        guard g == self.gen, self.playIdx == i else { return }
                        fire()
                    }
                }
            }
            let endOfStep = i + 1 >= self.utters.count || self.utters[i + 1].first
            let finish = {
                self.speakInfo = nil
                self.topBar.view.spoken = self.spokenEnd
                if endOfStep { self.stepFinished = u.step + 1 }
                DispatchQueue.main.asyncAfter(deadline: .now() + (endOfStep ? 0.3 : 0.08)) {
                    guard g == self.gen else { return }
                    self.playIdx += 1
                    self.playNext()
                }
            }
            tlog("play \(i) (step \(u.step + 1), \(u.cues.count) sentence(s), \(String(format: "%.1f", secs))s): \(u.text.prefix(40))")
            if u.text.isEmpty { finish() } else { self.voice.play(data, text: u.text, done: { tlog("play \(i) end"); finish() }) }
        }
    }

    /// The whole drawing so far, as one SVG (for history).
    func boardSVG() -> String {
        var out = "<svg viewBox=\"0 0 960 560\">"
        for (n, st) in steps.enumerated() where !st.draw.isEmpty { out += "<g data-step=\"\(n + 1)\">\(st.draw)</g>" }
        return out + "</svg>"
    }

    /// Save the answer to this lesson's history file.
    func saveRecord() {
        guard let r = record else { return }
        record = nil
        guard !((r["steps"] as? [String]) ?? []).isEmpty else { return }
        let id = lessonId, sid = claude.sessionId
        DispatchQueue.global().async { History.append(lesson: id, session: sid, answer: r) }
    }

    func finishAnswer() {
        saveRecord()
        let g = gen
        playing = false; busy = false
        cursor.view.mode = .idle
        board.call("finish")
        Sounds.shared.play(.done, volume: 0.45)
        canvas.hideOverlay(after: 25)     // leave the sketch up for a while, then fade it away
        topBar.show(.idle, "Done. Hold \(talkLabel) to ask me more.")
        topBar.hide(after: 4)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard g == self.gen else { return }
            self.pointTarget = nil
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            guard g == self.gen else { return }
            self.ink.clear()
        }
    }

    func fail(_ msg: String) {
        saveRecord()
        busy = false; playing = false
        cursor.view.mode = .idle
        Sounds.shared.play(.error, volume: 0.45)
        topBar.show(.idle, "Sorry: \(msg)")
        topBar.hide(after: 8)
        board.call("finish")
    }

    /// Stop whatever Sulehri is doing right now.
    func stopAnswer() {
        saveRecord()
        gen += 1
        claude.cancel()
        voice.stop()
        strokes = []
        speakInfo = nil
        ink.clear(fade: true)
        pointTarget = nil
        if busy { board.call("finish") }
        canvas.hideOverlay()
        busy = false; playing = false
        ackPlaying = false; pendingPlay = false
        cursor.view.mode = .idle
    }

    func boardMessage(_ m: [String: Any]) {
        switch m["type"] as? String {
        case "ask": if let q = m["text"] as? String { ask(q) }
        case "new": newLesson()
        case "history": board.call("showHistory", History.list())
        case "openLesson":
            guard let id = m["id"] as? String, let l = History.load(id) else { return }
            stopAnswer()
            lessonId = id
            claude.switchSession(l["session"] as? String)   // keep talking where you left off
            board.call("loadLesson", l)
        case "deleteLesson":
            if let id = m["id"] as? String {
                History.delete(id)
                if id == lessonId { lessonId = UUID().uuidString; claude.switchSession(nil) }
                board.call("showHistory", History.list())
            }
        case "chat": defaults.set(m["open"] as? Bool ?? false, forKey: "chatOpen")
        case "theme":
            let bg: [String: (UInt32, Bool)] = ["spring": (0xFBF6EC, false), "ivory": (0xF3ECDE, false),
                                                "riviera": (0x122A43, true), "night": (0x1C1E22, true)]
            if m["theme"] as? String == "wallpaper", let w = wallTheme {
                board.panel.backgroundColor = w.bg.color
                board.panel.appearance = NSAppearance(named: w.dark ? .darkAqua : .aqua)
            } else if let t = m["theme"] as? String, let v = bg[t] {
                board.panel.backgroundColor = NSColor(hex: v.0)
                board.panel.appearance = NSAppearance(named: v.1 ? .darkAqua : .aqua)
            }
        case "replay":
            guard !busy, let t = m["text"] as? String else { return }
            gen += 1
            let g = gen
            cursor.view.mode = .speaking
            topBar.show(.speaking, t)
            voice.synth(t) { data in
                guard g == self.gen else { return }
                self.voice.play(data, text: t) {
                    guard g == self.gen else { return }
                    self.cursor.view.mode = .idle; self.topBar.hide(after: 1)
                }
            }
        default: break
        }
    }

    // MARK: Menu

    func setupMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Sulehri")
        rebuildMenu()
    }

    func item(_ title: String, _ action: Selector?, key: String = "", on: Bool = false, value: Any? = nil) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: key)
        it.target = self; it.state = on ? .on : .off; it.representedObject = value
        return it
    }

    func rebuildMenu() {
        let m = NSMenu()
        m.addItem(withTitle: "Hold \(talkLabel) to talk", action: nil, keyEquivalent: "")
        m.addItem(withTitle: "Hold ⌃ Control to erase drawings", action: nil, keyEquivalent: "")
        m.addItem(item("Show board", #selector(showBoard), key: "b"))
        m.addItem(.separator())

        let voices = NSMenu()
        for (group, list) in elevenVoices {
            voices.addItem(withTitle: group, action: nil, keyEquivalent: "")
            for (name, id) in list {
                voices.addItem(item("   " + name, #selector(pickElevenVoice(_:)), on: elVoice == id, value: id))
            }
            voices.addItem(.separator())
        }
        let backups = NSMenu()
        backups.addItem(withTitle: "Female", action: nil, keyEquivalent: "")
        for (name, id) in [("Heart — warm, natural (US)", "af_heart"), ("Bella — bright (US)", "af_bella"),
                           ("Nicole — soft, calm (US)", "af_nicole"), ("Emma — British", "bf_emma")] {
            backups.addItem(item("   " + name, #selector(pickVoice(_:)), on: voiceChoice == id, value: id))
        }
        backups.addItem(.separator())
        backups.addItem(withTitle: "Male", action: nil, keyEquivalent: "")
        for (name, id) in [("Michael — friendly (US)", "am_michael"), ("Fenrir — deep (US)", "am_fenrir"),
                           ("Puck — lively (US)", "am_puck"), ("George — British", "bm_george")] {
            backups.addItem(item("   " + name, #selector(pickVoice(_:)), on: voiceChoice == id, value: id))
        }
        let bi = NSMenuItem(title: "Backup voice (Kokoro)", action: nil, keyEquivalent: ""); bi.submenu = backups
        voices.addItem(bi)
        let vi = NSMenuItem(title: "Voice (ElevenLabs)", action: nil, keyEquivalent: ""); vi.submenu = voices; m.addItem(vi)

        let keys = NSMenu()
        let presets: [CGEventFlags] = [[.maskSecondaryFn, .maskControl], [.maskControl, .maskAlternate],
                                       [.maskAlternate, .maskCommand], [.maskControl, .maskShift], [.maskSecondaryFn, .maskAlternate]]
        for p in presets {
            keys.addItem(item(keysLabel(p), #selector(pickTalkKeys(_:)), on: talkKeys == p, value: p.rawValue))
        }
        if !presets.contains(talkKeys) {
            keys.addItem(item(keysLabel(talkKeys) + " (my own)", nil, on: true))
        }
        keys.addItem(.separator())
        keys.addItem(item("Record my own shortcut…", #selector(startRecordingKeys)))
        let ki = NSMenuItem(title: "Talk shortcut", action: nil, keyEquivalent: ""); ki.submenu = keys; m.addItem(ki)

        let speeds = NSMenu()
        for (name, v) in [("Very slow", 0.75), ("Slow", 0.85), ("Relaxed", 0.95), ("Normal", 1.05), ("Fast", 1.2), ("Very fast", 1.4)] {
            speeds.addItem(item(name, #selector(pickSpeed(_:)), on: abs(speedChoice - v) < 0.01, value: v))
        }
        let si = NSMenuItem(title: "Speaking speed", action: nil, keyEquivalent: ""); si.submenu = speeds; m.addItem(si)

        let brains = NSMenu()
        brains.addItem(item("Claude Code — your plan", #selector(pickBackend(_:)), on: backendChoice == "claude", value: "claude"))
        brains.addItem(item("OpenCode — free models", #selector(pickBackend(_:)), on: backendChoice == "opencode", value: "opencode"))
        let brainItem = NSMenuItem(title: "Brain (Claude Code / OpenCode)", action: nil, keyEquivalent: "")
        brainItem.submenu = brains; m.addItem(brainItem)

        let models = NSMenu()
        if backendChoice == "opencode" {
            if openCodeModelCache == nil { openCodeModelCache = loadOpenCodeModels() }
            for (name, id) in openCodeModelCache! {
                models.addItem(item(name, #selector(pickOpenCodeModel(_:)), on: openCodeModel == id, value: id))
            }
            models.addItem(.separator())
            models.addItem(item("Refresh model list…", #selector(refreshOpenCodeModels)))
        } else {
            for (name, id) in [("Haiku — fastest", "haiku"), ("Sonnet — balanced", "sonnet"), ("Opus — best explanations", "opus")] {
                models.addItem(item(name, #selector(pickModel(_:)), on: modelChoice == id, value: id))
            }
        }
        let mi = NSMenuItem(title: backendChoice == "opencode" ? "Brain (OpenCode model)" : "Brain (Claude model)",
                            action: nil, keyEquivalent: ""); mi.submenu = models; m.addItem(mi)

        m.addItem(item("Think deeper (slower, for hard problems)", #selector(toggleDeepThink), on: deepThink))
        let colors = NSMenu()
        colors.addItem(item("Match my wallpaper", #selector(pickColors(_:)), on: colorMode == "wallpaper", value: "wallpaper"))
        colors.addItem(item("Change with the topic", #selector(pickColors(_:)), on: colorMode == "topic", value: "topic"))
        let ci = NSMenuItem(title: "Colors", action: nil, keyEquivalent: ""); ci.submenu = colors; m.addItem(ci)
        m.addItem(item("Open board automatically", #selector(toggleAutoBoard), on: autoBoard))
        m.addItem(item("Sounds", #selector(toggleSounds), on: soundsOn))
        m.addItem(item("Edit Sulehri's rules (SULEHRI.md)…", #selector(editRules)))
        m.addItem(.separator())
        m.addItem(item("New lesson", #selector(newLesson), key: "n"))
        m.addItem(item("Stop talking", #selector(stopTapped), key: "."))
        m.addItem(.separator())
        m.addItem(item("Restart Sulehri", #selector(restart)))
        m.addItem(withTitle: "Quit Sulehri", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        status.menu = m
    }

    @objc func showBoard() { board.show(); board.panel.makeKeyAndOrderFront(nil) }
    @objc func pickVoice(_ s: NSMenuItem) { voiceChoice = s.representedObject as! String; rebuildMenu(); preview(); voice.warmAcks() }
    @objc func pickElevenVoice(_ s: NSMenuItem) { elVoice = s.representedObject as! String; rebuildMenu(); preview(); voice.warmAcks() }
    @objc func pickSpeed(_ s: NSMenuItem) { speedChoice = s.representedObject as! Double; rebuildMenu(); preview(); voice.warmAcks() }
    @objc func pickModel(_ s: NSMenuItem) { modelChoice = s.representedObject as! String; rebuildMenu(); claude.warm() }
    @objc func pickOpenCodeModel(_ s: NSMenuItem) { openCodeModel = s.representedObject as! String; rebuildMenu() }
    @objc func refreshOpenCodeModels() { openCodeModelCache = nil; rebuildMenu() }
    @objc func pickBackend(_ s: NSMenuItem) {
        guard let b = s.representedObject as? String else { return }
        backendChoice = b
        rebuildMenu()
        restart()   // the bridge is chosen when the app starts
    }
    @objc func toggleDeepThink() { deepThink.toggle(); rebuildMenu(); claude.warm() }
    @objc func toggleAutoBoard() { autoBoard.toggle(); rebuildMenu() }
    @objc func toggleSounds() { soundsOn.toggle(); rebuildMenu(); Sounds.shared.play(.done, volume: 0.45) }
    @objc func pickColors(_ s: NSMenuItem) { colorMode = s.representedObject as! String; rebuildMenu(); refreshColors(force: true) }
    @objc func restart() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "sleep 1; open \"\(Bundle.main.bundlePath)\""]
        try? p.run()
        NSApp.terminate(nil)
    }
    @objc func editRules() { NSWorkspace.shared.open(URL(fileURLWithPath: rulesPath())) }
    @objc func stopTapped() { stopAnswer(); topBar.hide() }
    @objc func newLesson() {
        stopAnswer()
        claude.switchSession(nil)
        lessonId = UUID().uuidString
        board.call("newLesson")
        board.show()
        topBar.show(.idle, "New lesson. What do you want to learn?")
        topBar.hide(after: 3)
    }

    func preview() {
        guard !busy else { return }
        let t = "Hi, I am Sulehri."     // short, to save ElevenLabs credits
        voice.synth(t) { data in self.voice.play(data, text: t) {} }
    }

    func requestPermissions() {
        SFSpeechRecognizer.requestAuthorization { _ in }
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
        // Needed so Sulehri can click and type for you.
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
