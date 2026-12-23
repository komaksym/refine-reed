import Foundation
import ReedCore
import SwiftUI

public struct InsightsView: View {
    @ObservedObject public var model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                header
                if let error = model.insightsError {
                    errorBanner(error)
                }
                timeRangePanel
                proofreadingMetricsPanel
                activityPanel
                recurringPanel
                historyPanel
            }
            .padding(.horizontal, 26)
            .padding(.top, 42)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ReedTheme.canvas)
        .onAppear { model.refreshInsights() }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Insights")
                    .font(ReedTheme.Fonts.display(34))
                    .foregroundStyle(ReedTheme.ink)
                Text("Accepted Polish corrections, kept on this Mac.")
                    .font(ReedTheme.Fonts.body(13))
                    .foregroundStyle(ReedTheme.secondaryInk)
            }
            Spacer(minLength: 8)
            ReedSearchField(
                text: Binding(
                    get: { model.searchText },
                    set: { model.setSearchText($0) }
                )
            )
        }
        .padding(.bottom, 2)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(ReedTheme.butter)
            Text(message)
                .font(ReedTheme.Fonts.body(12.5))
                .foregroundStyle(ReedTheme.ink)
            Spacer()
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ReedTheme.errorWash))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(ReedTheme.removed.opacity(0.25), lineWidth: 1)
        )
    }

    private var timeRangePanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Time Range")
                            .font(ReedTheme.Fonts.label(13, weight: .semibold))
                            .foregroundStyle(ReedTheme.ink)
                        Text(model.periodLabel)
                            .font(ReedTheme.Fonts.body(12))
                            .foregroundStyle(ReedTheme.secondaryInk)
                    }
                    Spacer(minLength: 8)
                    RangeSegmentedControl(
                        selection: Binding(
                            get: { model.insightRange },
                            set: { model.setInsightRange($0) }
                        )
                    )
                }
                Divider().overlay(ReedTheme.border)
                HStack(alignment: .bottom, spacing: 14) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(model.stats.totalAccepted)")
                            .font(ReedTheme.Fonts.display(44))
                            .foregroundStyle(ReedTheme.ink)
                            .monospacedDigit()
                        Text(model.stats.totalAccepted == 1 ? "accepted correction" : "accepted corrections")
                            .font(ReedTheme.Fonts.body(12.5))
                            .foregroundStyle(ReedTheme.secondaryInk)
                    }
                    Spacer(minLength: 8)
                    VStack(alignment: .trailing, spacing: 5) {
                        if let top = model.stats.categoryCounts.first {
                            HStack(spacing: 5) {
                                Text("Most frequent")
                                    .font(ReedTheme.Fonts.body(12))
                                    .foregroundStyle(ReedTheme.secondaryInk)
                                Text("\(top.category.title) · \(top.count)")
                                    .font(ReedTheme.Fonts.label(12.5, weight: .semibold))
                                    .foregroundStyle(ReedTheme.ink)
                            }
                        } else {
                            Text("No category data yet")
                                .font(ReedTheme.Fonts.body(12))
                                .foregroundStyle(ReedTheme.secondaryInk)
                        }
                        Text(recurringSummary)
                            .font(ReedTheme.Fonts.body(12))
                            .foregroundStyle(ReedTheme.secondaryInk)
                    }
                }
            }
            .padding(17)
        }
    }

    private var proofreadingMetricsPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Proofreading activity")
                        .font(ReedTheme.Fonts.display(21))
                        .foregroundStyle(ReedTheme.ink)
                    Spacer(minLength: 8)
                    Text(model.insightRange.title)
                        .font(ReedTheme.Fonts.body(11.5))
                        .foregroundStyle(ReedTheme.tertiaryInk)
                }
                VStack(spacing: 0) {
                    InsightMetricRow(
                        icon: "text.alignleft",
                        title: "Sentences checked",
                        value: model.stats.sentencesChecked,
                        tint: ReedTheme.chartLine,
                        wash: ReedTheme.removedWash.opacity(0.75)
                    )
                    Divider().overlay(ReedTheme.border.opacity(0.7))
                    InsightMetricRow(
                        icon: "text.word.spacing",
                        title: "Words checked",
                        value: model.stats.wordsChecked,
                        tint: ReedTheme.chartBar,
                        wash: ReedTheme.accentWash
                    )
                    Divider().overlay(ReedTheme.border.opacity(0.7))
                    InsightMetricRow(
                        icon: "xmark.circle",
                        title: "Suggestions dismissed",
                        value: model.stats.suggestionsDismissed,
                        tint: ReedTheme.butter,
                        wash: ReedTheme.butterWash
                    )
                }
            }
            .padding(17)
        }
    }

    private var recurringSummary: String {
        let count = model.stats.recurringEdits.count
        if count == 0 { return "No recurring edits in this range" }
        return count == 1 ? "1 recurring edit" : "\(count) recurring edits"
    }

    private var activityPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Activity")
                        .font(ReedTheme.Fonts.display(21))
                        .foregroundStyle(ReedTheme.ink)
                    Spacer()
                    HStack(spacing: 10) {
                        chartLegendItem(color: ReedTheme.chartLine, title: "Sentences checked")
                        chartLegendItem(color: ReedTheme.chartBar, title: "Corrections applied")
                    }
                }
                ZStack {
                    ActivityChart(
                        buckets: model.stats.buckets,
                        checkedBuckets: model.stats.checkedBuckets,
                        range: model.insightRange,
                        calendar: model.calendarForDisplay
                    )
                    if model.stats.totalAccepted == 0 && model.stats.sentencesChecked == 0 {
                        VStack(spacing: 3) {
                            Text("No activity in this range")
                                .font(ReedTheme.Fonts.body(12.5, weight: .medium))
                                .foregroundStyle(ReedTheme.secondaryInk)
                            Text("Write in Polish in any app; checks and accepted fixes land here.")
                                .font(ReedTheme.Fonts.body(11.5))
                                .foregroundStyle(ReedTheme.tertiaryInk)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ReedTheme.panel.opacity(0.92)))
                    }
                }
                Divider().overlay(ReedTheme.border)
                VStack(spacing: 0) {
                    ForEach(Array(MistakeCategory.allCases.enumerated()), id: \.element) { index, category in
                        CategoryStatRow(
                            category: category,
                            count: model.stats.count(for: category),
                            total: model.stats.totalAccepted
                        )
                        if index < MistakeCategory.allCases.count - 1 {
                            Divider().overlay(ReedTheme.border.opacity(0.7))
                        }
                    }
                }
            }
            .padding(17)
        }
    }

    private func chartLegendItem(color: Color, title: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(color)
                .frame(width: 8, height: 8)
            Text(title)
                .font(ReedTheme.Fonts.body(11.5))
                .foregroundStyle(ReedTheme.secondaryInk)
        }
    }

    private var recurringPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Recurring edits")
                        .font(ReedTheme.Fonts.display(21))
                        .foregroundStyle(ReedTheme.ink)
                    Spacer()
                    Text(recurringSummary)
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
                if model.stats.recurringEdits.isEmpty {
                    Text("No edit repeated in this range yet. Patterns you fix more than once appear here.")
                        .font(ReedTheme.Fonts.body(12.5))
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(spacing: 10) {
                        ForEach(Array(model.stats.recurringEdits.prefix(6).enumerated()), id: \.element.id) {
                            index, item in
                            if index > 0 { Divider().overlay(ReedTheme.border.opacity(0.7)) }
                            RecurringEditRow(item: item)
                        }
                    }
                }
            }
            .padding(17)
        }
    }

    private var historyPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Correction history")
                        .font(ReedTheme.Fonts.display(21))
                        .foregroundStyle(ReedTheme.ink)
                    Spacer()
                    Text(historyCountLabel)
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
                .padding(.horizontal, 17)
                .padding(.top, 17)
                .padding(.bottom, 12)

                if model.corrections.isEmpty {
                    Divider().overlay(ReedTheme.border)
                    emptyHistory
                } else {
                    ForEach(Array(model.corrections.enumerated()), id: \.element.id) { index, correction in
                        Divider().overlay(ReedTheme.border.opacity(0.75))
                        HistoryRow(correction: correction, calendar: model.calendarForDisplay)
                            .padding(.horizontal, 17)
                            .padding(.vertical, 12)
                    }
                    Divider().overlay(ReedTheme.border.opacity(0.75))
                    HStack(spacing: 5) {
                        Image(systemName: "lock")
                            .font(.system(size: 10, weight: .medium))
                        Text("Stored locally in SQLite · search matches Polish letters without diacritics")
                            .font(ReedTheme.Fonts.body(11))
                    }
                    .foregroundStyle(ReedTheme.tertiaryInk)
                    .padding(.horizontal, 17)
                    .padding(.vertical, 10)
                }
            }
        }
    }

    private var historyCountLabel: String {
        let count = model.corrections.count
        let noun = count == 1 ? "entry" : "entries"
        if model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(count) \(noun)"
        }
        return "\(count) \(noun) for „\(model.searchText)”"
    }

    private var emptyHistory: some View {
        VStack(spacing: 8) {
            Image(
                systemName: model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "text.badge.plus" : "magnifyingglass"
            )
            .font(.system(size: 24, weight: .light))
            .foregroundStyle(ReedTheme.tertiaryInk)
            Text(
                model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "No accepted corrections yet" : "Nothing matches „\(model.searchText)”"
            )
            .font(ReedTheme.Fonts.body(13.5, weight: .medium))
            .foregroundStyle(ReedTheme.ink)
            Text(
                model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Write in Polish in any app. Accepted suggestions collect here, searchable by phrase."
                    : "Try a shorter phrase or a different time range."
            )
            .font(ReedTheme.Fonts.body(12))
            .foregroundStyle(ReedTheme.secondaryInk)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 330)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }
}

