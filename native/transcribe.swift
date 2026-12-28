// be-transcribe <media file>: prints {"words":[{"s":0.0,"e":0.24,"t":"Hey"}, ...]} using Apple's
// on-device speech model. The audio never leaves the Mac.
import AVFoundation
import Speech

struct Word: Encodable { let s: Double; let e: Double; let t: String }
struct Out: Encodable { var words: [Word] = []; var error: String? = nil }

@main struct Main {
    static func main() async {
        var out = Out()
        do { out.words = try await transcribe(URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? "")) }
        catch { out.error = (error as? Failure)?.text ?? error.localizedDescription }
        FileHandle.standardOutput.write((try? JSONEncoder().encode(out)) ?? Data())
    }
    struct Failure: Error { let text: String }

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
