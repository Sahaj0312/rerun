import AVFAudio
import Foundation

nonisolated enum ListeningIssue: LocalizedError {
    case access, permission, microphone, interrupted, unavailable, busy, noTranscript

    var errorDescription: String? {
        switch self {
        case .access: "Live cues need a valid beta access code."
        case .permission: "Allow microphone access in Settings to use live cues."
        case .microphone: "The microphone isn’t available."
        case .interrupted: "Listening was interrupted."
        case .unavailable: "Live transcription is unavailable."
        case .busy: "Live transcription is busy. Try again shortly."
        case .noTranscript: "We couldn’t hear your line clearly."
        }
    }
}

// A fresh Scribe session per cue keeps earlier partials and cast playback out
// of the next line. The Worker issues a single-use credential, never audio.
nonisolated struct ScribeStream {
    private var committed = ""
    private(set) var started = false

    static func tokenRequest(access: String) throws -> URLRequest {
        guard !access.isEmpty else { throw ListeningIssue.access }
        let url = URL(string: "https://rerun-analysis.sahaj0091.workers.dev/v1/listen")!
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "POST"
        request.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{}".utf8)
        return request
    }

    static func socketURL(status: Int, data: Data, language: String?) throws -> URL {
        switch status {
        case 200: break
        case 401, 403: throw ListeningIssue.access
        case 429: throw ListeningIssue.busy
        default: throw ListeningIssue.unavailable
        }
        struct Ticket: Decodable { let token: String }
        guard let ticket = try? JSONDecoder().decode(Ticket.self, from: data),
              !ticket.token.isEmpty else { throw ListeningIssue.unavailable }
        var parts = URLComponents(string: "wss://api.elevenlabs.io/v1/speech-to-text/realtime")!
        var items = [
            URLQueryItem(name: "model_id", value: "scribe_v3_live"),
            URLQueryItem(name: "audio_format", value: "pcm_16000"),
            URLQueryItem(name: "commit_strategy", value: "turn_prediction"),
            URLQueryItem(name: "token", value: ticket.token)
        ]
        if let language, let code = language.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first,
           code.wholeMatch(of: #/[a-z]{2,3}/#) != nil, !["und", "mul"].contains(code) {
            items.append(.init(name: "language_code", value: String(code)))
        }
        parts.queryItems = items
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw ListeningIssue.unavailable }
        return url
    }

    static func packet(_ pcm: Data) -> String {
        // Standard Base64 contains no characters requiring JSON escaping.
        #"{"message_type":"input_audio_chunk","audio_base_64":"\#(pcm.base64EncodedString())","sample_rate":16000}"#
    }

    mutating func receive(_ data: Data) throws -> (text: String, final: Bool)? {
        struct Event: Decodable {
            let message_type: String
            let text: String?
        }
        guard let event = try? JSONDecoder().decode(Event.self, from: data) else {
            throw ListeningIssue.unavailable
        }
        switch event.message_type {
        case "session_started":
            started = true
            return nil
        case "partial_transcript", "committed_transcript":
            guard let text = event.text?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                throw ListeningIssue.unavailable
            }
            // Partials replace each other. Only committed segments accumulate.
            let full = [committed, text].filter { !$0.isEmpty }.joined(separator: " ")
            let final = event.message_type == "committed_transcript"
            if final { committed = full }
            return (full, final)
        case "warning", "eager_end_of_turn", "turn_resumed", "committed_transcript_with_timestamps":
            return nil
        case "rate_limited", "queue_overflow", "too_many_concurrent_sessions":
            throw ListeningIssue.busy
        default:
            // Never surface raw provider messages or URLs containing a token.
            throw ListeningIssue.unavailable
        }
    }
}

