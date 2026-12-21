import SwiftUI

struct ProjectList: View {
    @Binding var projects: [ShowProject]
    @State private var editing: ShowProject?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !projects.isEmpty {
                TimelineView(.everyMinute) { clock in
                    let today = Calendar.current.startOfDay(for: clock.date)
                    ForEach(projects.sorted { order($0, today) < order($1, today) }) { project in
                        projectRow(project, today: today)
                        Divider()
                    }
                }
            }
            Button {
                editing = ShowProject()
            } label: {
                Label(projects.isEmpty ? "Add a project" : "Add another project", systemImage: "plus")
                    .font(.custom("Inter-Regular_Medium", size: 17, relativeTo: .body))
                    .foregroundStyle(Color.stage)
                    .frame(minHeight: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .sensoryFeedback(.selection, trigger: editing?.id) { _, next in next != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: projects)
        .sheet(item: $editing) { project in
            ProjectEditor(draft: project, projects: $projects)
        }
    }

    // Keep the nearest show at the top and leave past dates available to edit.
    private func order(_ project: ShowProject, _ today: Date) -> Date {
        guard let date = project.date, date >= today else { return .distantFuture }
        return date
    }

    private func projectRow(_ project: ShowProject, today: Date) -> some View {
        Button {
            editing = project
        } label: {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(project.title)
                        .font(.custom("Inter-Regular_Medium", size: 21, relativeTo: .title3))
                        .tracking(-0.5)
                    if let date = project.date, let days = project.daysUntilShow(from: today) {
                        Text(date, format: .dateTime.weekday(.wide).month(.abbreviated).day().year())
                            .font(.subheadline)
                            .foregroundStyle(Color.ink.opacity(0.7))
                        if days >= 0 {
                            Text(days == 0 ? "Showtime today!" : days == 1 ? "1 day to showtime" : "\(days) days to showtime")
                                .font(.custom("Inter-Regular_Medium", size: 28, relativeTo: .title))
                                .tracking(-0.9)
                                .foregroundStyle(Color.stage)
                                .padding(.top, 5)
                        }
                    } else {
                        Text("Set a show date")
                            .font(.subheadline)
                            .foregroundStyle(Color.stage)
                    }
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "pencil")
                    .foregroundStyle(Color.stage)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 16)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Edit project")
    }
}

private struct ProjectEditor: View {
    @State var draft: ShowProject
    @Binding var projects: [ShowProject]
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingRemoval = false

    private var existing: Bool { projects.contains { $0.id == draft.id } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    TextField("Project name", text: $draft.title)
                        .accessibilityLabel("Project name")
                        .font(.custom("Inter-Regular", size: 22, relativeTo: .title2))
                        .textFieldStyle(.plain)
                        .submitLabel(.done)
                        .padding(.vertical, 12)
                        .overlay(alignment: .bottom) { Rectangle().fill(Color.stage).frame(height: 1) }
                    Toggle("Set a show date", isOn: Binding(
                        get: { draft.date != nil },
                        set: { draft.date = $0 ? .now : nil }
                    ))
                    if let date = draft.date {
                        DatePicker("Show date", selection: Binding(
                            get: { date }, set: { draft.date = $0 }
                        ), in: min(date, Calendar.current.startOfDay(for: .now))..., displayedComponents: .date)
                        .datePickerStyle(.compact)
                    }
                    if existing {
                        Button("Remove project", role: .destructive) { confirmingRemoval = true }
                            .frame(minHeight: 44)
                            .confirmationDialog("Remove this project?", isPresented: $confirmingRemoval, titleVisibility: .visible) {
                                Button("Remove project", role: .destructive) {
                                    projects.removeAll { $0.id == draft.id }
                                    dismiss()
                                }
                            } message: {
                                Text("Your scripts and practice history will stay on this device.")
                            }
                    }
                }
                .font(.custom("Inter-Regular", size: 18, relativeTo: .body))
                .padding(24)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.paper.ignoresSafeArea())
            .navigationTitle(existing ? "Edit project" : "Add a project")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        draft.title = draft.trimmedTitle
                        if let index = projects.firstIndex(where: { $0.id == draft.id }) {
                            projects[index] = draft
                        } else {
                            projects.append(draft)
                        }
                        dismiss()
                    }
                    .disabled(draft.trimmedTitle.isEmpty)
                }
            }
        }
        .tint(Color.stage)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
