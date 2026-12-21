import SwiftUI

struct PlannerView: View {
    @Bindable var store: PlannerStore
    @State private var draft: EventDraft?
    @State private var showCategories = false
    @State private var showHistory = false
    @State private var showDeveloperControls = false
    @State private var showSaveTemplate = false
    @State private var showTemplateManager = false
    @State private var showImportTemplate = false
    @State private var confirmApplyTemplate: WeekTemplate?
    @State private var confirmClearWeek = false
    @State private var showAnalytics = false
    @State private var sidebarVisible = true
    @State private var search = ""
    @AppStorage("notificationsEnabled") private var notificationsEnabled = false
    @AppStorage("developerMode") private var developerMode = false
    @AppStorage("showHalfHourLabels") private var showHalfHourLabels = false

    var body: some View {
        HStack(spacing: 0) {
            ProjectSidebar(store: store, manageCategories: { showCategories = true })
            Divider()
            VStack(spacing: 0) {
                TimerBar(store: store)
                weekHeader
                WeekCalendarView(store: store, search: search, edit: { event in
                    draft = EventDraft(start: event.start, categoryID: event.categoryID, event: event)
                }, create: { start, end in
                    var value = EventDraft(start: start, categoryID: store.categories.first(where: { $0.tracksWork })?.id)
                    value.end = end; draft = value
                })
                HStack {
                    Label("Click to plan · Drag to move · Resize at the top or bottom edge", systemImage: "cursorarrow")
                    Spacer()
                    Text("5-minute snap").foregroundStyle(.tertiary)
                }.font(.system(size: 10)).foregroundStyle(.secondary).padding(.horizontal, 24).padding(.vertical, 10)
            }.background(.white)
            if sidebarVisible {
                Divider()
                DebtSidebar(store: store, showHistory: { showHistory = true })
                    .frame(width: 252)
            }
        }
        .toolbar { toolbar }
        .sheet(item: $draft) { EventEditor(store: store, draft: $0) }
        .sheet(isPresented: $showCategories) { CategoryEditor(store: store) }
        .sheet(isPresented: $showHistory) { WorkHistoryView(store: store) }
        .sheet(isPresented: $showDeveloperControls) { DeveloperControlsView(store: store) }
        .sheet(isPresented: $showSaveTemplate) { SaveTemplateView(store: store) }
        .sheet(isPresented: $showTemplateManager) { TemplateManagerView(store: store) }
        .sheet(isPresented: $showImportTemplate) { ImportTemplateView(store: store) }
        .sheet(isPresented: $showAnalytics) { ProjectAnalyticsView(store: store) }
        .alert("Couldn’t complete that change", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
        .alert("Replace this week with “\(confirmApplyTemplate?.name ?? "")”?", isPresented: Binding(get: { confirmApplyTemplate != nil }, set: { if !$0 { confirmApplyTemplate = nil } })) {
            Button("Cancel", role: .cancel) { confirmApplyTemplate = nil }
            Button("Replace", role: .destructive) {
                if let template = confirmApplyTemplate { store.applyTemplate(template, to: store.week) }
                confirmApplyTemplate = nil
            }
        } message: { Text("Existing blocks this week will be removed.") }
        .alert("Clear this week?", isPresented: $confirmClearWeek) {
            Button("Cancel", role: .cancel) {}
            Button("Clear", role: .destructive) { store.clearWeek(store.week) }
        } message: { Text("All blocks this week will be removed.") }
        .onReceive(NotificationCenter.default.publisher(for: .newScheduleBlock)) { _ in newBlock() }
        .onReceive(NotificationCenter.default.publisher(for: .showToday)) { _ in store.week = CalendarMath.week(.now) }
        .onReceive(NotificationCenter.default.publisher(for: .pauseWorkTimer)) { _ in store.pauseResume() }
        .onChange(of: store.week) { _, week in store.materialize(through: CalendarMath.day(90, from: week)) }
        .onChange(of: store.requestedEventID) { _, id in
            if let event = store.events.first(where: { $0.id == id }) {
                store.week = CalendarMath.week(event.start)
                draft = EventDraft(start: event.start, categoryID: event.categoryID, event: event)
            }
            store.requestedEventID = nil
        }
        .onChange(of: store.revision) { _, _ in if notificationsEnabled { PlannerNotifications.shared.refresh(store.events) } }
        .onAppear { if notificationsEnabled { PlannerNotifications.shared.refresh(store.events) } }
        .task {
            var tick = 0
            while !Task.isCancelled {
                let currentTime = store.scheduleTime()
                store.enforceScheduleBoundaries(at: currentTime, actualNow: .now)
                // Only needs real-world granularity; skip most ticks to avoid redundant saves.
                if tick % 10 == 0 { store.applyDailyDebtReset(); store.refreshGoalCompletion() }
                tick += 1
                // Tight enough that even a fast Developer Mode clock can't visibly outrun a
                // scheduled block's own rendered edge between checks.
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
        }
        .onExitCommand { store.draggingDebtID = nil; store.draggingTodoID = nil }
    }
    private var weekHeader: some View {
        HStack(alignment: .center, spacing: 22) {
            WeekSelector(week: Binding(get: { store.week }, set: { store.week = $0 }))
            TimelineView(.periodic(from: .now, by: store.activeSession == nil ? 60 : 1)) { timeline in
                let totals = store.analyticsTotals(in: store.week, at: timeline.date)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 18) {
                        weekMetric("WEEK TOTAL", seconds: totals.completed)
                        Divider().frame(height: 18)
                        weekMetric("NOT COMPLETED", seconds: max(0, totals.planned - totals.completed))
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        weekMetric("WEEK TOTAL", seconds: totals.completed)
                        weekMetric("NOT COMPLETED", seconds: max(0, totals.planned - totals.completed))
                    }
                }
                .help("Completed and unfinished tracked time scheduled in the displayed week")
            }
            Picker("Totals", selection: Binding(get: { store.effectiveTotalsCategoryID }, set: { store.totalsCategoryID = $0 })) {
                Text("All categories").tag(nil as UUID?)
                ForEach(store.categories.filter(\.tracksWork), id: \.id) { category in
                    Text(category.name).tag(Optional(category.id))
                }
            }
            .pickerStyle(.menu).labelsHidden().fixedSize()
            .help("Show week and daily totals for one category, or all of them combined")
            Spacer(minLength: 0)
        }.padding(.horizontal, 28).padding(.vertical, 22)
    }
    private func weekMetric(_ label: String, seconds: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(label)
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.1)
                .foregroundStyle(.secondary)
            Text(TimeText.weekTotal(seconds))
                .font(.system(size: 18, weight: .semibold, design: .rounded))
                .monospacedDigit()
        }
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label == "WEEK TOTAL" ? "Week total worked" : "Week not completed")
        .accessibilityValue(TimeText.duration(seconds))
    }
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button { withAnimation(.easeInOut(duration: 0.2)) { sidebarVisible.toggle() } } label: { Image(systemName: "sidebar.right") }
                .help("Show or hide Time Debt and to-dos")
        }
        ToolbarItem(placement: .navigation) {
            Button(action: newBlock) { Image(systemName: "plus") }.help("New schedule block (⌘N)")
        }
        ToolbarItem {
            Menu {
                if store.templates.isEmpty {
                    Text("No templates yet")
                } else {
                    ForEach(store.templates, id: \.id) { template in
                        Button { confirmApplyTemplate = template } label: {
                            Label(template.name, systemImage: "rectangle.stack")
                        }
                    }
                    Divider()
                }
                Button("Save This Week as Template…") { showSaveTemplate = true }
                Button("Import Template from CSV…") { showImportTemplate = true }
                Button("Manage Templates…") { showTemplateManager = true }.disabled(store.templates.isEmpty)
                Divider()
                Button("Clear This Week…", role: .destructive) { confirmClearWeek = true }.disabled(store.eventsInWeek(store.week).isEmpty)
            } label: { Image(systemName: "rectangle.stack") }
            .help("Week templates")
        }
        ToolbarItem {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.tertiary)
                TextField("Find a block", text: $search).textFieldStyle(.plain).frame(width: 120)
                if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.secondary) }
            }.padding(.horizontal, 9).padding(.vertical, 5).background(Color.black.opacity(0.04), in: RoundedRectangle(cornerRadius: 6))
        }
        ToolbarItem {
            Button { showAnalytics = true } label: { Image(systemName: "chart.bar") }.help("Project analytics")
        }
        ToolbarItem {
            Menu {
                Button("Edit Categories…") { showCategories = true }
                Button("Work History…") { showHistory = true }
                Divider()
                Toggle("Schedule Notifications", isOn: $notificationsEnabled)
                    .onChange(of: notificationsEnabled) { _, value in
                        if value {
                            Task { do {
                                let granted = try await PlannerNotifications.shared.request()
                                notificationsEnabled = granted
                                if granted { PlannerNotifications.shared.refresh(store.events) }
                                else { store.errorMessage = "Notifications are disabled. You can enable them in macOS System Settings → Notifications → Commit." }
                            } catch { notificationsEnabled = false; store.errorMessage = error.localizedDescription } }
                        } else { PlannerNotifications.shared.clear() }
                    }
                Toggle("Show 30-Minute Time Labels", isOn: $showHalfHourLabels)
                Toggle("Show Today’s To-Dos Only", isOn: Binding(
                    get: { store.showsTodosDaily },
                    set: { store.setShowsTodosDaily($0) }
                ))
                Toggle("Reset Time Debt Daily", isOn: Binding(
                    get: { store.resetsDebtDaily },
                    set: { store.setResetsDebtDaily($0) }
                ))
                Divider()
                Toggle("Developer Mode", isOn: $developerMode)
                if developerMode {
                    Button("Developer Controls…") { showDeveloperControls = true }
                }
            } label: { Image(systemName: "ellipsis.circle") }
        }
    }
    private func newBlock() {
        let now = Date.now
        let start = CalendarMath.date(on: CalendarMath.calendar.isDate(now, equalTo: store.week, toGranularity: .weekOfYear) ? now : store.week,
                                      minute: min(1380, CalendarMath.snap(CalendarMath.minute(now)) + 15))
        draft = EventDraft(start: start, categoryID: store.categories.first(where: { $0.tracksWork })?.id)
    }
}