// Owned by a single serial input tap. The input buffer is borrowed only for
// the duration of convert(). Only owned PCM data leaves the audio callback.
nonisolated final class RehearsalPCM: @unchecked Sendable {
    struct Frame: Sendable {
        let data: Data
        let quiet: Bool
        let spoke: Bool
    }

    private let converter: AVAudioConverter
    private var trailingSilence = 0
    private var heardVoice = false

    init(format: AVAudioFormat) throws {
        guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0,
              let mono = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                       channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: format, to: mono) else {
            throw ListeningIssue.microphone
        }
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer) throws -> Frame? {
        guard buffer.frameLength > 0 else { return nil }
        guard buffer.format == converter.inputFormat else { throw ListeningIssue.interrupted }
        let count = ceil(Double(buffer.frameLength) * 16_000 / buffer.format.sampleRate)
        guard let output = AVAudioPCMBuffer(pcmFormat: converter.outputFormat,
                                            frameCapacity: AVAudioFrameCount(count) + 64) else {
            throw ListeningIssue.microphone
        }
        // A converter may request input multiple times while draining one tap.
        // Hand it this buffer exactly once, then signal temporary starvation.
        final class Source: @unchecked Sendable {
            var input: AVAudioPCMBuffer?
            init(_ input: AVAudioPCMBuffer) { self.input = input }
        }
        let source = Source(buffer)
        let status = converter.convert(to: output, error: nil) { _, state in
            guard let input = source.input else {
                state.pointee = .noDataNow
                return nil
            }
            source.input = nil
            state.pointee = .haveData
            return input
        }
        guard status != .error, let samples = output.int16ChannelData?[0] else { throw ListeningIssue.microphone }
        let length = Int(output.frameLength)
        guard length > 0 else { return nil }

        // Measure 10 ms windows on the device. Silence is only a secondary
        // gate after spoken audio and a positive script match.
        var spoke = false
        for start in stride(from: 0, to: length, by: 160) {
            let end = min(start + 160, length)
            var energy = 0.0
            for i in start..<end {
                let sample = Double(samples[i])
                energy += sample * sample
            }
            if energy > Double(end - start) * 180 * 180 { // approximately -45 dBFS
                heardVoice = true
                spoke = true
                trailingSilence = 0
            } else {
                trailingSilence += end - start
            }
        }
        return Frame(data: Data(bytes: samples, count: length * MemoryLayout<Int16>.size),
                     quiet: heardVoice && trailingSilence >= 4_000, spoke: spoke)
    }
}

@MainActor final class RehearsalListener {
    private let access: String?
    #if os(iOS)
    private var current: ListeningTurn?
    #endif

    init(access: String? = nil) {
        self.access = access ?? Bundle.main.url(forResource: "AnalysisAccess", withExtension: "plist")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? PropertyListDecoder().decode([String: String].self, from: $0) }?["Access"]
    }

    var quiet: Bool {
        #if os(iOS)
        current?.quiet ?? false
        #else
        false
        #endif
    }

    func listen(language: String?, onUpdate: @escaping @MainActor (String, Bool) -> Void) async throws {
        #if os(iOS)
        try Task.checkCancellation()
        stop()
        guard let access else { throw ListeningIssue.access }
        let turn = ListeningTurn()
        current = turn
        defer {
            turn.close()
            if current === turn { current = nil }
        }
        try await withTaskCancellationHandler {
            do {
                try await turn.run(access: access, language: language, onUpdate: onUpdate)
            } catch {
                if Task.isCancelled { throw CancellationError() }
                if let failure = turn.failure { throw failure }
                if turn.closed { throw CancellationError() }
                throw error as? ListeningIssue ?? ListeningIssue.unavailable
            }
        } onCancel: {
            Task { @MainActor in turn.close() }
        }
        #else
        throw ListeningIssue.microphone
        #endif
    }

    func stop() {
        #if os(iOS)
        current?.close()
        current = nil
        #endif
    }
}

