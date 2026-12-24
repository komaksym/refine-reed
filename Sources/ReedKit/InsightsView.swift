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
            VStack(alignment: .leading, spacing: 10) {
                header
                if let error = model.insightsError {
                    errorBanner(error)
                }
                timeRangePanel
                activityPanel
                summaryPanel
                categoryPanel
                recurringPanel
                historyPanel
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ReedTheme.canvas)
        .onAppear { model.refreshInsights() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Insights")
                    .font(ReedTheme.Fonts.display(22))
                    .foregroundStyle(ReedTheme.ink)
                Text("Accepted Polish corrections, kept on this Mac.")
                    .font(ReedTheme.Fonts.body(12.5))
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
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(ReedTheme.butter)
            Text(message)
                .font(ReedTheme.Fonts.body(12.5))
                .foregroundStyle(ReedTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(ReedTheme.errorWash)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(ReedTheme.removed.opacity(0.25), lineWidth: 0.9)
        )
    }

    private var timeRangePanel: some View {
        ReedPanel {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Time Range")
                        .font(ReedTheme.Fonts.display(16, weight: .semibold))
                        .foregroundStyle(ReedTheme.ink)
                    Text(model.periodLabel)
                        .font(ReedTheme.Fonts.body(12.5))
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .monospacedDigit()
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                InsightRangePicker(
                    selection: Binding(
                        get: { model.insightRange },
                        set: { model.setInsightRange($0) }
                    )
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 18)
        }
    }

    private var activityPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .center, spacing: 12) {
                    Text("Activity")
                        .font(ReedTheme.Fonts.display(16, weight: .semibold))
                        .foregroundStyle(ReedTheme.ink)
                    Spacer(minLength: 8)
                    HStack(spacing: 14) {
                        chartLegendItem(color: ReedTheme.chartBar, title: "Sentences checked", isLine: false)
                        chartLegendItem(color: ReedTheme.chartLine, title: "Corrections applied", isLine: true)
                    }
                    .accessibilityHidden(true)
                }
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
            .padding(.horizontal, 16)
            .padding(.top, 15)
            .padding(.bottom, 12)
        }
    }

    private func chartLegendItem(color: Color, title: String, isLine: Bool) -> some View {
        HStack(spacing: 6) {
            if isLine {
                Capsule()
                    .fill(color)
                    .frame(width: 12, height: 2.5)
            } else {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(color)
                    .frame(width: 8, height: 8)
            }
            Text(title)
                .font(ReedTheme.Fonts.body(12))
                .foregroundStyle(ReedTheme.secondaryInk)
        }
    }

    private var emptyChart: some View {
        VStack(spacing: 3) {
            Text("No activity in this range")
                .font(ReedTheme.Fonts.body(12.5, weight: .medium))
                .foregroundStyle(ReedTheme.secondaryInk)
            Text("Write in Polish in any app; checks and accepted fixes land here.")
                .font(ReedTheme.Fonts.body(11.5))
                .foregroundStyle(ReedTheme.tertiaryInk)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(ReedTheme.panel.opacity(0.94))
        )
    }

    private var summaryPanel: some View {
        ReedPanel {
            VStack(spacing: 0) {
                InsightSummaryRow(title: "Corrections applied", value: model.stats.totalAccepted)
                summaryDivider
                InsightSummaryRow(title: "Sentences checked", value: model.stats.sentencesChecked)
                summaryDivider
                InsightSummaryRow(title: "Words checked", value: model.stats.wordsChecked)
                summaryDivider
                InsightSummaryRow(title: "Suggestions dismissed", value: model.stats.suggestionsDismissed)
                summaryDivider
                InsightSummaryRow(title: "Recurring edits", value: model.stats.recurringEdits.count)
            }
        }
    }

    private var summaryDivider: some View {
        Rectangle()
            .fill(ReedTheme.hairline)
            .frame(height: 1)
            .padding(.horizontal, 16)
    }

    private var categoryPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Corrections by category")
                        .font(ReedTheme.Fonts.display(16, weight: .semibold))
                        .foregroundStyle(ReedTheme.ink)
                    Spacer(minLength: 8)
                    if let top = model.stats.categoryCounts.first {
                        Text("Most frequent: \(top.category.title)")
                            .font(ReedTheme.Fonts.body(12))
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .lineLimit(1)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(Array(MistakeCategory.allCases.enumerated()), id: \.element) { index, category in
                        CategoryStatRow(
                            category: category,
                            count: model.stats.count(for: category),
                            total: model.stats.totalAccepted
                        )
                        if index < MistakeCategory.allCases.count - 1 {
                            Rectangle()
                                .fill(ReedTheme.hairline)
                                .frame(height: 1)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 15)
            .padding(.bottom, 10)
        }
    }

    private var recurringSummary: String {
        let count = model.stats.recurringEdits.count
        if count == 0 { return "No recurring edits in this range" }
        return count == 1 ? "1 recurring edit" : "\(count) recurring edits"
    }

    private var recurringPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Recurring edits")
                        .font(ReedTheme.Fonts.display(16, weight: .semibold))
                        .foregroundStyle(ReedTheme.ink)
                    Spacer(minLength: 8)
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
                    VStack(spacing: 0) {
                        ForEach(
                            Array(model.stats.recurringEdits.prefix(6).enumerated()),
                            id: \.element.id
                        ) { index, item in
                            if index > 0 {
                                Rectangle()
                                    .fill(ReedTheme.hairline)
                                    .frame(height: 1)
                            }
                            RecurringEditRow(item: item)
                                .padding(.vertical, 9)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 15)
            .padding(.bottom, 14)
        }
    }

    private var historyPanel: some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Correction history")
                        .font(ReedTheme.Fonts.display(16, weight: .semibold))
                        .foregroundStyle(ReedTheme.ink)
                    Spacer(minLength: 8)
                    Text(historyCountLabel)
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .padding(.top, 15)
                .padding(.bottom, 11)

                if model.corrections.isEmpty {
                    Rectangle()
                        .fill(ReedTheme.hairline)
                        .frame(height: 1)
                    emptyHistory
                } else {
                    ForEach(Array(model.corrections.enumerated()), id: \.element.id) { _, correction in
                        Rectangle()
                            .fill(ReedTheme.hairline)
                            .frame(height: 1)
                        HistoryRow(correction: correction, calendar: model.calendarForDisplay)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                    }
                    Rectangle()
                        .fill(ReedTheme.hairline)
                        .frame(height: 1)
                    HStack(spacing: 6) {
                        Image(systemName: "lock")
                            .font(.system(size: 10, weight: .medium))
                        Text("Stored locally in SQLite. Search matches Polish letters without diacritics.")
                            .font(ReedTheme.Fonts.body(11))
                    }
                    .foregroundStyle(ReedTheme.tertiaryInk)
                    .padding(.horizontal, 16)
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
            .font(.system(size: 22, weight: .light))
            .foregroundStyle(ReedTheme.tertiaryInk)
            Text(
                model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "No accepted corrections yet" : "Nothing matches „\(model.searchText)”"
            )
            .font(ReedTheme.Fonts.body(13, weight: .medium))
            .foregroundStyle(ReedTheme.ink)
            Text(
                model.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "Write in Polish in any app. Accepted suggestions collect here, searchable by phrase."
                    : "Try a shorter phrase or a different time range."
            )
            .font(ReedTheme.Fonts.body(12))
            .foregroundStyle(ReedTheme.secondaryInk)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
    }
}