struct InsightMetricRow: View {
    let icon: String
    let title: String
    let value: Int
    let tint: Color
    let wash: Color

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(wash)
                    .frame(width: 28, height: 28)
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(tint)
            }
            Text(title)
                .font(ReedTheme.Fonts.body(13))
                .foregroundStyle(ReedTheme.ink)
            Spacer(minLength: 8)
            Text("\(value)")
                .font(ReedTheme.Fonts.mono(14.5, weight: .semibold))
                .foregroundStyle(value > 0 ? ReedTheme.ink : ReedTheme.tertiaryInk)
                .monospacedDigit()
        }
        .padding(.vertical, 7)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
    }
}

struct CategoryStatRow: View {
    let category: MistakeCategory
    let count: Int
    let total: Int

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: category.symbolName)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(count > 0 ? ReedTheme.accent : ReedTheme.tertiaryInk)
                .frame(width: 16)
            Text(category.title)
                .font(ReedTheme.Fonts.body(13))
                .foregroundStyle(count > 0 ? ReedTheme.ink : ReedTheme.secondaryInk)
            Spacer(minLength: 8)
            if total > 0 && count > 0 {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ReedTheme.chartBarSoft.opacity(0.55))
                        Capsule().fill(ReedTheme.chartBar)
                            .frame(width: max(3, proxy.size.width * CGFloat(count) / CGFloat(max(1, total))))
                    }
                }
                .frame(width: 86, height: 5)
            }
            Text("\(count)")
                .font(ReedTheme.Fonts.mono(12, weight: count > 0 ? .medium : .regular))
                .foregroundStyle(count > 0 ? ReedTheme.ink : ReedTheme.tertiaryInk)
                .frame(width: 24, alignment: .trailing)
        }
        .frame(height: 31)
    }
}

