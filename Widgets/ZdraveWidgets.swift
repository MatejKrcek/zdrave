import AppIntents
import SwiftUI
import WidgetKit
import ZdraveCore

// Widget declarations. Views and data loading live in Shared/Widgets (also used by the in-app gallery).
// Widgets only READ the shared SwiftData store; the app syncs, recomputes and reloads timelines.

// MARK: - App Intents (what "Edit Widget" shows)

extension MetricKind: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Metric"
    static let caseDisplayRepresentations: [MetricKind: DisplayRepresentation] = [
        .recovery: "Recovery", .strain: "Strain", .sleepScore: "Sleep score", .sleepNeed: "Sleep need",
        .energy: "Energy Bank", .stress: "Stress", .virtualAge: "Virtual age", .steps: "Steps",
        .hrv: "HRV", .restingHR: "Resting heart rate",
    ]
}

extension WidgetStyleKind: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Style"
    static let caseDisplayRepresentations: [WidgetStyleKind: DisplayRepresentation] = [
        .ring: "Ring", .number: "Big number", .trend: "Trend",
    ]
}

extension TrendRange: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Trend"
    static let caseDisplayRepresentations: [TrendRange: DisplayRepresentation] = [
        .week: "7 days", .twoWeeks: "14 days", .month: "30 days",
    ]
}

extension WidgetLook: AppEnum {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Look"
    static let caseDisplayRepresentations: [WidgetLook: DisplayRepresentation] = [
        .zdrave: "Zdrave", .classic: "Classic (Scriptable)", .mono: "Mono",
    ]
}

struct MetricWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Metric"
    static let description = IntentDescription("Pick the metric, how it looks and how much history it shows.")

    @Parameter(title: "Metric", default: .recovery) var metric: MetricKind
    @Parameter(title: "Style", default: .ring) var style: WidgetStyleKind
    @Parameter(title: "Trend", default: .week) var trend: TrendRange
    @Parameter(title: "Show what it means", default: true) var showDefinition: Bool
    @Parameter(title: "Look", default: .zdrave) var look: WidgetLook

    init() {}

    var config: MetricConfig {
        MetricConfig(metric: metric, style: style, trend: trend, showDefinition: showDefinition, look: look)
    }
}

struct DashboardIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Dashboard"
    static let description = IntentDescription("Four metrics side by side - pick which.")

    @Parameter(title: "Tile 1", default: .recovery) var tile1: MetricKind
    @Parameter(title: "Tile 2", default: .strain) var tile2: MetricKind
    @Parameter(title: "Tile 3", default: .sleepScore) var tile3: MetricKind
    @Parameter(title: "Tile 4", default: .energy) var tile4: MetricKind
    @Parameter(title: "Look", default: .zdrave) var look: WidgetLook

    init() {}
}

struct LookIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Look"
    static let description = IntentDescription("Choose the colours.")

    @Parameter(title: "Look", default: .zdrave) var look: WidgetLook

    init() {}
}

// MARK: - Providers

struct ConfiguredEntry<Config>: TimelineEntry {
    let date: Date
    let data: ZdraveEntry
    let config: Config
}

/// Reload hourly as a fallback; the app reloads timelines after each sync.
private func fallbackPolicy() -> TimelineReloadPolicy { .after(.now.addingTimeInterval(3600)) }

struct MetricProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ConfiguredEntry<MetricConfig> {
        ConfiguredEntry(date: .now, data: .placeholder, config: MetricConfig())
    }
    func snapshot(for configuration: MetricWidgetIntent, in context: Context) async -> ConfiguredEntry<MetricConfig> {
        ConfiguredEntry(date: .now, data: context.isPreview ? .placeholder : ZdraveEntry.load(), config: configuration.config)
    }
    func timeline(for configuration: MetricWidgetIntent, in context: Context) async -> Timeline<ConfiguredEntry<MetricConfig>> {
        Timeline(entries: [ConfiguredEntry(date: .now, data: ZdraveEntry.load(), config: configuration.config)], policy: fallbackPolicy())
    }
}

