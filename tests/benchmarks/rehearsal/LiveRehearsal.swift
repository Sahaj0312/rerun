import AVFAudio
import Foundation

@main struct LiveRehearsal {
    static func main() async throws {
        guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--live" else { return }
        let token = try PropertyListDecoder().decode([String:String].self,
            from: Data(contentsOf: URL(fileURLWithPath: "rerun/AnalysisAccess.plist")))["Access"]!
        let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let store = ScriptStore(directory: root)
        let source = URL(fileURLWithPath: "rerun/The Last Train.txt")
        let file: Script
        if let saved = try await store.list().first(where: { $0.id == source.lastPathComponent }) {
            file = saved
        } else {
            file = try await store.importFile(ScriptImport(selected: source))
        }
        let original = try Data(contentsOf: source)
        let copy = try Data(contentsOf: file.url)
        precondition(copy == original)
        var script = try await ScriptAnalysis(access: token).analyze(file) { print($0) }
        print(script.cast, script.scenes.count)
        precondition(script.scenes.count == 2 && script.cast.map(\.name) == ["JAMES", "ELLIE"]
                     && script.cast.map(\.count) == [5,5])
        script.role = "ELLIE"
        var preferences = VoicePreferences()
        let voices = VoiceGeneration(access: token)
        let clips: [VoiceClip]
        do {
            clips = try await voices.generate(file, breakdown: script, preferences: preferences) { print($0) }
        } catch let questions as CastingQuestions {
            for item in questions.items {
                let value = item.kind == .gender ? (item.name == "JAMES" ? "male" : "female") : "young"
                preferences.record([item.name: CastingAnswer(kind: item.kind, value: value)])
            }
            clips = try await voices.generate(file, breakdown: script, preferences: preferences) { print($0) }
        }
        script.voicePreferences = preferences
        try await store.save(script, for: file)
        precondition(clips.count == 5)
        let track = RehearsalTrack(script: script, clips: clips)
        let sound = SyntheticActor(access: token, root: root, lines: track.cues.filter(\.mine).map(\.line.text))
        let run = RehearsalSession(file: file, track: track, start: 0, hidden: true, automatic: true, sound: sound)
        defer { run.close() }
        run.begin()
        var last = -1
        var changed = ContinuousClock.now
        while !run.finished {
            if run.index != last {
                last = run.index
                changed = .now
                print("Line", last + 1, run.current.line.text)
            }
            if run.state == .waiting || changed.duration(to: .now) > .seconds(14) {
                print("Stopped at", last + 1, run.notice ?? "timeout")
                exit(1)
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        await run.waitForSave()
        let mark = await RehearsalJournal.shared.load(file, role: "ELLIE")
        precondition(mark?.finished == true && sound.heard == 5 && sound.played == 5)
        print("Live rehearsal passed.")
    }
}

// The Mac supplies synthetic speech instead of recording a person and silently
// decodes cast clips. The Worker, Scribe, cue matcher and session are real.
final class SyntheticActor: RehearsalSound {
    let access: String
    let root: URL
    let lines: [String]
    var played = 0
    var heard = 0
    var quiet = false
    var socket: URLSessionWebSocketTask?
    init(access: String, root: URL, lines: [String]) {
        self.access = access
        self.root = root
        self.lines = lines
    }

    func stop() {
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
    }
    func deactivate() { stop() }

    func play(_ clips: [URL], automatic: Bool) async throws {
        for clip in clips {
            let audio = try AVAudioFile(forReading: clip)
            let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length))!
            try audio.read(into: buffer)
            precondition(buffer.frameLength > 0)
            played += 1
        }
        try await Task.sleep(for: .milliseconds(100))
    }

    func listen(language: String?, onUpdate: @escaping @MainActor (String,Bool) -> Void) async throws {
        quiet = false
        let path = root.appending(component: ".actor-\(heard).aiff")
        try Process.run(URL(fileURLWithPath: "/usr/bin/say"),
                        arguments: ["-v", "Samantha", "-o", path.path, lines[heard]]).waitUntilExit()
        heard += 1
        let file = try AVAudioFile(forReading: path)
        let encoder = try RehearsalPCM(format: file.processingFormat)
        let count = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count)!
        var frames: [RehearsalPCM.Frame] = []
        while file.framePosition < file.length {
            try file.read(into: buffer)
            if let frame = try encoder.convert(buffer) { frames.append(frame) }
        }
        buffer.frameLength = count
        for channel in 0..<Int(buffer.format.channelCount) {
            buffer.floatChannelData![channel].update(repeating: 0, count: Int(count))
        }
        for _ in 0..<30 {
            if let frame = try encoder.convert(buffer) { frames.append(frame) }
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(for: ScribeStream.tokenRequest(access: access))
        let url = try ScribeStream.socketURL(status: (response as! HTTPURLResponse).statusCode,
                                             data: data, language: language)
        let connection = session.webSocketTask(with: url)
        socket = connection
        connection.resume()
        var stream = ScribeStream()
        var sending: Task<Void, Error>?
        defer { sending?.cancel() }
        while true {
            let message = try await connection.receive()
            let bytes: Data
            switch message {
            case .data(let data): bytes = data
            case .string(let text): bytes = Data(text.utf8)
            @unknown default: throw ListeningIssue.unavailable
            }
            if let update = try stream.receive(bytes) {
                if update.final { print("Scribe", update.text) }
                onUpdate(update.text, update.final)
            }
            if stream.started && sending == nil {
                sending = Task {
                    for frame in frames {
                        try Task.checkCancellation()
                        self.quiet = frame.quiet
                        try await connection.send(.string(ScribeStream.packet(frame.data)))
                        try await Task.sleep(for: .milliseconds(100))
                    }
                }
            }
        }
    }
}
