import AVFAudio
import Foundation
import Observation

@MainActor protocol RehearsalSound: AnyObject {
    var quiet: Bool { get }
    func listen(language: String?, onUpdate: @escaping @MainActor (String, Bool) -> Void) async throws
    func play(_ clips: [URL], automatic: Bool) async throws
    func stop()
    func deactivate()
}

@MainActor final class RehearsalAudio: RehearsalSound {
    private let listener: RehearsalListener
    private var player: AVAudioPlayer?
    private var capturing: Bool?

    init(access: String?) { listener = RehearsalListener(access: access) }

    var quiet: Bool { listener.quiet }

    private func configure(_ automatic: Bool) throws {
        #if os(iOS)
        guard capturing != automatic else { return }
        let session = AVAudioSession.sharedInstance()
        if automatic {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
        } else {
            try session.setCategory(.playback, mode: .spokenAudio)
        }
        try session.setActive(true)
        capturing = automatic
        #endif
    }

    func listen(language: String?, onUpdate: @escaping @MainActor (String, Bool) -> Void) async throws {
        try configure(true)
        try await listener.listen(language: language, onUpdate: onUpdate)
    }

    func play(_ clips: [URL], automatic: Bool) async throws {
        do { try configure(automatic) }
        catch { try configure(false) }
        for clip in clips {
            try Task.checkCancellation()
            let audio = try AVAudioPlayer(contentsOf: clip)
            player = audio
            defer {
                audio.stop()
                if player === audio { player = nil }
            }
            guard audio.play() else { throw VoiceIssue.invalid }
            while audio.isPlaying {
                try await Task.sleep(for: .milliseconds(30))
            }
            try Task.checkCancellation()
        }
    }

    func stop() {
        listener.stop()
        player?.stop()
        player = nil
    }

    func deactivate() {
        stop()
        #if os(iOS)
        if capturing != nil {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
        #endif
        capturing = nil
    }
}

@Observable @MainActor final class RehearsalSession: Identifiable {
    enum State: Equatable {
        case paused, playing, listening, waiting, finished
    }

    let track: RehearsalTrack
    private(set) var index: Int
    private(set) var state = State.paused
    private(set) var hidden: Bool
    private(set) var automatic: Bool
    private(set) var hintLevel = 0
    private(set) var notice: String?
    private(set) var saveFailed = false
    private(set) var liveTranscript = ""
    private let file: Script
    private let sound: any RehearsalSound
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var endCheck: Task<Void, Never>?
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var countedPractice = false

    init(file: Script, track: RehearsalTrack, start: Int, hidden: Bool, automatic: Bool,
         sound: any RehearsalSound) {
        self.file = file
        self.track = track
        self.index = start
        self.hidden = hidden
        self.automatic = automatic
        self.sound = sound
    }

    var current: RehearsalTrack.Cue { track.cues[index] }
    var paused: Bool { state == .paused }
    var finished: Bool { state == .finished }
    var concealing: Bool { hidden && current.mine && !current.uncertain }
    var last: Bool { index + 1 == track.cues.count }

    func begin() { move(to: index, paused: false) }
    func restart() {
        countedPractice = false
        move(to: 0, paused: false)
    }
    func replay() { move(to: index, paused: false) }
    func previous() { move(to: max(0, index - 1), paused: paused) }

    func next() {
        guard !finished else { return }
        // Both manual and voice advancement come through here. Playing the
        // other characters or just opening the player isn't practice yet.
        let practice: Date? = current.mine && !countedPractice ? .now : nil
        if practice != nil { countedPractice = true }
        if last {
            cancelTurn()
            state = .finished
            sound.deactivate()
            save(practice: practice)
        } else {
            move(to: index + 1, paused: paused, practice: practice)
        }
    }

    func jump(to position: Int) {
        move(to: position, paused: false)
    }

    func pause() {
        guard !finished, !paused else { return }
        cancelTurn()
        sound.deactivate()
        state = .paused
        save()
    }

