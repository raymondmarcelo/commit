import SwiftUI

struct EventEditor: View {
    @Environment(\.dismiss) private var dismiss
    let store: PlannerStore
    @State var draft: EventDraft
    @State private var correctingWork = false
    @FocusState private var titleFocused: Bool
    private var event: ScheduleEvent? { store.events.first { $0.id == draft.eventID } }
    private var commitment: WorkCommitment? { store.commitment(event?.commitmentID) }
    private var selectedCategory: Category? { store.category(draft.categoryID) }
    // Mirrors saveEvent: debt segments and Quick Start blocks stay tracked; everything else follows the category.
    private var keepsTracking: Bool { event.map { $0.isRescheduled || $0.isAdHoc == true } ?? false }
    private var tracksTime: Bool { keepsTracking ? event.map(store.tracksTime) ?? true : (selectedCategory?.tracksWork ?? false) }
    private var valid: Bool { !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && draft.end > draft.start }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Circle().fill(Color(hex: store.category(draft.categoryID)?.colorHex ?? draft.colorOverride ?? "8F9BA8")).frame(width: 10, height: 10)
                Text(draft.eventID == nil ? "New Schedule Block" : "Edit Schedule Block").font(.headline)
                Spacer()
                if event?.isRescheduled == true { Label("Rescheduled", systemImage: "arrow.turn.down.right").font(.caption).foregroundStyle(.secondary) }
            }.padding(22)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(spacing: 8) {
                        TextField("Title", text: $draft.title).font(.system(size: 22, weight: .semibold)).textFieldStyle(.plain).focused($titleFocused)
                        TextField("Add a subtitle", text: $draft.subtitle).textFieldStyle(.plain).foregroundStyle(.secondary)
                    }.padding(.bottom, 4)
                    SubgoalPicker(store: store, categoryID: draft.categoryID, selection: $draft.subgoalID)
                        .disabled(commitment.map { c in store.sessions.contains { $0.commitmentID == c.id } } ?? false)
                        .help("Recorded blocks keep their subgoal. Create another block to change focus.")
                        .onChange(of: draft.categoryID) { _, _ in draft.subgoalID = nil }
                    Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 14) {
                        GridRow {
                            fieldLabel("Category", "square.stack")
                            Picker("Category", selection: $draft.categoryID) {
                                Text("Uncategorized").tag(nil as UUID?)
                                ForEach(store.categories, id: \.id) { category in Text(category.name).tag(Optional(category.id)) }
                            }.labelsHidden()
                        }
                        GridRow {
                            fieldLabel("Track time", "timer")
                            if keepsTracking {
                                Text(event?.isRescheduled == true ? "Debt blocks always track time" : "Quick Start blocks always track time")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                CategoryTrackingStatus(category: selectedCategory)
                            }
                        }
                        GridRow {
                            fieldLabel("Color", "circle.lefthalf.filled")
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Color(hex: selectedCategory?.colorHex ?? draft.colorOverride ?? "8F9BA8"))
                                    .frame(width: 12, height: 12)
                                Text(selectedCategory?.name ?? "Uncategorized")
                                    .foregroundStyle(.secondary)
                            }
                            .help("Block colors are set in Categories. Edit the category to change its blocks’ color.")
                        }
                        GridRow {
                            fieldLabel("Date", "calendar")
                            DatePicker("Date", selection: Binding(get: { draft.start }, set: { date in
                                let duration = draft.end.timeIntervalSince(draft.start)
                                draft.start = CalendarMath.date(on: date, minute: Int(CalendarMath.minute(draft.start)))
                                draft.end = draft.start.addingTimeInterval(duration)
                            }), displayedComponents: .date).labelsHidden()
                        }
                        GridRow {
                            fieldLabel("Start", "clock")
                            DatePicker("Start", selection: Binding(get: { draft.start }, set: { date in
                                let duration = draft.end.timeIntervalSince(draft.start)
                                draft.start = date; draft.end = date.addingTimeInterval(duration)
                            }), displayedComponents: .hourAndMinute).labelsHidden()
                        }
                        GridRow {
                            fieldLabel("End", "clock")
                            HStack {
                                DatePicker("End", selection: $draft.end, displayedComponents: [.date, .hourAndMinute]).labelsHidden()
                                Spacer()
                            }
                        }
                        if event?.recurrenceID == nil && event?.isRescheduled != true {
                            GridRow {
                                fieldLabel("Repeat", "repeat")
                                Picker("Repeat", selection: $draft.repeatFrequency) {
                                    ForEach(["Never", "Daily", "Weekdays", "Weekly"], id: \.self) { Text($0) }
                                }.labelsHidden()
                            }
                            if draft.repeatFrequency != "Never" {
                                GridRow {
                                    Text("Until").foregroundStyle(.secondary)
                                    DatePicker("Repeat until", selection: $draft.repeatUntil, in: draft.start...CalendarMath.day(730, from: draft.start), displayedComponents: .date).labelsHidden()
                                }
                            }
                        } else if event?.recurrenceID != nil {
                            GridRow {
                                fieldLabel("Repeat", "repeat")
                                Text("Editing this occurrence only").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        GridRow {
                            fieldLabel("Location", "mappin.and.ellipse")
                            TextField("Room or location", text: $draft.location)
                        }
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        fieldLabel("Notes", "text.alignleft")
                        TextEditor(text: $draft.notes).font(.body).frame(height: 70).padding(5)
                            .background(Color.black.opacity(0.025), in: RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.black.opacity(0.1), lineWidth: 0.5))
                    }
                    if tracksTime, let c = commitment {
                        if let event {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Recorded for this block").font(.subheadline)
                                    Text(TimeText.duration(store.sessions.filter { $0.eventID == event.id }.reduce(0) { $0 + store.sessionDuration($1) }))
                                        .monospacedDigit().foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Adjust work…") { correctingWork = true }
                            }
                            if store.skippedTime(for: event) > 0.5 {
                                HStack {
                                    Label("This block was skipped", systemImage: "forward.end").font(.subheadline).foregroundStyle(.secondary)
                                    Spacer()
                                    Button("Make Active Again") { store.restoreSkippedTime(for: event) }
                                        .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                        CommitmentSummary(store: store, commitment: c)
                        Text("Once work is recorded or rescheduled, changing a placement keeps the original work budget.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else if tracksTime {
                        Label("\(TimeText.duration(draft.end.timeIntervalSince(draft.start))) planned · Only timer-recorded work counts.", systemImage: "timer")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if !valid && draft.end <= draft.start { Text("End must be later than start.").font(.caption).foregroundStyle(.red) }
                }.padding(22)
            }
            Divider()
            HStack {
                if let event {
                    Button(role: .destructive) { store.delete(event); dismiss() } label: { Image(systemName: "trash") }
                        .help(event.isRescheduled ? "Remove repayment block; keep recorded work and return unpaid time to debt" : "Delete block and its recorded time")
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(draft.eventID == nil ? "Add Block" : "Save") { if store.saveEvent(draft) { dismiss() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(!valid)
            }.padding(18)
        }.frame(width: 490).frame(maxHeight: 780)
        .onAppear { titleFocused = draft.eventID == nil }
        .sheet(isPresented: $correctingWork) {
            if let event { BlockWorkEditor(store: store, event: event) }
        }
    }
    private func fieldLabel(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).font(.system(size: 12)).foregroundStyle(.secondary).frame(minWidth: 92, alignment: .leading)
    }
}

struct CommitmentSummary: View {
    let store: PlannerStore
    let commitment: WorkCommitment
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let balance = store.balance(commitment, at: timeline.date)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("WORK COMMITMENT").font(.system(size: 9, weight: .semibold)).tracking(1).foregroundStyle(.secondary)
                    Spacer()
                    if balance.extra > 0 { Text("+\(TimeText.duration(balance.extra)) extra").font(.caption).foregroundStyle(.secondary) }
                }
                HStack {
                    metric("Planned", balance.planned)
                    Spacer(); metric("Completed", balance.completed)
                    Spacer(); metric("Remaining", balance.remaining)
                    if balance.skipped > 0 { Spacer(); metric("Skipped", balance.skipped) }
                }
                ProgressView(value: balance.fraction).tint(Color(hex: store.commitmentColor(commitment)))
            }.padding(14).background(Color.black.opacity(0.025), in: RoundedRectangle(cornerRadius: 8))
        }
    }
    private func metric(_ title: String, _ value: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(TimeText.duration(value)).font(.system(size: 16, weight: .medium, design: .rounded)).monospacedDigit()
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }
}

/// Read-only category setting shown in the block editor.
struct CategoryTrackingStatus: View {
    let category: Category?
    private var enabled: Bool { category?.tracksWork ?? false }

    private var explanation: String {
        if let category {
            return "Time tracking is automatically \(enabled ? "enabled" : "disabled") by the \(category.name) category. Change it in Categories."
        }
        return "Time tracking is off because no category is selected. Choose a category with tracking enabled to turn it on."
    }

    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.gray.opacity(0.08))
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.gray.opacity(0.35), lineWidth: 1)
                if enabled {
                    Image(systemName: "checkmark")
                        .font(.system(size: 9, weight: .bold))
                }
            }
            .frame(width: 14, height: 14)
            Text("Track time")
        }
        .foregroundStyle(Color.gray.opacity(0.65))
        .contentShape(Rectangle())
        .help(explanation)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Category time tracking")
        .accessibilityValue(enabled ? "On, read only" : "Off, read only")
        .accessibilityHint(explanation)
    }
}
