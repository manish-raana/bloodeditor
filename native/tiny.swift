// Telegram's TinyASR, for the two speech helpers. It runs on this Mac and needs no network: its model
// sits in the app's Resources, or in the folder BE_MODELS names.
import AVFoundation

struct Word: Encodable { var s: Double; var e: Double; var t: String }
struct Failure: Error { let text: String }

final class Tiny {
    /// What the model in the app understands.
    static let languages = ["en", "es", "it", "pt"]
    /// Said so often in videos that the model was trained to skip some of them; naming them brings them back.
    private static let hints = "Thanks for watching. Thank you for watching. Please like and subscribe. Subscribe to the channel. Hit the bell. See you in the next one. Scratch that. Zoom in. Zoom out. Add a marker here. Stop recording."
    private let models: OpaquePointer

    static func file(_ name: String) -> String {
        let beside = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources").path
        return (ProcessInfo.processInfo.environment["BE_MODELS"] ?? beside) + "/" + name
    }

    /// The language to listen for: the Mac's own when the model knows it, or nil.
    static var language: String? {
        let own = Locale.current.language.languageCode?.identifier ?? "en"
        return languages.contains(own) ? own : nil
    }

    init() throws {
        var why = [CChar](repeating: 0, count: 512)
        guard let m = tinyasr_load_file(Tiny.file("speech.tzf"), Tiny.file("voice.onnx"), &why, why.count) else {
            throw Failure(text: "The speech model couldn't be opened: \(String(cString: why))")
        }
        models = m
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0)
        tinyasr_set_threads(m, UInt32(min(max(cores, 1), 4)))
    }
    deinit { tinyasr_free(models) }

    private struct Said: Decodable { let text: String; let start: Double; let end: Double }
    private static func words(_ list: [Said]) -> [Word] {
        // Line breaks come as words of their own, and a "..." is only its way to say more is coming.
        list.compactMap { w in
            let t = w.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? nil : Word(s: w.start, e: w.end, t: t)
        }
    }

    /// The model often marks a word as over while its last sound still rings, so ends reach on a little,
    /// never into the next word.
    static func stretched(_ words: [Word]) -> [Word] {
        var out = words
        for i in out.indices {
            let w = out[i]
            let end = max(w.e + 0.06, w.s + 0.1 + 0.06 * Double(plain(w.t).count))
            out[i].e = i + 1 < out.count ? max(min(end, out[i + 1].s), w.s + 0.03) : end
        }
        return out
    }

    /// The words of a whole recording, fed by `next`: 16 kHz mono, nil at the end.
    func words(in lang: String, next: () throws -> [Float]?) throws -> [Word] {
        var why = [CChar](repeating: 0, count: 512)
        guard let f = tinyasr_file_new(models, lang, 0, &why, why.count) else { throw Failure(text: String(cString: why)) }
        defer { tinyasr_file_free(f) }
        if lang == "en" { tinyasr_file_set_context(f, Tiny.hints, nil, nil, 0) }
        var out: [Word] = []
        func drain() throws {
            while let json = tinyasr_file_next(f) { out += Tiny.words(try JSONDecoder().decode([Said].self, from: Data(String(cString: json).utf8))) }
        }
        while let pcm = try next() { tinyasr_file_push(f, pcm, pcm.count); try drain() }
        tinyasr_file_finish(f)
        try drain()
        return Tiny.stretched(out)
    }

    /// Someone talking right now. Not safe to use from two threads at once.
    final class Live {
        private let session: OpaquePointer
        private let owner: Tiny
        private(set) var sure: [Word] = []
        private(set) var open: [Word] = []
        /// Everything heard so far, the last words still open to change.
        var words: [Word] { sure + open }

        private struct Event: Decodable { let type: String; let words: [Said]?; let open: [Said]?; let tail: [Said]? }

        init(_ tiny: Tiny, _ lang: String) throws {
            var why = [CChar](repeating: 0, count: 512)
            guard let s = tinyasr_session_new(tiny.models, lang, nil, 0, 0, &why, why.count) else { throw Failure(text: String(cString: why)) }
            session = s
            owner = tiny
            if lang == "en" { tinyasr_session_set_context(s, Tiny.hints, nil, nil, 0) }
        }
        deinit { tinyasr_session_free(session) }

        /// True when the words changed.
        func hear(_ pcm: [Float]) -> Bool { take(tinyasr_session_push(session, pcm, pcm.count)) }
        func finish() { _ = take(tinyasr_session_finish(session)) }

        private func take(_ json: UnsafePointer<CChar>?) -> Bool {
            guard let json, let list = try? JSONDecoder().decode([Event].self, from: Data(String(cString: json).utf8)) else { return false }
            var changed = false
            for e in list {
                switch e.type {
                case "commit": sure += Tiny.words(e.words ?? []); open = []; changed = true
                case "replace": sure = Tiny.words(e.words ?? []); open = []; changed = true
                case "partial": open = Tiny.words((e.open ?? []) + (e.tail ?? [])); changed = true
                default: break
                }
            }
            return changed
        }
    }
}

func plain(_ t: String) -> String { t.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "'" } }
