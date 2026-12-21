import SwiftUI
import UniformTypeIdentifiers

struct DebtSidebar: View {
    let store: PlannerStore
    let showHistory: () -> Void
    @State private var selectedDebt: WorkCommitment?
    @State private var scheduleDebt: WorkCommitment?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            GoalsSidebarSection(store: store)
            Divider().padding(.horizontal, 20)
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                let scheduleNow = store.scheduleTime(at: timeline.date)
                let debts = visibleDebts(at: scheduleNow)
                let total = debts.reduce(0) { $0 + store.debtCountdown($1, at: timeline.date) }
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Image(systemName: "arrow.uturn.forward").font(.system(size: 14)).foregroundStyle(.secondary)
                        Text("Time Debt").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Text(TimeText.duration(total)).font(.system(size: 12, weight: .medium, design: .rounded)).monospacedDigit().foregroundStyle(.secondary)
                    }.padding(.bottom, 9)
                    Text("Unfinished work, with room to return.").font(.system(size: 11)).foregroundStyle(.secondary)
                        .padding(.bottom, 20)
                    if debts.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Image(systemName: "checkmark.circle").font(.system(size: 26, weight: .ultraLight)).foregroundStyle(Color(hex: "8BAE70"))
                            Text("A little breathing room.").font(.system(size: 12, weight: .medium))
                            Text("When a work block ends, any untracked time waits here for you.").font(.system(size: 11)).foregroundStyle(.secondary).lineSpacing(3)
                        }.padding(.top, 22).frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        ScrollView {
                            VStack(spacing: 10) {
                                ForEach(debts, id: \.id) { c in debtRow(c, now: timeline.date) }
                            }.padding(.vertical, 3)
                        }
                        Text("Drag into a free slot. Your original plan stays connected.").font(.system(size: 10)).foregroundStyle(.tertiary).lineSpacing(3).padding(.top, 13)
                    }
                }
            }.padding(22).frame(maxHeight: .infinity, alignment: .topLeading)
            if store.draggingDebtID != nil {
                HStack {
                    Text("Drop to schedule · different work stays alongside").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { store.draggingDebtID = nil }.controlSize(.mini)
                }.padding(.horizontal, 20).padding(.bottom, 12)
            }
            Divider().padding(.horizontal, 20)
            TodoListView(store: store)
            Divider().padding(.horizontal, 20)
            Button(action: showHistory) {
                HStack { Image(systemName: "clock.arrow.circlepath"); Text("Work history"); Spacer(); Image(systemName: "chevron.right").font(.system(size: 9)) }
                    .font(.system(size: 11)).foregroundStyle(.secondary).padding(22)
            }.buttonStyle(.plain)
        }.background(Color(red: 0.974, green: 0.974, blue: 0.966))
            .sheet(item: $selectedDebt) { DebtDetailView(store: store, commitment: $0) }
            .sheet(item: $scheduleDebt) { DebtScheduleView(store: store, commitment: $0) }
    }
    // Keeps a debt visible for the length of the session paying it down, even once it's
    // fully paid off, so the row doesn't vanish out from under a running timer.
    private func visibleDebts(at now: Date) -> [WorkCommitment] {
        var debts = store.debts(at: now)
        if let activeEvent = store.event(store.activeDebtPaymentEventID),
           let activeCommitment = store.commitment(activeEvent.commitmentID),
           !debts.contains(where: { $0.id == activeCommitment.id }) {
            debts.append(activeCommitment)
        }
        return debts
    }
    private func debtRow(_ c: WorkCommitment, now: Date) -> some View {
        let working = store.activeDebtPaymentEventID != nil && store.activeSession?.commitmentID == c.id
        let available = store.debtCountdown(c, at: now)
        let reserved = store.reserved(c, at: now, excluding: store.activeDebtPaymentEventID)
        let color = Color(hex: store.commitmentColor(c))
        let origin = store.debtOrigin(c)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 7) {
                RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 3)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(c.title).font(.system(size: 11, weight: .semibold)).lineLimit(2)
                        if working { Image(systemName: "waveform").font(.system(size: 9)).foregroundStyle(color) }
                    }
                    Text("\(origin.estimated ? "≈ " : "")\(origin.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())) · \(origin.start.formatted(.dateTime.hour().minute()))")
                        .font(.system(size: 9)).foregroundStyle(.secondary)
                        .help("\(origin.dateLabel) · \(origin.timeLabel)\(origin.estimated ? " (estimated from saved plan)" : "")")
                    Text(working ? "\(store.activeSession?.isPaused == true ? "Paused" : "Working now") · \(TimeText.countdown(available)) left" : "\(TimeText.duration(available)) available")
                        .monospacedDigit()
                        .font(.system(size: 10, weight: working ? .semibold : .regular)).foregroundStyle(working ? color : .secondary)
                }.padding(.vertical, 7)
                Spacer(minLength: 0)
                VStack(spacing: 6) {
                    Button(action: { store.dismissDebt(c) }) {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                    }.buttonStyle(.plain).foregroundStyle(.tertiary).help("Dismiss this time debt")
                    Image(systemName: "line.3.horizontal").font(.system(size: 9)).foregroundStyle(.tertiary)
                }.padding(.top, 10)
            }
            .frame(height: max(62, available / 3600 * WeekCalendarView.hourHeight))
            .padding(.trailing, 8).background(color.opacity(working ? 0.18 : 0.11), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(color.opacity(working ? 0.6 : 0.16), lineWidth: working ? 1.5 : 0.5))
            .onTapGesture { selectedDebt = c }
            .onDrag {
                guard available > 0.5 else { return NSItemProvider() }
                store.draggingTodoID = nil
                store.draggingDebtID = c.id
                return NSItemProvider(object: "commit-debt:\(c.id.uuidString)" as NSString)
            } preview: {
                Text(c.title).font(.system(size: 11, weight: .medium)).padding(8)
                    .frame(width: 130, height: max(18, available / 3600 * WeekCalendarView.hourHeight), alignment: .topLeading)
                    .background(color.opacity(0.25), in: RoundedRectangle(cornerRadius: 5))
            }
            if reserved > 0 {
                Label("\(TimeText.duration(reserved)) already scheduled", systemImage: "calendar").font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }
        .contextMenu {
            Button("Schedule…") { scheduleDebt = c }.disabled(available <= 0.5)
            Button("Split & Schedule…") { scheduleDebt = c }.disabled(available <= 0.5)
            Button("Edit / Details…") { selectedDebt = c }
            Button("View Original Block") { store.requestedEventID = store.debtOrigin(c).eventID }
                .disabled(store.debtOrigin(c).eventID == nil)
            Divider()
            Button("Dismiss Time Debt") { store.dismissDebt(c) }
        }
    }
}

