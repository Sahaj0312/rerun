import SwiftUI

struct VoiceSetup: View {
    let file: Script
    @Binding var script: ScriptBreakdown
    @Binding var access: String

    @Environment(\.dismiss) private var dismiss
    @State private var pending: [CastingQuestion] = []
    @State private var answers: [String: CastingAnswer] = [:]
    @State private var preferences = VoicePreferences()
    @State private var checking = true
    @State private var ready = false
    @State private var generating = false
    @State private var service: VoiceGeneration?
    @State private var pausing = false
    @State private var progress = ""
    @State private var issue: String?
    @State private var paused = false
    @State private var requestCode = false
    private let needsCode = Bundle.main.url(forResource: "AnalysisAccess", withExtension: "plist") == nil

    init(file: Script, script: Binding<ScriptBreakdown>, access: Binding<String>) {
        self.file = file
        _script = script
        _access = access
        _requestCode = State(initialValue: access.wrappedValue.isEmpty)
        _preferences = State(initialValue: script.wrappedValue.voicePreferences ?? VoicePreferences())
    }

    private var privateCode: String? {
        needsCode ? access.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    private var summary: (lines: Int, review: Int) {
        var lines = 0, review = 0
        for scene in script.scenes {
            for line in scene.lines {
                if line.needsReview == true { review += 1 }
                lines += VoiceGeneration.partners(for: line, role: script.role ?? "").count
            }
        }
        return (lines, review)
    }

    var body: some View {
        let count = summary
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text("YOUR ROLE  /  \(script.role ?? "")")
                        .font(.system(.caption, design: .monospaced, weight: .medium))
                        .tracking(1).foregroundStyle(Color.stage)
                    if generating {
                        title("Preparing the cast")
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(progress).font(.callout)
                        }
                        Text(pausing ? "Pausing after this request…" : "Keep Rerun open. You can pause and pick up from the last saved line.")
                    } else if !pending.isEmpty {
                        title(pending.count == 1 ? "One casting detail" : "A few casting details")
                        ForEach(pending) { question in
                            castingQuestion(question)
                        }
                    } else {
                        title(ready ? "The cast is ready." : "Prepare your cast")
                        if ready {
                            Label("Saved for offline use", systemImage: "checkmark.circle")
                                .foregroundStyle(Color.stage)
                            Text("Tap play beside a line in the scene to hear your scene partner.")
                        } else if count.lines == 0 {
                            Text("There are no confirmed lines for other characters in this script.")
                        } else {
                            Text("\(count.lines) \(count.lines == 1 ? "line" : "lines") across the full script. Your part stays silent.")
                                .font(.headline)
                            Text("Luna casts the other characters and directs each scene. We’ll only ask if a character detail is unclear.")
                            if script.voicePreferences != nil {
                                Label("We’ll reuse saved lines and prepare what’s missing.", systemImage: "checkmark.circle")
                                    .font(.callout)
                            }
                        }
                        if count.review > 0 {
                            Label("\(count.review) \(count.review == 1 ? "unconfirmed line is" : "unconfirmed lines are") skipped. Confirm assignments in the scene to include them.", systemImage: "exclamationmark.circle")
                                .font(.callout)
                        }
                        if !ready && count.lines > 0 {
                            if let review = script.pdfReview, !review.findings.isEmpty {
                                Label("The PDF still has possible differences. Check them before generating to avoid recording errors.", systemImage: "doc.text.magnifyingglass")
                                    .font(.callout)
                            }
                            if needsCode && (requestCode || issue != nil) {
                                SecureField("Private beta access code", text: $access)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }
                        if let issue {
                            Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.red)
                        }
                    }
                }
                .frame(maxWidth: 520, alignment: .leading)
                .padding(24)
                .frame(maxWidth: .infinity)
                .lineSpacing(3)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 10) {
                    if !ready && !generating && count.lines > 0 {
                        Text("Through Cloudflare, OpenAI receives script passages and casting answers. ElevenLabs receives the other characters’ lines and delivery cues. Audio is saved on this device.")
                            .font(.footnote)
                            .foregroundStyle(Color.ink.opacity(0.8))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ReviewButton(title: buttonTitle) {
                        if generating {
                            pausing = true
                            Task { await service?.pause() }
                        } else if ready || count.lines == 0 {
                            dismiss()
                        } else {
                            issue = nil
                            if !pending.isEmpty {
                                preferences.record(answers)
                                pending = []
                            }
                            progress = "Checking saved lines…"
                            script.voicePreferences = preferences
                            service = VoiceGeneration(access: privateCode)
                            generating = true
                        }
                    }
                    .disabled(pausing || pending.contains { answers[$0.name] == nil } ||
                              (!generating && (checking || (!ready && count.lines > 0 && privateCode == ""))))
                }
                .frame(maxWidth: 520)
                .padding(.horizontal, 24)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(Color.paper)
            }
            .background(Color.paper.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .tint(Color.stage)
        .foregroundStyle(Color.ink)
        .preferredColorScheme(.light)
        .sensoryFeedback(.selection, trigger: answers)
        .task { await checkCache() }
        .task(id: generating) {
            guard generating, let service else { return }
            defer {
                self.service = nil
                pausing = false
                generating = false
            }
            do {
                let audio = try await service.generate(file, breakdown: script, preferences: preferences) { progress = $0 }
                try Task.checkCancellation()
                ready = !audio.isEmpty
            } catch let questions as CastingQuestions {
                guard !Task.isCancelled else { return }
                pending = questions.items
                answers = [:]
            } catch {
                guard !Task.isCancelled else { return }
                if error is CancellationError { paused = true }
                else { issue = error.localizedDescription }
            }
        }
    }

    private var buttonTitle: String {
        if generating { return pausing ? "Pausing…" : "Pause" }
        if checking { return "Checking saved lines…" }
        if ready || summary.lines == 0 { return "Done" }
        if !pending.isEmpty { return "Continue" }
        if issue != nil || paused { return "Resume" }
        return "Generate voices"
    }

    private func checkCache() async {
        checking = true
        ready = false
        paused = false
        issue = nil
        let saved = try? await VoiceGeneration().cached(file, breakdown: script, preferences: preferences,
                                                        scene: nil)
        guard !Task.isCancelled else { return }
        ready = saved?.isEmpty == false
        checking = false
    }

    private func castingQuestion(_ question: CastingQuestion) -> some View {
        let gender = question.kind == .gender
        let prompt = gender ? "How should we cast \(question.name)?" : "How old is \(question.name)?"
        let options = gender
            ? [("female", "Female"), ("male", "Male"), ("neutral", "Gender-neutral")]
            : [("young", "Young"), ("middle_aged", "Middle-aged"), ("old", "Older")]
        return VStack(alignment: .leading, spacing: 4) {
            Text(prompt).font(.headline)
            ForEach(options, id: \.0) { key, label in
                let active = answers[question.name]?.value == key
                Button {
                    answers[question.name] = CastingAnswer(kind: question.kind, value: key)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: active ? "largecircle.fill.circle" : "circle")
                        Text(label)
                        Spacer()
                    }
                    .foregroundStyle(active ? Color.stage : Color.ink)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }

    private func title(_ text: String) -> some View {
        Text(text)
            .font(.custom("Inter-Regular_Medium", size: 32, relativeTo: .largeTitle))
            .tracking(-0.9)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}
