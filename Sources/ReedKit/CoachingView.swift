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
                Text("Raport tygodnia")
                    .font(ReedTheme.Fonts.display(34))
                    .foregroundStyle(ReedTheme.ink)
                Spacer(minLength: 8)
                Button {
                    model.generateCoachingNow()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Wygeneruj raport teraz")
                    }
                }
                .buttonStyle(ReedPrimaryButtonStyle())
                .accessibilityLabel("Wygeneruj raport coachingowy teraz")
            }
            Text("Niedzielne podsumowanie ostatnich 7 dni oraz raporty na żądanie.")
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
                    Text("Następny automatyczny raport")
                        .font(ReedTheme.Fonts.label(11.5, weight: .medium))
                        .foregroundStyle(ReedTheme.secondaryInk)
                    Text(nextReportLabel)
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
                    Text("Niedziela · 19:00 czasu lokalnego")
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
                    Text("Raport coachingowy")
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
                    Text("Twój ostatni tydzień")
                        .font(ReedTheme.Fonts.display(28))
                        .foregroundStyle(ReedTheme.ink)
                    Text("\(reportPeriodLabel(report)) · Wygenerowano \(formattedDate(report.generatedAt))")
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
                        polishPlural(
                            report.totalAccepted,
                            one: "poprawka zaakceptowana w tym oknie",
                            few: "poprawki zaakceptowane w tym oknie",
                            many: "poprawek zaakceptowanych w tym oknie"
                        )
                    )
                    .font(ReedTheme.Fonts.body(12.5))
                    .foregroundStyle(ReedTheme.secondaryInk)
                    Spacer()
                    if let top = report.topCategory {
                        Text("Najczęściej: \(top.category.title)")
                            .font(ReedTheme.Fonts.body(12))
                            .foregroundStyle(ReedTheme.secondaryInk)
                    }
                }

                Rectangle().fill(ReedTheme.border).frame(height: 1)

                VStack(alignment: .leading, spacing: 9) {
                    Text("Gdzie skupiły się poprawki")
                        .font(ReedTheme.Fonts.display(18))
                        .foregroundStyle(ReedTheme.ink)
                    if report.categoryCounts.isEmpty {
                        Text("Brak zaakceptowanych poprawek w tym oknie, więc nie ma jeszcze kategorii.")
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
                        Text("Przykłady z ostatnich 7 dni")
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
                        Text("Powtarzające się poprawki")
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
                    Text("Wypróbuj w tym tygodniu")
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
                    Text("Wygenerowano lokalnie z historii poprawek na tym Macu.")
                        .font(ReedTheme.Fonts.body(11.5))
                    Spacer()
                    Text("Ostatnie 7 dni")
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
                    Text("Archiwum raportów")
                        .font(ReedTheme.Fonts.display(20))
                        .foregroundStyle(ReedTheme.ink)
                    Spacer()
                    Text(archiveCountLabel(total: reports.count))
                        .font(ReedTheme.Fonts.body(12))
                        .foregroundStyle(ReedTheme.secondaryInk)
                }
                if reports.isEmpty {
                    Text("Wygenerowane raporty pojawią się tutaj.")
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
                                        "\(report.totalAccepted) \(polishPlural(report.totalAccepted, one: "poprawka", few: "poprawki", many: "poprawek"))"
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
                Text("Brak raportu tygodniowego")
                    .font(ReedTheme.Fonts.display(22))
                    .foregroundStyle(ReedTheme.ink)
                Text(
                    "Pierwszy automatyczny raport pojawi się \(nextReportLabel). Możesz też wygenerować go teraz z ostatnich 7 dni."
                )
                .font(ReedTheme.Fonts.body(13))
                .foregroundStyle(ReedTheme.secondaryInk)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 360)
                Button {
                    model.generateCoachingNow()
                } label: {
                    Text("Wygeneruj raport teraz")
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
            return "Ostatnie 12 z \(total) raportów"
        }
        return "\(total) \(polishPlural(total, one: "raport", few: "raporty", many: "raportów"))"
    }

    private func polishPlural(_ count: Int, one: String, few: String, many: String) -> String {
        if count == 1 { return one }
        let mod10 = count % 10
        let mod100 = count % 100
        if mod10 >= 2 && mod10 <= 4 && !(mod100 >= 12 && mod100 <= 14) {
            return few
        }
        return many
    }

    private var nextReportLabel: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pl_PL")
        formatter.timeZone = model.calendarForDisplay.timeZone
        formatter.dateFormat = "EEEE, d MMMM 'o' HH:mm"
        return formatter.string(from: model.nextReportDate)
    }

    private func formattedDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pl_PL")
        formatter.timeZone = model.calendarForDisplay.timeZone
        formatter.dateFormat = "d MMM, HH:mm"
        return formatter.string(from: date)
    }

    private func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "pl_PL")
        formatter.timeZone = model.calendarForDisplay.timeZone
        formatter.dateFormat = "EEEE, d MMM · HH:mm"
        return formatter.string(from: date)
    }

    private func reportPeriodLabel(_ report: WeeklyCoachingReport) -> String {
        let formatter = DateIntervalFormatter()
        formatter.locale = Locale(identifier: "pl_PL")
        formatter.timeZone = model.calendarForDisplay.timeZone
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter.string(from: report.periodStart, to: report.periodEnd)
    }
}
