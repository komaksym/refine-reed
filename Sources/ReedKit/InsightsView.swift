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
                if let error = model.insightsError {
                    errorBanner(error)
                }
                statsSection
                categorySection
                recurringSection
                historySection
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ReedTheme.canvas)
        .onAppear { model.refreshInsights() }
    }

    private var statsSection: some View {
        ReedSection("Overview") {
            VStack(alignment: .leading, spacing: 16) {
                timeRangePanel
                activityPanel
                summaryPanel
            }
        }
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(ReedTheme.Fonts.bodyMedium)
                .foregroundStyle(ReedTheme.removed)
            Text(message)
                .font(ReedTheme.Fonts.body)
                .foregroundStyle(ReedTheme.ink)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                .fill(ReedTheme.removedWash)
        )
        .overlay(
            RoundedRectangle(cornerRadius: ReedTheme.Radius.panel, style: .continuous)
                .stroke(ReedTheme.removed.opacity(0.35), lineWidth: ReedTheme.Stroke.ui)
        )
    }

    private var timeRangePanel: some View {
        ReedPanel {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Time Range")
                        .font(ReedTheme.Fonts.rowTitle)
                        .foregroundStyle(ReedTheme.ink)
                    Text(model.periodLabel)
                        .font(ReedTheme.Fonts.captionDigit)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("insights.periodLabel")
                }
                Spacer(minLength: 8)
                ReedSegmentedControl(
                    selection: Binding(
                        get: { model.insightRange },
                        set: { model.setInsightRange($0) }
                    )
                )
            }
            .padding(16)
        }
    }

    private var activityPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 16) {
                    chartLegendItem(color: ReedTheme.chartBar, title: "Sentences checked", isLine: false)
                    chartLegendItem(color: ReedTheme.chartLine, title: "Corrections applied", isLine: true)
                    Spacer(minLength: 0)
                }
                .accessibilityHidden(true)
                if model.stats.totalAccepted == 0 && model.stats.sentencesChecked == 0 {
                    emptyChart
                } else {
                    ActivityChart(
                        buckets: model.stats.buckets,
                        checkedBuckets: model.stats.checkedBuckets,
                        range: model.insightRange,
                        calendar: model.calendarForDisplay
                    )
                }
            }
            .padding(16)
        }
    }

    private func chartLegendItem(color: Color, title: String, isLine: Bool) -> some View {
        HStack(spacing: 8) {
            if isLine {
                Capsule()
                    .fill(color)
                    .frame(width: 16, height: 4)
            } else {
                Capsule()
                    .fill(color)
                    .frame(width: 8, height: 8)
            }
            Text(title)
                .font(ReedTheme.Fonts.caption)
                .foregroundStyle(ReedTheme.secondaryInk)
        }
    }

    private var emptyChart: some View {
        ReedEmptyState(
            icon: "chart.bar.xaxis",
            title: "No activity in this range",
            message: "Write in Polish in any app; checks and accepted fixes land here.",
            titleIdentifier: "insights.emptyChartTitle"
        )
        .frame(maxWidth: .infinity, minHeight: 208)
    }

    private var summaryPanel: some View {
        ReedPanel {
            VStack(spacing: 0) {
                InsightSummaryRow(title: "Corrections applied", value: model.stats.totalAccepted)
                hairlineDivider
                InsightSummaryRow(title: "Sentences checked", value: model.stats.sentencesChecked)
                hairlineDivider
                InsightSummaryRow(title: "Words checked", value: model.stats.wordsChecked)
                hairlineDivider
                InsightSummaryRow(title: "Suggestions dismissed", value: model.stats.suggestionsDismissed)
                hairlineDivider
                InsightSummaryRow(title: "Recurring edits", value: model.stats.recurringEdits.count)
            }
        }
    }

    private var categorySection: some View {
        ReedSection(
            "Corrections by category",
            accessory: {
                if let top = model.stats.categoryCounts.uniqueLeader {
                    Text("Most frequent: \(top.category.title)")
                        .lineLimit(1)
                }
            },
            content: {
                ReedPanel {
                    VStack(spacing: 0) {
                        ForEach(Array(model.stats.displayCategories.enumerated()), id: \.element) { index, category in
                            CategoryStatRow(
                                category: category,
                                count: model.stats.count(for: category),
                                total: model.stats.totalAccepted
                            )
                            .padding(.horizontal, 16)
                            if index < MistakeCategory.allCases.count - 1 {
                                hairlineDivider
                            }
                        }
                    }
                }
            }
        )
    }

    private var recurringSummary: String {
        let count = model.stats.recurringEdits.count
        if count == 0 { return "No recurring edits in this range" }
        return count == 1 ? "1 recurring edit" : "\(count) recurring edits"
    }

    private var recurringSection: some View {
        ReedSection(
            "Recurring edits",
            accessory: {
                Text(recurringSummary)
            },
            content: {
                ReedPanel {
                    if model.stats.recurringEdits.isEmpty {
                        Text("No edit repeated in this range yet. Patterns you fix more than once appear here.")
                            .font(ReedTheme.Fonts.body)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(
                                Array(model.stats.recurringEdits.prefix(6).enumerated()),
                                id: \.element.id
                            ) { index, item in
                                if index > 0 {
                                    hairlineDivider
                                }
                                RecurringEditRow(item: item)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 12)
                                    .frame(minHeight: 44, alignment: .leading)
                            }
                        }
                    }
                }
            }
        )
    }

    private var historySection: some View {
        ReedSection(
            "Correction history",
            accessory: {
                Text(historyCountLabel)
                    .lineLimit(1)
                    .accessibilityIdentifier("insights.historyCount")
            },
            content: {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        ReedSearchField(
                            text: Binding(
                                get: { model.searchText },
                                set: { model.setSearchText($0) }
                            )
                        )
                        Spacer(minLength: 0)
                    }
                    .padding(.bottom, 8)
                    ReedPanel {
                        if model.corrections.isEmpty {
                            emptyHistory
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(model.corrections.enumerated()), id: \.element.id) { index, correction in
                                    if index > 0 {
                                        hairlineDivider
                                    }
                                    HistoryRow(correction: correction, calendar: model.calendarForDisplay)
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 12)
                                        .frame(minHeight: 44, alignment: .leading)
                                }
                                hairlineDivider
                                ReedLockFooter(
                                    text:
                                        "Stored locally in SQLite. Search matches Polish letters without diacritics."
                                )
                            }
                        }
                    }
                }
            }
        )
    }

    private var trimmedSearch: String {
        model.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var emptyHistory: some View {
        let searchEmpty = trimmedSearch.isEmpty
        return ReedEmptyState(
            icon: searchEmpty ? "text.badge.plus" : "magnifyingglass",
            title: searchEmpty ? "No accepted corrections yet" : "Nothing matches „\(model.searchText)”",
            message:
                searchEmpty
                ? "Write in Polish in any app. Accepted suggestions collect here, searchable by phrase."
                : "Try a shorter phrase or a different time range.",
            titleIdentifier: "insights.emptyHistoryTitle"
        )
        .padding(16)
    }

    private var historyCountLabel: String {
        let count = model.corrections.count
        let noun = count == 1 ? "entry" : "entries"
        if model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(count) \(noun)"
        }
        return "\(count) \(noun) for „\(model.searchText)”"
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(ReedTheme.border)
            .frame(height: ReedTheme.Stroke.ui)
            .padding(.horizontal, 16)
    }
}