struct RecurringEditRow: View {
    let item: RecurringEdit

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            DiffTextBuilder.text(
                from: TextDiff.segments(original: item.original, suggestion: item.suggestion),
                fontSize: 12.5
            )
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 5) {
                Text("×\(item.count)")
                    .font(ReedTheme.Fonts.mono(12, weight: .semibold))
                    .foregroundStyle(ReedTheme.butter)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(ReedTheme.butterWash))
                CategoryBadge(category: item.category, compact: true)
            }
        }
    }
}

struct HistoryRow: View {
    let correction: AcceptedCorrection
    let calendar: Calendar

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "MMM d, HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                CategoryBadge(category: correction.category, compact: true)
                Spacer()
                Text(formattedDate)
                    .font(ReedTheme.Fonts.body(11.5))
                    .foregroundStyle(ReedTheme.tertiaryInk)
            }
            DiffTextBuilder.text(
                from: TextDiff.segments(original: correction.original, suggestion: correction.suggestion),
                fontSize: 13
            )
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            if !correction.explanation.isEmpty {
                Text(correction.explanation)
                    .font(ReedTheme.Fonts.body(12))
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .lineSpacing(1.5)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var formattedDate: String {
        let formatter = Self.dateFormatter
        formatter.timeZone = calendar.timeZone
        return formatter.string(from: correction.timestamp)
    }
}

