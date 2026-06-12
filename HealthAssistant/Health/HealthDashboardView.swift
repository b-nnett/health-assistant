import ChappieSDK
import Charts
import HealthKitUI
import SwiftUI

@MainActor
@Observable
final class HealthDashboardModel {
    enum State: Equatable {
        case checking
        case needsAuthorization
        case loading
        case loaded([HealthMetricSnapshot])
        case failed(String)
    }

    var state: State = .checking
    private let service: HealthKitService

    init(service: HealthKitService) {
        self.service = service
    }

    func load() async {
        guard service.hasCompletedEnrollment else {
            state = .needsAuthorization
            return
        }

        state = .loading
        let snapshots = await service.loadDashboard()
        state = .loaded(snapshots)
    }

    func beginPermissionRequest() throws {
        state = .loading
        try service.validateReadAuthorizationRequest()
    }

    func completePermissionRequest(authSession: ChappieAuthSession) async {
        service.markEnrollmentCompleted()
        await authSession.requestLinkNotificationPermission()
        await load()
    }

    func failPermissionRequest(_ message: String) {
        state = .failed(message)
    }
}

struct HealthDashboardView: View {
    @ObservedObject var authSession: ChappieAuthSession
    let healthService: HealthKitService
    @State private var model: HealthDashboardModel
    @State private var showsPermissionSheet = false
    @State private var authorizationRequestTrigger = 0
    @State private var isRequestingAuthorization = false
    @State private var widgetSettings = HealthWidgetSettings.load()

    init(authSession: ChappieAuthSession, healthService: HealthKitService) {
        self.authSession = authSession
        self.healthService = healthService
        _model = State(initialValue: HealthDashboardModel(service: healthService))
    }

    var body: some View {
        ZStack {
            AppBackground()
            content
        }
        .navigationTitle("Health")
        .navigationDestination(for: HealthMetricCategory.self) { category in
            if case .loaded(let snapshots) = model.state {
                HealthCategoryDetailView(
                    category: category,
                    snapshots: snapshots,
                    healthService: healthService,
                    widgetSettings: $widgetSettings
                )
            }
        }
        .task {
            await model.load()
        }
        .onChange(of: model.state) { _, newValue in
            if newValue == .needsAuthorization {
                showsPermissionSheet = true
            }
        }
        .healthDataAccessRequest(
            store: healthService.healthStore,
            readTypes: healthService.authorizationReadTypes,
            trigger: authorizationRequestTrigger
        ) { result in
            Task { @MainActor in
                isRequestingAuthorization = false
                switch result {
                case .success(let completed):
                    if completed {
                        await model.completePermissionRequest(authSession: authSession)
                        showsPermissionSheet = false
                    } else {
                        model.failPermissionRequest("Health authorization was cancelled. Health permissions are required.")
                        showsPermissionSheet = true
                    }
                case .failure(let error):
                    model.failPermissionRequest(error.localizedDescription)
                    showsPermissionSheet = true
                }
            }
        }
        .sheet(isPresented: $showsPermissionSheet) {
            HealthPermissionSheet(
                isLoading: isRequestingAuthorization,
                errorMessage: errorMessage,
                onRequest: {
                    do {
                        try model.beginPermissionRequest()
                        isRequestingAuthorization = true
                        authorizationRequestTrigger += 1
                    } catch {
                        isRequestingAuthorization = false
                        model.failPermissionRequest(error.localizedDescription)
                    }
                }
            )
            .interactiveDismissDisabled(true)
            .presentationDetents([.medium])
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .checking, .loading, .needsAuthorization:
            ProgressView("Loading health data")
                .controlSize(.large)
        case .failed(let message):
            ScrollView {
                EmptyStateView(
                    systemImage: "exclamationmark.triangle.fill",
                    title: "Health permissions are required",
                    message: message
                )
                .padding()
            }
        case .loaded(let snapshots):
            HealthMetricList(
                snapshots: snapshots,
                healthService: healthService,
                widgetSettings: $widgetSettings
            ) {
                await model.load()
            }
        }
    }