    func close() {
        cancelTurn()
        sound.deactivate()
        if !finished { state = .paused }
        save()
    }

    func toggleVisibility() {
        hidden.toggle()
        hintLevel = 0
        save()
    }

    func hint() { hintLevel = min(2, hintLevel + 1) }

    func toggleListening() {
        automatic.toggle()
        notice = nil
        save()
        // Toggling the mic during a recorded cue must not restart playback.
        if !paused && !finished && current.mine && !current.shared && !current.uncertain {
            cancelTurn()
            if automatic { startTurn() }
            else {
                sound.deactivate()
                state = .waiting
            }
        }
    }

    private func move(to position: Int, paused: Bool, practice: Date? = nil) {
        guard track.cues.indices.contains(position) else { return }
        cancelTurn()
        index = position
        hintLevel = 0
        notice = nil
        save(finished: false, practice: practice)
        if paused { state = .paused }
        else { startTurn() }
    }

    private func cancelTurn() {
        revision &+= 1
        work?.cancel()
        work = nil
        endCheck?.cancel()
        endCheck = nil
        sound.stop()
        liveTranscript = ""
    }

    private func startTurn() {
        let cue = current
        let turn = revision
        state = .waiting
        if cue.uncertain {
            notice = "This line still needs a speaker check."
        } else if cue.mine && !cue.shared {
            guard automatic else { return }
            state = .listening
            work = Task { [weak self, sound, track] in
                var matcher = CueMatcher(expected: cue.line.text, language: track.language)
                do {
                    try Task.checkCancellation()
                    try await sound.listen(language: track.language) { [weak self] words, final in
                        guard let self, self.revision == turn else { return }
                        // Scribe replaces partial words as it hears more of the line.
                        self.liveTranscript = words
                        self.checkEnding(matcher.update(words, final: final), turn: turn)
                    }
                    throw ListeningIssue.unavailable
                } catch {
                    guard let self, self.revision == turn, !Task.isCancelled else { return }
                    self.cancelTurn()
                    self.automatic = false
                    self.state = .waiting
                    sound.deactivate()
                    self.notice = (error as? ListeningIssue)?.errorDescription ?? "Listening stopped."
                    self.save()
                }
            }
        } else if !cue.audio.isEmpty {
            state = .playing
            work = Task { [weak self, sound, automatic] in
                do {
                    try Task.checkCancellation()
                    try await sound.play(cue.audio, automatic: automatic)
                    guard let self, self.revision == turn, !Task.isCancelled else { return }
                    // On shared speeches the actor speaks along with the cast.
                    // Never feed the recorded voice back into recognition.
                    if cue.shared { self.state = .waiting }
                    else { self.next() }
                } catch {
                    guard let self, self.revision == turn, !Task.isCancelled else { return }
                    self.state = .waiting
                    self.notice = "This recording couldn’t play."
                }
            }
        } else if !cue.mine {
            notice = "No recording for this line."
        }
    }

    private func checkEnding(_ matched: Bool, turn: Int) {
        // A partial transcript can be revised, even after matching the ending.
        guard matched else {
            endCheck?.cancel()
            endCheck = nil
            return
        }
        guard endCheck == nil else { return }
        endCheck = Task { [weak self, sound] in
            do {
                try await Task.sleep(for: .milliseconds(100))
                while !sound.quiet { try await Task.sleep(for: .milliseconds(35)) }
                guard !Task.isCancelled, self?.revision == turn else { return }
                self?.next()
            } catch {}
        }
    }

    private func save(finished: Bool? = nil, practice: Date? = nil) {
        let mark = RehearsalBookmark(index: index, identity: current.identity, hidden: hidden,
                                     automatic: automatic, finished: finished ?? self.finished)
        let previous = saving
        saving = Task { [weak self, file, role = track.role] in
            await previous?.value
            do {
                try await RehearsalJournal.shared.save(mark, file: file, role: role, practice: practice)
                self?.saveFailed = false
            } catch { self?.saveFailed = true }
        }
    }

    func waitForSave() async { await saving?.value }
}
