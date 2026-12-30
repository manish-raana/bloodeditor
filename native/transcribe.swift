// be-transcribe <media file> [tiny|apple]: prints {"words":[{"s":0.0,"e":0.24,"t":"Hey"}, ...]} using
// Telegram's TinyASR, or Apple's on-device model when asked to or when this Mac's language isn't one
// TinyASR's model knows. The audio never leaves the Mac.
import AVFoundation
import Speech

struct Out: Encodable { var words: [Word] = []; var by = ""; var error: String? = nil }

@main struct Main {
    static func main() async {
        var out = Out()
        let args = CommandLine.arguments
        let url = URL(fileURLWithPath: args.count > 1 ? args[1] : "")
        do {
            if let lang = Tiny.language, args.count < 3 || args[2] != "apple" { out.by = "tiny"; out.words = try await tiny(url, lang) }
            else { out.by = "apple"; out.words = try await transcribe(url) }
        }
        catch { out.error = (error as? Failure)?.text ?? error.localizedDescription }
        FileHandle.standardOutput.write((try? JSONEncoder().encode(out)) ?? Data())
    }

    static func tiny(_ url: URL, _ lang: String) async throws -> [Word] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let start = try await track.load(.timeRange).start.seconds
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure(text: "The sound in this clip can't be read.") }
        let words = try Tiny().words(in: lang) {
            guard let sample = output.copyNextSampleBuffer() else {
                if reader.status == .failed { throw reader.error ?? Failure(text: "The sound in this clip can't be read.") }
                return nil
            }
            guard let block = CMSampleBufferGetDataBuffer(sample) else { return [] }
            var pcm = [Float](repeating: 0, count: CMBlockBufferGetDataLength(block) / 4)
            _ = pcm.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: $0.count, destination: $0.baseAddress!) }
            return pcm
        }
        return words.map { Word(s: $0.s + start, e: $0.e + start, t: $0.t) }
    }

    static func transcribe(_ url: URL) async throws -> [Word] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale.current)
        if locale == nil { locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let locale else { throw Failure(text: "Speech recognition isn't available on this Mac.") }
        let t = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
        if let need = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await need.downloadAndInstall() }

        // Movies are unpacked to a temporary audio file first; the analyzer only opens audio files.
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("be-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: tmp) }
        try unpack(asset, track, to: tmp)
        let start = try await track.load(.timeRange).start.seconds
        let analyzer = SpeechAnalyzer(modules: [t])
        let collect = Task {
            var words: [Word] = []
            for try await r in t.results {
                for run in r.text.runs {
                    guard let at = run.audioTimeRange else { continue }
                    let text = String(r.text[run.range].characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { words.append(Word(s: at.start.seconds + start, e: at.end.seconds + start, t: text)) }
                }
            }
            return words
        }
        if let end = try await analyzer.analyzeSequence(from: AVAudioFile(forReading: tmp)) { try await analyzer.finalizeAndFinish(through: end) }
        else { await analyzer.cancelAndFinishNow() }
        return try await collect.value
    }

    static func unpack(_ asset: AVURLAsset, _ track: AVAssetTrack, to url: URL) throws {
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
                                       AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false]
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
        reader.add(output)
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
        guard reader.startReading() else { throw reader.error ?? Failure(text: "The sound in this clip can't be read.") }
        while let sample = output.copyNextSampleBuffer() {
            let n = CMSampleBufferGetNumSamples(sample)
            guard n > 0, let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n)) else { continue }
            pcm.frameLength = AVAudioFrameCount(n)
            CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(n), into: pcm.mutableAudioBufferList)
            try file.write(from: pcm)
        }
    }
}