    private var errorMessage: String? {
        if case .failed(let message) = model.state {
            return message
        }
        return nil
    }
}

private struct HealthWidgetSettings: Equatable {
    private static let storageKey = "healthWidgetSettings"

    var hiddenSlugs: Set<String> = []
    var orderedSlugsByCategory: [HealthMetricCategory: [String]] = [:]

    static func load(defaults: UserDefaults = .standard) -> HealthWidgetSettings {
        guard let data = defaults.data(forKey: storageKey),
              let store = try? JSONDecoder().decode(HealthWidgetSettingsStore.self, from: data) else {
            return HealthWidgetSettings()
        }

        let orderedSlugsByCategory = store.orderedSlugsByCategory.reduce(into: [HealthMetricCategory: [String]]()) { output, entry in
            guard let category = HealthMetricCategory(rawValue: entry.key) else { return }
            output[category] = entry.value
        }

        return HealthWidgetSettings(
            hiddenSlugs: Set(store.hiddenSlugs),
            orderedSlugsByCategory: orderedSlugsByCategory
        )
    }

    func save(defaults: UserDefaults = .standard) {
        let store = HealthWidgetSettingsStore(
            hiddenSlugs: Array(hiddenSlugs),
            orderedSlugsByCategory: Dictionary(uniqueKeysWithValues: orderedSlugsByCategory.map { ($0.key.rawValue, $0.value) })
        )

        guard let data = try? JSONEncoder().encode(store) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }

    func isHidden(_ slug: String) -> Bool {
        hiddenSlugs.contains(slug)
    }

    mutating func hide(_ slug: String) {
        hiddenSlugs.insert(slug)
        save()
    }

    mutating func unhide(_ slug: String) {
        hiddenSlugs.remove(slug)
        save()
    }

    mutating func movePinned(in category: HealthMetricCategory, snapshots: [HealthMetricSnapshot], fromOffsets: IndexSet, toOffset: Int) {
        var pinnedSlugs = orderedSnapshots(snapshots, in: category).map { $0.descriptor.slug }
        pinnedSlugs.move(fromOffsets: fromOffsets, toOffset: toOffset)

        let hiddenOrderedSlugs = orderedSnapshots(snapshots, in: category, includeHidden: true)
            .map { $0.descriptor.slug }
            .filter { hiddenSlugs.contains($0) }

        orderedSlugsByCategory[category] = pinnedSlugs + hiddenOrderedSlugs
        save()
    }

    func orderedSnapshots(_ snapshots: [HealthMetricSnapshot], in category: HealthMetricCategory, includeHidden: Bool = false) -> [HealthMetricSnapshot] {
        let categorySnapshots = snapshots.filter { snapshot in
            snapshot.descriptor.category == category && snapshot.isAvailable
        }
        let filteredSnapshots = includeHidden ? categorySnapshots : categorySnapshots.filter { !hiddenSlugs.contains($0.descriptor.slug) }
        let order = orderedSlugsByCategory[category] ?? []
        let indexBySlug = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })

        return filteredSnapshots.sorted { lhs, rhs in
            let lhsIndex = indexBySlug[lhs.descriptor.slug] ?? Int.max
            let rhsIndex = indexBySlug[rhs.descriptor.slug] ?? Int.max
            if lhsIndex == rhsIndex {
                return lhs.descriptor.displayName < rhs.descriptor.displayName
            }
            return lhsIndex < rhsIndex
        }
    }
}

private struct HealthWidgetSettingsStore: Codable {
    var hiddenSlugs: [String]
    var orderedSlugsByCategory: [String: [String]]
}

private struct HealthMetricList: View {
    let snapshots: [HealthMetricSnapshot]
    let healthService: HealthKitService
    @Binding var widgetSettings: HealthWidgetSettings
    let onRefresh: () async -> Void

