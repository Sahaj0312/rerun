import AVFAudio
import SwiftUI
#if os(iOS)
import UIKit
#endif

struct RehearsalPlayer: View {
    let run: RehearsalSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.verticalSizeClass) private var verticalSize
    private var compact: Bool { verticalSize == .compact }
    #else
    private let compact = false
    #endif
    @State private var choosing = false
    @State private var destination: Int?
    @State private var resumeAfterPicker = false
    @State private var started = false
    @State private var previousIdleSetting = false

    var body: some View {
        VStack(spacing: 0) {
            if run.finished {
                completion
            } else {
                header
                passage
                transport
            }
        }
        .frame(maxWidth: 650, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .foregroundStyle(Color.ink)
        .background(Color.paper.ignoresSafeArea())
        .tint(Color.stage)
        .preferredColorScheme(.light)
        .onAppear {
            guard !started else { return }
            started = true
            #if os(iOS)
            previousIdleSetting = UIApplication.shared.isIdleTimerDisabled
            #endif
            run.begin()
            keepAwake(true)
        }
        .onChange(of: phase) { _, phase in
            if phase == .background {
                resumeAfterPicker = false
                run.pause()
            }
        }
        .onChange(of: run.state) { _, _ in keepAwake(!run.paused && !run.finished) }
        .onDisappear {
            keepAwake(false)
            run.close()
        }
        #if os(iOS)
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {
                resumeAfterPicker = false
                run.pause()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification)) { note in
            if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                run.pause()
            }
        }
        #endif
        .sheet(isPresented: $choosing, onDismiss: {
            guard phase == .active else { return }
            if let destination { run.jump(to: destination) }
            else if resumeAfterPicker { run.begin() }
        }) {
            RehearsalPicker(track: run.track, selection: run.index, hidden: run.hidden) { destination = $0 }
        }
        .sensoryFeedback(.success, trigger: run.finished) { _, done in done }
        .sensoryFeedback(.selection, trigger: run.hidden)
        .sensoryFeedback(.selection, trigger: run.automatic)
    }

    private func keepAwake(_ enabled: Bool) {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = enabled || previousIdleSetting
        #endif
    }

    private var header: some View {
        VStack(spacing: 10) {
            HStack(spacing: 4) {
                tool("xmark", "End rehearsal") { run.close(); dismiss() }
                Button {
                    destination = nil
                    resumeAfterPicker = !run.paused
                    run.pause()
                    choosing = true
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(run.current.title).lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                        .font(.custom("Inter-Regular_Medium", size: 16, relativeTo: .headline))
                        Text("LINE \(run.index + 1) OF \(run.track.cues.count)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(Color.ink.opacity(0.7))
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Choose a scene or line")
                tool(run.hidden ? "eye.slash" : "eye", run.hidden ? "Show my lines" : "Hide my lines") {
                    run.toggleVisibility()
                }
                tool(run.automatic ? "mic" : "mic.slash",
                     run.automatic ? "Switch to manual cues" : "Turn on listening") { run.toggleListening() }
                    .foregroundStyle(run.automatic ? Color.stage : Color.ink)
            }
            .padding(.horizontal, 10)
            ProgressView(value: Double(run.index + 1), total: Double(run.track.cues.count))
                .progressViewStyle(.linear)
                .tint(Color.stage)
                .accessibilityHidden(true)
                .padding(.horizontal, 24)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: run.index)
        }
        .padding(.top, 8)
    }

    private var passage: some View {
        let cue = run.current
        return ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if !compact && run.index > 0 {
                    let prior = run.track.cues[run.index - 1]
                    if !prior.mine && prior.scene == cue.scene && cue.mine {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(prior.line.speakers.joined(separator: " + "))
                                .font(.system(.caption, design: .monospaced, weight: .medium))
                            Text(prior.line.text)
                                .font(.custom("Inter-Regular", size: 17, relativeTo: .body))
                                .lineLimit(3).truncationMode(.head)
                                .scriptDirection(prior.line.text, fallback: run.track.language)
                        }
                        .foregroundStyle(Color.ink.opacity(0.69))
                    }
                }
                if !cue.direction.isEmpty {
                    Text(cue.direction)
                        .italic()
                        .foregroundStyle(Color.ink.opacity(0.72))
                        .scriptDirection(cue.direction, fallback: run.track.language)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text(speakerLabel)
                        .font(.system(.subheadline, design: .monospaced, weight: .semibold))
                        .tracking(1)
                        .foregroundStyle(cue.mine ? Color.stage : Color.ink)
                    if let words = run.concealing ? cue.hint(run.hintLevel) : cue.line.text {
                        Text(words)
                            .font(.custom("Inter-Regular_Medium", size: compact || words.count > 160 ? 25 : 34, relativeTo: .title))
                            .tracking(-0.65)
                            .lineSpacing(5)
                            .foregroundStyle(cue.mine ? Color.stage : Color.ink)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .scriptDirection(words, fallback: run.track.language)
                    } else {
                        Text("Your line")
                            .font(.custom("Inter-Regular_Medium", size: 36, relativeTo: .largeTitle))
                            .tracking(-1)
                            .foregroundStyle(Color.stage)
                    }
                    if run.concealing && run.hintLevel < 2 && cue.hint(run.hintLevel) != cue.line.text {
                        Button(run.hintLevel == 0 ? "Give me a hint" : "Reveal line",
                               systemImage: "lightbulb") { run.hint() }
                            .font(.headline)
                            .frame(minHeight: 44)
                            .foregroundStyle(Color.stage)
                            .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 26)
            .padding(.vertical, compact ? 12 : 32)
        }
        .scrollBounceBehavior(.basedOnSize)
        .id(cue.id)
        .frame(maxHeight: .infinity)
    }

    private var speakerLabel: String {
        let cue = run.current
        if cue.uncertain { return "CHECK LINE" }
        let names = cue.line.speakers.joined(separator: " + ")
        return cue.shared ? names + "  /  TOGETHER" : cue.mine ? names + "  /  YOU" : names
    }

    private var status: (String, String) {
        switch run.state {
        case .paused: return ("pause.fill", "Paused")
        case .playing: return ("waveform", run.current.shared ? "Speak together" : "Cast speaking")
        case .listening: return ("mic.fill", "What Rerun heard")
        case .waiting: return ("hand.tap", run.last ? "Tap Finish when ready" : "Tap Next when ready")
        case .finished: return ("checkmark", "Complete")
        }
    }

    private var transport: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 10) {
            if run.saveFailed { Text("Couldn’t save your place.").font(.callout) }
            if let notice = run.notice, !run.paused {
                Text(notice).font(.callout)
            }
            HStack(spacing: 10) {
                Label(status.1, systemImage: status.0)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(run.state == .listening ? Color.stage : Color.ink)
                Spacer(minLength: 0)
                if !run.automatic && !run.paused && !compact {
                    Button("Enable mic") { run.toggleListening() }
                        .font(.callout.weight(.medium))
                        .frame(minHeight: 44)
                        .foregroundStyle(Color.stage)
                }
            }
            .frame(minHeight: compact || run.state == .listening ? 24 : 44)
            if run.state == .listening {
                let words = run.liveTranscript
                Text(verbatim: words.isEmpty ? "Listening for your line…" : words)
                    .font(.custom("Inter-Regular", size: 17, relativeTo: .body))
                    .foregroundStyle(Color.ink.opacity(words.isEmpty ? 0.65 : 1))
                    .lineLimit(compact ? 1 : 2, reservesSpace: true)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .scriptDirection(words, fallback: words.isEmpty ? nil : run.track.language)
            }
            Divider()
            HStack(spacing: 8) {
                tool("backward.end.fill", "Previous line") { run.previous() }
                    .disabled(run.index == 0)
                    .opacity(run.index == 0 ? 0.35 : 1)
                tool("arrow.counterclockwise", "Repeat line") { run.replay() }
                tool(run.paused ? "play.fill" : "pause.fill", run.paused ? "Resume" : "Pause") {
                    if run.paused { run.begin() } else { run.pause() }
                }
                Spacer(minLength: 0)
                Button { run.next() } label: {
                    HStack(spacing: 10) {
                        Text(run.last ? "Finish" : "Next")
                        Image(systemName: run.last ? "checkmark" : "arrow.right")
                    }
                    .font(.custom("Inter-Regular_Medium", size: 18, relativeTo: .headline))
                    .padding(.horizontal, 12)
                    .frame(minWidth: 114, minHeight: 52)
                    .foregroundStyle(Color.paper)
                    .background(Color.stage, in: .rect(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, compact ? 2 : 16)
    }

    private func tool(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.title3).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityLabel(label)
        .buttonStyle(.plain)
    }

    private var completion: some View {
        VStack(alignment: .leading, spacing: 18) {
            Spacer()
            if !compact {
                ManualDrawing(figure: .rehearse)
                    .frame(width: 106, height: 89)
                    .accessibilityHidden(true)
            }
            Text(run.track.role.uppercased()).reviewCaption()
            Text("That’s a wrap.").reviewHeading()
            Text("You reached the end of the script.")
            Spacer()
            Button("Rehearse again") { run.restart() }
                .frame(maxWidth: .infinity, minHeight: 44)
            ReviewButton(title: "Done") { dismiss() }
        }
        .padding(24)
    }
}
