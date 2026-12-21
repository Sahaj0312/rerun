import AVFAudio
import Foundation

// Only a synthetic scene. Incurs two short paid speech requests on a cold cache.
@main struct LiveVoices {
    static func main() async throws {
        guard CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--live" else { return }
        let token = try PropertyListDecoder().decode([String:String].self,
            from: Data(contentsOf: URL(fileURLWithPath: "rerun/AnalysisAccess.plist")))["Access"]
        let root = URL(fileURLWithPath: CommandLine.arguments[2], isDirectory: true)
        let store = ScriptStore(directory: root)
        _ = try await store.list()
        let file = Script(url: root.appending(component: "The platform.txt"), imported: .now)
        let scene = ScriptBreakdown.Scene(title: "The platform", lines: [
            .init(speaker: "ANA", text: "Did you hear that?"),
            .init(text: "[James whispers.]"),
            .init(speaker: "JAMES", text: "Quiet. Someone’s coming."),
            .init(speaker: "ANA", text: "Who is it?"),
            .init(speaker: "ELLIE", text: "It’s only me!"),
            .init(speaker: "JAMES", text: "Unconfirmed.", needsReview: true)
        ])
        let preferences = VoicePreferences()
        let breakdown = ScriptBreakdown(scenes: [scene], role: "ANA", languageCode: "en", voicePreferences: preferences)
        try scene.lines.map(\.text).joined(separator:"\n").write(to: file.url, atomically: true, encoding: .utf8)
        try await store.save(breakdown, for: file)
        do {
            let clips = try await VoiceGeneration(access: token).generate(file, breakdown: breakdown,
                preferences: preferences) { print($0) }
            precondition(clips.map(\.speaker) == ["JAMES", "ELLIE"] && clips.map(\.line) == [2,4])
            for clip in clips {
                let audio = try AVAudioFile(forReading: clip.url)
                let seconds = Double(audio.length) / audio.processingFormat.sampleRate
                precondition(seconds > 0.1)
                print(clip.speaker, seconds, "seconds")
            }
            let reopened = try await ScriptStore(directory: root).breakdown(for: file)!
            let saved = try await VoiceGeneration(access:"unused").cached(file, breakdown: reopened,
                preferences: reopened.voicePreferences!, scene: nil)
            precondition(saved?.map(\.url) == clips.map(\.url))
            print("Offline retrieval passed.")
        } catch {
            print("Voice test failed", error.localizedDescription)
            exit(1)
        }
    }
}
