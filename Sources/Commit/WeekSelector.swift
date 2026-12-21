import SwiftUI

struct WeekSelector: View {
    @Binding var week: Date
    @State private var showingCalendar = false

    private var title: String {
        let current = CalendarMath.week(.now)
        if week == current { return "This week" }
        if week == CalendarMath.day(-7, from: current) { return "Last week" }
        if week == CalendarMath.day(7, from: current) { return "Next week" }
        return week.formatted(.dateTime.month(.abbreviated).day()) + " – "
            + CalendarMath.day(6, from: week).formatted(.dateTime.month(.abbreviated).day())
    }

    var body: some View {
        HStack(spacing: 0) {
            Button { week = CalendarMath.day(-7, from: week) } label: {
                Image(systemName: "chevron.left").frame(width: 32, height: 40)
            }.help("Previous week")
            Button { showingCalendar.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "calendar")
                    Text(title)
                    Text("· W\(CalendarMath.calendar.component(.weekOfYear, from: week))")
                        .foregroundStyle(.secondary)
                }
                .font(.system(size: 14, weight: .medium))
                .frame(maxWidth: .infinity, minHeight: 40)
                .contentShape(Rectangle())
            }
            .help("Choose a week")
            .popover(isPresented: $showingCalendar, arrowEdge: .bottom) {
                WeekSelectionCalendar(selectedWeek: week) { date in
                    week = CalendarMath.week(date)
                    showingCalendar = false
                }
            }
            Button { week = CalendarMath.day(7, from: week) } label: {
                Image(systemName: "chevron.right").frame(width: 32, height: 40)
            }.help("Next week")
        }
        .buttonStyle(.plain)
        .frame(width: 310)
        .background(RoundedRectangle(cornerRadius: 9).strokeBorder(.primary.opacity(0.22)))
    }
}

private struct WeekSelectionCalendar: View {
    let selectedWeek: Date
    let select: (Date) -> Void
    @State private var month: Date
    private let calendar = CalendarMath.calendar

    init(selectedWeek: Date, select: @escaping (Date) -> Void) {
        self.selectedWeek = selectedWeek
        self.select = select
        _month = State(initialValue: CalendarMath.calendar.dateInterval(of: .month, for: selectedWeek)!.start)
    }

    private var rows: [Date] {
        let interval = calendar.dateInterval(of: .month, for: month)!
        var result: [Date] = []
        var date = CalendarMath.week(interval.start)
        while date < interval.end {
            result.append(date)
            date = CalendarMath.day(7, from: date)
        }
        return result
    }

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            VStack(alignment: .leading, spacing: 6) {
                shortcut("Today", date: .now)
                shortcut("Yesterday", date: CalendarMath.day(-1, from: .now))
                shortcut("This week", date: .now, highlight: selectedWeek == CalendarMath.week(.now))
                shortcut("Last week", date: CalendarMath.day(-7, from: .now),
                         highlight: selectedWeek == CalendarMath.day(-7, from: CalendarMath.week(.now)))
            }.frame(width: 112, alignment: .leading)

            VStack(spacing: 14) {
                HStack {
                    Button { moveMonth(-1) } label: { Image(systemName: "chevron.left") }
                        .help("Previous month")
                    Spacer()
                    Menu {
                        ForEach(1...12, id: \.self) { number in
                            Button(calendar.monthSymbols[number - 1]) { changeMonth(number) }
                        }
                    } label: {
                        Text(month.formatted(.dateTime.month(.wide))).fontWeight(.semibold)
                    }.menuStyle(.borderlessButton).fixedSize()
                    Menu {
                        let year = calendar.component(.year, from: month)
                        ForEach((year - 10)...(year + 10), id: \.self) { value in
                            Button(String(value)) { changeYear(value) }
                        }
                    } label: {
                        Text(month.formatted(.dateTime.year())).fontWeight(.semibold)
                    }.menuStyle(.borderlessButton).fixedSize()
                    Spacer()
                    Button { moveMonth(1) } label: { Image(systemName: "chevron.right") }
                        .help("Next month")
                }.font(.system(size: 15)).padding(.leading, 34)

                HStack(spacing: 0) {
                    Color.clear.frame(width: 34, height: 20)
                    ForEach(0..<7) { index in
                        Text(calendar.shortWeekdaySymbols[(index + 1) % 7])
                            .font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 36)
                    }
                }
                VStack(spacing: 3) {
                    ForEach(rows, id: \.self) { start in
                        weekRow(start)
                    }
                }
            }.frame(width: 286)
        }
        .buttonStyle(.plain)
        .padding(22)
    }

    private func shortcut(_ title: String, date: Date, highlight: Bool = false) -> some View {
        Button { select(date) } label: {
            Text(title).font(.system(size: 13, weight: highlight ? .semibold : .regular))
                .padding(.horizontal, 10).padding(.vertical, 9)
                .foregroundStyle(highlight ? Color.accentColor : .primary)
                .background(highlight ? Color.accentColor.opacity(0.12) : .clear,
                            in: RoundedRectangle(cornerRadius: 7))
        }.help("Show the week containing \(title.lowercased())")
    }

    private func weekRow(_ start: Date) -> some View {
        HStack(spacing: 0) {
            Button { select(start) } label: {
                Text("W\(calendar.component(.weekOfYear, from: start))")
                    .font(.system(size: 10)).foregroundStyle(.secondary).frame(width: 34, height: 34)
            }
            HStack(spacing: 0) {
                ForEach(0..<7) { offset in
                    let day = CalendarMath.day(offset, from: start)
                    let today = calendar.isDateInToday(day)
                    Button { select(day) } label: {
                        Text(day.formatted(.dateTime.day()))
                            .font(.system(size: 13, weight: today ? .semibold : .regular))
                            .foregroundStyle(today ? Color.white : Color.primary.opacity(calendar.isDate(day, equalTo: month, toGranularity: .month) ? 1 : 0.35))
                            .frame(width: 29, height: 29)
                            .background(today ? Color.accentColor : .clear, in: Circle())
                            .frame(width: 36, height: 34)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(day.formatted(date: .complete, time: .omitted))
                    .accessibilityValue(start == selectedWeek ? "Selected week" : "")
                }
            }
            .background(start == selectedWeek ? Color.accentColor.opacity(0.17) : .clear,
                        in: RoundedRectangle(cornerRadius: 7))
        }
    }

    private func moveMonth(_ offset: Int) {
        month = calendar.date(byAdding: .month, value: offset, to: month)!
    }

    private func changeMonth(_ value: Int) {
        month = calendar.date(from: DateComponents(year: calendar.component(.year, from: month), month: value, day: 1))!
    }

    private func changeYear(_ value: Int) {
        month = calendar.date(from: DateComponents(year: value, month: calendar.component(.month, from: month), day: 1))!
    }
}