struct DebtScheduleView: View {
    let store: PlannerStore
    let commitment: WorkCommitment
    @Environment(\.dismiss) private var dismiss
    @State private var start = CalendarMath.date(on: .now, minute: min(1425, CalendarMath.snap(CalendarMath.minute(.now)) + 30))
    @State private var minutes = 15.0
    private var available: Double { store.availableDebt(commitment) }
    private var seconds: Double { min(minutes * 60, available) }
    private var valid: Bool { seconds > 0 && start >= .now }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Make room for \(commitment.title)").font(.title2).fontWeight(.semibold)
            Text("Choose the time and how much to schedule. Any remainder stays in Time Debt.").font(.callout).foregroundStyle(.secondary)
            DatePicker("Start", selection: $start, displayedComponents: [.date, .hourAndMinute])
                .onChange(of: start) { _, value in
                    let snapped = CalendarMath.date(on: value, minute: min(1425, CalendarMath.snap(CalendarMath.minute(value))))
                    if abs(value.timeIntervalSince(snapped)) > 0.5 { start = snapped }
                }
            HStack {
                Text("Duration")
                Spacer()
                TextField("Minutes", value: $minutes, format: .number).frame(width: 60).textFieldStyle(.roundedBorder)
                Text("min").foregroundStyle(.secondary)
                Stepper("Duration", value: $minutes, in: 1...max(1, ceil(available / 60)), step: 15).labelsHidden()
            }
            HStack {
                Button("All remaining") { minutes = ceil(available / 60) }.controlSize(.small)
                Button("Half") { minutes = max(1, floor(available / 120)) }.controlSize(.small)
                Spacer()
                Text("\(TimeText.duration(available)) available").font(.caption).foregroundStyle(.secondary)
            }
            Label(valid ? (store.overlaps(start: start, end: start.addingTimeInterval(seconds)) ? "Until \(start.addingTimeInterval(seconds).formatted(date: .omitted, time: .shortened)) · matching work is trimmed; other blocks stay alongside" : "Free until \(start.addingTimeInterval(seconds).formatted(date: .omitted, time: .shortened))") : "Choose a time in the future", systemImage: valid ? "checkmark.circle" : "exclamationmark.circle")
                .font(.callout).foregroundStyle(valid ? Color.green : Color.orange)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Schedule \(TimeText.duration(seconds))") {
                    if store.scheduleDebt(commitment, start: start, seconds: seconds) { store.week = CalendarMath.week(start); dismiss() }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(26).frame(width: 460).onAppear { minutes = max(1, ceil(available / 60)) }
    }
}

