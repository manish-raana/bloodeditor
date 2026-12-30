// be-record: listens with TinyASR while someone talks. Nothing it hears leaves the Mac.
//   be-record screen OUT.mov   records the main screen and the microphone until "stop recording"
//   be-record mic              one spoken request, until the speaker pauses
//   be-record file CLIP        the same listening as `screen`, over a recording; for tests
// Closing its input stops it too. It prints one JSON object a line:
//   {"on":true}                          it is recording or listening
//   {"said":"...","secs":3.2}            what was said so far: all of it for mic, the end of it for screen
//   {"path":"OUT.mov","tail":1.4}        done; "stop recording" began `tail` seconds before the end
//   {"done":true}                        done listening
//   {"error":"..."}
import AVFoundation
import ScreenCaptureKit

struct Line: Encodable { var on: Bool? = nil; var said: String? = nil; var secs: Double? = nil; var path: String? = nil; var tail: Double? = nil; var done: Bool? = nil; var error: String? = nil }
let printing = NSLock()
func tell(_ l: Line) {
    printing.lock()
    defer { printing.unlock() }
    FileHandle.standardOutput.write(((try? JSONEncoder().encode(l)) ?? Data()) + Data("\n".utf8))
}

/// Resumes whoever waits the first time it is set off.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var over = false
    private var waiting: CheckedContinuation<Void, Never>?
    func fire() {
        lock.lock()
        over = true
        let w = waiting
        waiting = nil
        lock.unlock()
        w?.resume()
    }
    func wait() async {
        await withCheckedContinuation { c in
            lock.lock()
            if over { lock.unlock(); c.resume() } else { waiting = c; lock.unlock() }
        }
    }
}

/// Turns sound into words and notices when the speaker is done.
final class Ear: NSObject, SCStreamOutput, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Until { case command, pause }
    let queue = DispatchQueue(label: "ear", qos: .userInitiated)
    let finished = Once()
    private let live: Tiny.Live
    private let until: Until
    private var rest: [Float] = []
    private var heard = 0 // samples
    private var told = ""
    private var converter: AVAudioConverter?
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    /// When "stop recording" began, in seconds of sound.
    private(set) var stopped: Double?
    var now: Double { Double(heard) / 16000 }

    init(_ lang: String, until: Until) throws { live = try Tiny.Live(try Tiny(), lang); self.until = until }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) { if type == .microphone { hear(sample) } }
    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) { hear(sample) }

    private func hear(_ sample: CMSampleBuffer) {
        guard let d = sample.formatDescription, CMSampleBufferGetNumSamples(sample) > 0 else { return }
        let from = AVAudioFormat(cmAudioFormatDescription: d)
        let n = AVAudioFrameCount(CMSampleBufferGetNumSamples(sample))
        guard let pcm = AVAudioPCMBuffer(pcmFormat: from, frameCapacity: n) else { return }
        pcm.frameLength = n
        guard CMSampleBufferCopyPCMDataIntoAudioBufferList(sample, at: 0, frameCount: Int32(n), into: pcm.mutableAudioBufferList) == noErr else { return }
        if converter?.inputFormat != from { converter = AVAudioConverter(from: from, to: format) }
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(n) * 16000 / from.sampleRate) + 64) else { return }
        var given = false
        var bad: NSError?
        converter.convert(to: out, error: &bad) { _, state in
            if given { state.pointee = .noDataNow; return nil }
            given = true
            state.pointee = .haveData
            return pcm
        }
        if bad == nil, out.frameLength > 0 { hear(Array(UnsafeBufferPointer(start: out.floatChannelData![0], count: Int(out.frameLength)))) }
    }

    /// Call on `queue`.
    func hear(_ pcm: [Float]) {
        rest += pcm
        while rest.count >= 1600, stopped == nil {
            let part = Array(rest[0..<1600])
            rest.removeFirst(1600)
            heard += 1600
            if live.hear(part) { say() }
            check()
        }
    }

    /// The whole request, once the microphone is off.
    func finish() { live.finish(); say() }

    private func say() {
        let words = live.words.map(\.t)
        let text = (until == .pause ? words[...] : words.suffix(14)).joined(separator: " ")
        if text != told { told = text; tell(Line(said: text, secs: now)) }
    }

    private func check() {
        let words = Tiny.stretched(live.words)
        guard let last = words.last else {
            // Nobody is talking.
            if until == .pause, now > 8 { finished.fire() }
            return
        }
        let quiet = now - last.e
        if until == .pause { if quiet > 1.2 { finished.fire() }; return }
        guard quiet > 0.6, let from = Ear.command(words) else { return }
        stopped = words[from].s
        finished.fire()
    }

    /// Where "stop recording" starts, when that is the last thing said and it stands on its own, the
    /// same way spoken.blood tells a command from a sentence about one.
    static func command(_ words: [Word]) -> Int? {
        let bare = words.map { plain($0.t) }
        for want in [["stop", "recording"], ["stop", "the", "recording"], ["end", "recording"], ["end", "the", "recording"]] where bare.count >= want.count && Array(bare.suffix(want.count)) == want {
            let i = words.count - want.count
            if i == 0 || ".?!".contains(words[i - 1].t.last ?? " ") || words[i].s - words[i - 1].e >= 0.4 { return i }
        }
        return nil
    }
}

