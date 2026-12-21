import SwiftUI

// Compact list of the current project's active goals, shown above Time Debt.
struct GoalsSidebarSection: View {
    let store: PlannerStore
    @State private var editing: Goal?
    @State private var creating = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("GOALS").font(.system(size: 9, weight: .semibold)).tracking(1.3).foregroundStyle(.tertiary)
                Spacer()
                Button { creating = true } label: { Image(systemName: "plus") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("New category goal")
            }
            if store.activeGoals.isEmpty {
                Text("Give a category a target and a deadline.").font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                TimelineView(.periodic(from: .now, by: store.activeSession == nil ? 30 : 1)) { timeline in
                    VStack(spacing: 12) {
                        ForEach(store.activeGoals, id: \.id) { goal in
                            Button { editing = goal } label: { row(goal, plan: store.goalPlan(goal, at: timeline.date)) }
                                .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 22).padding(.top, 20).padding(.bottom, 18)
        .sheet(isPresented: $creating) { GoalEditor(store: store, goal: nil) }
        .sheet(item: $editing) { GoalEditor(store: store, goal: $0) }
    }
    private func row(_ goal: Goal, plan: GoalPlan) -> some View {
        let category = store.category(goal.categoryID)
        let color = Color(hex: category?.colorHex ?? "8F9BA8")
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(store.goalName(goal)).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(TimeText.duration(plan.completed)) / \(TimeText.duration(plan.target))")
                    .font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(.secondary)
            }
            if goal.name != nil, let category {
                Text(category.name).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1).padding(.leading, 12)
            }
            GeometryReader { geo in
                Capsule().fill(color.opacity(0.14))
                    .overlay(alignment: .leading) { Capsule().fill(color.opacity(0.8)).frame(width: geo.size.width * plan.fraction) }
            }.frame(height: 3)
            Text(detail(goal, plan)).font(.system(size: 10)).foregroundStyle(plan.status == .overdue ? Color.red.opacity(0.8) : .secondary)
        }
        .contentShape(Rectangle())
    }
    private func detail(_ goal: Goal, _ plan: GoalPlan) -> String {
        let due = goal.deadline.formatted(.dateTime.month(.abbreviated).day())
        if plan.status == .overdue { return "Overdue · was due \(due)" }
        return "\(TimeText.duration(plan.recommendedDaily))/day needed · Due \(due)"
    }
}