struct DashboardProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ConfiguredEntry<DashboardIntent> {
        ConfiguredEntry(date: .now, data: .placeholder, config: DashboardIntent())
    }
    func snapshot(for configuration: DashboardIntent, in context: Context) async -> ConfiguredEntry<DashboardIntent> {
        ConfiguredEntry(date: .now, data: context.isPreview ? .placeholder : ZdraveEntry.load(), config: configuration)
    }
    func timeline(for configuration: DashboardIntent, in context: Context) async -> Timeline<ConfiguredEntry<DashboardIntent>> {
        Timeline(entries: [ConfiguredEntry(date: .now, data: ZdraveEntry.load(), config: configuration)], policy: fallbackPolicy())
    }
}

struct LookProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ConfiguredEntry<WidgetLook> {
        ConfiguredEntry(date: .now, data: .placeholder, config: .zdrave)
    }
    func snapshot(for configuration: LookIntent, in context: Context) async -> ConfiguredEntry<WidgetLook> {
        ConfiguredEntry(date: .now, data: context.isPreview ? .placeholder : ZdraveEntry.load(), config: configuration.look)
    }
    func timeline(for configuration: LookIntent, in context: Context) async -> Timeline<ConfiguredEntry<WidgetLook>> {
        Timeline(entries: [ConfiguredEntry(date: .now, data: ZdraveEntry.load(), config: configuration.look)], policy: fallbackPolicy())
    }
}

struct ClassicProvider: TimelineProvider {
    func placeholder(in context: Context) -> ZdraveEntry { .placeholder }
    func getSnapshot(in context: Context, completion: @escaping (ZdraveEntry) -> Void) {
        completion(context.isPreview ? .placeholder : ZdraveEntry.load())
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ZdraveEntry>) -> Void) {
        completion(Timeline(entries: [ZdraveEntry.load()], policy: fallbackPolicy()))
    }
}

struct AlarmProvider: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }
    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        // One entry every 5 minutes so the "+8 h" tile stays current.
        completion(Timeline(entries: (0..<12).map { Entry(date: Date.now.addingTimeInterval(Double($0) * 300)) }, policy: .atEnd))
    }
}

// MARK: - Background helper

extension View {
    func zdraveWidgetBackground(_ look: WidgetLook) -> some View {
        containerBackground(for: .widget) { WidgetPalette.of(look).background }
    }
}

// MARK: - Configurable widgets

struct MetricWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ConfiguredEntry<MetricConfig>
    var body: some View {
        MetricWidgetView(entry: entry.data, config: entry.config, family: family)
            .zdraveWidgetBackground(entry.config.look)
            .widgetURL(entry.config.metric.deepLink)
    }
}

struct ZdraveMetricWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "zdrave.metric", intent: MetricWidgetIntent.self, provider: MetricProvider()) {
            MetricWidgetEntryView(entry: $0)
        }
        .configurationDisplayName("Any metric")
        .description("Recovery, Strain, Sleep, Energy, Stress, Virtual age, Steps, HRV or RHR - as a ring, a big number or a trend. Long-press → Edit Widget to choose.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct DashboardEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ConfiguredEntry<DashboardIntent>
    var body: some View {
        let c = entry.config
        DashboardWidgetView(entry: entry.data, metrics: [c.tile1, c.tile2, c.tile3, c.tile4], look: c.look, family: family)
            .zdraveWidgetBackground(c.look)
    }
}

struct ZdraveDashboardWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "zdrave.dashboard", intent: DashboardIntent.self, provider: DashboardProvider()) {
            DashboardEntryView(entry: $0)
        }
        .configurationDisplayName("Dashboard")
        .description("Four metrics at a glance. Long-press → Edit Widget to pick them.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "zdrave.today", intent: LookIntent.self, provider: LookProvider()) { entry in
            TodayWidgetView(entry: entry.data, look: entry.config)
                .zdraveWidgetBackground(entry.config)
                .widgetURL(URL(string: "zdrave://today"))
        }
        .configurationDisplayName("Today")
        .description("Recovery, Strain and your Energy Bank.")
        .supportedFamilies([.systemMedium])
    }
}

// MARK: - Classic (the Scriptable widgets, rebuilt natively)

