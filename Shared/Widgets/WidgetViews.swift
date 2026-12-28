import Charts
import SwiftUI
import WidgetKit
import ZdraveCore
import ZdraveScoring

// Widget content views. They never draw their own background: the widget wraps them in
// `.containerBackground(for: .widget)`, the in-app gallery in `WidgetFrame`. Same views in both places.

// MARK: - Building blocks

struct WHeader: View {
    let title: String
    let symbol: String
    let color: Color
    let palette: WidgetPalette
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(palette.tint(color))
            Text(title.uppercased()).font(.system(size: 10, weight: .bold)).foregroundStyle(palette.secondary).lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}

struct WRing<Center: View>: View {
    let progress: Double
    let color: Color
    let palette: WidgetPalette
    var lineWidth: CGFloat = 8
    var arc = true
    @ViewBuilder let center: Center

    var body: some View {
        let span = arc ? 0.75 : 1.0
        GeometryReader { geo in
            // The circle is the largest square that fits; the centre content is limited to its inner diameter so
            // long values ("8 922", "10h00m") shrink instead of spilling over the ring.
            let d = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().trim(from: 0, to: span)
                    .stroke(palette.track, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(arc ? 135 : -90))
                Circle().trim(from: 0, to: span * max(0.001, min(progress, 1)))
                    .stroke(palette.tint(color), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(arc ? 135 : -90))
                center.frame(width: max(d - 2 * lineWidth - 10, 10))
            }
            .frame(width: d, height: d)
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

struct WValue: View {
    let reading: MetricReading
    let size: CGFloat
    let palette: WidgetPalette
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 1) {
            Text(reading.value).font(.system(size: size, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(palette.primary).minimumScaleFactor(0.4).lineLimit(1)
            if !reading.unit.isEmpty {
                Text(reading.unit).font(.system(size: size * 0.38, weight: .bold, design: .rounded)).foregroundStyle(palette.secondary)
            }
        }
    }
}

struct WTrendBars: View {
    let values: [Double?]
    let color: Color
    let palette: WidgetPalette
    var colorFor: ((Double) -> Color)?

    var body: some View {
        let present = values.compactMap { $0 }
        let lo = present.min() ?? 0, hi = present.max() ?? 1
        GeometryReader { geo in
            let n = max(values.count, 1)
            let gap: CGFloat = n > 20 ? 1.5 : 3
            let w = max((geo.size.width - gap * CGFloat(n - 1)) / CGFloat(n), 1)
            HStack(alignment: .bottom, spacing: gap) {
                ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                    let f = v.map { hi > lo ? 0.2 + 0.8 * ($0 - lo) / (hi - lo) : 0.6 } ?? 0.06
                    RoundedRectangle(cornerRadius: min(w / 2, 2.5))
                        .fill(v == nil ? palette.track : palette.tint(colorFor?(v!) ?? color).opacity(i == values.count - 1 ? 1 : 0.55))
                        .frame(width: w, height: max(geo.size.height * f, 2))
                }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }
}

struct WStageBar: View {
    let minutes: [String: Int]
    let palette: WidgetPalette
    var colors: [String: Color]? = nil
    var body: some View {
        let order = ["deep", "rem", "light", "awake"]
        let total = max(order.reduce(0) { $0 + (minutes[$1] ?? 0) }, 1)
        GeometryReader { geo in
            HStack(spacing: 2) {
                ForEach(order, id: \.self) { k in
                    let m = minutes[k] ?? 0
                    if m > 0 {
                        Capsule().fill(palette.stage(k, colors?[k]))
                            .frame(width: max(geo.size.width * CGFloat(m) / CGFloat(total) - 2, 3))
                    }
                }
            }
        }
    }
}

struct WStageLegend: View {
    let minutes: [String: Int]
    let palette: WidgetPalette
    var colors: [String: Color]? = nil
    var fontSize: CGFloat = 10
    var columns = 2
    var rowSpacing: CGFloat = 2
    var body: some View {
        let order = [("deep", "Deep"), ("rem", "REM"), ("light", "Light"), ("awake", "Awake")]
        let grid = Array(repeating: GridItem(.flexible(), spacing: 4, alignment: .leading), count: columns)
        LazyVGrid(columns: grid, alignment: .leading, spacing: rowSpacing) {
            ForEach(order, id: \.0) { k, name in
                HStack(spacing: 3) {
                    Circle().fill(palette.stage(k, colors?[k])).frame(width: 5, height: 5)
                    Text(name).foregroundStyle(palette.secondary)
                    Text(WFmt.compactHM(Double(minutes[k] ?? 0))).foregroundStyle(palette.primary).fontWeight(.semibold)
                }
                .font(.system(size: fontSize)).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }
}

struct WHypnogram: View {
    let stages: [ZdraveEntry.Stage]
    let palette: WidgetPalette
    var body: some View {
        GeometryReader { geo in
            if let first = stages.first?.start, let last = stages.map(\.end).max(), last > first {
                let total = last.timeIntervalSince(first)
                let rowH = geo.size.height / 4
                let levels: [String: CGFloat] = ["awake": 0, "rem": 1, "light": 2, "asleep": 2, "restless": 1, "deep": 3]
                ForEach(Array(stages.enumerated()), id: \.offset) { _, s in
                    let x = geo.size.width * s.start.timeIntervalSince(first) / total
                    let w = max(geo.size.width * s.end.timeIntervalSince(s.start) / total, 1)
                    RoundedRectangle(cornerRadius: 1.5).fill(palette.stage(s.kind, nil))
                        .frame(width: w, height: rowH * 0.75)
                        .position(x: x + w / 2, y: rowH * ((levels[s.kind] ?? 2) + 0.5))
                }
            }
        }
    }
}

struct WEnergyChart: View {
    let curve: [Double?]
    let palette: WidgetPalette
    var body: some View {
        let points = curve.enumerated().compactMap { i, v in v.flatMap { $0 >= 0 ? (Double(i) * 5 / 60, $0) : nil } }
        Chart(points, id: \.0) { p in
            AreaMark(x: .value("t", p.0), y: .value("e", p.1))
                .foregroundStyle(LinearGradient(colors: [palette.tint(Theme.energy).opacity(0.45), palette.tint(Theme.energy).opacity(0.02)],
                                                startPoint: .top, endPoint: .bottom))
                .interpolationMethod(.monotone)
            LineMark(x: .value("t", p.0), y: .value("e", p.1)).foregroundStyle(palette.tint(Theme.energy)).interpolationMethod(.monotone)
        }
        .chartXScale(domain: 0...24).chartYScale(domain: 0...100).chartXAxis(.hidden).chartYAxis(.hidden)
    }
}

// MARK: - Configurable metric widget

struct MetricWidgetView: View {
    let entry: ZdraveEntry
    let config: MetricConfig
    let family: WidgetFamily

    private var palette: WidgetPalette { .of(config.look) }
    private var reading: MetricReading { entry.reading(config.metric) }
    private var trend: [Double?] { Array((entry.history[config.metric] ?? []).suffix(config.trend.rawValue)) }
    private var effectiveStyle: WidgetStyleKind {
        config.style == .ring && reading.progress == nil ? .number : config.style
    }

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: Text("\(config.metric.title) \(reading.value)\(reading.unit) · \(reading.caption)")
        case .systemMedium: medium
        default: small
        }
    }

    // Small

    @ViewBuilder private var small: some View {
        if config.metric == .sleepScore && effectiveStyle != .trend {
            smallSleep
        } else {
            VStack(alignment: .leading, spacing: 4) {
                WHeader(title: config.metric.title, symbol: config.metric.symbol, color: reading.color, palette: palette)
                switch effectiveStyle {
                case .ring:
                    WRing(progress: reading.progress ?? 0, color: reading.color, palette: palette, lineWidth: 9) {
                        WValue(reading: reading, size: 30, palette: palette).offset(y: 2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.horizontal, 10)
                    caption
                case .number:
                    Spacer(minLength: 0)
                    WValue(reading: reading, size: 44, palette: palette)
                    caption
                    Spacer(minLength: 0)
                case .trend:
                    WValue(reading: reading, size: 30, palette: palette)
                    caption
                    WTrendBars(values: trend, color: reading.color, palette: palette, colorFor: barColor)
                }
                if config.showDefinition {
                    Text(config.metric.definition).font(.system(size: 9)).foregroundStyle(palette.tertiary)
                        .lineLimit(2).minimumScaleFactor(0.85)
                }
            }
        }
    }

    // Free height is split between the gaps (header | ring | stages) instead of piling up under the legend.
    private var smallSleep: some View {
        VStack(alignment: .leading, spacing: 0) {
            WHeader(title: "Sleep", symbol: "moon.fill", color: Theme.sleep, palette: palette)
            Spacer(minLength: 6)
            HStack(spacing: 10) {
                WRing(progress: reading.progress ?? 0, color: Theme.sleep, palette: palette, lineWidth: 6, arc: false) {
                    Text(reading.value).font(.system(size: 20, weight: .bold, design: .rounded)).foregroundStyle(palette.primary)
                }
                .frame(width: 52, height: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.asleepMinutes.map { WFmt.compactHM(Double($0)) } ?? "--")
                        .font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(palette.primary)
                    Text("asleep").font(.system(size: 10)).foregroundStyle(palette.secondary)
                    Text("\(WFmt.time(entry.sleepStart))\u{2009}→\u{2009}\(WFmt.time(entry.sleepEnd))").font(.system(size: 9)).foregroundStyle(palette.tertiary)
                }
            }
            Spacer(minLength: 8)
            WStageBar(minutes: entry.stageMinutes, palette: palette).frame(height: 6)
            WStageLegend(minutes: entry.stageMinutes, palette: palette, fontSize: 9, rowSpacing: 5)
                .padding(.top, 7)
        }
    }

    private var caption: some View {
        Text(reading.caption).font(.system(size: 11, weight: .semibold)).foregroundStyle(palette.tint(reading.color))
            .lineLimit(1).minimumScaleFactor(0.7)
    }

    private var barColor: ((Double) -> Color)? {
        switch config.metric {
        case .recovery: { $0 >= 67 ? Theme.recoveryHigh : $0 >= 34 ? Theme.recoveryMid : Theme.recoveryLow }
        case .stress: { WFmt.stressColor($0) }
        default: nil
        }
    }

    // Medium

    private var medium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                WHeader(title: config.metric.title, symbol: config.metric.symbol, color: reading.color, palette: palette)
                if config.metric == .sleepScore {
                    WRing(progress: reading.progress ?? 0, color: Theme.sleep, palette: palette, lineWidth: 8, arc: false) {
                        Text(reading.value).font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(palette.primary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(6)
                } else if effectiveStyle == .ring {
                    WRing(progress: reading.progress ?? 0, color: reading.color, palette: palette, lineWidth: 9) {
                        WValue(reading: reading, size: 30, palette: palette).offset(y: 2)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 6)
                } else {
                    Spacer(minLength: 0)
                    WValue(reading: reading, size: 42, palette: palette)
                    Spacer(minLength: 0)
                }
                caption
            }
            .frame(width: 128)

            VStack(alignment: .leading, spacing: 5) {
                if config.showDefinition {
                    Text(config.metric.definition).font(.system(size: 10)).foregroundStyle(palette.tertiary).lineLimit(2)
                }
                if config.metric == .sleepScore {
                    WHypnogram(stages: entry.stages, palette: palette).frame(height: 34)
                    WStageLegend(minutes: entry.stageMinutes, palette: palette, fontSize: 10)
                    if let n = entry.sleep?.need {
                        Text("Tonight \(WFmt.compactHM(n.needTonightHours * 60)) · bed \(WFmt.clock(n.bedtime.bedMinuteOfDay))")
                            .font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.tint(Theme.sleep))
                    }
                } else {
                    ForEach(reading.details, id: \.self) { line in
                        Text(line).font(.system(size: 11, weight: .medium)).foregroundStyle(palette.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Text("\(config.trend.rawValue) days").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.tertiary)
                    WTrendBars(values: trend, color: reading.color, palette: palette, colorFor: barColor).frame(height: 38)
                }
            }
        }
    }

    // Lock screen

    @ViewBuilder private var circular: some View {
        if let p = reading.progress {
            Gauge(value: p) {
                Image(systemName: config.metric.symbol)
            } currentValueLabel: {
                Text(reading.value).minimumScaleFactor(0.5)
            }
            .gaugeStyle(.accessoryCircular)
        } else {
            VStack(spacing: 0) {
                Image(systemName: config.metric.symbol).font(.caption2)
                Text(reading.value).font(.system(size: 16, weight: .bold, design: .rounded)).minimumScaleFactor(0.5)
            }
        }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Image(systemName: config.metric.symbol)
                Text(config.metric.title).fontWeight(.semibold)
            }
            .font(.caption2)
            Text("\(reading.value)\(reading.unit)").font(.system(size: 22, weight: .bold, design: .rounded))
            Text(reading.caption).font(.caption2).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Dashboard

struct DashboardWidgetView: View {
    let entry: ZdraveEntry
    let metrics: [MetricKind]
    let look: WidgetLook
    let family: WidgetFamily
    private var palette: WidgetPalette { .of(look) }

    var body: some View {
        if family == .systemLarge {
            VStack(alignment: .leading, spacing: 10) {
                Text("ZDRAVE · \(entry.day ?? "")").font(.system(size: 10, weight: .bold)).foregroundStyle(palette.tertiary)
                let ms = Array(metrics.prefix(4))
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 10) {
                        ForEach(0..<2, id: \.self) { col in
                            if row * 2 + col < ms.count { largeTile(ms[row * 2 + col]) }
                        }
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        } else {
            HStack(spacing: 6) {
                ForEach(Array(metrics.prefix(4).enumerated()), id: \.offset) { _, m in mediumTile(m) }
            }
        }
    }

    private func mediumTile(_ m: MetricKind) -> some View {
        let r = entry.reading(m)
        return VStack(spacing: 5) {
            Group {
                if let p = r.progress {
                    WRing(progress: p, color: r.color, palette: palette, lineWidth: 6, arc: false) {
                        Text(r.value).font(.system(size: 17, weight: .bold, design: .rounded)).foregroundStyle(palette.primary).minimumScaleFactor(0.5)
                    }
                } else {
                    Text(r.value).font(.system(size: 19, weight: .bold, design: .rounded)).foregroundStyle(palette.tint(r.color)).minimumScaleFactor(0.5)
                }
            }
            .frame(width: 62, height: 62)
            Text(m.title).font(.system(size: 10, weight: .bold)).foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.7)
            Text(r.caption).font(.system(size: 9)).foregroundStyle(palette.tertiary).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity)
        .widgetURL(m.deepLink)
    }

    private func largeTile(_ m: MetricKind) -> some View {
        let r = entry.reading(m)
        return VStack(alignment: .leading, spacing: 4) {
            WHeader(title: m.title, symbol: m.symbol, color: r.color, palette: palette)
            HStack(alignment: .center, spacing: 8) {
                if let p = r.progress {
                    WRing(progress: p, color: r.color, palette: palette, lineWidth: 6, arc: false) {
                        Text(r.value).font(.system(size: 18, weight: .bold, design: .rounded)).foregroundStyle(palette.primary).minimumScaleFactor(0.5)
                    }
                    .frame(width: 56, height: 56)
                } else {
                    WValue(reading: r, size: 26, palette: palette)
                }
                Text(r.caption).font(.system(size: 10, weight: .semibold)).foregroundStyle(palette.tint(r.color)).lineLimit(2)
            }
            Spacer(minLength: 0)
            Text("7 days").font(.system(size: 8, weight: .bold)).foregroundStyle(palette.tertiary)
            WTrendBars(values: Array((entry.history[m] ?? []).suffix(7)), color: r.color, palette: palette).frame(height: 34)
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.track.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Today (Recovery + Strain + Energy)

struct TodayWidgetView: View {
    let entry: ZdraveEntry
    let look: WidgetLook
    var body: some View {
        let palette = WidgetPalette.of(look)
        let r = entry.reading(.recovery), s = entry.reading(.strain)
        HStack(spacing: 12) {
            ForEach([(r, "RECOVERY"), (s, "STRAIN")], id: \.1) { reading, label in
                VStack(spacing: 4) {
                    WRing(progress: reading.progress ?? 0, color: reading.color, palette: palette, lineWidth: 7, arc: false) {
                        Text(reading.value).font(.system(size: 24, weight: .bold, design: .rounded)).foregroundStyle(palette.primary)
                    }
                    .frame(width: 74, height: 74)
                    Text(label).font(.system(size: 9, weight: .bold)).foregroundStyle(palette.tint(reading.color))
                    Text(reading.caption).font(.system(size: 9)).foregroundStyle(palette.tertiary).lineLimit(1)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(entry.energy?.end.map { "\(Int($0.rounded()))" } ?? "--").font(.system(size: 24, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.tint(Theme.energy))
                    Text("ENERGY").font(.system(size: 9, weight: .bold)).foregroundStyle(palette.tint(Theme.energy))
                }
                if let e = entry.energy { WEnergyChart(curve: e.curve, palette: palette).frame(height: 50) }
                if let n = entry.sleep?.need {
                    Text("bed \(WFmt.clock(n.bedtime.bedMinuteOfDay)) · need \(WFmt.compactHM(n.needTonightHours * 60))")
                        .font(.system(size: 9)).foregroundStyle(palette.secondary).lineLimit(1)
                }
            }
        }
    }
}