struct GoalEditor: View {
    let store: PlannerStore
    let goal: Goal?
    var parent: Goal? = nil
    private var parentGoal: Goal? { parent ?? store.goal(goal?.parentGoalID) }
    @Environment(\.dismiss) private var dismiss
    @State private var categoryID: UUID?
    @State private var name = ""
    @State private var targetHours = 20.0
    @State private var deadline = CalendarMath.day(28, from: CalendarMath.calendar.startOfDay(for: .now))
    @State private var workdays: Set<Int> = [2, 3, 4, 5, 6]
    @State private var usesPlannedPace = false
    @State private var plannedMinutes = 120.0
    @State private var confirmDelete = false
    // Monday-first, matching the calendar grid.
    private let weekdayOrder = [2, 3, 4, 5, 6, 7, 1]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(parentGoal == nil ? (goal == nil ? "New Category Goal" : "Edit Category Goal") : (goal == nil ? "New Subgoal" : "Edit Subgoal")).font(.headline)
                Spacer()
            }.padding(20)
            Divider()
            Form {
                Section {
                    if let parentGoal {
                        LabeledContent("Category goal", value: store.goalName(parentGoal))
                        LabeledContent("Category", value: store.category(parentGoal.categoryID)?.name ?? "Category")
                    } else if goal == nil {
                        Picker("Category", selection: $categoryID) {
                            if availableCategories.isEmpty { Text("Every category has a goal").tag(UUID?.none) }
                            ForEach(availableCategories, id: \.id) { category in
                                Text(category.name).tag(Optional(category.id))
                            }
                        }
                    } else {
                        LabeledContent("Category", value: store.category(categoryID)?.name ?? "Deleted category")
                    }
                    TextField("Name", text: $name, prompt: Text(store.category(categoryID)?.name ?? "Goal name"))
                    LabeledContent("Total goal") {
                        HStack(spacing: 6) {
                            TextField("Hours", value: $targetHours, format: .number.precision(.fractionLength(0...1)))
                                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 60).multilineTextAlignment(.trailing)
                            Stepper("", value: $targetHours, in: 0.5...10_000, step: 1).labelsHidden()
                            Text("hours").foregroundStyle(.secondary)
                        }
                    }
                    DatePicker("Deadline", selection: $deadline, displayedComponents: .date)
                    LabeledContent("Workdays") {
                        HStack(spacing: 4) {
                            ForEach(weekdayOrder, id: \.self) { day in
                                let on = workdays.contains(day)
                                Button { if on { workdays.remove(day) } else { workdays.insert(day) } } label: {
                                    Text(CalendarMath.calendar.shortWeekdaySymbols[day - 1])
                                        .font(.system(size: 11, weight: on ? .semibold : .regular))
                                        .frame(width: 34, height: 22)
                                        .background(on ? Color.accentColor.opacity(0.16) : Color.black.opacity(0.04), in: RoundedRectangle(cornerRadius: 5))
                                        .foregroundStyle(on ? Color.accentColor : .secondary)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                if let goal, goal.parentGoalID == nil {
                    Section("Goals within this category goal") {
                        SubgoalsView(store: store, parent: goal)
                    }
                }
                Section("Pace") {
                    LabeledContent("Recommended pace", value: workdays.isEmpty ? "Pick a workday" : "\(TimeText.duration(plan.recommendedDaily)) per workday")
                    Toggle("Set my own pace", isOn: $usesPlannedPace)
                    if usesPlannedPace {
                        LabeledContent("My planned pace") {
                            HStack(spacing: 6) {
                                TextField("Hours", value: paceHours, format: .number)
                                    .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 44).multilineTextAlignment(.trailing)
                                Text("h").foregroundStyle(.secondary)
                                TextField("Minutes", value: paceMinutes, format: .number)
                                    .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 44).multilineTextAlignment(.trailing)
                                Text("m per workday").foregroundStyle(.secondary)
                                Stepper("", value: $plannedMinutes, in: 15...1440, step: 15).labelsHidden()
                            }
                        }
                    }
                    LabeledContent("Projected finish", value: plan.projectedFinish.map(format) ?? (plan.isCompleted ? "Already complete" : "—"))
                    if usesPlannedPace, let finish = plan.projectedFinish,
                       !CalendarMath.calendar.isDate(finish, inSameDayAs: deadline) {
                        Button("Move deadline to \(format(finish))") { deadline = finish }
                    }
                    if let category = store.category(categoryID), !category.tracksWork {
                        Label("\(category.name) doesn't track time by default. Turn on tracking for its blocks so timer work counts.", systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if goal != nil {
                    Button("Delete Goal", role: .destructive) { confirmDelete = true }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(goal == nil ? "Create Goal" : "Save") { save() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(categoryID == nil || workdays.isEmpty || targetHours <= 0 || (parentGoal != nil && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
            }.padding(16)
        }
        .frame(width: 480, height: 540)
        .onAppear(perform: load)
        .alert("Delete this goal?", isPresented: $confirmDelete) {
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { if let goal { store.deleteGoal(goal) }; dismiss() }
        } message: { Text("Blocks and recorded work stay on your calendar. They just stop counting toward a goal.") }
    }

    // Typed hours and minutes both edit the single planned-minutes value, clamped to one day.
    private var paceHours: Binding<Int> {
        Binding(get: { Int(plannedMinutes) / 60 },
                set: { plannedMinutes = min(1440, max(1, Double(max(0, $0) * 60 + Int(plannedMinutes) % 60))) })
    }
    private var paceMinutes: Binding<Int> {
        Binding(get: { Int(plannedMinutes) % 60 },
                set: { plannedMinutes = min(1440, max(1, Double(Int(plannedMinutes) / 60 * 60 + max(0, $0)))) })
    }
    private var availableCategories: [Category] {
        store.categories.filter { store.activeGoal(projectID: store.activeProjectID, categoryID: $0.id) == nil }
    }
    // Live preview; recomputed from the unsaved fields on every change.
    private var plan: GoalPlan {
        let end = CalendarMath.day(1, from: CalendarMath.calendar.startOfDay(for: deadline)).addingTimeInterval(-1)
        return GoalPlan(target: targetHours * 3600, completed: goal.map { store.goalProgress($0) } ?? 0,
                        createdAt: goal?.createdAt ?? .now, deadline: end, workdays: workdays,
                        plannedDaily: usesPlannedPace ? plannedMinutes * 60 : nil, completedAt: nil, now: .now)
    }
    private func format(_ date: Date) -> String { date.formatted(.dateTime.month(.wide).day()) }
    private func load() {
        if let goal {
            categoryID = goal.categoryID; name = goal.name ?? ""; targetHours = goal.targetSeconds / 3600; deadline = goal.deadline
            workdays = Set(goal.workdays)
            usesPlannedPace = goal.plannedDailySeconds != nil
            plannedMinutes = (goal.plannedDailySeconds ?? 7200) / 60
        } else if let parentGoal {
            categoryID = parentGoal.categoryID
            deadline = parentGoal.deadline
            workdays = Set(parentGoal.workdays)
        } else {
            categoryID = (availableCategories.first { $0.tracksWork } ?? availableCategories.first)?.id
        }
    }
    private func save() {
        guard let categoryID else { return }
        if store.saveGoal(goal, categoryID: categoryID, targetSeconds: targetHours * 3600, deadline: deadline,
                          workdays: Array(workdays), plannedDailySeconds: usesPlannedPace ? plannedMinutes * 60 : nil, name: name, parentGoalID: parentGoal?.id) != nil {
            dismiss()
        }
    }
}

struct SubgoalsView: View {
    let store: PlannerStore
    let parent: Goal
    @State private var creating = false
    @State private var editing: Goal?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TimelineView(.periodic(from: .now, by: store.activeSession == nil ? 60 : 1)) { timeline in
                ForEach(store.subgoals(of: parent), id: \.id) { child in
                    let plan = store.goalPlan(child, at: timeline.date)
                    Button { editing = child } label: {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(store.goalName(child)).fontWeight(.medium)
                                Spacer()
                                if plan.isCompleted { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                                Text("\(TimeText.duration(plan.completed)) / \(TimeText.duration(plan.target))").foregroundStyle(.secondary)
                            }.font(.system(size: 12))
                            ProgressView(value: plan.fraction).tint(Color(hex: store.category(parent.categoryID)?.colorHex ?? "44846B"))
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if store.subgoals(of: parent).isEmpty {
                Text("Add smaller goals, then choose one when scheduling a block or starting a timer.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if parent.completedAt == nil {
                Button { creating = true } label: { Label("Add Subgoal", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $creating) { GoalEditor(store: store, goal: nil, parent: parent) }
        .sheet(item: $editing) { GoalEditor(store: store, goal: $0, parent: parent) }
    }
}

struct SubgoalPicker: View {
    let store: PlannerStore
    let categoryID: UUID?
    @Binding var selection: UUID?

    private var choices: [Goal] {
        let available = store.availableSubgoals(categoryID: categoryID)
        if let selected = store.goal(selection), !available.contains(where: { $0.id == selected.id }) { return available + [selected] }
        return available
    }
    var body: some View {
        if !choices.isEmpty {
            Picker("Subgoal", selection: $selection) {
                Text("General category work").tag(UUID?.none)
                ForEach(choices, id: \.id) { Text(store.goalName($0)).tag(Optional($0.id)) }
            }
        }
    }
}