/// The main screen, written to a movie together with the microphone.
final class Screen: NSObject, SCRecordingOutputDelegate, SCStreamDelegate, @unchecked Sendable {
    let written = Once()
    private(set) var failed: Error?
    private var stream: SCStream?

    func start(_ url: URL, _ ear: Ear) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { throw Failure(text: "There's no screen to record.") }
        // The editor stays out of its own recording.
        let own = content.applications.filter { $0.bundleIdentifier == "dev.bloodeditor.app" }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        let set = SCStreamConfiguration()
        set.width = Int(filter.contentRect.width * CGFloat(filter.pointPixelScale)) / 2 * 2
        set.height = Int(filter.contentRect.height * CGFloat(filter.pointPixelScale)) / 2 * 2
        set.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        set.showsCursor = true
        set.captureMicrophone = true
        let file = SCRecordingOutputConfiguration()
        file.outputURL = url
        file.outputFileType = .mov
        file.videoCodecType = .hevc
        let s = SCStream(filter: filter, configuration: set, delegate: self)
        try s.addStreamOutput(ear, type: .microphone, sampleHandlerQueue: ear.queue)
        try s.addRecordingOutput(SCRecordingOutput(configuration: file, delegate: self))
        try await s.startCapture()
        stream = s
    }
    func stop() async throws {
        if failed == nil { try await stream?.stopCapture() }
        await written.wait()
        if let failed { throw failed }
    }
    func recordingOutputDidFinishRecording(_ output: SCRecordingOutput) { written.fire() }
    func recordingOutput(_ output: SCRecordingOutput, didFailWithError error: Error) { failed = error; written.fire(); ended?.fire() }
    func stream(_ stream: SCStream, didStopWithError error: Error) { ended?.fire() }
    /// Told when the recording ends by itself, such as from the menu bar.
    var ended: Once?
}

@main struct Main {
    static func main() async {
        let args = CommandLine.arguments
        do {
            let lang = Tiny.language ?? "en"
            switch args.count > 1 ? args[1] : "" {
            case "screen" where args.count > 2: try await screen(URL(fileURLWithPath: args[2]), lang)
            case "mic": try await mic(lang)
            case "file" where args.count > 2: try await file(URL(fileURLWithPath: args[2]), lang)
            default: throw Failure(text: "be-record screen OUT.mov, mic, or file CLIP")
            }
        } catch { tell(Line(error: (error as? Failure)?.text ?? error.localizedDescription)); exit(1) }
        exit(0)
    }

    /// Whoever started this closes our input to stop.
    static func watch(_ stop: Once) {
        Thread.detachNewThread {
            while !FileHandle.standardInput.availableData.isEmpty {}
            stop.fire()
        }
    }
    static func askForMicrophone() async throws {
        if await !AVCaptureDevice.requestAccess(for: .audio) { throw Failure(text: "Blood Editor isn't allowed to use the microphone. Turn it on in System Settings, Privacy & Security, Microphone.") }
        if AVCaptureDevice.default(for: .audio) == nil { throw Failure(text: "There's no microphone to listen with.") }
    }

    static func screen(_ url: URL, _ lang: String) async throws {
        try await askForMicrophone()
        if !CGPreflightScreenCaptureAccess() && !CGRequestScreenCaptureAccess() { throw Failure(text: "Blood Editor isn't allowed to record the screen yet. Turn it on in System Settings, Privacy & Security, Screen & System Audio Recording, then open Blood Editor again.") }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ear = try Ear(lang, until: .command)
        let movie = Screen()
        movie.ended = ear.finished
        watch(ear.finished)
        try await movie.start(url, ear)
        tell(Line(on: true))
        await ear.finished.wait()
        let tail = ear.queue.sync { ear.stopped.map { ear.now - $0 } }
        try await movie.stop()
        tell(Line(path: url.path, tail: tail))
    }

    static func mic(_ lang: String) async throws {
        try await askForMicrophone()
        let ear = try Ear(lang, until: .pause)
        watch(ear.finished)
        let session = AVCaptureSession()
        let sound = AVCaptureAudioDataOutput()
        session.addInput(try AVCaptureDeviceInput(device: AVCaptureDevice.default(for: .audio)!))
        session.addOutput(sound)
        sound.setSampleBufferDelegate(ear, queue: ear.queue)
        session.startRunning()
        tell(Line(on: true))
        await ear.finished.wait()
        session.stopRunning()
        ear.queue.sync { ear.finish() }
        tell(Line(done: true))
    }

    static func file(_ url: URL, _ lang: String) async throws {
        let ear = try Ear(lang, until: .command)
        let f = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard f.processingFormat.sampleRate == 16000, f.processingFormat.channelCount == 1, let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length)) else { throw Failure(text: "Tests use 16 kHz mono files.") }
        try f.read(into: b)
        tell(Line(on: true))
        let pcm = Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))) + [Float](repeating: 0, count: 16000)
        ear.queue.sync { var i = 0; while i < pcm.count { ear.hear(Array(pcm[i..<min(i + 512, pcm.count)])); i += 512 } }
        tell(Line(path: url.path, tail: ear.stopped.map { ear.now - $0 }))
    }
}