private struct InsightRangePicker: View {
    @Binding var selection: InsightRange

    var body: some View {
        HStack(spacing: 1) {
            ForEach(InsightRange.allCases, id: \.self) { range in
                Button {
                    selection = range
                } label: {
                    Text(range.title)
                        .font(ReedTheme.Fonts.body(13, weight: selection == range ? .semibold : .medium))
                        .foregroundStyle(ReedTheme.ink.opacity(selection == range ? 1 : 0.72))
                        .frame(width: 98, height: 27)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selection == range ? ReedTheme.segmentSelected : Color.clear)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == range ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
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
                .font(ReedTheme.Fonts.body(14.5))
                .foregroundStyle(ReedTheme.ink)
            Spacer(minLength: 8)
            Text("\(value)")
                .font(ReedTheme.Fonts.body(14.5, weight: .medium))
                .foregroundStyle(ReedTheme.ink)
                .monospacedDigit()
        }
        .padding(.horizontal, 16)
        .frame(height: 48)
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
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(count > 0 ? ReedTheme.accent : ReedTheme.tertiaryInk)
                .frame(width: 16)
            Text(category.title)
                .font(ReedTheme.Fonts.body(13.5))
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
                .frame(width: 88, height: 5)
            }
            Text("\(count)")
                .font(ReedTheme.Fonts.mono(12.5, weight: count > 0 ? .medium : .regular))
                .foregroundStyle(count > 0 ? ReedTheme.ink : ReedTheme.tertiaryInk)
                .monospacedDigit()
                .frame(width: 28, alignment: .trailing)
        }
        .frame(height: 32)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(category.title): \(count)")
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
                    .font(ReedTheme.Fonts.mono(11.5, weight: .semibold))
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
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                CategoryBadge(category: correction.category, compact: true)
                Spacer()
                Text(formattedDate)
                    .font(ReedTheme.Fonts.body(11.5))
                    .foregroundStyle(ReedTheme.tertiaryInk)
                    .monospacedDigit()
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

    private let plotLeft: CGFloat = 42
    private let plotRight: CGFloat = 30
    private let plotTop: CGFloat = 12
    private let plotBottom: CGFloat = 24
    private let chartHeight: CGFloat = 204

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
        let dotSize: CGFloat = buckets.count > 16 ? 4.5 : 6.5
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
                style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
            )
        }
        ForEach(Array(points.enumerated()), id: \.offset) { _, point in
            Circle()
                .fill(ReedTheme.panel)
                .frame(width: dotSize, height: dotSize)
                .overlay(
                    Circle()
                        .strokeBorder(ReedTheme.chartLine, lineWidth: dotSize >= 6 ? 1.6 : 1.1)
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
                .font(ReedTheme.Fonts.body(11, weight: .medium))
                .foregroundStyle(ReedTheme.accent)
                .monospacedDigit()
                .frame(width: plotLeft - 10, alignment: .trailing)
                .offset(x: 0, y: y - 7)
            if let rightValue = rightTickLabel(index: index, rightTop: rightTop, tickCount: leftTicks.count) {
                Text(rightValue)
                    .font(ReedTheme.Fonts.body(11, weight: .medium))
                    .foregroundStyle(ReedTheme.chartLine)
                    .monospacedDigit()
                    .frame(width: plotRight - 8, alignment: .leading)
                    .offset(x: plotLeft + plotWidth + 6, y: y - 7)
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
                    .font(ReedTheme.Fonts.body(11.5))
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
