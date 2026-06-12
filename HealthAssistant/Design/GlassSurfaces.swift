import SwiftUI

struct AppBackground: View {
    var body: some View {
        LinearGradient(
            colors: [
                Color(.systemBackground),
                Color.teal.opacity(0.12),
                Color.indigo.opacity(0.10),
                Color(.secondarySystemBackground)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }
}

struct GlassCard<Content: View>: View {
    var tint: Color = .white.opacity(0.08)
    var isInteractive = false
    var cornerRadius: CGFloat = 22
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassEffect(
                isInteractive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                in: .rect(cornerRadius: cornerRadius)
            )
    }
}

struct EmptyStateView: View {
    let systemImage: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: systemImage)
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(.teal)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular.tint(.white.opacity(0.08)), in: .rect(cornerRadius: 8))
    }
}

extension Color {
    static func metric(_ category: HealthMetricCategory) -> Color {
        switch category {
        case .activity: .orange
        case .body: .purple
        case .heart: .red
        case .vitals: .blue
        case .sleep: .indigo
        case .nutrition: .green
        case .mobility: .mint
        case .mindfulness: .teal
        case .reproductive: .pink
        case .clinical: .cyan
        case .other: .gray
        }
    }
}