private struct InsightSummaryRow: View {
    let title: String
    let value: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title)
                .font(ReedTheme.Fonts.rowTitle)
                .foregroundStyle(ReedTheme.ink)
            Spacer(minLength: 8)
            Text("\(value)")
                .font(ReedTheme.Fonts.metric)
                .foregroundStyle(ReedTheme.ink)
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title): \(value)")
    }
}

struct CategoryStatRow: View {
    let category: MistakeCategory
    let count: Int
    let total: Int

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: category.symbolName)
                .font(ReedTheme.Fonts.bodyMedium)
                .foregroundStyle(count > 0 ? ReedTheme.accent : ReedTheme.tertiaryInk)
                .frame(width: ReedTheme.Layout.iconColumn, height: 16, alignment: .center)
            Text(category.title)
                .font(ReedTheme.Fonts.rowTitle)
                .foregroundStyle(count > 0 ? ReedTheme.ink : ReedTheme.secondaryInk)
            Spacer(minLength: 8)
            if total > 0 {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ReedTheme.chartBarSoft)
                        if count > 0 {
                            Capsule()
                                .fill(ReedTheme.chartBar)
                                .frame(
                                    width: max(8, proxy.size.width * CGFloat(count) / CGFloat(max(1, total)))
                                )
                        }
                    }
                }
                .frame(width: 112, height: 8)
            }
            Text("\(count)")
                .font(ReedTheme.Fonts.metric)
                .foregroundStyle(count > 0 ? ReedTheme.ink : ReedTheme.tertiaryInk)
                .frame(width: 44, alignment: .trailing)
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(category.title): \(count)")
    }
}