struct ActivityChart: View {
    let buckets: [InsightBucket]
    let checkedBuckets: [InsightBucket]
    let range: InsightRange
    let calendar: Calendar

    private let plotLeft: CGFloat = 28
    private let plotRight: CGFloat = 6
    private let plotTop: CGFloat = 18
    private let plotBottom: CGFloat = 24

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let height = max(1, proxy.size.height)
            let plotWidth = max(1, width - plotLeft - plotRight)
            let plotHeight = max(1, height - plotTop - plotBottom)
            let maxCount = max(
                1,
                max(buckets.map(\.count).max() ?? 0, checkedBuckets.map(\.count).max() ?? 0)
            )
            let slot = plotWidth / CGFloat(max(1, buckets.count))
            let barWidth = min(13, max(2.5, slot * 0.28))
            let barGap: CGFloat = buckets.count > 16 ? 0.5 : 2
            let pairWidth = barWidth * 2 + barGap
            let ticks = tickValues(maxCount: maxCount)

            ZStack(alignment: .topLeading) {
                ForEach(Array(ticks.enumerated()), id: \.offset) { index, tick in
                    let y = plotTop + plotHeight * CGFloat(index) / CGFloat(max(1, ticks.count - 1))
                    Rectangle()
                        .fill(ReedTheme.border.opacity(0.75))
                        .frame(width: plotWidth, height: 0.8)
                        .offset(x: plotLeft, y: y)
                    if index == 0 || index == ticks.count - 1 || tick != ticks.first {
                        Text("\(tick)")
                            .font(ReedTheme.Fonts.mono(10))
                            .foregroundStyle(ReedTheme.tertiaryInk)
                            .frame(width: plotLeft - 7, alignment: .trailing)
                            .offset(x: 0, y: y - 6)
                    }
                }

                ForEach(Array(buckets.enumerated()), id: \.offset) { index, bucket in
                    let centerX = plotLeft + slot * CGFloat(index) + slot / 2
                    let checkedCount = index < checkedBuckets.count ? checkedBuckets[index].count : 0
                    if checkedCount > 0 {
                        let barHeight = max(3, plotHeight * CGFloat(checkedCount) / CGFloat(maxCount))
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(ReedTheme.chartLine)
                            .frame(width: barWidth, height: barHeight)
                            .offset(
                                x: centerX - pairWidth / 2,
                                y: plotTop + plotHeight - barHeight
                            )
                    }
                    if bucket.count > 0 {
                        let barHeight = max(3, plotHeight * CGFloat(bucket.count) / CGFloat(maxCount))
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(ReedTheme.chartBar)
                            .frame(width: barWidth, height: barHeight)
                            .offset(
                                x: centerX - pairWidth / 2 + barWidth + barGap,
                                y: plotTop + plotHeight - barHeight
                            )
                    }
                    let label = xLabel(for: bucket.start, index: index)
                    if !label.isEmpty {
                        Text(label)
                            .font(ReedTheme.Fonts.body(10.5))
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .frame(width: max(44, slot + 18), alignment: .center)
                            .offset(
                                x: plotLeft + slot * CGFloat(index) + slot / 2 - max(44, slot + 18) / 2,
                                y: plotTop + plotHeight + 6
                            )
                    }
                }
            }
        }
        .frame(height: 176)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chartAccessibilityLabel)
    }

    private func tickValues(maxCount: Int) -> [Int] {
        if maxCount >= 2 {
            return [maxCount, maxCount / 2, 0]
        }
        return [maxCount, 0]
    }

    private func xLabel(for date: Date, index: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = calendar.timeZone
        switch range {
        case .last7Days:
            formatter.dateFormat = "EEE"
            return formatter.string(from: date)
        case .last30Days:
            guard index % 5 == 0 else { return "" }
            formatter.dateFormat = "MMM d"
            return formatter.string(from: date)
        case .allTime:
            guard buckets.count <= 6 || index % 2 == 0 else { return "" }
            formatter.dateFormat = "MMM"
            return formatter.string(from: date)
        }
    }

    private var chartAccessibilityLabel: String {
        let applied = buckets.map(\.count).reduce(0, +)
        let checked = checkedBuckets.map(\.count).reduce(0, +)
        return
            "Proofreading chart for \(range.title): \(checked) sentences checked, \(applied) corrections applied"
    }
}
