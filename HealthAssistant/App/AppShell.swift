import ChappieSDK
import SwiftUI

enum AppTab: Hashable, CaseIterable, Identifiable {
    case health
    case chat

    var id: Self { self }

    @MainActor
    @ViewBuilder
    func content(authSession: ChappieAuthSession, healthService: HealthKitService) -> some View {
        switch self {
        case .health:
            HealthDashboardView(authSession: authSession, healthService: healthService)
        case .chat:
            ChatView(authSession: authSession, healthService: healthService)
        }
    }

    @MainActor
    var label: some View {
        switch self {
        case .health:
            Label("Health", systemImage: "heart.text.square")
        case .chat:
            Label("Chat", systemImage: "bubble.left.and.bubble.right")
        }
    }
}

struct AppShell: View {
    @ObservedObject var authSession: ChappieAuthSession
    let healthService: HealthKitService
    @State private var selectedTab: AppTab = .health

    var body: some View {
        TabView(selection: $selectedTab) {
            ForEach(AppTab.allCases) { tab in
                NavigationStack {
                    tab.content(authSession: authSession, healthService: healthService)
                }
                .tabItem { tab.label }
                .tag(tab)
            }
        }
        .tint(.teal)
    }
}
