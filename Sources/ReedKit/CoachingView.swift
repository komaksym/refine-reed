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
                header
                scheduleStrip
                if let report = model.selectedReport {
                    reportPanel(report)
                    archivePanel
                } else {
                    emptyState
                }
            }
            .padding(.horizontal, 26)
            .padding(.top, 42)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(ReedTheme.canvas)
        .onAppear { model.refreshCoaching() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 12) {
                Text("Weekly coaching")
                    .font(ReedTheme.Fonts.display(34))
                    .foregroundStyle(ReedTheme.ink)
                Spacer(minLength: 8)
                Button {
                    model.generateCoachingNow()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Generate report now")
                    }
                }
                .buttonStyle(ReedPrimaryButtonStyle())
                .accessibilityLabel("Generate coaching report now")
            }
            Text("A Sunday review of your last 7 days, plus reports on demand.")
                .font(ReedTheme.Fonts.body(13))
                .foregroundStyle(ReedTheme.secondaryInk)
        }
    }

    private var scheduleStrip: some View {
        ReedPanel {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(ReedTheme.accentWash)
                        .frame(width: 34, height: 34)
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(ReedTheme.accent)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Next automatic report")
                        .font(ReedTheme.Fonts.label(11.5, weight: .medium))
                        .foregroundStyle(ReedTheme.secondaryInk)
                    Text(model.nextReportLabel)
                        .font(ReedTheme.Fonts.body(13.5, weight: .semibold))
                        .foregroundStyle(ReedTheme.ink)
                }
                Spacer(minLength: 8)
                if let message = model.coachingMessage {
                    HStack(spacing: 5) {
                        Image(
                            systemName: model.coachingMessageIsError ? "exclamationmark.triangle" : "checkmark.circle"
                        )
                        .font(.system(size: 11, weight: .medium))
                        Text(message)
                            .font(ReedTheme.Fonts.body(11.5))
                            .multilineTextAlignment(.trailing)
                    }
                    .foregroundStyle(model.coachingMessageIsError ? ReedTheme.removed : ReedTheme.secondaryInk)
                } else {
                    Text("Sunday · 19:00 local time")
                        .font(ReedTheme.Fonts.body(11.5))
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
            }
            .padding(13)
        }
    }

    private func reportPanel(_ report: WeeklyCoachingReport) -> some View {
        ReedPanel {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 8) {
                    Text("Weekly Coaching Report")
                        .font(ReedTheme.Fonts.label(11.5, weight: .semibold))
                        .foregroundStyle(ReedTheme.accent)
                    Spacer()
                    Text(report.trigger.title)
                        .font(ReedTheme.Fonts.body(11))
                        .foregroundStyle(ReedTheme.secondaryInk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(ReedTheme.panelSoft))
                        .overlay(Capsule().stroke(ReedTheme.border, lineWidth: 0.8))
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Your last 7 days")
                        .font(ReedTheme.Fonts.display(28))
                        .foregroundStyle(ReedTheme.ink)
                    Text("\(model.selectedReportPeriodLabel) · Generated \(formattedDate(report.generatedAt))")
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(ReedTheme.secondaryInk)
                }

                Text(report.summary)
                    .font(ReedTheme.Fonts.body(14.5))
                    .foregroundStyle(ReedTheme.ink)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 520, alignment: .leading)

                Rectangle().fill(ReedTheme.border).frame(height: 1)

                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Text("\(report.totalAccepted)")
                        .font(ReedTheme.Fonts.display(38))
                        .foregroundStyle(ReedTheme.ink)
                        .monospacedDigit()
                    Text(
                        report.totalAccepted == 1
                            ? "correction accepted in this window" : "corrections accepted in this window"
                    )
                    .font(ReedTheme.Fonts.body(12.5))
                    .foregroundStyle(ReedTheme.secondaryInk)
                    Spacer()
                    if let top = report.topCategory {
                        Text("Top: \(top.category.title)")
                            .font(ReedTheme.Fonts.body(12))
                            .foregroundStyle(ReedTheme.secondaryInk)
                    }
                }

                Rectangle().fill(ReedTheme.border).frame(height: 1)

                VStack(alignment: .leading, spacing: 9) {
                    Text("Where fixes clustered")
                        .font(ReedTheme.Fonts.display(18))
                        .foregroundStyle(ReedTheme.ink)
                    if report.categoryCounts.isEmpty {
                        Text("No accepted corrections in this window, so there are no categories to rank yet.")
                            .font(ReedTheme.Fonts.body(12.5))
                            .foregroundStyle(ReedTheme.secondaryInk)
                    } else {
                        ForEach(report.categoryCounts) { item in
                            CategoryStatRow(
                                category: item.category,
                                count: item.count,
                                total: max(1, report.totalAccepted)
                            )
                        }
                    }
                }

                if !report.categoryExamples.isEmpty {
                    Rectangle().fill(ReedTheme.border).frame(height: 1)
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Examples from the last 7 days")
                            .font(ReedTheme.Fonts.display(18))
                            .foregroundStyle(ReedTheme.ink)
                        ForEach(report.categoryExamples) { group in
                            VStack(alignment: .leading, spacing: 7) {
                                HStack(spacing: 6) {
                                    Image(systemName: group.category.symbolName)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(ReedTheme.accent)
                                        .frame(width: 14)
                                    Text(group.category.title)
                                        .font(ReedTheme.Fonts.label(11.5, weight: .semibold))
                                        .foregroundStyle(ReedTheme.accent)
                                }
                                ForEach(group.examples) { example in
                                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                                        Image(systemName: "arrow.right")
                                            .font(.system(size: 9.5, weight: .semibold))
                                            .foregroundStyle(ReedTheme.secondaryInk)
                                            .frame(width: 12)
                                        DiffTextBuilder.text(
                                            from: TextDiff.segments(
                                                original: example.original,
                                                suggestion: example.suggestion
                                            ),
                                            fontSize: 12.5
                                        )
                                        .lineSpacing(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(ReedTheme.panelSoft)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .stroke(ReedTheme.border.opacity(0.8), lineWidth: 0.8)
                                    )
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel("„\(example.original)” → „\(example.suggestion)”")
                                }
                            }
                        }
                    }
                }

                if !report.recurringEdits.isEmpty {
                    Rectangle().fill(ReedTheme.border).frame(height: 1)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Recurring edits")
                            .font(ReedTheme.Fonts.display(18))
                            .foregroundStyle(ReedTheme.ink)
                        ForEach(Array(report.recurringEdits.prefix(5).enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Divider().overlay(ReedTheme.border.opacity(0.7)) }
                            RecurringEditRow(item: item)
                        }
                    }
                }

                Rectangle().fill(ReedTheme.border).frame(height: 1)

                VStack(alignment: .leading, spacing: 11) {
                    Text("Try this week")
                        .font(ReedTheme.Fonts.display(18))
                        .foregroundStyle(ReedTheme.ink)
                    ForEach(Array(report.tips.enumerated()), id: \.offset) { _, tip in
                        HStack(alignment: .top, spacing: 10) {
                            Circle()
                                .fill(ReedTheme.accent)
                                .frame(width: 5, height: 5)
                                .padding(.top, 6)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(tip.category.title)
                                    .font(ReedTheme.Fonts.label(11.5, weight: .semibold))
                                    .foregroundStyle(ReedTheme.accent)
                                Text(tip.text)
                                    .font(ReedTheme.Fonts.body(13.5))
                                    .foregroundStyle(ReedTheme.ink)
                                    .lineSpacing(3)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }

                Rectangle().fill(ReedTheme.border).frame(height: 1)

                HStack(spacing: 5) {
                    Image(systemName: "lock")
                        .font(.system(size: 10, weight: .medium))
                    Text("Generated locally from Correction History on this Mac.")
                        .font(ReedTheme.Fonts.body(11.5))
                    Spacer()
                    Text("Last 7 days")
                        .font(ReedTheme.Fonts.body(11.5))
                }
                .foregroundStyle(ReedTheme.tertiaryInk)
            }
            .padding(20)
        }
    }

    private var archivePanel: some View {
        let reports = model.reports
        return ReedPanel {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Report archive")
                        .font(ReedTheme.Fonts.display(20))
                        .foregroundStyle(ReedTheme.ink)
                    Spacer()
                    Text(archiveCountLabel(total: reports.count))
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
                if reports.isEmpty {
                    Text("Reports you generate appear here.")
                        .font(ReedTheme.Fonts.body(12.5))
                        .foregroundStyle(ReedTheme.secondaryInk)
                } else {
                    VStack(spacing: 4) {
                        ForEach(reports.prefix(12)) { report in
                            let selected =
                                report.id == model.selectedReportID
                                || (model.selectedReportID == nil && report.id == reports.first?.id)
                            Button {
                                model.selectReport(id: report.id)
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: report.trigger == .scheduled ? "calendar" : "sparkles")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(selected ? ReedTheme.accent : ReedTheme.secondaryInk)
                                        .frame(width: 16)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(shortDate(report.generatedAt))
                                            .font(ReedTheme.Fonts.body(12.5, weight: selected ? .semibold : .regular))
                                            .foregroundStyle(ReedTheme.ink)
                                        Text(report.trigger.title)
                                            .font(ReedTheme.Fonts.body(11))
                                            .foregroundStyle(ReedTheme.secondaryInk)
                                    }
                                    Spacer()
                                    Text(
                                        "\(report.totalAccepted) \(report.totalAccepted == 1 ? "fix" : "fixes")"
                                    )
                                    .font(ReedTheme.Fonts.mono(11.5))
                                    .foregroundStyle(ReedTheme.secondaryInk)
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(ReedTheme.accent)
                                    }
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(selected ? ReedTheme.accentWash : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    private var emptyState: some View {
        ReedPanel {
            VStack(spacing: 10) {
                ZStack {
                    Circle().fill(ReedTheme.butterWash).frame(width: 54, height: 54)
                    Image(systemName: "calendar.badge.clock")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(ReedTheme.butter)
                }
                Text("No weekly report yet")
                    .font(ReedTheme.Fonts.display(22))
                    .foregroundStyle(ReedTheme.ink)
                Text(
                    "Your first automatic report arrives \(model.nextReportLabel). You can also generate one now from your last 7 days."
                )
                .font(ReedTheme.Fonts.body(13))
                .foregroundStyle(ReedTheme.secondaryInk)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 360)
                Button {
                    model.generateCoachingNow()
                } label: {
                    Text("Generate report now")
                }
                .buttonStyle(ReedPrimaryButtonStyle())
                .padding(.top, 4)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 34)
        }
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
