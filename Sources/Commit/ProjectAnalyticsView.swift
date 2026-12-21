import AppKit
import SwiftUI
import Charts

struct ProjectAnalyticsView: View {
    let store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var scope: Scope = .week
    @State private var contentHeight: CGFloat = 0
    @State private var tab: Tab = .activity
    @State private var selectedGoalID: UUID?
    @State private var editingGoal: Goal?
    @State private var creatingGoal = false
    @State private var selectedActivityDate: Date?
    private enum Tab: String, CaseIterable, Identifiable {
        case activity = "Activity", goals = "Goals"
        var id: String { rawValue }
    }
    private let accent = Color(hex: "44846B")
    private enum Scope: String, CaseIterable, Identifiable {
        case week = "Selected Week", allTime = "All Time"
        var id: String { rawValue }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Circle().fill(Color(hex: store.currentProject?.colorHex ?? "8F9BA8")).frame(width: 9, height: 9)
                Text(store.currentProject?.name ?? "Project").font(.system(size: 14, weight: .semibold))
                Text("/ Progress").font(.system(size: 14)).foregroundStyle(.secondary)
                Spacer()
                Picker("View", selection: $tab) {
                    ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 170)
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(22)
            Divider()
            TimelineView(.periodic(from: .now, by: store.activeSession == nil ? 60 : 1)) { timeline in
                let snapshot = snapshot(at: timeline.date)
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        if tab == .goals { goalsTab(at: timeline.date) } else {
                        HStack {
                            Picker("Time range", selection: $scope) {
                                ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
                            }.pickerStyle(.segmented).labelsHidden().frame(width: 210)
                            Spacer()
                            if scope == .week {
                                Text(store.week.formatted(.dateTime.month(.abbreviated).day()) + " – " + CalendarMath.day(6, from: store.week).formatted(.dateTime.month(.abbreviated).day()))
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                        focusDashboard(at: timeline.date)
                        if snapshot.progress.planned > 0 {
                            progressBoard(snapshot.progress)
                            categoryBreakdown(snapshot.categories)
                        } else {
                            VStack(alignment: .leading, spacing: 16) {
                                Text("A clean slate.").font(.system(size: 30, weight: .semibold, design: .rounded))
                                Text(scope == .week ? "Add a tracked block this week to start filling your board." : "Add a tracked block to start filling your board.")
                                    .font(.system(size: 13)).foregroundStyle(.secondary)
                                squareBoard(fraction: 0).frame(width: 160, height: 160)
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
                                .background(accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
                        }
                        debtSummary(snapshot.debt)
                        }
                    }.padding(24)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
                }
            }
        }.frame(width: 720, height: sheetHeight)
        .sheet(isPresented: $creatingGoal) { GoalEditor(store: store, goal: nil) }
        .sheet(item: $editingGoal) { GoalEditor(store: store, goal: $0) }
    }

    // Grow to fit everything; only scroll once the content is taller than the screen allows.
    private var sheetHeight: CGFloat {
        let header: CGFloat = 67
        let available = (NSScreen.main?.visibleFrame.height ?? 900) - 80
        return min(max(420, contentHeight + header), available)
    }

