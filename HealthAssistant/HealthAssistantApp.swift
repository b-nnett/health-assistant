import ChappieSDK
import SwiftData
import SwiftUI

@main
struct HealthAssistantApp: App {
    @StateObject private var authSession: ChappieAuthSession
    private let healthService = HealthKitService()

    init() {
        _authSession = StateObject(
            wrappedValue: Chappie.authSession(configuration: AppChappie.configuration)
        )
    }

    var body: some Scene {
        WindowGroup {
            AppShell(authSession: authSession, healthService: healthService)
        }
        .modelContainer(for: [ChatThread.self])
    }
}
