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
            VStack(alignment: .leading, spacing: 10) {
                ReedCardSection("Schedule") {
                    scheduleStrip
                }
                if let report = model.selectedReport {
                    reportSections(report)
                    archiveSection
                } else {
                    emptySection
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ReedTheme.canvas)
        .onAppear { model.refreshCoaching() }
    }

    private var scheduleStrip: some View {
        ReedPanel {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ReedTheme.accentWash)
                        .frame(width: 26, height: 26)
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(ReedTheme.accent)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Next automatic report")
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.secondaryInk)
                    Text(model.nextReportLabel)
                        .font(ReedTheme.Fonts.rowTitleMedium)
                        .foregroundStyle(ReedTheme.ink)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let message = model.coachingMessage {
                    HStack(spacing: 5) {
                        Image(
                            systemName: model.coachingMessageIsError
                                ? "exclamationmark.triangle" : "checkmark.circle"
                        )
                        .font(.system(size: 11, weight: .medium))
                        Text(message)
                            .font(ReedTheme.Fonts.helper)
                            .multilineTextAlignment(.trailing)
                            .lineLimit(2)
                            .accessibilityIdentifier("coaching.feedback")
                    }
                    .foregroundStyle(model.coachingMessageIsError ? ReedTheme.removed : ReedTheme.secondaryInk)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    @ViewBuilder
    private func reportSections(_ report: WeeklyCoachingReport) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionWithAccessory(
                "Weekly Coaching Report",
                accessory: { reportTriggerBadge(report) },
                card: { ReedPanel { reportOverview(report) } }
            )
            ReedCardSection("Where fixes clustered") {
                ReedPanel { categoryBreakdown(report) }
            }
            if !report.categoryExamples.isEmpty {
                ReedCardSection("Examples from the last 7 days") {
                    ReedPanel { examplesView(report) }
                }
            }
            if !report.recurringEdits.isEmpty {
                ReedCardSection("Recurring edits") {
                    ReedPanel { recurringView(report) }
                }
            }
            ReedCardSection("Try this week") {
                ReedPanel { tipsView(report) }
            }
            reportFooter
        }
    }

    private func reportTriggerBadge(_ report: WeeklyCoachingReport) -> some View {
        Text(report.trigger.title)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(ReedTheme.secondaryInk)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(Capsule(style: .continuous).fill(ReedTheme.panelSoft))
            .overlay(Capsule(style: .continuous).stroke(ReedTheme.border, lineWidth: 0.5))
    }

    private func reportOverview(_ report: WeeklyCoachingReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your last 7 days")
                    .font(ReedTheme.Fonts.paneTitle)
                    .foregroundStyle(ReedTheme.ink)
                    .accessibilityIdentifier("coaching.reportTitle")
                Text("\(model.selectedReportPeriodLabel) · Generated \(formattedDate(report.generatedAt))")
                    .font(ReedTheme.Fonts.helper)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .monospacedDigit()
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(report.summary)
                .font(ReedTheme.Fonts.rowTitle)
                .foregroundStyle(ReedTheme.ink)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 520, alignment: .leading)
            cardDivider
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(report.totalAccepted)")
                        .font(ReedTheme.Fonts.heroMetric)
                        .foregroundStyle(ReedTheme.ink)
                    Text(
                        report.totalAccepted == 1
                            ? "correction applied in this period" : "corrections applied in this period"
                    )
                    .font(ReedTheme.Fonts.helper)
                    .foregroundStyle(ReedTheme.secondaryInk)
                }
                Spacer(minLength: 8)
                if let top = report.topCategory {
                    Text("Top: \(top.category.title)")
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .lineLimit(1)
                        .padding(.bottom, 2)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }

    private func categoryBreakdown(_ report: WeeklyCoachingReport) -> some View {
        Group {
            if report.categoryCounts.isEmpty {
                Text("No accepted corrections in this window, so there are no categories to rank yet.")
                    .font(ReedTheme.Fonts.helper)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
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
                    HStack(spacing: 6) {
                        Image(systemName: group.category.symbolName)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(ReedTheme.accent)
                            .frame(width: 18, height: 18, alignment: .center)
                        Text(group.category.title)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(ReedTheme.secondaryInk)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(group.examples) { example in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: "arrow.right")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(ReedTheme.secondaryInk)
                                    .frame(width: 12)
                                DiffTextBuilder.text(
                                    from: TextDiff.segments(
                                        original: example.original,
                                        suggestion: example.suggestion
                                    ),
                                    fontSize: 13.5
                                )
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 0)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("„\(example.original)” → „\(example.suggestion)”")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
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
                    .padding(.vertical, 10)
            }
        }
        .padding(.vertical, 4)
    }

    private func tipsView(_ report: WeeklyCoachingReport) -> some View {
        Group {
            if report.tips.isEmpty {
                Text("No specific tips in this report.")
                    .font(ReedTheme.Fonts.helper)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(report.tips.enumerated()), id: \.offset) { index, tip in
                        if index > 0 {
                            rowDivider
                        }
                        HStack(alignment: .top, spacing: 9) {
                            Circle()
                                .fill(ReedTheme.accent)
                                .frame(width: 5, height: 5)
                                .padding(.top, 5)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tip.category.title)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(ReedTheme.accent)
                                Text(tip.text)
                                    .font(ReedTheme.Fonts.rowTitle)
                                    .foregroundStyle(ReedTheme.ink)
                                    .lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var reportFooter: some View {
        HStack(spacing: 5) {
            Image(systemName: "lock")
                .font(.system(size: 10.5, weight: .medium))
            Text("Generated locally from Correction History on this Mac.")
                .font(ReedTheme.Fonts.helper)
            Spacer(minLength: 8)
            Text("Last 7 days")
                .font(ReedTheme.Fonts.helper)
        }
        .foregroundStyle(ReedTheme.tertiaryInk)
        .padding(.horizontal, 2)
        .padding(.top, 2)
    }

    private var archiveSection: some View {
        let reports = model.reports
        return sectionWithAccessory(
            "Report archive",
            accessory: {
                Text(archiveCountLabel(total: reports.count))
                    .font(ReedTheme.Fonts.helper)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .accessibilityIdentifier("coaching.archiveCount")
            },
            card: {
                ReedPanel {
                    if reports.isEmpty {
                        Text("Reports you generate appear here.")
                            .font(ReedTheme.Fonts.helper)
                            .foregroundStyle(ReedTheme.secondaryInk)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(Array(reports.prefix(12).enumerated()), id: \.element.id) { index, report in
                                if index > 0 {
                                    Rectangle()
                                        .fill(ReedTheme.hairline)
                                        .frame(height: 1)
                                        .padding(.horizontal, 8)
                                }
                                archiveRow(report: report)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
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
            HStack(spacing: 9) {
                Image(systemName: report.trigger == .scheduled ? "calendar" : "sparkles")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(selected ? ReedTheme.accent : ReedTheme.secondaryInk)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(shortDate(report.generatedAt))
                        .font(selected ? ReedTheme.Fonts.rowTitleMedium : ReedTheme.Fonts.rowTitle)
                        .foregroundStyle(ReedTheme.ink)
                        .lineLimit(1)
                    Text(report.trigger.title)
                        .font(ReedTheme.Fonts.helper)
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
                Spacer(minLength: 8)
                Text("\(report.totalAccepted) \(report.totalAccepted == 1 ? "fix" : "fixes")")
                    .font(.system(size: 12, weight: .regular, design: .monospaced))
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .monospacedDigit()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(ReedTheme.accent)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(selected ? ReedTheme.accentWash : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
                VStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(ReedTheme.accentWash)
                            .frame(width: 32, height: 32)
                        Image(systemName: "calendar.badge.clock")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(ReedTheme.accent)
                    }
                    Text("No weekly report yet")
                        .font(ReedTheme.Fonts.paneTitle)
                        .foregroundStyle(ReedTheme.ink)
                    Text(
                        "Your first automatic report arrives \(model.nextReportLabel). "
                        + "You can also generate one now from your last 7 days."
                    )
                    .font(ReedTheme.Fonts.helper)
                    .foregroundStyle(ReedTheme.secondaryInk)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                    .frame(maxWidth: 340)
                    Button("Generate report now") {
                        model.generateCoachingNow()
                    }
                    .buttonStyle(ReedPrimaryButtonStyle())
                    .padding(.top, 2)
                    .accessibilityIdentifier("coaching.generateReportEmptyButton")
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 22)
            }
        }
    }

    private var cardDivider: some View {
        Rectangle()
            .fill(ReedTheme.hairline)
            .frame(height: 1)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(ReedTheme.hairline)
            .frame(height: 1)
            .padding(.horizontal, 16)
    }

    private func sectionWithAccessory<Accessory: View, Card: View>(
        _ title: String,
        @ViewBuilder accessory: () -> Accessory,
        @ViewBuilder card: () -> Card
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title)
                    .font(ReedTheme.Fonts.sectionHeader)
                    .foregroundStyle(ReedTheme.ink)
                Spacer(minLength: 8)
                accessory()
            }
            .padding(.bottom, 7)
            card()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
