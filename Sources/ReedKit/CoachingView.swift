import Foundation
import ReedCore
import SwiftUI

public struct CoachingView: View {
    @ObservedObject public var model: AppModel

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                ReedCardSection("Schedule") {
                    ReedPanel {
                        scheduleStrip
                            .padding(16)
                    }
                }
                if let report = model.selectedReport {
                    reportSections(report)
                    archiveSection
                } else {
                    emptySection
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ReedTheme.canvas)
        .onAppear { model.refreshCoaching() }
    }

    private var scheduleStrip: some View {
        HStack(alignment: .center, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                    .fill(ReedTheme.accentWash)
                    .frame(width: 32, height: 32)
                Image(systemName: "calendar.badge.clock")
                    .font(ReedTheme.Fonts.iconTile)
                    .foregroundStyle(ReedTheme.accent)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Next automatic report")
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
                Text(model.nextReportLabel)
                    .font(ReedTheme.Fonts.rowTitleMedium)
                    .foregroundStyle(ReedTheme.ink)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if let message = model.coachingMessage {
                HStack(spacing: 8) {
                    Image(
                        systemName: model.coachingMessageIsError
                            ? "exclamationmark.triangle" : "checkmark.circle"
                    )
                    .font(ReedTheme.Fonts.bodyMedium)
                    .foregroundStyle(model.coachingMessageIsError ? ReedTheme.removed : ReedTheme.accent)
                    Text(message)
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(model.coachingMessageIsError ? ReedTheme.removed : ReedTheme.accent)
                        .multilineTextAlignment(.trailing)
                        .lineLimit(2)
                        .accessibilityIdentifier("coaching.feedback")
                }
            }
        }
    }

    @ViewBuilder
    private func reportSections(_ report: WeeklyCoachingReport) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            ReedSection(
                "Weekly Coaching Report",
                accessory: { reportTriggerBadge(report) },
                content: {
                    ReedPanel {
                        reportOverview(report)
                            .padding(16)
                    }
                }
            )
            ReedCardSection("Where fixes clustered") {
                ReedPanel {
                    categoryBreakdown(report)
                }
            }
            if !report.categoryExamples.isEmpty {
                ReedCardSection("Examples from the last 7 days") {
                    ReedPanel {
                        examplesView(report)
                    }
                }
            }
            if !report.recurringEdits.isEmpty {
                ReedCardSection("Recurring edits") {
                    ReedPanel {
                        recurringView(report)
                    }
                }
            }
            ReedCardSection("Try this week") {
                ReedPanel {
                    tipsView(report)
                }
            }
            reportFooter
        }
    }

    private func reportTriggerBadge(_ report: WeeklyCoachingReport) -> some View {
        ReedBadge {
            Text(report.trigger.title)
        }
    }

    private func reportOverview(_ report: WeeklyCoachingReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your last 7 days")
                    .font(ReedTheme.Fonts.paneTitle)
                    .foregroundStyle(ReedTheme.ink)
                    .accessibilityIdentifier("coaching.reportTitle")
                Text("\(model.selectedReportPeriodLabel) · Generated \(formattedDate(report.generatedAt))")
                    .font(ReedTheme.Fonts.captionDigit)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(report.summary)
                .font(ReedTheme.Fonts.body)
                .foregroundStyle(ReedTheme.ink)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 520, alignment: .leading)
            cardDivider
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(report.totalAccepted)")
                        .font(ReedTheme.Fonts.heroMetric)
                        .foregroundStyle(ReedTheme.ink)
                    Text(
                        report.totalAccepted == 1
                            ? "correction applied in this period" : "corrections applied in this period"
                    )
                    .font(ReedTheme.Fonts.caption)
                    .foregroundStyle(ReedTheme.secondaryInk)
                }
                Spacer(minLength: 8)
                if let top = report.topCategory {
                    Text("Top: \(top.category.title)")
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .lineLimit(1)
                }
            }
        }
    }

    private func categoryBreakdown(_ report: WeeklyCoachingReport) -> some View {
        Group {
            if report.categoryCounts.isEmpty {
                Text("No accepted corrections in this window, so there are no categories to rank yet.")
                    .font(ReedTheme.Fonts.body)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(report.categoryCounts.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            rowDivider
                        }
                        CategoryStatRow(
                            category: item.category,
                            count: item.count,
                            total: max(1, report.totalAccepted)
                        )
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
    }

    private func examplesView(_ report: WeeklyCoachingReport) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(report.categoryExamples.enumerated()), id: \.element.id) { index, group in
                if index > 0 {
                    rowDivider
                }
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: group.category.symbolName)
                            .font(ReedTheme.Fonts.iconTile)
                            .foregroundStyle(ReedTheme.accent)
                            .frame(width: 16, height: 16, alignment: .center)
                        Text(group.category.title)
                            .font(ReedTheme.Fonts.sectionHeader)
                            .foregroundStyle(ReedTheme.secondaryInk)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(group.examples) { example in
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "arrow.right")
                                    .font(ReedTheme.Fonts.bodyMedium)
                                    .foregroundStyle(ReedTheme.secondaryInk)
                                    .frame(width: 16, height: 20)
                                ReedDiffText(
                                    segments: TextDiff.segments(
                                        original: example.original,
                                        suggestion: example.suggestion
                                    )
                                )
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("„\(example.original)” → „\(example.suggestion)”")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
    }

    private func recurringView(_ report: WeeklyCoachingReport) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(report.recurringEdits.prefix(5).enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    rowDivider
                }
                RecurringEditRow(item: item, showsCount: false)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: 44, alignment: .leading)
            }
        }
    }

    private func tipsView(_ report: WeeklyCoachingReport) -> some View {
        Group {
            if report.tips.isEmpty {
                Text("No specific tips in this report.")
                    .font(ReedTheme.Fonts.body)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(report.tips.enumerated()), id: \.offset) { index, tip in
                        if index > 0 {
                            rowDivider
                        }
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: tip.category.symbolName)
                                .font(ReedTheme.Fonts.iconTile)
                                .foregroundStyle(ReedTheme.accent)
                                .frame(width: 16, height: 20)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(tip.category.title)
                                    .font(ReedTheme.Fonts.sectionHeader)
                                    .foregroundStyle(ReedTheme.secondaryInk)
                                Text(tip.text)
                                    .font(ReedTheme.Fonts.body)
                                    .foregroundStyle(ReedTheme.ink)
                                    .lineSpacing(4)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: 44, alignment: .leading)
                    }
                }
            }
        }
    }

    private var reportFooter: some View {
        ReedLockFooter(
            text: "Generated locally from Correction History on this Mac.",
            trailing: "Last 7 days"
        )
    }

    private var archiveSection: some View {
        let reports = model.reports
        return ReedSection(
            "Report archive",
            accessory: {
                Text(archiveCountLabel(total: reports.count))
                    .accessibilityIdentifier("coaching.archiveCount")
            },
            content: {
                ReedPanel {
                    if reports.isEmpty {
                        Text("Reports you generate appear here.")
                            .font(ReedTheme.Fonts.body)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(reports.prefix(12).enumerated()), id: \.element.id) { index, report in
                                if index > 0 {
                                    rowDivider
                                }
                                archiveRow(report: report)
                            }
                        }
                    }
                }
            }
        )
    }

    private func archiveRow(report: WeeklyCoachingReport) -> some View {
        let reports = model.reports
        let reportID = report.id.map { String($0) } ?? "unassigned"
        let selected =
            report.id == model.selectedReportID
            || (model.selectedReportID == nil && report.id == reports.first?.id)
        return Button {
            model.selectReport(id: report.id)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: report.trigger == .scheduled ? "calendar" : "sparkles")
                    .font(ReedTheme.Fonts.bodyMedium)
                    .foregroundStyle(selected ? ReedTheme.accent : ReedTheme.secondaryInk)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 4) {
                    Text(shortDate(report.generatedAt))
                        .font(selected ? ReedTheme.Fonts.rowTitleMedium : ReedTheme.Fonts.rowTitle)
                        .foregroundStyle(ReedTheme.ink)
                        .lineLimit(1)
                    Text(report.trigger.title)
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
                Spacer(minLength: 8)
                Text("\(report.totalAccepted) \(report.totalAccepted == 1 ? "fix" : "fixes")")
                    .font(ReedTheme.Fonts.captionDigit)
                    .foregroundStyle(ReedTheme.secondaryInk)
                if selected {
                    Image(systemName: "checkmark")
                        .font(ReedTheme.Fonts.bodyMedium)
                        .foregroundStyle(ReedTheme.accent)
                }
            }
        }
        .buttonStyle(ReedRowButtonStyle(kind: .archive, selected: selected))
        .accessibilityLabel(
            "Report \(shortDate(report.generatedAt)), \(report.trigger.title), "
                + "\(report.totalAccepted) \(report.totalAccepted == 1 ? "fix" : "fixes"), "
                + (selected ? "Selected" : "Not selected")
        )
        .accessibilityValue(selected ? "Selected" : "Not selected")
        .accessibilityIdentifier("coaching.archiveRow.\(reportID)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var emptySection: some View {
        ReedCardSection("Weekly Coaching Report") {
            ReedPanel {
                ReedEmptyState(
                    icon: "calendar.badge.clock",
                    title: "No weekly report yet",
                    message:
                        "Your first automatic report arrives \(model.nextReportLabel). "
                        + "You can also generate one now from your last 7 days.",
                    titleIdentifier: "coaching.emptyReportTitle"
                ) {
                    Button("Generate report now") {
                        model.generateCoachingNow()
                    }
                    .buttonStyle(ReedPrimaryButtonStyle())
                    .accessibilityIdentifier("coaching.generateReportEmptyButton")
                }
                .padding(16)
            }
        }
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(ReedTheme.border)
            .frame(height: ReedTheme.Stroke.ui)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(ReedTheme.border)
            .frame(height: ReedTheme.Stroke.ui)
            .padding(.horizontal, 16)
    }

    private func archiveCountLabel(total: Int) -> String {
        if total > 12 {
            return "Latest 12 of \(total) reports"
        }
        return total == 1 ? "1 report" : "\(total) reports"
    }

    private func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = model.calendarForDisplay.timeZone
        formatter.dateFormat = "MMM d, HH:mm"
        return formatter.string(from: date)
    }

    private func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.timeZone = model.calendarForDisplay.timeZone
        formatter.dateFormat = "EEEE, MMM d · HH:mm"
        return formatter.string(from: date)
    }
}
