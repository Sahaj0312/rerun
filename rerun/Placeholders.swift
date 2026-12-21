import SwiftUI

struct ProPlaceholder: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Image(systemName: "backward.fill").font(.title)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark")
                            .frame(width: 48, height: 48)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Close")
                }
                Spacer(minLength: 32)
                Text("Rerun Pro")
                    .font(.custom("Inter-Regular_Medium", size: 48, relativeTo: .largeTitle))
                    .tracking(-1.8)
                    .accessibilityAddTraits(.isHeader)
                Text("Pro plans are coming soon.")
                    .font(.custom("Inter-Regular", size: 20, relativeTo: .body))
                Spacer(minLength: 32)
                Button { dismiss() } label: {
                    Text("Continue without Pro")
                        .font(.custom("Inter-Regular_Medium", size: 18, relativeTo: .headline))
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .foregroundStyle(Color.stage)
                        .background(Color.paper, in: RoundedRectangle(cornerRadius: 8))
                }
            }
            .buttonStyle(.plain)
            .padding(24)
            .foregroundStyle(Color.paper)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color.stage)
    }
}
