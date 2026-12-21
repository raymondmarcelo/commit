import SwiftUI

/// The timer across the top of the planner, like Toggl's. Idle, it starts whatever you describe,
/// in the category you pick; with nothing typed it follows the schedule, then the default category.
/// Running, it shows the live entry and switches to something else in one step.
struct TimerBar: View {
    let store: PlannerStore
    @State private var text = ""
    // Nil until picked, so Start can follow the schedule or the default category.
    @State private var categoryID: UUID?
    @State private var subgoalID: UUID?
    @State private var choosing = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let session = store.activeSession
            HStack(spacing: 14) {
                if let session { running(session, at: timeline.date) } else { idle(at: timeline.date) }
            }
            .padding(.leading, 28).padding(.trailing, 20).frame(height: 62)
            .background(session.map { sessionColor($0).opacity(0.06) } ?? .clear)
        }
        .overlay(alignment: .bottom) { Divider() }
        .onReceive(NotificationCenter.default.publisher(for: .startWorkTimer)) { _ in
            if store.activeSession == nil { choosing = true }
        }
    }

    @ViewBuilder private func idle(at date: Date) -> some View {
        let scheduled = store.candidates(at: store.scheduleTime(at: date), accountingAt: date)
        let upNext = text.isEmpty && scheduled.count == 1 ? scheduled[0].commitment.title : text
        let shownID = categoryID ?? store.timerCategoryID(for: upNext, accountingAt: date)
        entryButton {
            if !text.isEmpty {
                Text(text).foregroundStyle(.primary)
            } else if scheduled.count == 1 {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(upNext).foregroundStyle(.secondary)
                    Text("scheduled now").font(.system(size: 11)).foregroundStyle(.tertiary)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("What are you working on?").foregroundStyle(.tertiary)
                    if scheduled.count > 1 {
                        Text("\(scheduled.count) blocks scheduled now").font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        Button { choosing = true } label: {
            CategoryTag(store: store, categoryID: shownID, subgoalID: subgoalID).opacity(categoryID == nil ? 0.7 : 1)
        }
        .buttonStyle(.plain)
        .help(categoryID == nil ? "Default category · click to choose another" : "Choose a category")
        Text(TimeText.clock(0)).font(.system(size: 22, weight: .light, design: .rounded)).monospacedDigit().foregroundStyle(.tertiary)
        Button(action: start) {
            Image(systemName: "play.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 40, height: 40).background(Color.accentColor, in: Circle())
        }
        .buttonStyle(.plain)
        .help(text.isEmpty && scheduled.count == 1 ? "Start “\(upNext)”" : "Start timer")
    }

    @ViewBuilder private func running(_ session: WorkSession, at date: Date) -> some View {
        let commitment = store.commitment(session.commitmentID)
        let color = sessionColor(session)
        let scale = session.timeScale ?? 1
        let timeRemaining = store.timerRemaining(for: session, at: date)
        let progress = timeRemaining > 0.5 ? "\(TimeText.countdown(timeRemaining)) remaining" : "Budget complete · still tracking"
        entryButton {
            HStack(spacing: 12) {
                Circle().fill(color).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 2) {
                    Text(commitment?.title ?? "Work session").font(.system(size: 15, weight: .semibold))
                    Text(session.isPaused ? "Paused · \(progress)" : scale > 1 ? "Developer speed · \(Int(scale))× · \(progress)" : "Focusing · \(progress)")
                        .font(.system(size: 11)).foregroundStyle(scale > 1 ? Color.orange : .secondary)
                }
            }
        }
        .help("Switch to something else")
        CategoryTag(store: store, categoryID: commitment?.categoryID, subgoalID: session.subgoalID, color: color)
        Text(TimeText.clock(store.sessionDuration(session, at: date))).font(.system(size: 22, weight: .light, design: .rounded)).monospacedDigit()
        Button { store.pauseResume() } label: {
            Image(systemName: session.isPaused ? "play.fill" : "pause.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                .frame(width: 32, height: 32).overlay(Circle().strokeBorder(Color.secondary.opacity(0.35)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(session.isPaused && !store.isSessionWithinScheduledBlock(session, at: store.scheduleTime(at: date)))
        .help(session.isPaused ? "Resume (⇧⌘P)" : "Pause (⇧⌘P)")
        Button { store.stop() } label: {
            Image(systemName: "stop.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 40, height: 40).background(Color(hex: "E0674F"), in: Circle())
        }
        .buttonStyle(.plain)
        .help("Stop timer")
    }

    private func entryButton<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Button { choosing = true } label: {
            content().font(.system(size: 16)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $choosing, arrowEdge: .bottom) {
            TimerChooser(store: store, text: $text, categoryID: $categoryID, subgoalID: $subgoalID, start: start, close: reset)
        }
    }

    private func sessionColor(_ session: WorkSession) -> Color {
        store.event(session.eventID).map { store.color($0) }
            ?? store.commitment(session.commitmentID).map { Color(hex: store.commitmentColor($0)) }
            ?? Color(hex: "8F9BA8")
    }

    private func start() {
        let started: Bool
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            switch store.startBlankTimer(categoryID: categoryID, subgoalID: subgoalID) {
            case .started: started = true
            case .chooseBlock: choosing = true; return
            case .failed: started = false
            }
        } else {
            started = store.startTimer(title: text, categoryID: categoryID, subgoalID: subgoalID)
        }
        if started { reset() }
    }

    private func reset() { text = ""; categoryID = nil; subgoalID = nil; choosing = false }
}

/// A category's colored name, with its subgoal when there is one.
private struct CategoryTag: View {
    let store: PlannerStore
    let categoryID: UUID?
    var subgoalID: UUID?
    var color: Color?

    var body: some View {
        let category = store.category(categoryID)
        let tint = color ?? Color(hex: category?.colorHex ?? "8F9BA8")
        HStack(spacing: 6) {
            Circle().fill(tint).frame(width: 7, height: 7)
            Text(category?.name ?? "No category")
            if let subgoal = store.goal(subgoalID) { Text("· \(store.goalName(subgoal))").opacity(0.75) }
        }
        .font(.system(size: 12, weight: .medium)).lineLimit(1).foregroundStyle(tint)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(tint.opacity(0.1), in: Capsule())
        .fixedSize()
    }
}

/// The timer bar's dropdown: type a description, or pick what's scheduled, owed, tracked before,
/// or a category to file it under.
private struct TimerChooser: View {
    let store: PlannerStore
    @Binding var text: String
    @Binding var categoryID: UUID?
    @Binding var subgoalID: UUID?
    let start: () -> Void
    let close: () -> Void
    @FocusState private var focused: Bool
    @State private var highlighted: String?

    private enum Choice { case typed, block(TimerCandidate), debt(WorkCommitment), recent(TimerEntry), category(Category), subgoal(Goal) }
    private struct Row: Identifiable { let id: String; let choice: Choice }
    private struct RowGroup: Identifiable { let id: String; let rows: [Row] }

    private var switching: Bool { store.activeSession != nil }
    private var query: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let sections = groups(at: timeline.date)
            let rowCount = sections.reduce(0) { $0 + $1.rows.count }
            let headerCount = sections.filter { !$0.id.isEmpty }.count
            VStack(spacing: 0) {
                TextField(switching ? "Switch to…" : "What are you working on?", text: $text)
                    .textFieldStyle(.plain).font(.system(size: 15))
                    .focused($focused)
                    .onSubmit { submit(sections) }
                    .onKeyPress(.downArrow) { move(1, in: sections); return .handled }
                    .onKeyPress(.upArrow) { move(-1, in: sections); return .handled }
                    .padding(.horizontal, 16).padding(.vertical, 14)
                Divider()
                if sections.isEmpty {
                    Text("No categories yet. Add one in Edit Categories.").font(.callout).foregroundStyle(.secondary).padding(20)
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 1) {
                                ForEach(sections) { group in
                                    if !group.id.isEmpty {
                                        Text(group.id.uppercased())
                                            .font(.system(size: 10, weight: .semibold)).tracking(1.1).foregroundStyle(.secondary)
                                            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 4)
                                    }
                                    ForEach(group.rows) { row in rowView(row, at: timeline.date).id(row.id) }
                                }
                            }
                            .padding(8)
                        }
                        .onChange(of: highlighted) { _, id in if let id { proxy.scrollTo(id) } }
                    }
                    .frame(height: min(420, CGFloat(rowCount) * 31 + CGFloat(headerCount) * 30 + 16))
                }
            }
        }
        .frame(width: 460)
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onChange(of: text) { _, _ in highlighted = nil }
    }

    private func groups(at date: Date) -> [RowGroup] {
        let scheduleNow = store.scheduleTime(at: date)
        let active = store.activeSession
        func matches(_ title: String, _ categoryID: UUID?) -> Bool {
            query.isEmpty || title.localizedCaseInsensitiveContains(query)
                || store.category(categoryID)?.name.localizedCaseInsensitiveContains(query) == true
        }
        func key(_ title: String, _ categoryID: UUID?) -> String { "\(title.lowercased())|\(categoryID?.uuidString ?? "")" }
        let blocks = store.candidates(at: scheduleNow, accountingAt: date)
            .filter { $0.event?.id != active?.eventID && matches($0.commitment.title, $0.event?.categoryID) }
        let debts = store.debts(at: scheduleNow)
            .filter { $0.id != active?.commitmentID && matches($0.title, $0.categoryID) }
        // Previously tracked entries that are already offered above aren't repeated.
        var offered = Set(blocks.map { key($0.commitment.title, $0.event?.categoryID) } + debts.map { key($0.title, $0.categoryID) })
        if let current = store.commitment(active?.commitmentID) { offered.insert(key(current.title, current.categoryID)) }
        let recent = store.recentTimerEntries(limit: 16)
            .filter { matches($0.title, $0.categoryID) && !offered.contains(key($0.title, $0.categoryID)) }
            .prefix(6)
        let named = store.categories.filter { $0.name.localizedCaseInsensitiveContains(query) }
        var categoryRows: [Row] = []
        for category in query.isEmpty || named.isEmpty ? store.categories : named {
            categoryRows.append(Row(id: "c-\(category.id)", choice: .category(category)))
            for goal in store.availableSubgoals(categoryID: category.id) {
                categoryRows.append(Row(id: "g-\(goal.id)", choice: .subgoal(goal)))
            }
        }
        var result: [RowGroup] = []
        if !query.isEmpty || categoryID != nil { result.append(RowGroup(id: "", rows: [Row(id: "typed", choice: .typed)])) }
        if !blocks.isEmpty { result.append(RowGroup(id: "Scheduled now", rows: blocks.map { Row(id: "b-\($0.id)", choice: .block($0)) })) }
        if !debts.isEmpty { result.append(RowGroup(id: "Time debt", rows: debts.map { Row(id: "d-\($0.id)", choice: .debt($0)) })) }
        if !recent.isEmpty { result.append(RowGroup(id: "Previously tracked", rows: recent.map { Row(id: "r-\($0.id)", choice: .recent($0)) })) }
        if !categoryRows.isEmpty { result.append(RowGroup(id: "Categories", rows: categoryRows)) }
        return result
    }

    private func rowView(_ row: Row, at date: Date) -> some View {
        Button { activate(row.choice) } label: {
            label(for: row.choice, at: date)
                .font(.system(size: 13)).lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(highlighted == row.id ? Color.accentColor.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { if $0 { highlighted = row.id } }
    }

    @ViewBuilder private func label(for choice: Choice, at date: Date) -> some View {
        switch choice {
        case .typed:
            let id = categoryID ?? store.timerCategoryID(for: query, accountingAt: date)
            HStack(spacing: 10) {
                Image(systemName: switching ? "arrow.right" : "play.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.accentColor).frame(width: 12)
                Text("\(switching ? "Switch to" : "Start") “\(query.isEmpty ? store.category(id)?.name ?? "" : query)”").fontWeight(.semibold)
                CategoryTag(store: store, categoryID: id, subgoalID: subgoalID)
                Spacer(minLength: 8)
                Text("↩").foregroundStyle(.tertiary)
            }
        case .block(let candidate):
            let detail = candidate.event.map { "\(TimeText.range($0.start, $0.end)) · \(TimeText.duration(store.remainingSeconds(for: $0, at: date))) left" } ?? ""
            entry(candidate.commitment.title, categoryID: candidate.event?.categoryID, color: candidate.event.map { store.color($0) }, detail: detail)
        case .debt(let commitment):
            entry(commitment.title, categoryID: commitment.categoryID, color: Color(hex: store.commitmentColor(commitment)),
                  detail: "\(TimeText.duration(store.availableDebt(commitment, at: date))) owed")
        case .recent(let item):
            entry(item.title, categoryID: item.categoryID, subgoalID: item.subgoalID, color: nil,
                  detail: item.lastTracked.formatted(.relative(presentation: .named)))
        case .category(let category):
            HStack(spacing: 10) {
                Circle().fill(Color(hex: category.colorHex)).frame(width: 8, height: 8)
                Text(category.name).fontWeight(.medium).foregroundStyle(Color(hex: category.colorHex))
                Spacer(minLength: 8)
                if let goal = store.activeGoal(projectID: store.activeProjectID, categoryID: category.id) { goalLeft(goal) }
                if categoryID == category.id && subgoalID == nil { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        case .subgoal(let goal):
            HStack(spacing: 8) {
                Image(systemName: "arrow.turn.down.right").font(.system(size: 10)).foregroundStyle(.tertiary).padding(.leading, 14)
                Text(store.goalName(goal))
                Spacer(minLength: 8)
                goalLeft(goal)
                if subgoalID == goal.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
    }

    private func entry(_ title: String, categoryID: UUID?, subgoalID: UUID? = nil, color: Color?, detail: String) -> some View {
        let category = store.category(categoryID)
        let tint = color ?? Color(hex: category?.colorHex ?? "8F9BA8")
        return HStack(spacing: 8) {
            Text(title).foregroundStyle(.primary).layoutPriority(1)
            Circle().fill(tint).frame(width: 6, height: 6)
            Text([category?.name, store.goal(subgoalID).map { store.goalName($0) }].compactMap { $0 }.joined(separator: " · "))
                .font(.system(size: 12)).foregroundStyle(tint)
            Spacer(minLength: 8)
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func goalLeft(_ goal: Goal) -> some View {
        Text("\(TimeText.duration(max(0, goal.targetSeconds - store.goalProgress(goal)))) to goal")
            .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
    }

    private func activate(_ choice: Choice) {
        switch choice {
        case .typed: start()
        case .block(let candidate): if store.switchTo(candidate) { close() }
        case .debt(let commitment): if store.startDebt(commitment) { close() }
        case .recent(let item): if store.startTimer(title: item.title, categoryID: item.categoryID, subgoalID: item.subgoalID) { close() }
        case .category(let category): categoryID = category.id; subgoalID = nil; focused = true
        case .subgoal(let goal): categoryID = goal.categoryID; subgoalID = goal.id; focused = true
        }
    }

    private func submit(_ groups: [RowGroup]) {
        let rows = groups.flatMap(\.rows)
        if let row = rows.first(where: { $0.id == highlighted }) { activate(row.choice) }
        else if rows.first?.id == "typed" { activate(.typed) }
        else if !switching { start() }
    }

    private func move(_ step: Int, in groups: [RowGroup]) {
        let ids = groups.flatMap(\.rows).map(\.id)
        guard !ids.isEmpty else { return }
        let next = highlighted.flatMap { ids.firstIndex(of: $0) }.map { $0 + step } ?? (step > 0 ? 0 : ids.count - 1)
        highlighted = ids[min(max(next, 0), ids.count - 1)]
    }
}

struct DeveloperControlsView: View {
    let store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @AppStorage("developerMode") private var developerMode = false
    @AppStorage("developerTimerSpeed") private var timerSpeed = 60.0
    @AppStorage("developerClockOffset") private var clockOffset = 0.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "hammer").foregroundStyle(.orange)
                Text("Developer controls").font(.headline)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(22)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Toggle("Developer Mode", isOn: $developerMode)

                    GroupBox("Preview clock") {
                        VStack(alignment: .leading, spacing: 12) {
                            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                                Text(store.scheduleTime(at: timeline.date).formatted(date: .abbreviated, time: .standard))
                                    .font(.system(size: 20, weight: .medium, design: .rounded)).monospacedDigit()
                            }
                            Text("Moves the red calendar line and tests which scheduled blocks are currently available. It only runs fast while a timer is started — otherwise it's real time plus this jump.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 8) {
                                Button("−1d") { clockOffset -= 86400 }
                                Button("−1h") { clockOffset -= 3600 }
                                Button("−15m") { clockOffset -= 900 }
                                Button("Now") { clockOffset = 0 }
                                Button("+15m") { clockOffset += 900 }
                                Button("+1h") { clockOffset += 3600 }
                                Button("+1d") { clockOffset += 86400 }
                            }
                            .controlSize(.small)
                            .disabled(!developerMode || store.activeSession != nil)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(4)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Timer speed").font(.system(size: 12, weight: .semibold))
                            Spacer()
                            Picker("Timer speed", selection: $timerSpeed) {
                                Text("1× · real time").tag(1.0)
                                Text("60× · 1 minute / second").tag(60.0)
                                Text("300× · 5 minutes / second").tag(300.0)
                                Text("900× · 15 minutes / second").tag(900.0)
                            }
                            .labelsHidden()
                            .pickerStyle(.menu)
                            .frame(width: 220, alignment: .trailing)
                        }
                        Text("Applies to new sessions only. A running session keeps its starting speed, and the preview clock races forward with it.")
                            .font(.caption).foregroundStyle(.secondary)
                    }

                    GroupBox("Quick test") {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Create a 2-hour Work block around the current time, then start it from the normal timer picker to watch it drain into gray.")
                                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            Button { _ = store.createDeveloperDemo(now: store.scheduleTime()); dismiss() } label: {
                                Label("Create 2-hour drain test", systemImage: "calendar.badge.plus")
                            }.buttonStyle(.borderedProminent).disabled(!developerMode)
                            if store.commitments.contains(where: { commitment in
                                commitment.title == "Drain test" && store.sessions.contains {
                                    $0.commitmentID == commitment.id && ($0.timeScale ?? 1) > 1
                                }
                            }) {
                                Button("Remove completed drain tests", role: .destructive) { store.removeDeveloperDemos() }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                    }

                    if store.activeSession != nil {
                        GroupBox("Running session") {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Button("+5 minutes") { store.creditActive(minutes: 5) }
                                    Button("+15 minutes") { store.creditActive(minutes: 15) }
                                    Button("Complete") { store.finishActiveCommitment() }
                                }
                                Button("Stop and send remainder to Time Debt") { store.releaseActiveToDebt() }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                        }
                    }

                    Label("Developer speed affects only sessions started while Developer Mode is on.", systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(24)
            }
        }
        .frame(width: 520, height: 490)
    }
}

struct WorkHistoryView: View {
    let store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("Work History").font(.title2).fontWeight(.semibold); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }.padding(22)
            Divider()
            if store.currentCommitments.isEmpty { ContentUnavailableView("A fresh start", systemImage: "clock", description: Text("Your commitments and work sessions will appear here.")).frame(height: 330) }
            else {
                List {
                    ForEach(store.currentCommitments.sorted { $0.createdAt > $1.createdAt }, id: \.id) { c in
                        DisclosureGroup {
                            CommitmentSummary(store: store, commitment: c)
                            ForEach(store.sessions.filter { $0.commitmentID == c.id }, id: \.id) { session in
                                HStack {
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(session.startedAt.formatted(date: .abbreviated, time: .shortened))
                                        if session.isManual == true {
                                            Text("Manually corrected").foregroundStyle(.secondary)
                                        } else {
                                            Text(session.endedAt == nil ? (session.isPaused ? "Paused" : "Running") : "Ended \(session.endedAt!.formatted(date: .omitted, time: .shortened))").foregroundStyle(.secondary)
                                        }
                                    }
                                    Spacer(); Text(TimeText.duration(session.duration(at: .now))).monospacedDigit()
                                }.font(.caption).padding(.vertical, 4)
                            }
                        } label: {
                            HStack {
                                Circle().fill(Color(hex: store.commitmentColor(c))).frame(width: 8, height: 8)
                                Text(c.title); Spacer()
                                Text("\(TimeText.duration(store.balance(c).completed)) / \(TimeText.duration(c.plannedSeconds))").font(.caption).foregroundStyle(.secondary)
                            }.padding(.vertical, 5)
                        }
                    }
                }.frame(height: 420)
            }
        }.frame(width: 600)
    }
}