    private var availableSnapshots: [HealthMetricSnapshot] {
        snapshots.filter(\.isAvailable)
    }

    var groupedSnapshots: [(HealthMetricCategory, [HealthMetricSnapshot])] {
        HealthMetricCategory.allCases.compactMap { category in
            let allValues = widgetSettings.orderedSnapshots(availableSnapshots, in: category, includeHidden: true)
            guard !allValues.isEmpty else { return nil }
            return (category, widgetSettings.orderedSnapshots(availableSnapshots, in: category))
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 22) {
                if availableSnapshots.isEmpty {
                    EmptyStateView(
                        systemImage: "chart.bar.xaxis",
                        title: "No health data for \(HealthPeriod.dashboardDefault().accessibilityTitle.lowercased())",
                        message: "Pull to refresh after new Health samples are available, or check the Health app permissions for this data."
                    )
                }

                ForEach(groupedSnapshots, id: \.0.rawValue) { category, values in
                    VStack(alignment: .leading, spacing: 12) {
                        NavigationLink(value: category) {
                            HStack(spacing: 8) {
                                Label(category.rawValue, systemImage: category.symbol)
                                    .font(.title3.weight(.semibold))
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 4)
                        }
                        .buttonStyle(.plain)

                        if values.isEmpty {
                            Text("All widgets hidden")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)
                        } else {
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                                ForEach(values) { snapshot in
                                    NavigationLink {
                                        HealthMetricDetailView(descriptor: snapshot.descriptor, healthService: healthService)
                                    } label: {
                                        HealthMetricCard(snapshot: snapshot)
                                    }
                                    .buttonStyle(.plain)
                                    .contextMenu {
                                        Button(role: .destructive) {
                                            widgetSettings.hide(snapshot.descriptor.slug)
                                        } label: {
                                            Label("Unpin", systemImage: "pin.slash")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .scrollIndicators(.hidden)
        .refreshable {
            await onRefresh()
        }
    }
}

private struct HealthCategoryDetailView: View {
    let category: HealthMetricCategory
    let snapshots: [HealthMetricSnapshot]
    let healthService: HealthKitService
    @Binding var widgetSettings: HealthWidgetSettings
    @State private var showsEditSheet = false

    private var allSnapshots: [HealthMetricSnapshot] {
        widgetSettings.orderedSnapshots(snapshots, in: category, includeHidden: true)
    }

    private var visibleSnapshots: [HealthMetricSnapshot] {
        widgetSettings.orderedSnapshots(snapshots, in: category)
    }

    var body: some View {
        ZStack {
            AppBackground()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    if visibleSnapshots.isEmpty {
                        EmptyStateView(
                            systemImage: category.symbol,
                            title: allSnapshots.isEmpty ? "No data" : "All widgets hidden",
                            message: allSnapshots.isEmpty ? "There are no current samples in this category." : "Use Edit to pin widgets back into this section."
                        )
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 12)], spacing: 12) {
                            ForEach(visibleSnapshots) { snapshot in
                                NavigationLink {
                                    HealthMetricDetailView(descriptor: snapshot.descriptor, healthService: healthService)
                                } label: {
                                    HealthMetricCard(snapshot: snapshot)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        widgetSettings.hide(snapshot.descriptor.slug)
                                    } label: {
                                        Label("Unpin", systemImage: "pin.slash")
                                    }
                                }
                            }
                        }
                    }

                    Button {
                        showsEditSheet = true
                    } label: {
                        Label("Edit Widgets", systemImage: "slider.horizontal.3")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .padding(.top, 8)
                }
                .padding()
            }
            .scrollIndicators(.hidden)
        }
        .navigationTitle(category.rawValue)
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsEditSheet) {
            HealthCategoryEditSheet(
                category: category,
                snapshots: snapshots,
                widgetSettings: $widgetSettings
            )
            .presentationDetents([.medium, .large])
        }
    }
}

