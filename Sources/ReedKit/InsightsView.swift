import Foundation
import ReedCore
import SwiftUI

public struct InsightsView: View {
    @ObservedObject public var model: AppModel
    @Environment(\.colorScheme) private var colorScheme

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                if let error = model.insightsError {
                    errorBanner(error)
                }
                statsSection
                categorySection
                recurringSection
                historySection
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ReedTheme.canvas)
        .onAppear { model.refreshInsights() }
    }

    private var statsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            ReedSectionHeader("Overview")
            VStack(alignment: .leading, spacing: 10) {
                timeRangePanel
                activityPanel
                summaryPanel
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(ReedTheme.butter)
            Text(message)
                .font(ReedTheme.Fonts.helper)
                .foregroundStyle(ReedTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ReedTheme.errorWash)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(ReedTheme.removed.opacity(0.25), lineWidth: 1)
        )
    }

    private var timeRangePanel: some View {
        ReedPanel {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Time Range")
                        .font(ReedTheme.Fonts.rowTitle)
                        .foregroundStyle(ReedTheme.ink)
                    Text(model.periodLabel)
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .monospacedDigit()
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("insights.periodLabel")
                }
                Spacer(minLength: 8)
                InsightRangePicker(
                    selection: Binding(
                        get: { model.insightRange },
                        set: { model.setInsightRange($0) }
                    )
                )
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(minHeight: 76)
        }
    }

    private var activityPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    chartLegendItem(color: ReedTheme.chartBar, title: "Sentences checked", isLine: false)
                    chartLegendItem(color: ReedTheme.chartLine, title: "Corrections applied", isLine: true)
                    Spacer(minLength: 0)
                }
                .accessibilityHidden(true)
                ZStack {
                    ActivityChart(
                        buckets: model.stats.buckets,
                        checkedBuckets: model.stats.checkedBuckets,
                        range: model.insightRange,
                        calendar: model.calendarForDisplay
                    )
                    if model.stats.totalAccepted == 0 && model.stats.sentencesChecked == 0 {
                        emptyChart
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 16)
            .padding(.bottom, 14)
        }
    }

    private func chartLegendItem(color: Color, title: String, isLine: Bool) -> some View {
        HStack(spacing: 6) {
            if isLine {
                Capsule()
                    .fill(color)
                    .frame(width: 12, height: 2.5)
            } else {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(color.opacity(colorScheme == .light ? 0.65 : 1))
                    .frame(width: 8, height: 8)
            }
            Text(title)
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(ReedTheme.secondaryInk)
        }
    }

    private var emptyChart: some View {
        VStack(spacing: 2) {
            Text("No activity in this range")
                .font(ReedTheme.Fonts.rowTitleMedium)
                .foregroundStyle(ReedTheme.secondaryInk)
            Text("Write in Polish in any app; checks and accepted fixes land here.")
                .font(ReedTheme.Fonts.helper)
                .foregroundStyle(ReedTheme.tertiaryInk)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(ReedTheme.panel)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(ReedTheme.border, lineWidth: 0.5)
        )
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
        VStack(alignment: .leading, spacing: 0) {
            sectionHeaderWithAccessory("Corrections by category") {
                if let top = model.stats.categoryCounts.uniqueLeader {
                    Text("Most frequent: \(top.category.title)")
                        .lineLimit(1)
                }
            }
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
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var recurringSummary: String {
        let count = model.stats.recurringEdits.count
        if count == 0 { return "No recurring edits in this range" }
        return count == 1 ? "1 recurring edit" : "\(count) recurring edits"
    }

    private var recurringSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeaderWithAccessory("Recurring edits") {
                Text(recurringSummary)
            }
            ReedPanel {
                if model.stats.recurringEdits.isEmpty {
                    Text("No edit repeated in this range yet. Patterns you fix more than once appear here.")
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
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
                                .padding(.vertical, 10)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var historySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeaderWithAccessory("Correction history") {
                Text(historyCountLabel)
                    .lineLimit(1)
                    .accessibilityIdentifier("insights.historyCount")
            }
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
                                .padding(.vertical, 10)
                        }
                        hairlineDivider
                        HStack(spacing: 6) {
                            Image(systemName: "lock")
                                .font(.system(size: 10, weight: .medium))
                            Text("Stored locally in SQLite. Search matches Polish letters without diacritics.")
                                .font(.system(size: 11, weight: .regular))
                        }
                        .foregroundStyle(ReedTheme.tertiaryInk)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
        VStack(spacing: 7) {
            Image(
                systemName: model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "text.badge.plus" : "magnifyingglass"
            )
            .font(.system(size: 20, weight: .light))
            .foregroundStyle(ReedTheme.tertiaryInk)
            Text(
                model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "No accepted corrections yet" : "Nothing matches „\(model.searchText)”"
            )
            .font(ReedTheme.Fonts.rowTitleMedium)
            .foregroundStyle(ReedTheme.ink)
            .accessibilityIdentifier("insights.emptyHistoryTitle")
            Text(
                model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Write in Polish in any app. Accepted suggestions collect here, searchable by phrase."
                    : "Try a shorter phrase or a different time range."
            )
            .font(ReedTheme.Fonts.helper)
            .foregroundStyle(ReedTheme.secondaryInk)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 22)
    }

    private var hairlineDivider: some View {
        Rectangle()
            .fill(ReedTheme.hairline)
            .frame(height: 1)
            .padding(.horizontal, 16)
    }

    private func sectionHeaderWithAccessory<Accessory: View>(
        _ title: String,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(ReedTheme.Fonts.sectionHeader)
                .foregroundStyle(ReedTheme.ink)
            Spacer(minLength: 8)
            accessory()
                .font(ReedTheme.Fonts.helper)
                .foregroundStyle(ReedTheme.secondaryInk)
        }
        .padding(.bottom, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct InsightRangePicker: View {
    @Binding var selection: InsightRange
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(InsightRange.allCases.enumerated()), id: \.element) { index, range in
                if index > 0 && selection != range && selection != InsightRange.allCases[index - 1] {
                    Rectangle()
                        .fill(ReedTheme.border)
                        .frame(width: 1, height: 14)
                }
                Button {
                    selection = range
                } label: {
                    Text(range.title)
                        .font(ReedTheme.Fonts.control)
                        .foregroundStyle(selection == range ? ReedTheme.ink : ReedTheme.secondaryInk)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(minWidth: 84, minHeight: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(selection == range ? ReedTheme.segmentSelected : Color.clear)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .stroke(
                                            selection == range && colorScheme == .light
                                                ? ReedTheme.border : Color.clear,
                                            lineWidth: 0.5
                                        )
                                )
                                .shadow(
                                    color: selection == range && colorScheme == .light
                                        ? Color.black.opacity(0.06) : Color.clear,
                                    radius: 1.5,
                                    x: 0,
                                    y: 0.5
                                )
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(range.title)
                .accessibilityIdentifier("insights.range.\(range.rawValue)")
                .accessibilityAddTraits(selection == range ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(ReedTheme.segmentTrack)
        )
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Time range")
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

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: category.symbolName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(count > 0 ? ReedTheme.accent : ReedTheme.tertiaryInk)
                .frame(width: 18, height: 18, alignment: .center)
            Text(category.title)
                .font(ReedTheme.Fonts.rowTitle)
                .foregroundStyle(count > 0 ? ReedTheme.ink : ReedTheme.secondaryInk)
            Spacer(minLength: 8)
            if total > 0 {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ReedTheme.chartBarSoft.opacity(0.65))
                        if count > 0 {
                            Capsule()
                                .fill(ReedTheme.chartBar.opacity(colorScheme == .light ? 0.65 : 1))
                                .frame(
                                    width: max(8, proxy.size.width * CGFloat(count) / CGFloat(max(1, total)))
                                )
                        }
                    }
                }
                .frame(width: 110, height: 5)
            }
            Text("\(count)")
                .font(ReedTheme.Fonts.metric)
                .foregroundStyle(count > 0 ? ReedTheme.ink : ReedTheme.tertiaryInk)
                .frame(width: 28, alignment: .trailing)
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
        HStack(alignment: .top, spacing: 10) {
            DiffTextBuilder.text(
                from: TextDiff.segments(original: item.original, suggestion: item.suggestion),
                fontSize: 13.5
            )
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 5) {
                if showsCount {
                    Text("×\(item.count)")
                        .font(ReedTheme.Fonts.mono(12, weight: .semibold))
                        .foregroundStyle(ReedTheme.butter)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ReedTheme.butterWash))
                }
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
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                CategoryBadge(category: correction.category, compact: true)
                Spacer()
                Text(formattedDate)
                    .font(ReedTheme.Fonts.helper)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .monospacedDigit()
            }
            DiffTextBuilder.text(
                from: TextDiff.segments(original: correction.original, suggestion: correction.suggestion),
                fontSize: 13.5
            )
            .lineSpacing(2)
            .fixedSize(horizontal: false, vertical: true)
            if !correction.explanation.isEmpty {
                Text(correction.explanation)
                    .font(ReedTheme.Fonts.helper)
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
    @Environment(\.colorScheme) private var colorScheme

    private let plotLeft: CGFloat = 42
    private let plotRight: CGFloat = 30
    private let plotTop: CGFloat = 12
    private let plotBottom: CGFloat = 26
    private let chartHeight: CGFloat = 205

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width)
            let height = max(1, proxy.size.height)
            let plotWidth = max(1, width - plotLeft - plotRight)
            let plotHeight = max(1, height - plotTop - plotBottom)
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
                .fill(ReedTheme.chartGrid)
                .frame(width: plotWidth, height: 1)
                .offset(x: plotLeft, y: y)
        }
    }

    @ViewBuilder
    private func bars(centers: [CGFloat], slot: CGFloat, plotHeight: CGFloat, top: Int) -> some View {
        let barWidth = min(30, max(3, slot * 0.48))
        let scale = CGFloat(max(1, top))
        ForEach(Array(buckets.enumerated()), id: \.offset) { index, _ in
            let checkedCount = index < checkedBuckets.count ? checkedBuckets[index].count : 0
            if checkedCount > 0 && centers.indices.contains(index) {
                let barHeight = max(3, plotHeight * CGFloat(checkedCount) / scale)
                RoundedRectangle(cornerRadius: min(3, barWidth / 2), style: .continuous)
                    .fill(ReedTheme.chartBar.opacity(colorScheme == .light ? 0.65 : 1))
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
        let dotSize: CGFloat = 5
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
                style: StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .round)
            )
        }
        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
            Circle()
                .fill(ReedTheme.panel)
                .frame(width: dotSize, height: dotSize)
                .overlay(
                    Circle()
                        .strokeBorder(ReedTheme.chartLine, lineWidth: 1.3)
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
                .font(.system(size: 12.5, weight: .regular))
                .foregroundStyle(ReedTheme.accent)
                .monospacedDigit()
                .frame(width: plotLeft - 10, alignment: .trailing)
                .offset(x: 0, y: y - 8)
            if let rightValue = rightTickLabel(index: index, rightTop: rightTop, tickCount: leftTicks.count) {
                Text(rightValue)
                    .font(.system(size: 12.5, weight: .regular))
                    .foregroundStyle(ReedTheme.chartLine)
                    .monospacedDigit()
                    .frame(width: plotRight - 8, alignment: .leading)
                    .offset(x: plotLeft + plotWidth + 6, y: y - 8)
            }
        }
    }

    @ViewBuilder
    private func xLabels(centers: [CGFloat], slot: CGFloat, plotHeight: CGFloat) -> some View {
        ForEach(Array(buckets.enumerated()), id: \.offset) { index, bucket in
            let label = xLabel(for: bucket.start, index: index)
            if !label.isEmpty && centers.indices.contains(index) {
                let labelWidth = max(44, slot + 16)
                Text(label)
                    .font(.system(size: 12.5, weight: .regular))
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
