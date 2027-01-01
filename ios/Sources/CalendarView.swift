import SwiftUI

/// A month with a dot on every day and week that has a note.
struct CalendarView: View {
    @Environment(AppModel.self) private var model
    @State private var month = Date.now
    @State private var wanted: (date: Date, week: Bool)?

    private struct Week: Identifiable { let start: Date, days: [Date]; var id: Date { start } }
    private var weeks: [Week] {
        let c = Days.calendar
        guard let span = c.dateInterval(of: .month, for: month), var start = c.dateInterval(of: .weekOfYear, for: span.start)?.start else { return [] }
        var out: [Week] = []
        while start < span.end {
            out.append(.init(start: start, days: (0..<7).compactMap { c.date(byAdding: .day, value: $0, to: start) }))
            guard let next = c.date(byAdding: .day, value: 7, to: start) else { break }
            start = next
        }
        return out
    }

    var body: some View {
        let names = Set(model.rows.map { Notebook.title($0.path) })
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                Button { withAnimation { month = .now } } label: { Text(month, format: .dateTime.month().year()).font(.headline).foregroundStyle(.ink).frame(minHeight: Metrics.target) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Goes to this month")
                Spacer()
                GlyphButton("Previous month", "chevron.left") { turn(-1) }
                GlyphButton("Next month", "chevron.right") { turn(1) }
            }
            Grid(horizontalSpacing: 0, verticalSpacing: 0) {
                GridRow {
                    Text("W").accessibilityLabel("Week")
                    ForEach(["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"], id: \.self) { Text($0) }
                }
                .font(.caption2).foregroundStyle(.muted).textCase(.uppercase).lineLimit(1).minimumScaleFactor(0.7).frame(maxWidth: .infinity, minHeight: 28)
                ForEach(weeks) { week in
                    GridRow {
                        cell("\(Days.calendar.component(.weekOfYear, from: week.start))", color: .muted, marked: names.contains(Days.week(week.start)), label: "Week \(Days.week(week.start))") { open(week.start, week: true) }
                        ForEach(week.days, id: \.self) { day in
                            let today = Days.calendar.isDateInToday(day), inside = Days.calendar.isDate(day, equalTo: month, toGranularity: .month)
                            cell("\(Days.calendar.component(.day, from: day))", color: today ? .accent : inside ? .ink : .muted.opacity(0.55), bold: today, marked: names.contains(Days.day(day)), label: day.formatted(date: .complete, time: .omitted)) { open(day, week: false) }
                        }
                    }
                }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge) // seven columns have no room for more
        .confirmationDialog("There is no note for \(wanted.map { $0.week ? Days.week($0.date) : Days.day($0.date) } ?? "") yet", isPresented: Binding { wanted != nil } set: { if !$0 { wanted = nil } }, titleVisibility: .visible, presenting: wanted) { w in
            Button("Create it") { Task { if w.week { await model.openWeek(w.date) } else { await model.openDay(w.date) } } }
        }
    }
    private func open(_ date: Date, week: Bool) {
        if let path = model.note(named: week ? Days.week(date) : Days.day(date)) { Task { await model.workspace.open(path) } } else { wanted = (date, week) }
    }
    private func turn(_ by: Int) { month = Days.calendar.date(byAdding: .month, value: by, to: month) ?? month }
    private func cell(_ text: String, color: Color, bold: Bool = false, marked: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.subheadline.weight(bold ? .bold : .regular)).monospacedDigit().foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: Metrics.target)
                .overlay(alignment: .bottom) { if marked { Circle().fill(.muted).frame(width: 4, height: 4).padding(.bottom, 6) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(marked ? "Has a note" : "")
    }
}
