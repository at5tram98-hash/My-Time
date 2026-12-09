import Charts
import MyTimeCore
import SwiftUI

struct ReviewScreen: View {
    @Environment(AppModel.self) private var model
    @State private var period = Period.week
    @State private var periodsBack = 0
    @State private var calendarID = MTCalendar.selfId
    @State private var selectedDate: Date?

    var embedded = false

    private enum Period: Int, CaseIterable, Identifiable {
        case week = 7, fortnight = 14, month = 30
        var id: Int { rawValue }
        var label: String { "\(rawValue)日" }
    }

    var body: some View {
        OptionalNavigationStack(embedded: embedded) {
            let current = review(periodsBack: periodsBack)
            let previous = review(periodsBack: periodsBack + 1)
            List {
                controls(current)
                summary(current, previous: previous)
                charts(current)
                completions(current)
            }
            .navigationTitle("振り返り")
            .toolbar { if !embedded { MainToolbar() } }
            .onChange(of: periodsBack) { _, _ in selectedDate = nil }
            .onChange(of: calendarID) { _, _ in selectedDate = nil }
            .onChange(of: period) { _, _ in
                selectedDate = nil
                periodsBack = 0
            }
        }
    }

    private func controls(_ review: TimeReview) -> some View {
        Section {
            Picker("集計する日数", selection: $period) {
                ForEach(Period.allCases) { option in Text(option.label).tag(option) }
            }
            .pickerStyle(.segmented)
            if model.calendars.count > 1 {
                Picker("カレンダー", selection: $calendarID) {
                    ForEach(model.calendars) { calendar in Text(calendar.name).tag(calendar.id) }
                }
            }
            HStack {
                Button("前の期間", systemImage: "chevron.left") { periodsBack += 1 }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                Spacer()
                Text(rangeLabel(review))
                    .font(.subheadline.monospacedDigit())
                Spacer()
                Button("次の期間", systemImage: "chevron.right") { periodsBack -= 1 }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .disabled(periodsBack == 0)
            }
            if periodsBack > 0 {
                Button("今日を含む期間に戻る") { periodsBack = 0 }
            }
        }
    }

    private func summary(_ current: TimeReview, previous: TimeReview) -> some View {
        Section("集計") {
            LabeledContent("作業した時間", value: duration(current.worked))
            LabeledContent("完了したタスク", value: "\(current.completedTaskIDs.count)件")
            if current.daysWithWork > 0 {
                LabeledContent("作業した日", value: "\(current.daysWithWork)日")
                LabeledContent("作業した日あたり", value: duration(current.worked / EpochMs(current.daysWithWork)))
            }
            let change = current.worked - previous.worked
            if current.worked > 0 || previous.worked > 0 {
                LabeledContent("ひとつ前の期間との差", value: change == 0 ? "同じ" : "\(duration(abs(change)))\(change > 0 ? "多い" : "少ない")")
            }
            LabeledContent("予定が入っていた時間", value: duration(current.scheduledEvents))
            ShareLink(item: report(current)) {
                Label("集計を共有", systemImage: "square.and.arrow.up")
            }
        }
    }

    @ViewBuilder
    private func charts(_ review: TimeReview) -> some View {
        Section("作業時間") {
            if review.daysWithWork == 0 {
                Text("この期間の作業記録はありません。").foregroundStyle(.secondary)
            } else {
                Chart(review.days) { day in
                    BarMark(x: .value("日", model.time.date(day.day), unit: .day),
                            y: .value("分", Double(day.worked) / Double(MINUTE)))
                        .foregroundStyle(Color.accentColor.gradient)
                    if isSelected(day) {
                        RuleMark(x: .value("選択した日", model.time.date(day.day), unit: .day))
                            .foregroundStyle(.secondary)
                    }
                }
                .chartXSelection(value: $selectedDate)
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisValueLabel(format: .dateTime.month(.defaultDigits).day()) } }
                .frame(height: 176)
                if let day = review.days.first(where: isSelected) {
                    LabeledContent(model.time.dayLabel(day.day), value: duration(day.worked))
                    LabeledContent("その日の完了", value: "\(day.completedTasks)件")
                }
            }
        }
        Section("活動時間帯の余白") {
            let days = review.days.filter { $0.freeRatio != nil }
            if days.isEmpty {
                Text("設定から活動時間帯を指定してください。").foregroundStyle(.secondary)
            } else {
                Chart(days) { day in
                    if let ratio = day.freeRatio {
                        LineMark(x: .value("日", model.time.date(day.day), unit: .day), y: .value("余白 (%)", ratio * 100))
                        PointMark(x: .value("日", model.time.date(day.day), unit: .day), y: .value("余白 (%)", ratio * 100))
                    }
                }
                .foregroundStyle(.green)
                .chartYScale(domain: 0...100)
                .chartXAxis { AxisMarks(values: .automatic(desiredCount: 5)) { _ in AxisValueLabel(format: .dateTime.month(.defaultDigits).day()) } }
                .frame(height: 150)
            }
        }
    }

    private func completions(_ review: TimeReview) -> some View {
        let byID = Dictionary(model.analysisTasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return Section("完了したタスク") {
            if review.completedTaskIDs.isEmpty {
                Text("この期間に完了したタスクはありません。").foregroundStyle(.secondary)
            } else {
                ForEach(review.completedTaskIDs.compactMap { byID[$0] }) { task in
                    TaskRow(task: task)
                }
            }
        }
    }

    private func review(periodsBack: Int) -> TimeReview {
        let end = model.time.addDays(model.time.startOfDay(model.now), -period.rawValue * periodsBack)
        let start = model.time.addDays(end, 1 - period.rawValue)
        let next = model.time.addDays(end, 1)
        let events = expandAll(model.analysisEvents, from: start, to: next, time: model.time)
            .filter { $0.event.calendarId == calendarID }
        let tasks = model.analysisTasks.filter { ($0.calendarId ?? MTCalendar.selfId) == calendarID }
        return TimeReview(endingOn: end, length: period.rawValue, now: model.now, time: model.time, events: events,
                          tasks: tasks, fromHour: model.settings.suggestFromHour, toHour: model.settings.suggestToHour)
    }

    private func isSelected(_ day: ReviewDay) -> Bool {
        selectedDate.map { model.time.isSameDay(day.day, model.time.ms($0)) } ?? false
    }

    private func rangeLabel(_ review: TimeReview) -> String {
        guard let first = review.days.first, let last = review.days.last else { return "" }
        return "\(model.time.dayLabel(first.day)) 〜 \(model.time.dayLabel(last.day))"
    }

    private func duration(_ milliseconds: EpochMs) -> String {
        if milliseconds > 0 && milliseconds < MINUTE { return "1分未満" }
        return formatDuration(milliseconds)
    }

    private func report(_ review: TimeReview) -> String {
        [
            "My Time / 振り返り",
            model.calendar(calendarID)?.name ?? "",
            rangeLabel(review),
            "作業した時間　\(duration(review.worked))",
            "完了したタスク　\(review.completedTaskIDs.count)件",
            "予定が入っていた時間　\(duration(review.scheduledEvents))",
        ].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}
