import Charts
import SwiftUI

@MainActor
@Observable
final class HealthMetricDetailModel {
    enum State {
        case loading
        case loaded(HealthMetricSnapshot)
        case failed(String)
    }

    var state: State = .loading
    var period: HealthPeriod = .today
    private let descriptor: HealthMetricDescriptor
    private let service: HealthKitService

    init(descriptor: HealthMetricDescriptor, service: HealthKitService) {
        self.descriptor = descriptor
        self.service = service
    }

    func load() async {
        state = .loading
        do {
            state = .loaded(try await service.loadSnapshot(for: descriptor, period: period))
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}

struct HealthMetricDetailView: View {
    let descriptor: HealthMetricDescriptor
    let healthService: HealthKitService
    @State private var model: HealthMetricDetailModel

    init(descriptor: HealthMetricDescriptor, healthService: HealthKitService) {
        self.descriptor = descriptor
        self.healthService = healthService
        _model = State(initialValue: HealthMetricDetailModel(descriptor: descriptor, service: healthService))
    }

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("Period", selection: $model.period) {
                        ForEach(HealthPeriod.detailCases) { period in
                            Text(period.detailControlTitle).tag(period)
                        }
                    }
                    .pickerStyle(.segmented)

                    content
                }
                .padding()
            }
        }
        .navigationTitle(descriptor.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.period) {
            await model.load()
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.state {
        case .loading:
            ProgressView("Loading")
                .frame(maxWidth: .infinity, minHeight: 220)
        case .failed(let message):
            EmptyStateView(systemImage: "exclamationmark.triangle", title: "Could not load data", message: message)
        case .loaded(let snapshot):
            detail(snapshot)
        }
    }

    private func detail(_ snapshot: HealthMetricSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(summaryTitle)
                    .font(.subheadline.weight(.semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)

                Text(snapshot.headline)
                    .font(.system(size: 52, weight: .regular, design: .rounded))
                    .minimumScaleFactor(0.72)
                    .lineLimit(1)

                Text(snapshotDisplayDate(snapshot))
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 6)

            if snapshot.points.isEmpty {
                if descriptor.slug == "sleep", !snapshot.sleepSegments.isEmpty {
                    chartCard(snapshot)
                } else {
                    EmptyStateView(
                        systemImage: "chart.xyaxis.line",
                        title: "No chartable samples",
                        message: "This metric has no samples for the selected period, or Health access for this type was not granted."
                    )
                }
            } else {
                chartCard(snapshot)
            }

            if let aboutText {
                VStack(alignment: .leading, spacing: 12) {
                    Text("About \(descriptor.displayName)")
                        .font(.title2.weight(.bold))

                    Text(aboutText)
                        .font(.body)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                }
            }

            if !snapshot.samples.isEmpty {
                GlassCard(tint: Color.metric(descriptor.category).opacity(0.08)) {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Recent")
                            .font(.headline)

                        ForEach(snapshot.samples) { sample in
                            HStack {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(sample.title)
                                        .font(.subheadline.weight(.semibold))
                                    Text(sample.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(sample.value)
                                    .font(.subheadline.weight(.semibold))
                            }
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func chartCard(_ snapshot: HealthMetricSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            chart(snapshot: snapshot)
                .frame(height: descriptor.slug == "sleep" && !snapshot.sleepSegments.isEmpty ? 330 : 270)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .glassEffect(.regular.tint(Color.metric(descriptor.category).opacity(0.08)), in: .rect(cornerRadius: 24))
    }

    @ViewBuilder
    private func chart(snapshot: HealthMetricSnapshot) -> some View {
        if descriptor.slug == "sleep", !snapshot.sleepSegments.isEmpty {
            SleepStageTimelineChart(segments: snapshot.sleepSegments)
        } else if usesCumulativeLine(for: snapshot) {
            Chart(cumulativePoints(from: snapshot.points)) { point in
                LineMark(
                    x: .value("Date", point.date),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(Color.metric(descriptor.category))
                .interpolationMethod(.catmullRom)

                AreaMark(
                    x: .value("Date", point.date),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(Color.metric(descriptor.category).opacity(0.14).gradient)
            }
            .chartYAxisLabel(descriptor.unit.displaySymbol)
        } else if descriptor.chartStyle == .bar {
            Chart(snapshot.points) { point in
                BarMark(
                    x: .value("Date", point.date),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(Color.metric(descriptor.category).gradient)
            }
            .chartYAxisLabel(descriptor.unit.displaySymbol)
        } else {
            Chart(snapshot.points) { point in
                LineMark(
                    x: .value("Date", point.date),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(Color.metric(descriptor.category))
                .interpolationMethod(.catmullRom)

                AreaMark(
                    x: .value("Date", point.date),
                    y: .value("Value", point.value)
                )
                .foregroundStyle(Color.metric(descriptor.category).opacity(0.16).gradient)
            }
            .chartYAxisLabel(descriptor.unit.displaySymbol)
        }
    }

    private var summaryTitle: String {
        if descriptor.slug == "sleep" { return "Time Asleep" }
        switch descriptor.aggregation {
        case .sum, .duration, .count:
            return "Total"
        case .average:
            return "Average"
        case .mostRecent:
            return "Latest"
        }
    }

    private var aboutText: String? {
        switch descriptor.slug {
        case "steps":
            return "Step count is the number of steps you take throughout the day. Devices count steps for movement such as walking, running, and stair climbing."
        case "sleep":
            return "Sleep includes time spent in stages such as REM, Core, and Deep sleep. Awake time is shown separately and is not counted toward time asleep."
        case "heart-rate":
            return "Heart rate is the number of times your heart beats per minute. It can change with movement, stress, sleep, and recovery."
        default:
            return nil
        }
    }

    private func snapshotDisplayDate(_ snapshot: HealthMetricSnapshot) -> String {
        if descriptor.slug == "sleep", let firstSegment = snapshot.sleepSegments.first {
            return firstSegment.startDate.formatted(date: .abbreviated, time: .omitted)
        }

        if let lastPoint = snapshot.points.last {
            return lastPoint.date.formatted(date: .abbreviated, time: .omitted)
        }

        return snapshot.period.accessibilityTitle
    }

    private func usesCumulativeLine(for snapshot: HealthMetricSnapshot) -> Bool {
        snapshot.period == .today && [.sum, .duration, .count].contains(descriptor.aggregation)
    }

    private func cumulativePoints(from points: [HealthDataPoint]) -> [HealthDataPoint] {
        var runningTotal = 0.0
        return points.sorted { $0.date < $1.date }.map { point in
            runningTotal += point.value
            return HealthDataPoint(date: point.date, endDate: point.endDate, value: runningTotal)
        }
    }
}

private struct SleepStageTimelineChart: View {
    let segments: [SleepStageSegment]

    private var chartStart: Date {
        segments.map(\.startDate).min() ?? Date()
    }

    private var chartEnd: Date {
        segments.map(\.endDate).max() ?? Date()
    }

    var body: some View {
        GeometryReader { proxy in
            let labelWidth: CGFloat = 58
            let bottomInset: CGFloat = 28
            let plotWidth = max(proxy.size.width - labelWidth - 8, 1)
            let rowHeight = max((proxy.size.height - bottomInset) / CGFloat(SleepStage.allCases.count), 1)

            ZStack(alignment: .topLeading) {
                ForEach(SleepStage.allCases, id: \.rawValue) { stage in
                    let y = CGFloat(stage.order) * rowHeight
                    Text(stage.rawValue)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: labelWidth, alignment: .leading)
                        .position(x: labelWidth / 2, y: y + 16)

                    Rectangle()
                        .fill(.secondary.opacity(0.22))
                        .frame(width: plotWidth, height: 1)
                        .position(x: labelWidth + plotWidth / 2, y: y)
                }

                Rectangle()
                    .fill(.secondary.opacity(0.22))
                    .frame(width: plotWidth, height: 1)
                    .position(x: labelWidth + plotWidth / 2, y: rowHeight * CGFloat(SleepStage.allCases.count))

                ForEach(Array(timeTicks.enumerated()), id: \.offset) { _, tick in
                    let x = labelWidth + xOffset(for: tick, width: plotWidth)
                    Rectangle()
                        .fill(.secondary.opacity(0.18))
                        .frame(width: 1, height: rowHeight * CGFloat(SleepStage.allCases.count))
                        .position(x: x, y: rowHeight * CGFloat(SleepStage.allCases.count) / 2)

                    Text(tick.formatted(date: .omitted, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .position(x: x, y: proxy.size.height - 10)
                }

                ForEach(segments) { segment in
                    let startX = labelWidth + xOffset(for: segment.startDate, width: plotWidth)
                    let endX = labelWidth + xOffset(for: segment.endDate, width: plotWidth)
                    let width = max(endX - startX, 4)
                    let y = CGFloat(segment.stage.order) * rowHeight + rowHeight / 2

                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(segment.stage.color.gradient)
                        .frame(width: width, height: min(30, rowHeight * 0.58))
                        .shadow(color: segment.stage.color.opacity(0.18), radius: 5, y: 2)
                        .position(x: startX + width / 2, y: y)
                }
            }
        }
    }

    private var timeTicks: [Date] {
        guard chartEnd > chartStart else { return [chartStart] }
        return (0..<4).compactMap { index in
            let progress = Double(index) / 3
            let interval = chartEnd.timeIntervalSince(chartStart) * progress
            return chartStart.addingTimeInterval(interval)
        }
    }

    private func xOffset(for date: Date, width: CGFloat) -> CGFloat {
        guard chartEnd > chartStart else { return 0 }
        let progress = date.timeIntervalSince(chartStart) / chartEnd.timeIntervalSince(chartStart)
        return width * min(max(progress, 0), 1)
    }
}

private extension SleepStage {
    var color: Color {
        switch self {
        case .awake: .red
        case .rem: .cyan
        case .core: .blue
        case .deep: .indigo
        }
    }
}