private struct HealthCategoryEditSheet: View {
    let category: HealthMetricCategory
    let snapshots: [HealthMetricSnapshot]
    @Binding var widgetSettings: HealthWidgetSettings
    @Environment(\.dismiss) private var dismiss

    private var pinnedSnapshots: [HealthMetricSnapshot] {
        widgetSettings.orderedSnapshots(snapshots, in: category)
    }

    private var hiddenSnapshots: [HealthMetricSnapshot] {
        widgetSettings.orderedSnapshots(snapshots, in: category, includeHidden: true)
            .filter { widgetSettings.isHidden($0.descriptor.slug) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section("Pinned") {
                    if pinnedSnapshots.isEmpty {
                        Text("No pinned widgets")
                            .foregroundStyle(.secondary)
                    }

                    ForEach(pinnedSnapshots) { snapshot in
                        widgetRow(snapshot) {
                            Button(role: .destructive) {
                                widgetSettings.hide(snapshot.descriptor.slug)
                            } label: {
                                Label("Unpin", systemImage: "pin.slash")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .onMove { offsets, destination in
                        widgetSettings.movePinned(
                            in: category,
                            snapshots: snapshots,
                            fromOffsets: offsets,
                            toOffset: destination
                        )
                    }
                }

                Section("Hidden") {
                    if hiddenSnapshots.isEmpty {
                        Text("No hidden widgets")
                            .foregroundStyle(.secondary)
                    }

                    ForEach(hiddenSnapshots) { snapshot in
                        widgetRow(snapshot) {
                            Button {
                                widgetSettings.unhide(snapshot.descriptor.slug)
                            } label: {
                                Label("Pin", systemImage: "pin")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Edit \(category.rawValue)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    EditButton()
                }

                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func widgetRow<Action: View>(_ snapshot: HealthMetricSnapshot, @ViewBuilder action: () -> Action) -> some View {
        HStack(spacing: 12) {
            Image(systemName: snapshot.descriptor.symbol)
                .font(.headline)
                .foregroundStyle(Color.metric(snapshot.descriptor.category))
                .frame(width: 28, height: 28)

            VStack(alignment: .leading, spacing: 3) {
                Text(snapshot.descriptor.displayName)
                    .font(.subheadline.weight(.semibold))
                Text(snapshot.formattedValue)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()
            action()
        }
    }
}

private struct HealthMetricCard: View {
    let snapshot: HealthMetricSnapshot

    var body: some View {
        GlassCard(tint: Color.metric(snapshot.descriptor.category).opacity(0.14), isInteractive: true) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    Image(systemName: snapshot.descriptor.symbol)
                        .font(.headline)
                        .foregroundStyle(Color.metric(snapshot.descriptor.category))
                        .frame(width: 28, height: 28)

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(snapshot.descriptor.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(snapshot.headline)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(snapshot.isAvailable ? .primary : .secondary)
                        .minimumScaleFactor(0.78)
                        .lineLimit(1)
                }

                if let lastUpdated = snapshot.lastUpdated, lastUpdated <= Date() {
                    Text(lastUpdated, style: .relative)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text(snapshot.period.accessibilityTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct HealthPermissionSheet: View {
    let isLoading: Bool
    let errorMessage: String?
    let onRequest: () -> Void

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                VStack(spacing: 18) {
                    Image(systemName: "heart.text.square.fill")
                        .font(.system(size: 54, weight: .semibold))
                        .foregroundStyle(.teal)

                    VStack(spacing: 8) {
                        Text("Health permissions are required")
                            .font(.title2.weight(.bold))
                            .multilineTextAlignment(.center)

                        Text("Health Assistant cannot visualize your data or answer coaching questions without HealthKit read access.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        onRequest()
                    } label: {
                        Label(isLoading ? "Requesting Access" : "Allow Health Access", systemImage: "checkmark.shield.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(isLoading)
                }
                .padding(24)
                .glassEffect(.regular.tint(.white.opacity(0.08)), in: .rect(cornerRadius: 8))
                .padding()
            }
            .navigationTitle("Onboarding")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