    private func focusDashboard(at now: Date) -> some View {
        let allBlocks = store.completedFocusBlocks(at: now)
        let blocks = allBlocks.filter { scope == .allTime || ($0.start >= store.week && $0.start < CalendarMath.day(7, from: store.week)) }
        let analytics = FocusAnalytics(intervals: blocks.flatMap(\.intervals))
        let period = DateInterval(start: .distantPast, end: now)
        let runs = analytics.settledRuns(in: period, at: now)
        let average = runs.isEmpty ? nil : runs.reduce(0) { $0 + $1.seconds } / Double(runs.count)
        let longest = runs.map(\.seconds).max()
        let worked = blocks.reduce(0) { $0 + $1.recordedSeconds }
        let chartStart = scope == .week ? store.week : CalendarMath.day(-27, from: CalendarMath.calendar.startOfDay(for: now))
        let days = (0..<(scope == .week ? 7 : 28)).map { offset -> FocusDay in
            let day = CalendarMath.day(offset, from: chartStart)
            return FocusDay(date: day, seconds: allBlocks.filter { CalendarMath.calendar.isDate($0.start, inSameDayAs: day) }.reduce(0) { $0 + $1.recordedSeconds })
        }
        let previousStart = CalendarMath.day(-7, from: store.week)
        let elapsed = max(0, min(now, CalendarMath.day(7, from: store.week)).timeIntervalSince(store.week))
        let previousEnd = previousStart.addingTimeInterval(elapsed)
        let previous = allBlocks.filter { $0.start >= previousStart && $0.start < previousEnd }.reduce(0) { $0 + $1.recordedSeconds }
        return VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Your focus, in motion").font(.system(size: 25, weight: .semibold, design: .rounded))
                    Text("Based on completed blocks in this project.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "waveform.path").font(.system(size: 26, weight: .light)).foregroundStyle(accent)
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(TimeText.duration(worked)).font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit().tracking(-1.5)
                Text("in completed blocks").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                if scope == .week && previous > 0 {
                    let change = (worked - previous) / previous
                    Text(change.formatted(.percent.precision(.fractionLength(0))) + " vs prior week")
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(change >= 0 ? accent : .secondary)
                        .help("Compared with the same elapsed portion of the prior week")
                }
            }
            HStack(alignment: .top, spacing: 0) {
                focusMetric("Average focus", value: average.map { TimeText.duration($0) } ?? "—", note: "\(runs.count) measured sessions")
                Divider().frame(height: 58).padding(.horizontal, 20)
                focusMetric("Longest focus", value: longest.map { TimeText.duration($0) } ?? "—", note: "Best in this period")
                Divider().frame(height: 58).padding(.horizontal, 20)
                focusMetric("Active days", value: "\(Set(blocks.map { CalendarMath.calendar.startOfDay(for: $0.start) }).count)", note: "With completed blocks")
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Daily rhythm").font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text(scope == .week ? "Selected week" : "Last 28 days").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                Chart {
                    ForEach(days) { day in
                        BarMark(x: .value("Day", day.date, unit: .day), y: .value("Minutes", day.seconds / 60))
                            .foregroundStyle(accent.gradient).cornerRadius(3)
                            .accessibilityLabel(day.date.formatted(.dateTime.month().day()))
                            .accessibilityValue(TimeText.duration(day.seconds))
                    }
                    if let selectedActivityDate, let day = days.first(where: { CalendarMath.calendar.isDate($0.date, inSameDayAs: selectedActivityDate) }) {
                        RuleMark(x: .value("Selected day", day.date, unit: .day))
                            .foregroundStyle(accent.opacity(0.4))
                            .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                                Text("\(day.date.formatted(.dateTime.month(.abbreviated).day())) · \(TimeText.duration(day.seconds))")
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(6).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 5))
                            }
                    }
                }
                .chartXSelection(value: $selectedActivityDate)
                .chartYScale(domain: 0...max(30, (days.map(\.seconds).max() ?? 0) / 60 * 1.15))
                .chartYAxis { AxisMarks(position: .leading) { value in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.06))
                    AxisValueLabel { if let minutes = value.as(Double.self) { Text("\(Int(minutes))m").font(.system(size: 9)) } }
                } }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: scope == .week ? 1 : 7)) { _ in
                    AxisValueLabel(format: scope == .week ? .dateTime.weekday(.abbreviated) : .dateTime.month(.abbreviated).day())
                } }
                .frame(height: 135)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Blocks included").font(.system(size: 12, weight: .semibold))
                    Spacer()
                    Text("\(blocks.count) completed").font(.system(size: 10)).foregroundStyle(.secondary)
                }
                if blocks.isEmpty {
                    Text("Complete a tracked block to start these stats.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ForEach(blocks.reversed()) { block in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(block.title).fontWeight(.medium)
                            Text("\(block.category) · \(block.start.formatted(.dateTime.month(.abbreviated).day().hour().minute()))")
                                .foregroundStyle(.secondary)
                            if block.intervals.isEmpty {
                                Text("Recorded total only · no measured focus intervals").foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Text(TimeText.duration(block.recordedSeconds)).monospacedDigit()
                    }.font(.system(size: 11))
                }
                if !runs.isEmpty {
                    Text("Average: \(TimeText.clock(runs.reduce(0) { $0 + $1.seconds })) active time ÷ \(runs.count) measured sessions")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                } else if !blocks.isEmpty {
                    Text("No measured focus average yet. Completed totals alone don’t tell us when you took breaks.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            DisclosureGroup("How focus is counted") {
                Text("Only completed calendar blocks in this project and selected period contribute. Unfinished, skipped, missed, running, and deleted blocks are excluded. Totals and daily bars use recorded work, including corrections. Average and longest focus use measured timer intervals from those blocks: breaks up to 3 minutes stay together, break time is excluded, and sessions settle after a longer break. Manual corrections, accelerated timers, and older records with unknown pauses cannot supply measured focus intervals. Scheduled progress below also includes work on unfinished blocks.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
            }.font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(24)
        .background(accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
    }

    private struct FocusDay: Identifiable {
        let date: Date
        let seconds: Double
        var id: Date { date }
    }

    private func focusMetric(_ title: String, value: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 25, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(note).font(.system(size: 10)).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func progressBoard(_ progress: AnalyticsProgress) -> some View {
        HStack(alignment: .center, spacing: 32) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Scheduled time completed").font(.system(size: 12, weight: .medium)).foregroundStyle(accent)
                Text(TimeText.duration(progress.completed))
                    .font(.system(size: 42, weight: .semibold, design: .rounded)).tracking(-1.5).monospacedDigit()
                    .minimumScaleFactor(0.65).lineLimit(1)
                Text("completed of \(TimeText.duration(progress.planned)) scheduled")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 18)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(progress.percentLabel).font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("of scheduled time").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Text("\(TimeText.duration(progress.remaining)) left")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 10) {
                squareBoard(fraction: progress.fraction).frame(width: 174, height: 174)
                Text("100 squares. One complete plan.")
                    .font(.system(size: 9)).foregroundStyle(.secondary)
            }
        }.padding(24)
            .background(accent.opacity(0.055), in: RoundedRectangle(cornerRadius: 16))
    }

    private func squareBoard(fraction: Double, color: Color? = nil) -> some View {
        let fillColor = color ?? accent
        return Canvas { context, size in
            let gap: CGFloat = 4
            let side = (size.width - gap * 9) / 10
            for index in 0..<100 {
                let rect = CGRect(x: CGFloat(index % 10) * (side + gap), y: CGFloat(index / 10) * (side + gap), width: side, height: side)
                let shape = Path(roundedRect: rect, cornerRadius: 2.5)
                context.fill(shape, with: .color(fillColor.opacity(0.12)))
                let fill = min(1, max(0, fraction * 100 - Double(index)))
                if fill > 0 {
                    var filledContext = context
                    filledContext.clip(to: Path(CGRect(x: rect.minX, y: rect.minY, width: side * fill, height: side)))
                    filledContext.fill(shape, with: .color(fillColor))
                }
            }
        }
        .help(color == nil ? "Each square represents 1% of your scheduled time. Squares fill as you record work with the timer." : "Each square represents 1% of the goal. Squares fill as you record work with the timer.")
        .accessibilityLabel(color == nil ? "Completed share of scheduled time" : "Completed share of goal")
        .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0...2))))
    }

    // MARK: Goals tab

    @ViewBuilder private func goalsTab(at now: Date) -> some View {
        let active = store.activeGoals, history = store.completedGoals
        let selected = store.goal(selectedGoalID).flatMap { g in store.currentGoals.contains { $0.id == g.id } ? g : nil } ?? active.first ?? history.first
        if let goal = selected {
            HStack {
                if active.count > 1 {
                    Menu {
                        Picker("Goal", selection: Binding(get: { goal.id }, set: { selectedGoalID = $0 })) {
                            ForEach(active, id: \.id) { Text(store.goalName($0)).tag($0.id) }
                            if goal.completedAt != nil { Text(store.goalName(goal)).tag(goal.id) }
                        }.labelsHidden()
                    } label: {
                        HStack(spacing: 9) {
                            Circle()
                                .fill(Color(hex: store.category(goal.categoryID)?.colorHex ?? "44846B"))
                                .frame(width: 7, height: 7)
                            Text(store.goalName(goal))
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            Spacer(minLength: 12)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: 8))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(minWidth: 160, maxWidth: 250)
                    .accessibilityLabel("Select goal")
                    .accessibilityValue(store.goalName(goal))
                    .help("Choose a goal")
                }
                Spacer()
                Button("New Goal") { creatingGoal = true }
                if goal.completedAt == nil { Button("Edit Goal") { editingGoal = goal } }
            }
            goalBoard(goal, plan: store.goalPlan(goal, at: now))
            VStack(alignment: .leading, spacing: 12) {
                Text("Subgoals").font(.system(size: 13, weight: .semibold))
                SubgoalsView(store: store, parent: goal)
            }
            if goal.completedAt == nil { goalDetails(goal, plan: store.goalPlan(goal, at: now), at: now) }
            if !history.isEmpty { goalHistory(history, selected: goal.id) }
        } else {
            VStack(alignment: .leading, spacing: 16) {
                Text("No goals yet.").font(.system(size: 30, weight: .semibold, design: .rounded))
                Text("Give a category a target and a deadline. Timer work on that category's blocks moves it forward.")
                    .font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Create a Goal") { creatingGoal = true }.buttonStyle(.borderedProminent)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(24)
                .background(accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 16))
        }
    }

    private func goalBoard(_ goal: Goal, plan: GoalPlan) -> some View {
        let category = store.category(goal.categoryID)
        let color = Color(hex: category?.colorHex ?? "44846B")
        let categoryName = category?.name ?? "Category"
        // Named goals show "Film 100 videos · Content"; unnamed ones keep "Content Goal".
        let title = goal.name == nil ? "\(categoryName) Goal" : "\(store.goalName(goal)) · \(categoryName)"
        return HStack(alignment: .center, spacing: 32) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(goal.completedAt == nil ? title : "\(title) · Completed")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(color)
                    statusBadge(plan.status)
                }
                Text(TimeText.duration(plan.completed))
                    .font(.system(size: 42, weight: .semibold, design: .rounded)).tracking(-1.5).monospacedDigit()
                    .minimumScaleFactor(0.65).lineLimit(1)
                Text("completed of \(TimeText.duration(plan.target))").font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer(minLength: 18)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(AnalyticsProgress(planned: plan.target, completed: plan.completed).percentLabel)
                        .font(.system(size: 23, weight: .semibold, design: .rounded)).monospacedDigit()
                    Text("complete").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                if let completedAt = goal.completedAt {
                    Text("Completed \(completedAt.formatted(.dateTime.month(.wide).day()))").font(.system(size: 11)).foregroundStyle(.secondary)
                } else {
                    Text("\(TimeText.duration(plan.remaining)) remaining").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            squareBoard(fraction: plan.fraction, color: color).frame(width: 174, height: 174)
        }.padding(24)
            .background(color.opacity(0.07), in: RoundedRectangle(cornerRadius: 16))
    }

    private func goalDetails(_ goal: Goal, plan: GoalPlan, at now: Date) -> some View {
        let scheduled = store.goalScheduled(goal, at: now)
        let debt = store.goalDebt(goal, at: now)
        let day = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return VStack(alignment: .leading, spacing: 16) {
            Text("Pace").font(.system(size: 13, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 12) {
                GridRow {
                    detailTile("Recommended", "\(TimeText.duration(plan.recommendedDaily))/day", note: "\(plan.workdaysLeft) workdays left")
                    detailTile("Planned", goal.plannedDailySeconds.map { "\(TimeText.duration($0))/day" } ?? "Not set", note: goal.plannedDailySeconds == nil ? "Uses recommended" : nil)
                    detailTile("Projected finish", plan.projectedFinish?.formatted(day) ?? "—", note: nil)
                    detailTile("Deadline", goal.deadline.formatted(day), note: nil)
                }
                GridRow {
                    detailTile("Scheduled", TimeText.duration(scheduled), note: "On your calendar")
                    detailTile("Needs scheduling", TimeText.duration(max(0, plan.remaining - scheduled)), note: nil)
                    detailTile("Time Debt", TimeText.duration(debt), note: "Unscheduled, this goal")
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                }
            }
        }
    }

    private func detailTile(_ label: String, _ value: String, note: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value).font(.system(size: 15, weight: .semibold, design: .rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            if let note { Text(note).font(.system(size: 9)).foregroundStyle(.tertiary) }
        }.padding(12).frame(maxWidth: .infinity, minHeight: 64, alignment: .topLeading)
            .background(Color.black.opacity(0.03), in: RoundedRectangle(cornerRadius: 10))
    }

    private func statusBadge(_ status: GoalPlan.Status) -> some View {
        let (text, color): (String, Color) = switch status {
        case .completed: ("Completed", accent)
        case .onPace: ("On pace", accent)
        case .behind: ("Behind", Color(hex: "AD8054"))
        case .overdue: ("Overdue", .red)
        }
        return Text(text).font(.system(size: 10, weight: .medium)).foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 2).background(color.opacity(0.12), in: Capsule())
    }

    private func goalHistory(_ history: [Goal], selected: UUID) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Goal history").font(.system(size: 13, weight: .semibold))
            ForEach(history, id: \.id) { goal in
                Button { selectedGoalID = goal.id } label: {
                    HStack(spacing: 7) {
                        Circle().fill(Color(hex: store.category(goal.categoryID)?.colorHex ?? "8F9BA8")).frame(width: 6, height: 6)
                        Text(store.goalName(goal)).fontWeight(goal.id == selected ? .semibold : .regular)
                        Text(TimeText.duration(goal.targetSeconds)).foregroundStyle(.secondary)
                        Spacer()
                        Text("Completed \(goal.completedAt?.formatted(.dateTime.month(.abbreviated).day()) ?? "")").foregroundStyle(.secondary)
                    }.font(.system(size: 11)).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }.padding(.top, 16).overlay(alignment: .top) { Divider() }
    }

    private func categoryBreakdown(_ categories: [CategoryProgress]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Where your time went").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("Completed / planned").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            ForEach(categories) { category in
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Circle().fill(category.color).frame(width: 6, height: 6)
                        Text(category.name).font(.system(size: 12))
                        Spacer()
                        Text(TimeText.duration(category.completed)).fontWeight(.medium)
                        Text("/ \(TimeText.duration(category.planned))").foregroundStyle(.secondary)
                    }.font(.system(size: 11)).monospacedDigit()
                    GeometryReader { geo in
                        Capsule().fill(category.color.opacity(0.12))
                            .overlay(alignment: .leading) {
                                Capsule().fill(category.color.opacity(0.8))
                                    .frame(width: geo.size.width * category.fraction)
                            }
                    }.frame(height: 5)
                }
            }
        }.padding(.top, 2)
    }

    private func debtSummary(_ debt: Double) -> some View {
        HStack(spacing: 10) {
            Image(systemName: debt > 0.5 ? "arrow.uturn.forward" : "checkmark.circle")
                .foregroundStyle(debt > 0.5 ? Color(hex: "AD8054") : accent)
            Text("Time Debt").font(.system(size: 12, weight: .medium))
            Text("Across this project").font(.system(size: 10)).foregroundStyle(.secondary)
            Spacer()
            Text(TimeText.duration(debt)).font(.system(size: 14, weight: .semibold, design: .rounded)).monospacedDigit()
        }.padding(.top, 16).overlay(alignment: .top) { Divider() }
        .help("Unfinished work available to reschedule across this project, including other weeks.")
    }

    private struct CategoryProgress: Identifiable {
        let id: UUID?
        let name: String
        let color: Color
        var planned: Double = 0
        var completed: Double = 0
        var fraction: Double { planned > 0 ? min(1, completed / planned) : 0 }
    }

    private func snapshot(at now: Date) -> (progress: AnalyticsProgress, categories: [CategoryProgress], debt: Double) {
        let events = store.analyticsEvents(in: scope == .week ? store.week : nil)
        var groups: [UUID?: CategoryProgress] = [:]
        var planned = 0.0
        var completed = 0.0
        for event in events {
            let seconds = store.completedSeconds(for: event, at: now)
            planned += event.duration
            completed += seconds
            let category = store.category(event.categoryID)
            let id = category?.id
            if groups[id] == nil {
                groups[id] = CategoryProgress(id: id, name: category?.name ?? "Uncategorized", color: Color(hex: category?.colorHex ?? "8F9BA8"))
            }
            groups[id]!.planned += event.duration
            groups[id]!.completed += seconds
        }
        let categories = groups.values.sorted {
            if abs($0.completed - $1.completed) > 0.5 { return $0.completed > $1.completed }
            return $0.name < $1.name
        }
        let debt = store.debts(at: store.scheduleTime(at: now)).reduce(0) { $0 + store.availableDebt($1, at: now) }
        return (AnalyticsProgress(planned: planned, completed: completed), categories, debt)
    }
}

struct AnalyticsProgress {
    let planned: Double
    let completed: Double
    var fraction: Double { planned > 0 ? min(1, max(0, completed / planned)) : 0 }
    var remaining: Double { max(0, planned - completed) }
    var percentLabel: String {
        if fraction > 0 && fraction < 0.01 { return "<1%" }
        return "\(Int((fraction * 100).rounded(.down)))%"
    }
}