#if os(iOS)
@MainActor private final class ListeningTurn {
    private let session = URLSession(configuration: .ephemeral)
    private let engine = AVAudioEngine()
    private var socket: URLSessionWebSocketTask?
    private var hasTap = false
    private var interruption: NSObjectProtocol?
    private var upload: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private var input: AsyncStream<Data>.Continuation?
    private var lastFrame = ContinuousClock.now
    private var waitingSince: ContinuousClock.Instant?
    private var stream = ScribeStream()
    private(set) var quiet = false
    private(set) var failure: ListeningIssue?
    private(set) var closed = false

    func close(_ reason: ListeningIssue? = nil) {
        guard !closed else { return }
        closed = true
        failure = reason
        quiet = false
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        if hasTap {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
        }
        input?.finish()
        watch?.cancel()
        upload?.cancel()
        socket?.cancel(with: .goingAway, reason: nil)
        session.invalidateAndCancel()
    }

    func run(access: String, language: String?, onUpdate: @escaping @MainActor (String, Bool) -> Void) async throws {
        let request = try ScribeStream.tokenRequest(access: access)
        guard await AVAudioApplication.requestRecordPermission() else { throw ListeningIssue.permission }
        try checkActive()

        // Start capture on the cue, buffering briefly while the credential and
        // WebSocket are negotiated, so a quick "Yes" is not clipped.
        let frames = try capture()
        let (data, response) = try await session.data(for: request)
        try checkActive()
        let url = try ScribeStream.socketURL(status: (response as? HTTPURLResponse)?.statusCode ?? 0,
                                              data: data, language: language)
        let connection = session.webSocketTask(with: url)
        socket = connection
        connection.resume()
        while true {
            let message = try await connection.receive()
            try checkActive()
            let payload: Data
            switch message {
            case .string(let text): payload = Data(text.utf8)
            case .data(let bytes): payload = bytes
            @unknown default: throw ListeningIssue.unavailable
            }
            let update = try stream.receive(payload)
            if stream.started && upload == nil {
                upload = Task { [weak self] in
                    do {
                        for await frame in frames {
                            guard !Task.isCancelled, self?.closed == false else { return }
                            try await connection.send(.string(ScribeStream.packet(frame)))
                        }
                    } catch {
                        self?.close(.unavailable)
                    }
                }
            }
            if let update {
                if !update.text.isEmpty { waitingSince = nil }
                onUpdate(update.text, update.final)
                try checkActive()
            }
        }
    }

    private func checkActive() throws {
        try Task.checkCancellation()
        if closed { throw CancellationError() }
    }

    private func capture() throws -> AsyncStream<Data> {
        guard AVAudioSession.sharedInstance().isInputAvailable else { throw ListeningIssue.microphone }
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        let pcm = try RehearsalPCM(format: format)
        let (frames, buffer) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(256))
        input = buffer
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.close(.interrupted) }
        }
        node.installTap(onBus: 0, bufferSize: 1024, format: nil) { @Sendable [weak self] audio, _ in
            do {
                guard let frame = try pcm.convert(audio) else { return }
                if case .dropped = buffer.yield(frame.data) {
                    Task { @MainActor [weak self] in self?.close(.unavailable) }
                    return
                }
                Task { @MainActor [weak self] in
                    guard let self, !self.closed else { return }
                    self.lastFrame = .now
                    self.quiet = frame.quiet
                    if frame.spoke && self.waitingSince == nil { self.waitingSince = .now }
                }
            } catch {
                Task { @MainActor [weak self] in self?.close(.microphone) }
            }
        }
        hasTap = true
        engine.prepare()
        do { try engine.start() } catch { throw ListeningIssue.microphone }
        let start = ContinuousClock.now
        lastFrame = start
        watch = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
                guard let self, !self.closed else { return }
                if self.lastFrame.duration(to: .now) > .seconds(2) {
                    self.close(.microphone)
                } else if !self.stream.started && start.duration(to: .now) > .seconds(10) {
                    self.close(.unavailable)
                } else if let waiting = self.waitingSince, waiting.duration(to: .now) > .seconds(8) {
                    self.close(.noTranscript)
                }
            }
        }
        return frames
    }
}
#endif
