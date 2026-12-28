import Foundation
import ReedCore
import SwiftUI

public struct CoachingView: View {
    @ObservedObject public var model: AppModel
    @State private var showAllReports = false

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: ReedTheme.Spacing.sectionGap) {
                ReedSection("Schedule") {
                    ReedPanel(padding: .standard) {
                        scheduleStrip
                    }
                }
                if let report = model.selectedReport {
                    reportSections(report)
                    archiveSection
                } else {
                    emptySection
                }
            }
            .padding(.horizontal, ReedTheme.Spacing.pageHorizontal)
            .padding(.top, ReedTheme.Spacing.pageTop)
            .padding(.bottom, ReedTheme.Spacing.pageBottom)
            .frame(maxWidth: ReedTheme.Size.contentMaxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(ReedTheme.canvas)
        .onAppear { model.refreshCoaching() }
    }

    private var scheduleStrip: some View {
        VStack(alignment: .leading, spacing: ReedTheme.Spacing.md) {
            HStack(alignment: .center, spacing: ReedTheme.Spacing.rowGap) {
                ZStack {
                    RoundedRectangle(cornerRadius: ReedTheme.Radius.control, style: .continuous)
                        .fill(ReedTheme.accentWash)
                        .frame(width: ReedTheme.Size.controlHeight, height: ReedTheme.Size.controlHeight)
                    Image(systemName: "calendar.badge.clock")
                        .font(ReedTheme.Fonts.iconTile)
                        .foregroundStyle(ReedTheme.accent)
                }
                VStack(alignment: .leading, spacing: ReedTheme.Spacing.xs) {
                    Text("Next automatic report")
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                    Text(model.nextReportLabel)
                        .font(ReedTheme.Fonts.rowTitleMedium)
                        .foregroundStyle(ReedTheme.ink)
                        .lineLimit(1)
                }
                Spacer(minLength: ReedTheme.Spacing.sm)
                Button {
                    model.generateCoachingNow()
                } label: {
                    HStack(spacing: ReedTheme.Spacing.sm) {
                        Image(systemName: "sparkles")
                            .font(ReedTheme.Fonts.bodyMedium)
                        Text("Generate report")
                    }
                }
                .buttonStyle(ReedPrimaryButtonStyle())
                .accessibilityLabel("Generate report")
                .accessibilityIdentifier("titlebar.generateReportButton")
            }
            if let message = model.coachingMessage {
                HStack(spacing: ReedTheme.Spacing.sm) {
                    Image(
                        systemName: model.coachingMessageIsError
                            ? "exclamationmark.triangle.fill" : "checkmark.circle"
                    )
                    .font(ReedTheme.Fonts.bodyMedium)
                    .foregroundStyle(model.coachingMessageIsError ? ReedTheme.removed : ReedTheme.accent)
                    Text(message)
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(model.coachingMessageIsError ? ReedTheme.removed : ReedTheme.accent)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("coaching.feedback")
                    Spacer(minLength: 0)
                }
            }
        }
    }

    @ViewBuilder
    private func reportSections(_ report: WeeklyCoachingReport) -> some View {
        VStack(alignment: .leading, spacing: ReedTheme.Spacing.sectionGap) {
            ReedSection(
                "Weekly Coaching Report",
                accessory: { reportTriggerBadge(report) },
                content: {
                    ReedPanel(padding: .standard) {
                        reportOverview(report)
                    }
                }
            )
            ReedSection("Where fixes clustered") {
                ReedPanel {
                    categoryBreakdown(report)
                }
            }
            if !report.categoryExamples.isEmpty {
                ReedSection("Examples from the last 7 days") {
                    ReedPanel {
                        examplesView(report)
                    }
                }
            }
            if !report.recurringEdits.isEmpty {
                ReedSection("Recurring edits") {
                    ReedPanel {
                        recurringView(report)
                    }
                }
            }
            ReedSection("Try this week") {
                ReedPanel {
                    VStack(spacing: 0) {
                        tipsView(report)
                        ReedDivider()
                        reportFooter
                    }
                }
            }
        }
    }

    private func reportTriggerBadge(_ report: WeeklyCoachingReport) -> some View {
        ReedBadge {
            Text(report.trigger.title)
        }
    }

    private func reportOverview(_ report: WeeklyCoachingReport) -> some View {
        VStack(alignment: .leading, spacing: ReedTheme.Spacing.rowGap) {
            VStack(alignment: .leading, spacing: ReedTheme.Spacing.xs) {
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
                .lineSpacing(ReedTheme.Spacing.line)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: ReedTheme.Size.proseMaxWidth, alignment: .leading)
            ReedDivider(inset: .full)
            HStack(alignment: .bottom, spacing: ReedTheme.Spacing.rowGap) {
                VStack(alignment: .leading, spacing: ReedTheme.Spacing.xs) {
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
                Spacer(minLength: ReedTheme.Spacing.sm)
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
                    .lineSpacing(ReedTheme.Spacing.line)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(ReedTheme.Spacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(report.categoryCounts.enumerated()), id: \.element.id) { index, item in
                        if index > 0 {
                            ReedDivider()
                        }
                        CategoryStatRow(
                            category: item.category,
                            count: item.count,
                            total: max(1, report.totalAccepted)
                        )
                        .padding(.horizontal, ReedTheme.Spacing.lg)
                    }
                }
            }
        }
    }

    private func examplesView(_ report: WeeklyCoachingReport) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(report.categoryExamples.enumerated()), id: \.element.id) { index, group in
                if index > 0 {
                    ReedDivider()
                }
                VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
                    ReedCategoryHeader(category: group.category)
                    VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
                        ForEach(group.examples) { example in
                            HStack(alignment: .top, spacing: ReedTheme.Spacing.sm) {
                                ReedListMarker()
                                ReedDiffText(
                                    segments: TextDiff.segments(
                                        original: example.original,
                                        suggestion: example.suggestion
                                    )
                                )
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("“\(example.original)” → “\(example.suggestion)”")
                        }
                    }
                }
                .padding(.horizontal, ReedTheme.Spacing.lg)
                .padding(.vertical, ReedTheme.Spacing.md)
            }
        }
    }

    private func recurringView(_ report: WeeklyCoachingReport) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(report.recurringEdits.prefix(5).enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    ReedDivider()
                }
                RecurringEditRow(item: item, showsCount: false)
                    .padding(.horizontal, ReedTheme.Spacing.lg)
                    .padding(.vertical, ReedTheme.Spacing.md)
                    .frame(minHeight: ReedTheme.Size.rowMinHeight, alignment: .leading)
            }
        }
    }

    private func tipsView(_ report: WeeklyCoachingReport) -> some View {
        Group {
            if report.tips.isEmpty {
                Text("No specific tips in this report.")
                    .font(ReedTheme.Fonts.body)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .padding(ReedTheme.Spacing.lg)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(report.tips.enumerated()), id: \.offset) { index, tip in
                        if index > 0 {
                            ReedDivider()
                        }
                        VStack(alignment: .leading, spacing: ReedTheme.Spacing.sm) {
                            ReedCategoryHeader(category: tip.category)
                            HStack(alignment: .top, spacing: ReedTheme.Spacing.sm) {
                                ReedListMarker()
                                Text(tip.text)
                                    .font(ReedTheme.Fonts.body)
                                    .foregroundStyle(ReedTheme.ink)
                                    .lineSpacing(ReedTheme.Spacing.line)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, ReedTheme.Spacing.lg)
                        .padding(.vertical, ReedTheme.Spacing.md)
                        .frame(maxWidth: .infinity, minHeight: ReedTheme.Size.rowMinHeight, alignment: .leading)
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
        let visibleReports = showAllReports ? reports : Array(reports.prefix(12))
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
                            .padding(ReedTheme.Spacing.lg)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(visibleReports.enumerated()), id: \.element.id) { index, report in
                                if index > 0 {
                                    ReedDivider()
                                }
                                archiveRow(report: report)
                            }
                            if reports.count > 12 {
                                ReedDivider()
                                Button {
                                    showAllReports.toggle()
                                } label: {
                                    HStack {
                                        Spacer()
                                        Text(showAllReports ? "Show fewer" : "Show all (\(reports.count))")
                                        Spacer()
                                    }
                                }
                                .buttonStyle(ReedQuietButtonStyle())
                                .padding(.horizontal, ReedTheme.Spacing.lg)
                                .padding(.vertical, ReedTheme.Spacing.sm)
                                .accessibilityIdentifier("coaching.showAllReportsButton")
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
            HStack(spacing: ReedTheme.Spacing.sm) {
                Image(systemName: report.trigger == .scheduled ? "calendar" : "sparkles")
                    .font(ReedTheme.Fonts.bodyMedium)
                    .foregroundStyle(selected ? ReedTheme.accent : ReedTheme.secondaryInk)
                    .frame(width: ReedTheme.Size.iconColumn, alignment: .center)
                VStack(alignment: .leading, spacing: ReedTheme.Spacing.xs) {
                    Text(shortDate(report.generatedAt))
                        .font(selected ? ReedTheme.Fonts.rowTitleMedium : ReedTheme.Fonts.rowTitle)
                        .foregroundStyle(ReedTheme.ink)
                        .lineLimit(1)
                    Text(report.trigger.title)
                        .font(ReedTheme.Fonts.caption)
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
                Spacer(minLength: ReedTheme.Spacing.sm)
                Text("\(report.totalAccepted) \(report.totalAccepted == 1 ? "fix" : "fixes")")
                    .font(ReedTheme.Fonts.captionDigit)
                    .foregroundStyle(ReedTheme.secondaryInk)
                Image(systemName: selected ? "checkmark" : "chevron.right")
                    .font(selected ? ReedTheme.Fonts.bodyMedium : ReedTheme.Fonts.captionMedium)
                    .foregroundStyle(selected ? ReedTheme.accent : ReedTheme.tertiaryInk)
                    .frame(width: ReedTheme.Size.iconColumn, alignment: .center)
                    .accessibilityHidden(true)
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
        ReedSection("Weekly Coaching Report") {
            ReedPanel(padding: .standard) {
                ReedEmptyState(
                    icon: "calendar.badge.clock",
                    title: "No weekly report yet",
                    message:
                        "Your first automatic report arrives \(model.nextReportLabel). "
                        + "Use Generate report above to build one now from your last 7 days.",
                    titleIdentifier: "coaching.emptyReportTitle"
                )
            }
        }
    }

    private func archiveCountLabel(total: Int) -> String {
        if total > 12 && !showAllReports {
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