struct ClassicReadinessWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "zdrave.classic.readiness", provider: ClassicProvider()) { entry in
            ClassicReadinessView(entry: entry).zdraveWidgetBackground(.classic).widgetURL(URL(string: "zdrave://recovery"))
        }
        .configurationDisplayName("Classic · Readiness + Sleep")
        .description("Your Scriptable readiness widget: score, last night, stages and sleep averages.")
        .supportedFamilies([.systemMedium])
    }
}

struct ClassicVirtualAgeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "zdrave.classic.virtualage", provider: ClassicProvider()) { entry in
            ClassicVirtualAgeEntry(entry: entry)
        }
        .configurationDisplayName("Classic · Virtual Age")
        .description("Medium: top three drivers. Large: all nine habits and what to do next.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct ClassicVirtualAgeEntry: View {
    @Environment(\.widgetFamily) private var family
    let entry: ZdraveEntry
    var body: some View {
        ClassicVirtualAgeView(entry: entry, family: family).zdraveWidgetBackground(.classic).widgetURL(URL(string: "zdrave://age"))
    }
}

struct ClassicSleepNeedWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "zdrave.classic.sleepneed", provider: ClassicProvider()) { entry in
            ClassicSleepNeedView(entry: entry).zdraveWidgetBackground(.classic).widgetURL(URL(string: "zdrave://sleep"))
        }
        .configurationDisplayName("Classic · Sleep Need")
        .description("Sleep fulfillment, tonight's need and bedtime, and what's adding to it.")
        .supportedFamilies([.systemMedium])
    }
}

struct ClassicAgeSleepWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "zdrave.classic.agesleep", provider: ClassicProvider()) { entry in
            ClassicAgeSleepView(entry: entry).zdraveWidgetBackground(.classic).widgetURL(URL(string: "zdrave://age"))
        }
        .configurationDisplayName("Classic · Age + Sleep")
        .description("Virtual age next to last night's sleep fulfillment and tonight's plan.")
        .supportedFamilies([.systemMedium])
    }
}

struct ClassicStressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "zdrave.classic.stress", provider: ClassicProvider()) { entry in
            ClassicStressEntry(entry: entry)
        }
        .configurationDisplayName("Classic · Stress")
        .description("Medium: today vs. your last 14 days. Large: adds today's timeline and what's driving it.")
        .supportedFamilies([.systemMedium, .systemLarge])
    }
}

private struct ClassicStressEntry: View {
    @Environment(\.widgetFamily) private var family
    let entry: ZdraveEntry
    var body: some View {
        ClassicStressView(entry: entry, family: family).zdraveWidgetBackground(.classic).widgetURL(URL(string: "zdrave://stress"))
    }
}

struct ClassicStepsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "zdrave.classic.steps", provider: ClassicProvider()) { entry in
            ClassicStepsView(entry: entry).zdraveWidgetBackground(.classic).widgetURL(URL(string: "zdrave://today"))
        }
        .configurationDisplayName("Classic · Steps")
        .description("Fitbit steps today against a 10,000 goal (no double counting).")
        .supportedFamilies([.systemSmall])
    }
}

struct ClassicAlarmWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "zdrave.classic.alarm", provider: AlarmProvider()) { entry in
            ClassicAlarmView(date: entry.date).zdraveWidgetBackground(.classic)
        }
        .configurationDisplayName("Classic · Alarm")
        .description("One-tap alarm presets and +8 h, via your \"Set Alarm\" shortcut.")
        .supportedFamilies([.systemMedium])
    }
}

// MARK: - Bundle (nested to stay within the builder's limit)

struct ZdraveCoreWidgets: WidgetBundle {
    var body: some Widget {
        ZdraveMetricWidget()
        ZdraveDashboardWidget()
        TodayWidget()
    }
}

struct ZdraveClassicWidgets: WidgetBundle {
    var body: some Widget {
        ClassicReadinessWidget()
        ClassicVirtualAgeWidget()
        ClassicSleepNeedWidget()
        ClassicAgeSleepWidget()
        ClassicStressWidget()
        ClassicStepsWidget()
        ClassicAlarmWidget()
    }
}

@main
struct ZdraveWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ZdraveCoreWidgets().body
        ZdraveClassicWidgets().body
    }
}
