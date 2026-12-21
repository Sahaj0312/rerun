import StoreKit
import SwiftUI

struct ProfilePage: View {
    @Binding var profile: RehearsalProfile
    let history: PracticeHistory?
    let browse: () -> Void
    let open: (Script) -> Void
    @Environment(\.requestReview) private var requestReview
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HomePage(title: "Hi \(profile.name)!") {
            section("Upcoming projects")
            ProjectList(projects: $profile.projects)

            section("My practice history").padding(.top, 28)
            practiceHistory

            section("Rerun").padding(.top, 28)
            HStack {
                Text("Membership")
                Spacer()
                Text("Free").foregroundStyle(Color.ink.opacity(0.7))
            }
            .frame(minHeight: 56)
            Divider()
            Button {
                requestReview()
            } label: {
                Text("Rate Rerun")
                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Divider()
            faq
        }
        .font(.custom("Inter-Regular", size: 17, relativeTo: .body))
    }

    private var faq: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 16) {
                answer("Which scripts can I import?", "Rerun accepts PDF, TXT and RTF files.")
                answer("What if Rerun misses a line?", "Tap Next to keep going. For manual cues, tap the microphone to turn off listening.")
                answer("What counts as a rehearsal?", "A session counts once you move past your first line, by voice or manually. Replaying a line won’t count twice.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 16)
        } label: {
            Text("FAQ")
                .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                .contentShape(Rectangle())
        }
        .tint(Color.ink.opacity(0.7))
    }

    private func answer(_ question: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(question)
                .font(.custom("Inter-Regular_Medium", size: 16, relativeTo: .body))
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.custom("Inter-Regular", size: 15, relativeTo: .subheadline))
                .foregroundStyle(Color.ink.opacity(0.75))
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func section(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.custom("Inter-Regular_Medium", size: 23, relativeTo: .title2))
                .tracking(-0.6)
                .accessibilityAddTraits(.isHeader)
            Divider()
        }
    }

    @ViewBuilder private var practiceHistory: some View {
        if let history {
            if history.incomplete {
                Text("Some practice records couldn’t be loaded.")
                    .foregroundStyle(Color.ink.opacity(0.75))
                    .padding(.top, 16)
            }
            if history.entries.isEmpty && !history.incomplete {
                Text("Start a rehearsal to see how often you’ve practiced each script.")
                    .foregroundStyle(Color.ink.opacity(0.75))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
                Button("Browse scripts", action: browse)
                    .buttonStyle(.plain)
                    .font(.custom("Inter-Regular_Medium", size: 17, relativeTo: .body))
                    .foregroundStyle(Color.stage)
                    .frame(minHeight: 48)
            } else {
                ForEach(history.entries) { entry in
                    practiceRow(entry.script, entry.record)
                    Divider()
                }
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 72)
        }
    }

    private func practiceRow(_ script: Script, _ record: PracticeRecord) -> some View {
        Button {
            open(script)
        } label: {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                VStack(alignment: .leading, spacing: 5) {
                    Text(script.title)
                        .font(.custom("Inter-Regular_Medium", size: 18, relativeTo: .headline))
                        .multilineTextAlignment(.leading)
                    Text(record.lastPracticed, format: .dateTime.day().month(.abbreviated).year())
                        .font(.subheadline)
                        .foregroundStyle(Color.ink.opacity(0.7))
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                Text(record.count == 1 ? "1 rehearsal" : "\(record.count) rehearsals")
                    .font(.custom("Inter-Regular_Medium", size: 15, relativeTo: .subheadline))
                    .foregroundStyle(Color.stage)
                    .layoutPriority(1)
                if !typeSize.isAccessibilitySize {
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(Color.ink.opacity(0.5))
                        .accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
