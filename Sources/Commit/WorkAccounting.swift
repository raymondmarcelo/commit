import Foundation
import SwiftUI
import AppKit

struct WorkBalance: Equatable {
    let planned: Double
    let completed: Double
    let remaining: Double
    let skipped: Double
    let extra: Double
    init(planned: Double, actual: Double, skipped: Double) {
        self.planned = max(0, planned)
        self.skipped = min(max(0, skipped), self.planned)
        self.completed = min(max(0, actual), self.planned - self.skipped)
        self.remaining = max(0, self.planned - self.completed - self.skipped)
        self.extra = max(0, actual - self.completed)
    }
    var fraction: Double { planned > 0 ? (completed + skipped) / planned : 1 }
}

// Pace toward a goal, measured in the goal's selected workdays. Pure values; no persistence.
struct GoalPlan {
    enum Status { case completed, onPace, behind, overdue }
    let target: Double
    let completed: Double
    let createdAt: Date
    let deadline: Date
    let workdays: Set<Int>
    let plannedDaily: Double?
    let completedAt: Date?
    let now: Date
    var remaining: Double { max(0, target - completed) }
    var fraction: Double { target > 0 ? min(1, completed / target) : 1 }
    var isCompleted: Bool { completedAt != nil || remaining <= 0 }
    // Workdays from today through the deadline day, both inclusive.
    var workdaysLeft: Int { Self.workdayCount(from: now, through: deadline, workdays: workdays) }
    var recommendedDaily: Double { workdaysLeft > 0 ? remaining / Double(workdaysLeft) : 0 }
    var dailyPace: Double { plannedDaily ?? recommendedDaily }
    // Last workday on which the remaining hours are covered at the chosen daily pace.
    var projectedFinish: Date? {
        guard !isCompleted, dailyPace > 0, !workdays.isEmpty else { return nil }
        let calendar = CalendarMath.calendar
        var day = calendar.startOfDay(for: now), covered = 0.0
        for _ in 0..<3650 {
            if workdays.contains(calendar.component(.weekday, from: day)) {
                covered += dailyPace
                if covered >= remaining - 0.5 { return day }
            }
            day = CalendarMath.day(1, from: day)
        }
        return nil
    }
    var status: Status {
        if isCompleted { return .completed }
        if now > deadline { return .overdue }
        let calendar = CalendarMath.calendar
        if let finish = projectedFinish, calendar.startOfDay(for: finish) > calendar.startOfDay(for: deadline) { return .behind }
        // Compare against an even split of the target across every workday that has fully passed.
        let total = Self.workdayCount(from: createdAt, through: deadline, workdays: workdays)
        let yesterday = CalendarMath.day(-1, from: calendar.startOfDay(for: now))
        let elapsed = yesterday < calendar.startOfDay(for: createdAt) ? 0 : Self.workdayCount(from: createdAt, through: yesterday, workdays: workdays)
        let expected = total > 0 ? target * Double(elapsed) / Double(total) : 0
        return completed + 60 >= expected * 0.95 ? .onPace : .behind
    }
    static func workdayCount(from start: Date, through end: Date, workdays: Set<Int>) -> Int {
        let calendar = CalendarMath.calendar
        var day = calendar.startOfDay(for: start)
        let last = calendar.startOfDay(for: end)
        var count = 0
        while day <= last {
            if workdays.contains(calendar.component(.weekday, from: day)) { count += 1 }
            day = CalendarMath.day(1, from: day)
        }
        return count
    }
}

extension Color {
    init(hex: String) {
        let value = UInt64(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x5587C4
        self.init(.sRGB, red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255, opacity: 1)
    }
    var hex: String {
        guard let color = NSColor(self).usingColorSpace(.sRGB) else { return "5587C4" }
        return String(format: "%02X%02X%02X", Int((color.redComponent * 255).rounded()), Int((color.greenComponent * 255).rounded()), Int((color.blueComponent * 255).rounded()))
    }
}

enum TimeText {
    static func countdown(_ seconds: Double) -> String {
        let value = Int(ceil(max(0, seconds)))
        return "\(value / 60)m \(String(format: "%02d", value % 60))s"
    }
    static func duration(_ seconds: Double) -> String {
        let minutes = Int(ceil(max(0, seconds) / 60))
        return minutes >= 60 ? "\(minutes / 60)h" + (minutes % 60 > 0 ? " \(minutes % 60)m" : "") : "\(minutes)m"
    }
    static func clock(_ seconds: Double) -> String {
        let value = Int(max(0, seconds))
        return String(format: "%02d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
    }
    static func weekTotal(_ seconds: Double) -> String {
        let value = Int(max(0, seconds))
        return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
    }
    static func range(_ start: Date, _ end: Date) -> String {
        start.formatted(.dateTime.hour().minute()) + "–" + end.formatted(.dateTime.hour().minute())
    }
}

enum CalendarMath {
    static var calendar: Calendar { var c = Calendar.current; c.firstWeekday = 2; return c }
    static func week(_ date: Date) -> Date { calendar.dateInterval(of: .weekOfYear, for: date)!.start }
    static func day(_ offset: Int, from date: Date) -> Date { calendar.date(byAdding: .day, value: offset, to: date)! }
    static func date(on day: Date, minute: Int) -> Date {
        let total = max(0, minute)
        let value = total % 1440
        let targetDay = calendar.date(byAdding: .day, value: total / 1440, to: day)!
        return calendar.date(bySettingHour: value / 60, minute: value % 60, second: 0, of: targetDay)!
    }
    static func minute(_ date: Date) -> Double {
        let c = calendar.dateComponents([.hour, .minute, .second], from: date)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) + Double(c.second ?? 0) / 60
    }
    static func snap(_ minute: Double) -> Int { Int((minute / 5).rounded()) * 5 }
}