struct RecurringEditRow: View {
    let item: RecurringEdit
    var showsCount: Bool = true

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ReedDiffText(
                segments: TextDiff.segments(original: item.original, suggestion: item.suggestion)
            )
            VStack(alignment: .trailing, spacing: 8) {
                if showsCount {
                    ReedBadge {
                        Text("×\(item.count)")
                            .font(ReedTheme.Fonts.badgeDigit)
                    }
                }
                CategoryBadge(category: item.category)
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                CategoryBadge(category: correction.category)
                Spacer()
                Text(formattedDate)
                    .font(ReedTheme.Fonts.captionDigit)
                    .foregroundStyle(ReedTheme.secondaryInk)
            }
            ReedDiffText(
                segments: TextDiff.segments(original: correction.original, suggestion: correction.suggestion)
            )
            if !correction.explanation.isEmpty {
                Text(correction.explanation)
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .lineSpacing(4)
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

    private let plotLeft: CGFloat = 40
    private let plotRight: CGFloat = 32
    private let plotTop: CGFloat = 12
    private let plotBottom: CGFloat = 24
    private let chartHeight: CGFloat = 208

    var body: some View {
        GeometryReader { proxy in
            let width = max(4, proxy.size.width)
            let height = max(4, proxy.size.height)
            let plotWidth = max(4, width - plotLeft - plotRight)
            let plotHeight = max(4, height - plotTop - plotBottom)
            let bucketCount = max(1, buckets.count)
            let slot = plotWidth / CGFloat(bucketCount)
            let checkedMax = checkedBuckets.map(\.count).max() ?? 0
            let appliedMax = buckets.map(\.count).max() ?? 0
            let leftTop = axisTop(for: checkedMax, minimum: 2)
            let rightTop = axisTop(for: appliedMax, minimum: 1)
            let leftTicks = [leftTop, leftTop / 2, 0]
            let centers: [CGFloat] = (0..<buckets.count).map { index in
                plotLeft + slot * (CGFloat(index) + 0.5)
            }

            ZStack(alignment: .topLeading) {
                gridLines(plotWidth: plotWidth, plotHeight: plotHeight, tickCount: leftTicks.count)
                bars(centers: centers, slot: slot, plotHeight: plotHeight, top: leftTop)
                appliedLine(centers: centers, plotHeight: plotHeight, top: rightTop)
                axisLabels(
                    plotWidth: plotWidth,
                    plotHeight: plotHeight,
                    leftTicks: leftTicks,
                    rightTop: rightTop
                )
                xLabels(centers: centers, slot: slot, plotHeight: plotHeight)
            }
        }
        .frame(height: chartHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chartAccessibilityLabel)
    }

    @ViewBuilder
    private func gridLines(plotWidth: CGFloat, plotHeight: CGFloat, tickCount: Int) -> some View {
        ForEach(Array(0..<tickCount), id: \.self) { index in
            let y = plotTop + plotHeight * CGFloat(index) / CGFloat(max(1, tickCount - 1))
            Rectangle()
                .fill(ReedTheme.border)
                .frame(width: plotWidth, height: ReedTheme.Stroke.ui)
                .offset(x: plotLeft, y: y)
        }
    }

    @ViewBuilder
    private func bars(centers: [CGFloat], slot: CGFloat, plotHeight: CGFloat, top: Int) -> some View {
        let barWidth = min(32, max(4, slot * 0.48))
        let scale = CGFloat(max(1, top))
        ForEach(Array(buckets.enumerated()), id: \.offset) { index, _ in
            let checkedCount = index < checkedBuckets.count ? checkedBuckets[index].count : 0
            if checkedCount > 0 && centers.indices.contains(index) {
                let barHeight = max(4, plotHeight * CGFloat(checkedCount) / scale)
                Capsule()
                    .fill(ReedTheme.chartBar)
                    .frame(width: barWidth, height: barHeight)
                    .offset(
                        x: centers[index] - barWidth / 2,
                        y: plotTop + plotHeight - barHeight
                    )
            }
        }
    }

    @ViewBuilder
    private func appliedLine(centers: [CGFloat], plotHeight: CGFloat, top: Int) -> some View {
        let scale = CGFloat(max(1, top))
        let dotSize: CGFloat = 8
        let points: [CGPoint] = buckets.enumerated().compactMap { index, bucket in
            guard centers.indices.contains(index) else { return nil }
            let value = min(bucket.count, max(1, top))
            let ratio = CGFloat(value) / scale
            return CGPoint(x: centers[index], y: plotTop + plotHeight - plotHeight * ratio)
        }
        if points.count > 1 {
            Path { path in
                path.move(to: points[0])
                for point in points.dropFirst() {
                    path.addLine(to: point)
                }
            }
            .stroke(
                ReedTheme.chartLine,
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )
        }
        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
            Circle()
                .fill(ReedTheme.panel)
                .frame(width: dotSize, height: dotSize)
                .overlay(
                    Circle()
                        .strokeBorder(ReedTheme.chartLine, lineWidth: 2)
                )
                .offset(x: point.x - dotSize / 2, y: point.y - dotSize / 2)
        }
    }

