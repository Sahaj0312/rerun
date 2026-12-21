import SwiftUI

struct RehearsalProfile: Codable {
    var name = ""
    var goals: Set<Goal> = []
    var project: Project?

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    enum Goal: String, Codable, CaseIterable {
        case memorize = "Memorize my lines"
        case cues = "Pick up my cues"
        case delivery = "Work on my delivery"
        case confidence = "Feel more confident"
    }

    enum Project: String, Codable, CaseIterable {
        case audition = "An audition"
        case stage = "A stage production"
        case camera = "A film or TV shoot"
        case classwork = "An acting class"
        case practice = "Just practicing"
    }
}

struct ProfileQuestions: View {
    @Binding var answers: RehearsalProfile
    let height: CGFloat
    let showPro: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var editingName: Bool
    @State private var question = Question.name
    @State private var advanceFeedback = false

    private enum Question: Int, CaseIterable {
        case name, goals, project

        var title: String {
            switch self {
            case .name: "What shall we call you?"
            case .goals: "What are your goals?"
            case .project: "What are you rehearsing for?"
            }
        }
    }

    private var canContinue: Bool {
        switch question {
        case .name: !answers.trimmedName.isEmpty
        case .goals: !answers.goals.isEmpty
        case .project: answers.project != nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 0) {
                Text(question.title)
                    .font(.custom("Inter-Regular_Medium", size: height < 620 ? 34 : 38, relativeTo: .largeTitle))
                    .tracking(-1.4)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                switch question {
                case .name:
                    hint("A stage name also works!")
                    nameField.padding(.top, 32)
                case .goals:
                    hint("Choose as many as you like.")
                    goals.padding(.top, 24)
                case .project:
                    projects.padding(.top, 24)
                }
            }
            .id(question)
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 12)))
            .padding(.top, height < 620 ? 20 : 40)
            Spacer(minLength: 28)
            Button(action: advance) {
                HStack {
                    Text(question == .project ? "Get started" : "Next")
                    Spacer()
                    Image(systemName: "arrow.right")
                }
                .font(.custom("Inter-Regular_Medium", size: 18, relativeTo: .headline))
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
                .frame(minHeight: 56)
                .foregroundStyle(Color.paper)
                .background(canContinue ? Color.stage : Color.ink.opacity(0.42), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canContinue)
            .sensoryFeedback(.impact(weight: .light), trigger: advanceFeedback)
        }
        .sensoryFeedback(.selection, trigger: answers.goals)
        .sensoryFeedback(.selection, trigger: answers.project)
        .foregroundStyle(Color.ink)
        .tint(Color.stage)
        .padding(.horizontal, 24)
        .padding(.bottom, 20)
        .frame(maxWidth: 560, minHeight: height)
    }

    private var header: some View {
        HStack(spacing: 16) {
            if question == .name {
                Wordmark()
            } else {
                Button {
                    changeQuestion(to: question == .goals ? .name : .goals)
                } label: {
                    Label("Back", systemImage: "arrow.left")
                        .font(.system(.body, design: .monospaced))
                        .frame(minHeight: 48)
                }
                .buttonStyle(.plain)
            }
            Spacer()
            let number = question.rawValue + 1
            let count = Question.allCases.count
            Text("0\(number) / 0\(count)")
                .font(.system(.subheadline, design: .monospaced))
                .accessibilityLabel("Question \(number) of \(count)")
        }
        .foregroundStyle(Color.stage)
        .frame(minHeight: 60)
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        Text(text)
            .font(.custom("Inter-Regular", size: 18, relativeTo: .body))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 12)
    }

    private var nameField: some View {
        TextField("Your name", text: $answers.name)
            .textFieldStyle(.plain)
            .textContentType(.name)
            .autocorrectionDisabled()
            .focused($editingName)
            .submitLabel(.done)
            .onSubmit { editingName = false }
            .font(.custom("Inter-Regular", size: 24, relativeTo: .title2))
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.stage).frame(height: editingName ? 2 : 1)
            }
    }

    private var goals: some View {
        VStack(spacing: 0) {
            ForEach(RehearsalProfile.Goal.allCases, id: \.self) { goal in
                let selected = answers.goals.contains(goal)
                option(goal.rawValue, selected: selected, multiple: true) {
                    if selected {
                        answers.goals.remove(goal)
                    } else {
                        answers.goals.insert(goal)
                    }
                }
            }
        }
    }

    private var projects: some View {
        VStack(spacing: 0) {
            ForEach(RehearsalProfile.Project.allCases, id: \.self) { project in
                option(project.rawValue, selected: answers.project == project, multiple: false) {
                    answers.project = project
                }
            }
        }
    }

    private func option(_ text: String, selected: Bool, multiple: Bool, action: @escaping () -> Void) -> some View {
        let symbol = multiple ? (selected ? "checkmark.square.fill" : "square")
                              : (selected ? "largecircle.fill.circle" : "circle")
        return Button(action: action) {
            HStack(spacing: 16) {
                Text(text)
                    .font(.custom("Inter-Regular_Medium", size: 19, relativeTo: .body))
                    .tracking(-0.4)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: symbol)
                    .font(.title2)
                    .foregroundStyle(Color.stage)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: height < 620 ? 48 : 60)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.stage.opacity(0.32)).frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func advance() {
        guard canContinue else { return }
        advanceFeedback.toggle()
        switch question {
        case .name: changeQuestion(to: .goals)
        case .goals: changeQuestion(to: .project)
        case .project: showPro()
        }
    }

    private func changeQuestion(to next: Question) {
        editingName = false
        withAnimation(.easeOut(duration: 0.22)) { question = next }
    }
}