struct DebtDetailView: View {
    let store: PlannerStore
    let commitment: WorkCommitment
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var notes = ""
    @State private var schedule = false
    private var originDetails: some View {
        let origin = store.debtOrigin(commitment)
        let balance = store.balance(commitment)
        let available = store.availableDebt(commitment)
        let reserved = store.reserved(commitment)
        return VStack(alignment: .leading, spacing: 8) {
            Text(origin.estimated ? "Source plan · estimated" : "Originally scheduled")
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            Label(origin.dateLabel, systemImage: "calendar").font(.system(size: 14, weight: .medium))
            Text(origin.timeLabel).font(.system(size: 13)).monospacedDigit()
            Text(store.category(commitment.categoryID)?.name ?? "Uncategorized")
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Divider().padding(.vertical, 3)
            Text(balance.completed > 0.5 ? "Partly worked · \(TimeText.countdown(balance.completed)) recorded" : "No work recorded yet")
                .font(.system(size: 12, weight: .medium))
            Text("\(TimeText.countdown(available)) still needs scheduling" + (reserved > 0.5 ? " · \(TimeText.duration(reserved)) already scheduled" : ""))
                .font(.system(size: 12)).foregroundStyle(.secondary)
            if origin.estimated {
                Text("This older record did not save its original time range. The range above is reconstructed from its saved end time and planned duration.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if origin.eventID == nil {
                Text("The original calendar block is no longer available. Its remaining work is still kept here.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }.fixedSize(horizontal: false, vertical: true)
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(hex: store.commitmentColor(commitment)).opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Time Debt").font(.caption).foregroundStyle(.secondary)
            TextField("Title", text: $title).font(.title2).textFieldStyle(.plain)
            originDetails
            CommitmentSummary(store: store, commitment: commitment)
            VStack(alignment: .leading, spacing: 6) {
                Text("Notes").font(.caption).foregroundStyle(.secondary)
                TextEditor(text: $notes).frame(height: 50).border(Color.gray.opacity(0.15))
            }
            Text("Reservations stay linked to this commitment. They count as complete only when you record actual work.").font(.caption).foregroundStyle(.secondary)
            HStack {
                Button("Schedule / Split…") { schedule = true }.disabled(store.availableDebt(commitment) <= 0.5)
                Button("Skip All Remaining Work") { store.skip(commitment); dismiss() }
                    .help("Also skips time still scheduled on the calendar for this work")
                Spacer()
            }
            Divider()
            HStack {
                Button("View Original") { store.requestedEventID = store.debtOrigin(commitment).eventID; dismiss() }
                    .disabled(store.debtOrigin(commitment).eventID == nil)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    commitment.title = title.trimmingCharacters(in: .whitespacesAndNewlines); commitment.notes = notes
                    for event in store.events where event.commitmentID == commitment.id { event.title = commitment.title }
                    store.save(); dismiss()
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 510)
            .onAppear { title = commitment.title; notes = commitment.notes }
            .sheet(isPresented: $schedule) { DebtScheduleView(store: store, commitment: commitment) }
    }
}
