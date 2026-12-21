import AVFAudio
import Foundation

// All inputs are synthetic. No microphone, provider calls, credentials or simulator.
@main struct ListenerChecks {
    static func main() throws {
        try checkTransport()
        try checkTranscript()
        for rate in [8000.0, 16000, 44100, 48000] {
            try checkAudio(rate: rate, channels: 1)
        }
        try checkAudio(rate: 48000, channels: 2)
        print("Passed mono and stereo PCM conversion, packet duration, quiet gate and resumed speech")
    }

    static func checkTransport() throws {
        let req = try ScribeStream.tokenRequest(access: "beta")
        precondition(req.httpMethod == "POST" && req.url?.path == "/v1/listen")
        precondition(req.httpBody == Data("{}".utf8))
        precondition(req.value(forHTTPHeaderField: "Authorization") == "Bearer beta")
        precondition(req.value(forHTTPHeaderField: "Content-Type") == "application/json")
        let credential = Data(#"{"token":"one+off&token"}"#.utf8)
        for language in ["en-US", "zh_Hant", "de", "auto", "und", ""] {
            let url = try ScribeStream.socketURL(status: 200, data: credential, language: language)
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
            let options = Dictionary(uniqueKeysWithValues: query.map { ($0.name, $0.value!) })
            precondition(options["token"] == "one+off&token")
            precondition(options["model_id"] == "scribe_v3_live")
            precondition(options["audio_format"] == "pcm_16000")
            precondition(options["commit_strategy"] == "turn_prediction")
            precondition(options["language_code"] == ["en-US":"en", "zh_Hant":"zh","de":"de"][language])
            precondition(url.scheme == "wss" && url.host == "api.elevenlabs.io")
        }
        for code in [200, 401, 403, 429, 500] {
            do {
                _ = try ScribeStream.socketURL(status: code, data: Data(), language: nil)
                fatalError("Invalid credentials must fail")
            } catch let issue as ListeningIssue {
                if code == 429 { precondition(issue == .busy) }
                if code == 401 || code == 403 { precondition(issue == .access) }
            }
        }
        let sample = Data([0,255,127,64,8,16])
        let packet = ScribeStream.packet(sample)
        let obj = try JSONSerialization.jsonObject(with: Data(packet.utf8)) as! [String:Any]
        precondition(obj["message_type"] as? String == "input_audio_chunk")
        precondition(obj["sample_rate"] as? Int == 16_000)
        precondition(Data(base64Encoded: obj["audio_base_64"] as! String) == sample)
        print("Passed token request, WebSocket config, credentials and packet encoding")
    }

    static func checkTranscript() throws {
        var stream = ScribeStream()
        for type in ["session_started", "warning", "turn_resumed", "eager_end_of_turn"] {
            let result = try stream.receive(Data(#"{"message_type":"\#(type)"}"#.utf8))
            precondition(result == nil)
        }
        precondition(stream.started)
        for (text, final, expected) in [
            ("I like", false, "I like"), ("I liked", false, "I liked"),
            ("I liked it.", true, "I liked it."), ("Yo", false, "I liked it. Yo"),
            ("Yo también", true, "I liked it. Yo también"), ("再见", false, "I liked it. Yo también 再见")
        ] {
            let kind = final ? "committed_transcript" : "partial_transcript"
            let data = try JSONSerialization.data(withJSONObject: ["message_type": kind, "text":text])
            let result = try stream.receive(data)
            precondition(result?.text == expected && result?.final == final)
        }
        for message in ["{}", "bad", #"{"message_type":"committed_transcript"}"#,
                        #"{"message_type":"auth_error","error":"private details"}"#,
                        #"{"message_type":"rate_limited"}"#] {
            do {
                _ = try stream.receive(Data(message.utf8))
                fatalError("Failed to reject malformed or error message")
            } catch let error as ListeningIssue {
                precondition(!error.localizedDescription.contains("private details"))
            }
        }
        print("Passed partial revisions, committed segments, multilingual text and error handling")
    }

    static func checkAudio(rate: Double, channels: AVAudioChannelCount) throws {
        let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: channels)!
        let pcm = try RehearsalPCM(format: format)
        let size = AVAudioFrameCount(rate / 20)
        let input = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: size)!
        input.frameLength = size
        var bytes = 0
        func emit(speech: Bool) throws -> RehearsalPCM.Frame {
            for channel in 0..<Int(channels) {
                let samples = input.floatChannelData![channel]
                for i in 0..<Int(size) {
                    samples[i] = speech ? Float(sin(440.0 * 2 * .pi * Double(i) / rate)) * 0.2 : 0
                }
            }
            let frame = try pcm.convert(input)!
            bytes += frame.data.count
            return frame
        }
        for i in 0..<20 {
            let speech = (6..<10).contains(i) || i == 19
            let frame = try emit(speech: speech)
            if speech { precondition(frame.spoke && !frame.quiet) }
            if i < 14 { precondition(!frame.quiet) }
            if (16...18).contains(i) { precondition(frame.quiet && !frame.spoke) }
        }
        // One second of 16 kHz mono 16-bit PCM, allowing for converter priming.
        precondition(abs(bytes - 32000) < 400, "Wrong audio duration at \(rate): \(bytes)")
    }
}
