import SwiftUI
import WidgetKit
import ZdraveCore

/// Renders every widget at real home-screen sizes with today's data - the same views the widget extension uses.
/// Settings → Widget gallery, or `-ZDOpen "zdrave://widgets?page=N"` for screenshots.
struct WidgetGalleryView: View {
    @State var page: Int
    @State private var entry = ZdraveEntry.empty
    @Environment(\.dismiss) private var dismiss

    static let small = CGSize(width: 170, height: 170)
    static let medium = CGSize(width: 364, height: 170)
    static let large = CGSize(width: 364, height: 382)
    static let pageCount = 7

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) { content }
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
            }
            .background(Color(white: 0.16).ignoresSafeArea())
            .navigationTitle("Widgets \(page)/\(Self.pageCount)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    HStack {
                        Button { page = max(1, page - 1) } label: { Image(systemName: "chevron.left") }
                        Button { page = min(Self.pageCount, page + 1) } label: { Image(systemName: "chevron.right") }
                    }
                }
            }
            .task { entry = ZdraveEntry.load() }
        }
    }

    @ViewBuilder private var content: some View {
        switch page {
        case 1:
            grid([.recovery, .strain, .sleepScore, .energy, .stress, .steps, .sleepNeed, .virtualAge].map {
                AnyView(metric(MetricConfig(metric: $0, style: .ring)))
            })
        case 2:
            grid([
                metric(MetricConfig(metric: .recovery, style: .number)),
                metric(MetricConfig(metric: .strain, style: .trend, trend: .twoWeeks)),
                metric(MetricConfig(metric: .hrv, style: .number)),
                metric(MetricConfig(metric: .restingHR, style: .trend)),
                metric(MetricConfig(metric: .stress, style: .trend, trend: .twoWeeks)),
                metric(MetricConfig(metric: .sleepScore, style: .trend, trend: .month)),
                metric(MetricConfig(metric: .recovery, style: .ring, showDefinition: false, look: .classic)),
                metric(MetricConfig(metric: .energy, style: .ring, look: .mono)),
            ].map { AnyView($0) })
        case 3:
            frame(Self.medium, .zdrave) { MetricWidgetView(entry: entry, config: MetricConfig(metric: .recovery), family: .systemMedium) }
            frame(Self.medium, .zdrave) { MetricWidgetView(entry: entry, config: MetricConfig(metric: .sleepScore), family: .systemMedium) }
            frame(Self.medium, .classic) { MetricWidgetView(entry: entry, config: MetricConfig(metric: .strain, style: .trend, trend: .twoWeeks, look: .classic), family: .systemMedium) }
            frame(Self.medium, .zdrave) { MetricWidgetView(entry: entry, config: MetricConfig(metric: .virtualAge, style: .number), family: .systemMedium) }
        case 4:
            frame(Self.medium, .zdrave) { DashboardWidgetView(entry: entry, metrics: [.recovery, .strain, .sleepScore, .energy], look: .zdrave, family: .systemMedium) }
            frame(Self.medium, .zdrave) { TodayWidgetView(entry: entry, look: .zdrave) }
            frame(Self.medium, .classic) { ClassicReadinessView(entry: entry) }
            frame(Self.medium, .classic) { ClassicSleepNeedView(entry: entry) }
        case 5:
            frame(Self.medium, .classic) { ClassicVirtualAgeView(entry: entry, family: .systemMedium) }
            frame(Self.medium, .classic) { ClassicAgeSleepView(entry: entry) }
            frame(Self.medium, .classic) { ClassicStressView(entry: entry, family: .systemMedium) }
            frame(Self.medium, .classic) { ClassicAlarmView(date: .now) }
        case 6:
            frame(Self.large, .zdrave) { DashboardWidgetView(entry: entry, metrics: [.recovery, .strain, .sleepScore, .energy], look: .zdrave, family: .systemLarge) }
            frame(Self.large, .classic) { ClassicVirtualAgeView(entry: entry, family: .systemLarge) }
        default:
            frame(Self.large, .classic) { ClassicStressView(entry: entry, family: .systemLarge) }
            HStack(spacing: 12) {
                frame(Self.small, .classic) { ClassicStepsView(entry: entry) }
                frame(Self.small, .mono) { MetricWidgetView(entry: entry, config: MetricConfig(metric: .sleepScore, look: .mono), family: .systemSmall) }
            }
        }
    }

    private func metric(_ config: MetricConfig) -> some View {
        frame(Self.small, config.look) { MetricWidgetView(entry: entry, config: config, family: .systemSmall) }
    }

    private func grid(_ views: [AnyView]) -> some View {
        LazyVGrid(columns: [GridItem(.fixed(Self.small.width), spacing: 12), GridItem(.fixed(Self.small.width), spacing: 12)], spacing: 12) {
            ForEach(Array(views.enumerated()), id: \.offset) { _, v in v }
        }
    }

    private func frame<C: View>(_ size: CGSize, _ look: WidgetLook, @ViewBuilder _ content: () -> C) -> some View {
        ZStack {
            WidgetPalette.of(look).background
            content().padding(16)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}