    @ViewBuilder
    private func axisLabels(
        plotWidth: CGFloat,
        plotHeight: CGFloat,
        leftTicks: [Int],
        rightTop: Int
    ) -> some View {
        ForEach(Array(leftTicks.enumerated()), id: \.offset) { index, tick in
            let y = plotTop + plotHeight * CGFloat(index) / CGFloat(max(1, leftTicks.count - 1))
            Text("\(tick)")
                .font(ReedTheme.Fonts.captionDigit)
                .foregroundStyle(ReedTheme.chartBar)
                .frame(width: plotLeft - 8, alignment: .trailing)
                .offset(x: 0, y: y - 8)
            if let rightValue = rightTickLabel(index: index, rightTop: rightTop, tickCount: leftTicks.count) {
                Text(rightValue)
                    .font(ReedTheme.Fonts.captionDigit)
                    .foregroundStyle(ReedTheme.chartLine)
                    .frame(width: plotRight - 8, alignment: .leading)
                    .offset(x: plotLeft + plotWidth + 8, y: y - 8)
            }
        }
    }

    @ViewBuilder
    private func xLabels(centers: [CGFloat], slot: CGFloat, plotHeight: CGFloat) -> some View {
        ForEach(Array(buckets.enumerated()), id: \.offset) { index, bucket in
            let label = xLabel(for: bucket.start, index: index)
            if !label.isEmpty && centers.indices.contains(index) {
                let labelWidth = max(48, slot + 16)
                Text(label)
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .frame(width: labelWidth, alignment: .center)
                    .offset(
                        x: centers[index] - labelWidth / 2,
                        y: plotTop + plotHeight + 8
                    )
            }
        }
    }

    private func axisTop(for value: Int, minimum: Int) -> Int {
        if value <= 0 { return minimum }
        if value == 1 { return max(minimum, 1) }
        return value + (value % 2)
    }

    private func rightTickLabel(index: Int, rightTop: Int, tickCount: Int) -> String? {
        if rightTop <= 1 {
            if index == 0 { return "1" }
            if index == tickCount - 1 { return "0" }
            return nil
        }
        switch index {
        case 0:
            return "\(rightTop)"
        case 1:
            return "\(rightTop / 2)"
        default:
            return "0"
        }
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
