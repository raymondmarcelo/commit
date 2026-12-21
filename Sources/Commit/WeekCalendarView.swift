import SwiftUI
import AppKit
import UniformTypeIdentifiers

private final class ScrollViewBox {
    weak var gridView: NSView?
    var scrollView: NSScrollView? { gridView?.enclosingScrollView }
}

private final class CalendarGridAnchor: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private struct ScrollViewFinder: NSViewRepresentable {
    let box: ScrollViewBox
    func makeNSView(context: Context) -> NSView {
        let view = CalendarGridAnchor(frame: .zero)
        box.gridView = view
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

struct WeekCalendarView: View {
    @Bindable var store: PlannerStore
    let search: String
    let edit: (ScheduleEvent) -> Void
    let create: (Date, Date) -> Void
    static let hourHeight: CGFloat = 72
    private let gutter: CGFloat = 58
    @AppStorage("showHalfHourLabels") private var showHalfHourLabels = false
    @State private var selection: (day: Int, start: Int, end: Int)?
    @State private var movingID: UUID?
    @State private var translation: CGSize = .zero
    @State private var resizingID: UUID?
    @State private var resizeDelta: CGFloat = 0
    @State private var resizingFromTop = false
    @State private var dropPoint: CGPoint?
    @State private var marqueeRect: CGRect?
    @State private var marqueeStart: CGPoint?
    @State private var commandDragActive = false
    @State private var scrollViewBox = ScrollViewBox()
    @State private var autoScrollTimer: Timer?
    @State private var selectedEventIDs: Set<UUID> = []
    @State private var duplicatingDrag = false
    @State private var hoverSlot: Date?
    @State private var hoveredEventID: UUID?
    @State private var keyMonitor: Any?
    @State private var toast: String?
    @State private var toastTask: Task<Void, Never>?
    private var days: [Date] { (0..<7).map { CalendarMath.day($0, from: store.week) } }
    private var visibleEvents: [ScheduleEvent] {
        store.currentEvents.filter { $0.end > store.week && $0.start < CalendarMath.day(7, from: store.week) }
    }
    var body: some View {
        GeometryReader { geometry in
            let weekDays = days
            let weekEvents = visibleEvents
            let dayWidth = max(1, (geometry.size.width - gutter - 12) / 7)
            let todoTargetID = store.draggingTodoID == nil ? nil : dropPoint.flatMap { event(at: $0, dayWidth: dayWidth) }?.id
            VStack(spacing: 0) {
                TimelineView(.periodic(from: .now, by: store.activeSession == nil ? 60 : 1)) { timeline in
                    HStack(spacing: 0) {
                        Text(TimeZone.current.abbreviation() ?? "Local").font(.system(size: 9)).foregroundStyle(.tertiary).frame(width: gutter)
                        ForEach(days, id: \.self) { day in
                            VStack(spacing: 7) {
                                HStack(spacing: 6) {
                                Text(day.formatted(.dateTime.weekday(.abbreviated))).font(.system(size: 12)).foregroundStyle(.secondary)
                                Text(day.formatted(.dateTime.day())).font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(CalendarMath.calendar.isDate(day, inSameDayAs: timeline.date) ? .white : .primary)
                                    .frame(width: 30, height: 30)
                                    .background(CalendarMath.calendar.isDate(day, inSameDayAs: timeline.date) ? Color(red: 0.91, green: 0.29, blue: 0.27) : .clear, in: Circle())
                                }
                                dailySummary(for: day, at: timeline.date)
                            }.frame(width: dayWidth).padding(.bottom, 12)
                        }
                    }
                }
                if !selectedEventIDs.isEmpty {
                    HStack {
                        Text("\(selectedEventIDs.count) block\(selectedEventIDs.count == 1 ? "" : "s") selected").font(.system(size: 11)).foregroundStyle(.secondary)
                        Spacer()
                        Button("Delete", role: .destructive, action: deleteSelected).controlSize(.small)
                        Button("Cancel") { selectedEventIDs.removeAll() }.controlSize(.small)
                    }.padding(.horizontal, 20).padding(.vertical, 8).background(Color.black.opacity(0.03))
                }
                Divider()
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        HStack(alignment: .top, spacing: 0) {
                            timeGutter
                            ZStack(alignment: .topLeading) {
                                gridBackground(width: dayWidth * 7)
                                    .contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                        guard store.draggingDebtID == nil else { return }
                                        if selection == nil && marqueeRect == nil {
                                            commandDragActive = NSEvent.modifierFlags.contains(.command)
                                        }
                                        if commandDragActive {
                                            if marqueeStart == nil { marqueeStart = value.startLocation; startAutoScroll() }
                                            updateMarquee(to: value.location)
                                        } else {
                                            let day = min(6, max(0, Int(value.startLocation.x / dayWidth)))
                                            let start = min(1425, max(0, CalendarMath.snap(Double(value.startLocation.y / Self.hourHeight) * 60)))
                                            let end = min(1440, max(0, CalendarMath.snap(Double(value.location.y / Self.hourHeight) * 60)))
                                            selection = (day, min(start, end), max(start + 15, end))
                                        }
                                    }.onEnded { value in
                                        if commandDragActive {
                                            if let marqueeRect { selectedEventIDs = eventIDs(in: marqueeRect, dayWidth: dayWidth) }
                                            marqueeRect = nil; marqueeStart = nil; commandDragActive = false
                                            stopAutoScroll()
                                            return
                                        }
                                        guard let selection else { return }
                                        let start = CalendarMath.date(on: days[selection.day], minute: selection.start)
                                        let minutes = abs(value.translation.height) < 5 ? 60 : max(15, selection.end - selection.start)
                                        create(start, start.addingTimeInterval(Double(min(minutes, 1440 - selection.start)) * 60))
                                        self.selection = nil
                                    })
                                if let selection {
                                    RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.opacity(0.13))
                                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: 1))
                                        .frame(width: dayWidth - 5, height: CGFloat(selection.end - selection.start) / 60 * Self.hourHeight)
                                        .offset(x: CGFloat(selection.day) * dayWidth + 2, y: CGFloat(selection.start) / 60 * Self.hourHeight)
                                        .allowsHitTesting(false)
                                }
                                if let marqueeRect {
                                    Rectangle().fill(Color.accentColor.opacity(0.12))
                                        .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1))
                                        .frame(width: marqueeRect.width, height: marqueeRect.height)
                                        .offset(x: marqueeRect.minX, y: marqueeRect.minY)
                                        .allowsHitTesting(false)
                                }
                                ForEach(Array(weekDays.enumerated()), id: \.offset) { index, day in
                                    let dayEnd = CalendarMath.day(1, from: day)
                                    let dayEvents = weekEvents.filter { $0.start < dayEnd && $0.end > day }
                                    let lanes = EventLayout.positions(among: dayEvents)
                                    ForEach(dayEvents, id: \.id) { event in
                                        eventView(event, day: day, index: index, lane: lanes[event.id] ?? (0, 1), dayWidth: dayWidth, isTodoTarget: todoTargetID == event.id)
                                    }
                                }
                                TimelineView(.periodic(from: .now, by: 1)) { timeline in
                                    let scheduleNow = store.scheduleTime(at: timeline.date)
                                    if let index = days.firstIndex(where: { CalendarMath.calendar.isDate($0, inSameDayAs: scheduleNow) }) {
                                        HStack(spacing: 0) {
                                            Circle().frame(width: 6, height: 6)
                                            Rectangle().frame(height: 1)
                                        }.foregroundStyle(Color.red.opacity(0.8)).frame(width: dayWidth)
                                            .offset(x: CGFloat(index) * dayWidth, y: CGFloat(CalendarMath.minute(scheduleNow)) / 60 * Self.hourHeight - 3)
                                    }
                                }
                                .allowsHitTesting(false)
                                .zIndex(100)
                                if let point = dropPoint, let id = store.draggingDebtID, let c = store.commitment(id) {
                                    debtPreview(c, point: point, dayWidth: dayWidth)
                                }
                            }
                            .frame(width: dayWidth * 7, height: Self.hourHeight * 24)
                            .onContinuousHover { phase in
                                // The slot under the pointer is where ⌘V pastes.
                                guard case .active(let point) = phase else { hoverSlot = nil; return }
                                let day = max(0, min(6, Int(point.x / dayWidth)))
                                let minute = max(0, min(1425, CalendarMath.snap(Double(point.y / Self.hourHeight) * 60)))
                                hoverSlot = CalendarMath.date(on: days[day], minute: minute)
                            }
                            .background(ScrollViewFinder(box: scrollViewBox))
                            .onDrop(of: [UTType.utf8PlainText], delegate: CalendarDebtDrop(store: store, week: store.week, dayWidth: dayWidth, point: $dropPoint,
                                                                           eventAt: { event(at: $0, dayWidth: dayWidth) }))
                        }.padding(.top, 10)
                    }
                    .onAppear { scrollToCurrentTime(using: proxy) }
                    .onChange(of: store.week) { _, _ in
                        stopAutoScroll()
                        marqueeRect = nil; marqueeStart = nil; commandDragActive = false
                        scrollToCurrentTime(using: proxy); selectedEventIDs.removeAll()
                    }
                    .onDisappear { stopAutoScroll() }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast).font(.system(size: 11, weight: .medium)).foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.black.opacity(0.75), in: Capsule())
                    .padding(.bottom, 16).transition(.opacity).allowsHitTesting(false)
            }
        }
        .animation(.easeOut(duration: 0.15), value: toast)
        .focusable()
        .focusEffectDisabled()
        .onDeleteCommand(perform: deleteSelected)
        .onAppear(perform: installKeyMonitor)
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
    }

    // ⌘C / ⌘V for blocks. Text fields keep their own copy/paste, and sheets are left alone.
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  let window = event.window, window.attachedSheet == nil, window.sheetParent == nil,
                  !(window.firstResponder is NSText) else { return event }
            switch event.charactersIgnoringModifiers {
            case "c": return copyBlocks() ? nil : event
            case "v": return pasteBlocks() ? nil : event
            default: return event
            }
        }
    }
    private func copyTargets(for event: ScheduleEvent? = nil) -> [ScheduleEvent] {
        let ids = event.map { selectedEventIDs.contains($0.id) ? selectedEventIDs : [$0.id] }
            ?? (selectedEventIDs.isEmpty ? Set([hoveredEventID].compactMap { $0 }) : selectedEventIDs)
        return store.events.filter { ids.contains($0.id) }
    }
    @discardableResult private func copyBlocks(_ event: ScheduleEvent? = nil) -> Bool {
        let targets = copyTargets(for: event)
        guard !targets.isEmpty else { return false }
        store.copyBlocks(targets)
        showToast("Copied \(targets.count == 1 ? "block" : "\(targets.count) blocks") · ⌘V pastes at the pointer")
        return true
    }
    private func pasteBlocks() -> Bool {
        guard !store.copiedBlocks.isEmpty else { return false }
        let pasted = store.pasteBlocks(at: hoverSlot)
        showToast(pasted == 0 ? "Couldn’t paste here" : "Pasted \(pasted == 1 ? "block" : "\(pasted) blocks")")
        return true
    }
    private func showToast(_ message: String) {
        toast = message
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { toast = nil }
        }
    }

    private func dailySummary(for day: Date, at now: Date) -> some View {
        let end = CalendarMath.day(1, from: day)
        let events = store.currentEvents.filter { store.tracksTime($0) && store.countsInTotals($0) && $0.start >= day && $0.start < end }
        let worked = events.reduce(0.0) { $0 + store.completedSeconds(for: $1, at: now) }
        let remaining = events.reduce(0.0) { $0 + store.remainingSeconds(for: $1, at: now) }
        return VStack(spacing: 3) {
            summaryMetric("Worked", seconds: worked)
            summaryMetric("Remaining", seconds: remaining)
        }
        .padding(.horizontal, 6)
        .help("Tracked work for blocks scheduled on \(day.formatted(.dateTime.month().day())).")
    }

    private func summaryMetric(_ label: String, seconds: Double) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(label).foregroundStyle(.secondary)
            Text(seconds > 0 ? TimeText.duration(seconds) : "0h")
                .fontWeight(.semibold).monospacedDigit()
        }
        .font(.system(size: 10))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
        .accessibilityElement(children: .combine)
    }

    private func eventIDs(in rect: CGRect, dayWidth: CGFloat) -> Set<UUID> {
        var result: Set<UUID> = []
        for (index, day) in days.enumerated() {
            let dayEvents = visibleEvents.filter { $0.start < CalendarMath.day(1, from: day) && $0.end > day }
            for event in dayEvents {
                let startMinute = event.start < day ? 0 : CalendarMath.minute(event.start)
                let endMinute = event.end >= CalendarMath.day(1, from: day) ? 1440 : CalendarMath.minute(event.end)
                let eventRect = CGRect(x: CGFloat(index) * dayWidth, y: CGFloat(startMinute) / 60 * Self.hourHeight,
                                        width: dayWidth, height: CGFloat(endMinute - startMinute) / 60 * Self.hourHeight)
                if eventRect.intersects(rect) { result.insert(event.id) }
            }
        }
        return result
    }
    private func updateMarquee(to point: CGPoint) {
        guard let start = marqueeStart else { return }
        marqueeRect = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                              width: abs(point.x - start.x), height: abs(point.y - start.y))
    }
    // Marquee-select drags near the top/bottom edge of the visible scroll area should keep
    // scrolling and growing the selection, like Finder icon view or Mail's message list —
    // SwiftUI's DragGesture only reports new locations when the mouse itself moves, so a
    // stationary cursor parked at the edge wouldn't otherwise advance anything. This timer
    // reads the live mouse position each tick, nudges the underlying NSScrollView, and
    // recomputes the marquee from wherever that position now lands in document space.
    private func startAutoScroll() {
        stopAutoScroll()
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { _ in
            Task { @MainActor in self.autoScrollTick() }
        }
        RunLoop.current.add(timer, forMode: .common)
        autoScrollTimer = timer
    }
    private func stopAutoScroll() {
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
    }
    private func autoScrollTick() {
        guard commandDragActive, marqueeStart != nil,
              let gridView = scrollViewBox.gridView,
              let scrollView = scrollViewBox.scrollView,
              let documentView = scrollView.documentView,
              let window = scrollView.window else { return }
        let clipView = scrollView.contentView
        let windowPoint = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let localPoint = gridView.convert(windowPoint, from: nil)
        let visibleGrid = gridView.convert(clipView.bounds, from: clipView)
        let bounds = clipView.bounds
        let margin: CGFloat = 40
        var delta: CGFloat = 0
        if localPoint.y < visibleGrid.minY + margin {
            delta = -18 * max(0.2, min(1, (visibleGrid.minY + margin - localPoint.y) / margin))
        } else if localPoint.y > visibleGrid.maxY - margin {
            delta = 18 * max(0.2, min(1, (localPoint.y - (visibleGrid.maxY - margin)) / margin))
        }
        if delta != 0 {
            var origin = clipView.bounds.origin
            let maxY = max(0, documentView.frame.height - bounds.height)
            origin.y = max(0, min(maxY, origin.y + (clipView.isFlipped ? delta : -delta)))
            clipView.scroll(to: origin)
            scrollView.reflectScrolledClipView(clipView)
        }
        let gridPoint = gridView.convert(windowPoint, from: nil)
        updateMarquee(to: CGPoint(x: min(gridView.bounds.width, max(0, gridPoint.x)),
                                 y: min(gridView.bounds.height, max(0, gridPoint.y))))
    }
    private func deleteSelected() {
        guard !selectedEventIDs.isEmpty else { return }
        let toDelete = visibleEvents.filter { selectedEventIDs.contains($0.id) }
        store.deleteEventsAndDebt(toDelete)
        selectedEventIDs.removeAll()
    }
    private var timeGutter: some View {
        VStack(spacing: 0) {
            ForEach(0..<24) { hour in
                VStack(spacing: 0) {
                    Text(hour == 0 ? "12 AM" : hour == 12 ? "Noon" : "\(hour % 12) \(hour < 12 ? "AM" : "PM")")
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .frame(width: gutter - 8, height: Self.hourHeight / (showHalfHourLabels ? 2 : 1), alignment: .topTrailing)
                    if showHalfHourLabels {
                        Text("\(hour % 12 == 0 ? 12 : hour % 12):30 \(hour < 12 ? "AM" : "PM")")
                            .font(.system(size: 9)).foregroundStyle(.secondary)
                            .frame(width: gutter - 8, height: Self.hourHeight / 2, alignment: .topTrailing)
                    }
                }.padding(.trailing, 8).id("hour-\(hour)")
            }
        }
    }
    private func scrollToCurrentTime(using proxy: ScrollViewProxy) {
        let hour = max(0, min(23, Int(CalendarMath.minute(store.scheduleTime()) / 60) - 1))
        DispatchQueue.main.async {
            proxy.scrollTo("hour-\(hour)", anchor: .top)
        }
    }
    private func gridBackground(width: CGFloat) -> some View {
        Canvas { context, size in
            if store.draggingDebtID != nil { context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.green.opacity(0.035))) }
            for index in 0..<7 {
                let day = days[index]
                if CalendarMath.calendar.isDateInWeekend(day) {
                    context.fill(Path(CGRect(x: CGFloat(index) * width / 7, y: 0, width: width / 7, height: size.height)), with: .color(.black.opacity(0.015)))
                }
            }
            var full = Path(); var half = Path()
            for hour in 0...24 {
                let y = CGFloat(hour) * Self.hourHeight
                full.move(to: CGPoint(x: 0, y: y)); full.addLine(to: CGPoint(x: width, y: y))
                half.move(to: CGPoint(x: 0, y: y + Self.hourHeight / 2)); half.addLine(to: CGPoint(x: width, y: y + Self.hourHeight / 2))
            }
            for day in 0...7 {
                full.move(to: CGPoint(x: CGFloat(day) * width / 7, y: 0)); full.addLine(to: CGPoint(x: CGFloat(day) * width / 7, y: size.height))
            }
            context.stroke(full, with: .color(.black.opacity(0.10)), lineWidth: 0.5)
            context.stroke(half, with: .color(.black.opacity(0.055)), style: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
        }
    }
    /// The block drawn under a point in the grid, matching eventView's lane layout.
    private func event(at point: CGPoint, dayWidth: CGFloat) -> ScheduleEvent? {
        let index = Int(point.x / dayWidth)
        guard (0..<7).contains(index), point.y >= 0 else { return nil }
        let day = days[index], dayEnd = CalendarMath.day(1, from: day)
        let time = CalendarMath.date(on: day, minute: min(1439, Int(point.y / Self.hourHeight * 60)))
        let dayEvents = visibleEvents.filter { $0.start < dayEnd && $0.end > day }
        let lanes = EventLayout.positions(among: dayEvents)
        let x = point.x - CGFloat(index) * dayWidth - 2
        return dayEvents.first { event in
            guard event.start <= time && event.end > time else { return false }
            let lane = lanes[event.id] ?? (0, 1)
            let width = (dayWidth - 5) / CGFloat(lane.count)
            return x >= CGFloat(lane.index) * width && x < CGFloat(lane.index + 1) * width
        }
    }
    private func eventView(_ event: ScheduleEvent, day: Date, index: Int, lane: (index: Int, count: Int), dayWidth: CGFloat, isTodoTarget: Bool) -> some View {
        let startMinute = max(0, event.start.timeIntervalSince(day) / 60)
        let endMinute = min(1440, event.end.timeIntervalSince(day) / 60)
        let width = (dayWidth - 5) / CGFloat(lane.count)
        let topDelta = resizingID == event.id && resizingFromTop ? resizeDelta : 0
        let bottomDelta = resizingID == event.id && !resizingFromTop ? resizeDelta : 0
        let height = max(2, CGFloat(endMinute - startMinute) / 60 * Self.hourHeight - 2 + bottomDelta - topDelta)
        let x = CGFloat(index) * dayWidth + 2 + CGFloat(lane.index) * width
        let y = CGFloat(startMinute) / 60 * Self.hourHeight
        // Deltas are already snapped to 5 minutes; round away float error before labelling.
        func minutes(_ delta: CGFloat) -> Double { (Double(delta / Self.hourHeight) * 60).rounded() * 60 }
        let previewRange = resizingID == event.id
            ? event.start.addingTimeInterval(minutes(topDelta))...event.end.addingTimeInterval(minutes(bottomDelta))
            : nil
        let moving = movingID == event.id
        let duplicating = moving && duplicatingDrag
        return EventBlockView(store: store, event: event, height: height, previewRange: previewRange)
            .frame(width: max(1, width - 1), height: height)
            .overlay {
                // Option/Control-drag leaves the original in place and drags a copy.
                if duplicating {
                    EventBlockView(store: store, event: event, height: height)
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: "plus.circle.fill").font(.system(size: 12)).foregroundStyle(.white, Color.accentColor)
                                .offset(x: 5, y: -5)
                        }
                        .opacity(0.85).shadow(radius: 3)
                        .offset(translation).allowsHitTesting(false)
                }
            }
            .onHover { inside in
                if inside { hoveredEventID = event.id } else if hoveredEventID == event.id { hoveredEventID = nil }
            }
            .overlay(alignment: .top) {
                if event.start >= day && (height >= 17 || (resizingID == event.id && resizingFromTop)) {
                    CalendarResizeHandle(color: store.color(event), showsOnHover: true)
                        .help("Drag to change the start time in 5-minute steps")
                        .highPriorityGesture(DragGesture(minimumDistance: 3, coordinateSpace: .global).onChanged { value in
                            resizingID = event.id; resizingFromTop = true
                            movingID = nil; translation = .zero
                            let start = resizedStart(event, day: day, translation: value.translation.height)
                            resizeDelta = CGFloat(start.timeIntervalSince(event.start)) / 3600 * Self.hourHeight
                        }.onEnded { value in
                            let start = resizedStart(event, day: day, translation: value.translation.height)
                            store.move(event, start: start, duration: event.end.timeIntervalSince(start))
                            resizingID = nil; resizeDelta = 0; resizingFromTop = false
                        })
                }
            }
            .overlay(alignment: .bottom) {
                if height >= 17 {
                CalendarResizeHandle(color: store.color(event), showsOnHover: false)
                    .help("Drag to resize in 5-minute steps")
                    .highPriorityGesture(DragGesture(minimumDistance: 3, coordinateSpace: .global).onChanged { value in
                        resizingID = event.id; resizingFromTop = false
                        movingID = nil; translation = .zero
                        let minuteDelta = CalendarMath.snap(Double(value.translation.height / Self.hourHeight) * 60)
                        let snappedHeight = CGFloat(minuteDelta) / 60 * Self.hourHeight
                        resizeDelta = max(CGFloat(300 - event.duration) / 3600 * Self.hourHeight, snappedHeight)
                    }.onEnded { value in
                        let rawEnd = event.end.addingTimeInterval(Double(value.translation.height / Self.hourHeight) * 3600)
                        let snappedEnd = CalendarMath.date(on: rawEnd, minute: CalendarMath.snap(CalendarMath.minute(rawEnd)))
                        let newDuration = max(300, snappedEnd.timeIntervalSince(event.start))
                        store.move(event, start: event.start, duration: newDuration)
                        resizingID = nil; resizeDelta = 0
                    })
                }
            }
            .contentShape(Rectangle().inset(by: height < 17 ? -4 : 0))
            .opacity((!search.isEmpty && !event.title.localizedCaseInsensitiveContains(search)) || store.draggingDebtID != nil ? 0.35 : 1)
            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: 2).opacity(selectedEventIDs.contains(event.id) || isTodoTarget ? 1 : 0))
            .scaleEffect(isTodoTarget ? 1.03 : 1)
            .animation(.easeOut(duration: 0.12), value: isTodoTarget)
            .overlay(alignment: y < 26 ? .bottomLeading : .topLeading) {
                // Short blocks have no room for their time label, so hovering (or resizing) shows it here.
                if height <= 64 && movingID == nil && (resizingID == event.id || (resizingID == nil && hoveredEventID == event.id)) {
                    Text(TimeText.range(previewRange?.lowerBound ?? event.start, previewRange?.upperBound ?? event.end))
                        .font(.system(size: 10, weight: .semibold)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color.black.opacity(0.78), in: Capsule())
                        .fixedSize()
                        .offset(y: y < 26 ? 24 : -24)
                        .allowsHitTesting(false)
                }
            }
            .onTapGesture {
                if NSEvent.modifierFlags.contains(.command) {
                    if selectedEventIDs.contains(event.id) { selectedEventIDs.remove(event.id) } else { selectedEventIDs.insert(event.id) }
                } else {
                    edit(event)
                }
            }
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global).onChanged { value in
                guard resizingID == nil else { return }
                movingID = event.id
                let flags = NSEvent.modifierFlags
                duplicatingDrag = flags.contains(.option) || flags.contains(.control)
                let minuteDelta = CalendarMath.snap(Double(value.translation.height / Self.hourHeight) * 60)
                translation = CGSize(width: value.translation.width, height: CGFloat(minuteDelta) / 60 * Self.hourHeight)
            }.onEnded { value in
                defer { duplicatingDrag = false }
                guard resizingID == nil, movingID == event.id else {
                    movingID = nil; translation = .zero
                    return
                }
                let dayDelta = Int((value.translation.width / dayWidth).rounded())
                let minuteDelta = CalendarMath.snap(Double(value.translation.height / Self.hourHeight) * 60)
                let movedDay = CalendarMath.day(dayDelta, from: event.start)
                let minute = max(0, min(1425, Int(CalendarMath.minute(event.start)) + minuteDelta))
                let start = CalendarMath.date(on: movedDay, minute: minute)
                if duplicatingDrag { store.duplicate(event, at: start) } else { store.move(event, start: start) }
                movingID = nil; translation = .zero
            })
            .contextMenu {
                Button("Edit…") { edit(event) }
                if store.tracksTime(event), let c = store.commitment(event.commitmentID) {
                    Button("Start Timer") { store.start(TimerCandidate(commitment: c, event: event, rank: 0, distance: 0, detail: "")) }.disabled(store.activeSession != nil)
                }
                Button("Copy") { copyBlocks(event) }
                Button("Duplicate") { store.duplicate(event) }
                if event.recurrenceID != nil { Button("End Series After This Block") { store.stopRepeating(event) } }
                if store.skippedTime(for: event) > 0.5 {
                    Button("Make Active Again") { store.restoreSkippedTime(for: event) }
                }
                Divider()
                Button("Delete Block", role: .destructive) { store.delete(event) }
                if selectedEventIDs.count > 1 && selectedEventIDs.contains(event.id) {
                    Button("Delete \(selectedEventIDs.count) Selected Blocks (and their debt)", role: .destructive, action: deleteSelected)
                }
            }
            .offset(x: x + (moving && !duplicating ? translation.width : 0), y: y + topDelta + (moving && !duplicating ? translation.height : 0))
            .animation(event.isAdHoc == true && store.activeSession?.eventID == event.id ? .linear(duration: 0.95) : nil, value: height)
            .zIndex(moving ? 10 : resizingID == event.id || hoveredEventID == event.id ? 5 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(event.title), \(TimeText.range(event.start, event.end))")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { edit(event) }
    }
    private func resizedStart(_ event: ScheduleEvent, day: Date, translation: CGFloat) -> Date {
        let rawStart = event.start.addingTimeInterval(Double(translation / Self.hourHeight) * 3600)
        let snapped = CalendarMath.date(on: rawStart, minute: CalendarMath.snap(CalendarMath.minute(rawStart)))
        return max(day, min(event.end.addingTimeInterval(-300), snapped))
    }
    private func debtPreview(_ commitment: WorkCommitment, point: CGPoint, dayWidth: CGFloat) -> some View {
        let day = max(0, min(6, Int(point.x / dayWidth)))
        let minute = max(0, min(1425, CalendarMath.snap(Double(point.y / Self.hourHeight) * 60)))
        let start = CalendarMath.date(on: days[day], minute: minute)
        let seconds = store.availableDebt(commitment)
        let valid = seconds > 0 && start >= .now
        let overriding = valid && store.overlaps(start: start, end: start.addingTimeInterval(seconds))
        let color = valid ? (overriding ? Color.orange : Color.green) : Color.red
        return RoundedRectangle(cornerRadius: 5).fill(color.opacity(0.17))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(color, style: StrokeStyle(lineWidth: 1.5, dash: [4, 2])))
            .overlay(alignment: .topLeading) {
                Text(valid ? "\(commitment.title)\n\(TimeText.duration(seconds))\(overriding ? " · overrides" : "")" : "Choose a time in the future")
                    .font(.system(size: 11, weight: .medium)).padding(6)
            }
            .frame(width: dayWidth - 4, height: max(18, seconds / 3600 * Self.hourHeight))
            .offset(x: CGFloat(day) * dayWidth + 2, y: CGFloat(minute) / 60 * Self.hourHeight).zIndex(20).allowsHitTesting(false)
    }
}

private struct CalendarResizeHandle: View {
    let color: Color
    let showsOnHover: Bool
    @State private var hovered = false

    var body: some View {
        Capsule().fill(color.opacity(0.55)).frame(width: 22, height: 3)
            .opacity(!showsOnHover || hovered ? 1 : 0)
            .frame(maxWidth: .infinity).frame(height: 9)
            .contentShape(Rectangle())
            .onHover { inside in
                guard inside != hovered else { return }
                hovered = inside
                if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
            }
            .onDisappear {
                if hovered { NSCursor.pop(); hovered = false }
            }
    }
}

struct EventBlockView: View {
    let store: PlannerStore
    let event: ScheduleEvent
    let height: CGFloat
    /// Live start/end while the block is being resized, before the change is committed.
    var previewRange: ClosedRange<Date>? = nil
    @State private var hovered = false
    @AppStorage("developerMode") private var developerMode = false
    var body: some View {
        Group {
            if store.tracksTime(event) {
                if developerMode || (event.commitmentID != nil && store.activeSession?.commitmentID == event.commitmentID) {
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        content(at: timeline.date)
                    }
                } else {
                    // An explicit schedule can supply the block's scheduled date rather
                    // than the current wall clock, making future/past blocks look current.
                    // Minute boundaries also match the calendar's snapped start/end times.
                    TimelineView(.everyMinute) { _ in
                        content(at: .now)
                    }
                }
            } else {
                content(at: .now)
            }
        }
        .onHover { hovered = $0 }
        .help(tooltip)
    }
    private func content(at date: Date) -> some View {
        EventBlockTimelineContent(store: store, event: event, height: height, previewRange: previewRange, hovered: hovered,
                                  now: store.scheduleTime(at: date), actualNow: date)
    }
    private var tooltip: String {
        let timing = TimeText.range(event.start, event.end) + " · " + TimeText.duration(event.duration)
        let location = event.location.isEmpty ? "" : "\n" + event.location
        let todos = store.todos(for: event).map { "\n" + ($0.isCompleted ? "✓ " : "○ ") + $0.title }.joined()
        let worked = store.completedSeconds(for: event)
        let progress = store.tracksTime(event) ? "\n\(TimeText.duration(worked)) worked · \(TimeText.duration(store.remainingSeconds(for: event))) remaining" : ""
        return [event.title, "\n", timing, progress, location, todos].joined()
    }
}

private struct EventBlockTimelineContent: View {
    let store: PlannerStore
    let event: ScheduleEvent
    let height: CGFloat
    let previewRange: ClosedRange<Date>?
    let hovered: Bool
    let now: Date
    let actualNow: Date

    var body: some View {
        let commitment = store.tracksTime(event) ? store.commitment(event.commitmentID) : nil
        let balance = commitment.map { store.balance($0, at: actualNow) }
        let color = store.color(event)
        let active = store.activeSession?.eventID == event.id
        let current = commitment != nil && store.isInsideScheduledBlock(event, at: now)
        let paused = active && store.activeSession?.isPaused == true
        let completed = commitment == nil ? 0 : store.completedSeconds(for: event, at: actualNow)
        // Capped by the commitment's real overall balance: if other sessions on other blocks
        // already paid this commitment down, a stale placement can't still claim more debt.
        let remaining = balance.map { min(max(0, event.duration - completed), $0.remaining) } ?? event.duration
        let fill = min(1, remaining / max(1, event.duration))
        let skipped = remaining <= 0.5 && completed < event.duration - 0.5 && (balance?.skipped ?? 0) > 0.5
        // Amber missed styling is only for blocks with no recorded work.
        let missed = balance != nil && completed <= 0.5 && store.isMissed(event, at: now, accountingAt: actualNow)
        let warning = Color(red: 0.64, green: 0.32, blue: 0.06)
        let accessibilityProgress: String
        if balance == nil { accessibilityProgress = "" }
        else if missed { accessibilityProgress = "Missed, \(TimeText.duration(remaining)) remaining" }
        else if skipped { accessibilityProgress = "Unfinished time skipped" }
        else if event.end <= now && completed > 0.5 && remaining > 0.5 {
            accessibilityProgress = "Unfinished, \(TimeText.duration(completed)) worked, \(TimeText.duration(remaining)) remaining"
        } else { accessibilityProgress = "\(Int((1 - fill) * 100)) percent complete" }

        return Group {
            if height < 17 {
                RoundedRectangle(cornerRadius: min(2, height / 2))
                    .fill(missed ? warning : color.opacity(hovered || active ? 0.95 : 0.7))
            } else {
        DrainingEventSurface(event: event, previewRange: previewRange, todos: store.todos(for: event), toggleTodo: store.toggleTodo,
                             height: height, color: color, tracked: balance != nil,
                             active: active, current: current, paused: paused, expired: event.end <= now,
                             hovered: hovered, completed: completed, remaining: remaining, fill: fill, skipped: skipped, missed: missed)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4)
                .stroke(missed ? warning.opacity(0.65) : active ? color.opacity(0.8) : current ? color.opacity(0.5) : balance != nil ? color.opacity(0.55) : color.opacity(0.16),
                        style: StrokeStyle(lineWidth: missed || active ? 1.5 : current ? 1 : balance != nil ? 1 : 0.5, dash: balance != nil && !active && !current && !missed ? [3, 2] : [])))
            .overlay(alignment: .topTrailing) {
                if balance != nil && !missed { Image(systemName: "timer").font(.system(size: 8, weight: .semibold)).foregroundStyle(color.opacity(0.75)).padding(4) }
            }
            }
        }
            .accessibilityValue(accessibilityProgress)
    }
}

private struct DrainingEventSurface: View {
    let event: ScheduleEvent
    let previewRange: ClosedRange<Date>?
    let todos: [TodoItem]
    let toggleTodo: (TodoItem) -> Void
    let height: CGFloat
    let color: Color
    let tracked: Bool
    let active: Bool
    let current: Bool
    let paused: Bool
    let expired: Bool
    let hovered: Bool
    let completed: Double
    let remaining: Double
    let fill: Double
    let skipped: Bool
    let missed: Bool
    private var warning: Color { Color(red: 0.64, green: 0.32, blue: 0.06) }

    private var unfinished: Bool { tracked && expired && completed > 0.5 && remaining > 0.5 && !active && !skipped }

    private var status: String {
        if skipped { return completed > 0.5 ? "\(TimeText.duration(completed)) worked · rest skipped" : "Skipped · no work recorded" }
        if missed && remaining <= 0.5 { return "Missed · paid back later" }
        if remaining <= 0.5 { return "Complete" }
        if paused { return "Paused · \(TimeText.duration(max(0, event.end.timeIntervalSince(.now)))) left" }
        if active { return "Working · \(TimeText.duration(remaining)) planned" }
        if current { return "Ready to start" }
        if expired && completed > 0.5 { return "\(TimeText.duration(completed)) completed · \(TimeText.duration(remaining)) in Time Debt" }
        if expired { return "Missed · \(TimeText.duration(remaining)) in Time Debt" }
        return "\(TimeText.duration(remaining)) left"
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 4).fill(baseColor)
            if tracked && !missed { drainFill }
            HStack(spacing: 0) {
                drainRail
                labels
            }
        }
    }

    private var baseColor: Color {
        missed ? Color(red: 1, green: 0.94, blue: 0.84) : tracked ? Color(red: 0.91, green: 0.92, blue: 0.93) : color.opacity(hovered ? 0.28 : 0.20)
    }

    @ViewBuilder private var drainFill: some View {
        Rectangle()
            .fill(color.opacity(hovered ? 0.38 : 0.30))
            .frame(height: height * fill)
            .animation(.linear(duration: 0.35), value: fill)
        if fill > 0.001 && fill < 0.999 {
            Rectangle()
                .fill(color.opacity(active ? 0.95 : 0.55))
                .frame(height: active ? 2 : 1)
                .shadow(color: active ? color.opacity(0.45) : .clear, radius: 3)
                .offset(y: -height * fill + 1)
                .animation(.linear(duration: 0.35), value: fill)
        }
    }

    @ViewBuilder private var todoBanners: some View {
        let shown = height > 90 ? 3 : 1
        ForEach(todos.prefix(shown), id: \.id) { item in
            HStack(spacing: 4) {
                Button { toggleTodo(item) } label: {
                    Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle").font(.system(size: 9, weight: .semibold))
                }.buttonStyle(.plain).help(item.isCompleted ? "Mark incomplete" : "Complete to-do")
                Text(item.title).font(.system(size: 9.5, weight: .medium)).lineLimit(1).strikethrough(item.isCompleted)
                    .foregroundStyle(item.isCompleted ? .secondary : .primary)
                Spacer(minLength: 0)
                if item.id == todos[min(shown, todos.count) - 1].id && todos.count > shown {
                    Text("+\(todos.count - shown)").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(color)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(color.opacity(0.18), in: RoundedRectangle(cornerRadius: 3))
            .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 2) }
            .clipShape(RoundedRectangle(cornerRadius: 3))
        }
    }

    private var drainRail: some View {
        ZStack(alignment: .bottom) {
            Rectangle().fill(tracked ? Color.black.opacity(0.10) : color.opacity(0.85))
            if missed { Rectangle().fill(warning) }
            else if tracked { Rectangle().fill(color.opacity(0.9)).frame(height: height * fill) }
        }.frame(width: 3)
    }

    private var titleLabel: some View {
            HStack(spacing: 3) {
                if active { Image(systemName: "waveform").font(.system(size: 9)) }
                if missed {
                    Image(systemName: "exclamationmark.circle.fill").font(.system(size: 10)).foregroundStyle(warning)
                }
                if unfinished {
                    Image(systemName: "circle.lefthalf.filled").font(.system(size: 10)).foregroundStyle(color)
                        .help("Unfinished · \(TimeText.duration(completed)) worked · \(TimeText.duration(remaining)) left")
                }
                Text(event.title).font(.system(size: 11, weight: .semibold)).lineLimit(height > 65 ? 2 : 1)
                if tracked && remaining <= 0.5 && !skipped && !missed { Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)) }
                if !todos.isEmpty && height <= 34 { Image(systemName: "checklist").font(.system(size: 9)).foregroundStyle(color) }
            }
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 3) {
            titleLabel
            if unfinished && height > 34 {
                Text("\(TimeText.duration(completed)) worked · \(TimeText.duration(remaining)) left")
                    .font(.system(size: 9, weight: .medium)).foregroundStyle(color).lineLimit(1)
            }
            if !todos.isEmpty && height > (unfinished ? 58 : 34) { todoBanners }
            if missed && height > 42 {
                Text(completed > 0.5 ? "UNFINISHED" : "MISSED")
                    .font(.system(size: 9, weight: .bold)).tracking(0.5)
                    .foregroundStyle(warning)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(warning.opacity(0.10), in: RoundedRectangle(cornerRadius: 3))
            }
            if height > (missed ? 64 : 42) { Text(TimeText.range(previewRange?.lowerBound ?? event.start, previewRange?.upperBound ?? event.end)).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1) }
            if height > (missed ? 108 : 64) && !event.subtitle.isEmpty { Text(event.subtitle).font(.system(size: 10)).lineLimit(1).foregroundStyle(.secondary) }
            if height > (missed ? 130 : 82) && !event.location.isEmpty { Label(event.location, systemImage: "mappin").font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1) }
            if height > (missed ? 78 : 55) && tracked && !unfinished {
                Text(status).font(.system(size: 9, weight: .semibold)).foregroundStyle(missed ? warning : remaining <= 0.5 ? Color.secondary : color)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.top, height < 25 ? 2 : 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// Connected overlap groups use stable lanes, so concurrent blocks remain selectable.
enum EventLayout {
    static func position(_ event: ScheduleEvent, among events: [ScheduleEvent]) -> (index: Int, count: Int) {
        positions(among: events)[event.id] ?? (0, 1)
    }

    static func positions(among events: [ScheduleEvent]) -> [UUID: (index: Int, count: Int)] {
        // Read persisted properties once, rather than on every sort comparison.
        let sorted = events.map { (id: $0.id, start: $0.start, end: $0.end) }
            .sorted { ($0.start, $0.id.uuidString) < ($1.start, $1.id.uuidString) }
        var result: [UUID: (index: Int, count: Int)] = [:]
        var group: [(id: UUID, lane: Int)] = []
        var ends: [Date] = []
        var groupEnd = Date.distantPast
        func finishGroup() {
            for item in group { result[item.id] = (item.lane, max(1, ends.count)) }
        }
        for item in sorted {
            if item.start >= groupEnd {
                finishGroup()
                group.removeAll(keepingCapacity: true)
                ends.removeAll(keepingCapacity: true)
                groupEnd = item.end
            } else {
                groupEnd = max(groupEnd, item.end)
            }
            let lane = ends.firstIndex(where: { $0 <= item.start }) ?? ends.count
            if lane == ends.count { ends.append(item.end) } else { ends[lane] = item.end }
            group.append((item.id, lane))
        }
        finishGroup()
        return result
    }
}

/// Handles both Time Debt drops (schedule a new block) and to-do drops (attach to the block underneath).
struct CalendarDebtDrop: DropDelegate {
    let store: PlannerStore
    let week: Date
    let dayWidth: CGFloat
    @Binding var point: CGPoint?
    let eventAt: (CGPoint) -> ScheduleEvent?
    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: [UTType.utf8PlainText]) }
    func dropEntered(info: DropInfo) {
        point = info.location
        if store.draggingDebtID == nil && store.draggingTodoID == nil, let provider = info.itemProviders(for: [UTType.utf8PlainText]).first {
            _ = provider.loadObject(ofClass: String.self) { value, _ in
                guard let value else { return }
                if value.hasPrefix("commit-debt:"), let id = UUID(uuidString: String(value.dropFirst(12))) {
                    Task { @MainActor in store.draggingDebtID = id }
                } else if value.hasPrefix("commit-todo:"), let id = UUID(uuidString: String(value.dropFirst(12))) {
                    Task { @MainActor in store.draggingTodoID = id }
                }
            }
        }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        point = info.location
        if store.draggingTodoID != nil && eventAt(info.location) == nil { return DropProposal(operation: .forbidden) }
        return DropProposal(operation: .move)
    }
    func dropExited(info: DropInfo) { point = nil }
    func performDrop(info: DropInfo) -> Bool {
        if let id = store.draggingTodoID {
            defer { point = nil; store.draggingTodoID = nil }
            guard let item = store.todos.first(where: { $0.id == id }), let event = eventAt(info.location) else { return false }
            store.assignTodo(item, to: event)
            return true
        }
        defer { point = nil; store.draggingDebtID = nil }
        guard let c = store.commitment(store.draggingDebtID) else { return false }
        let day = max(0, min(6, Int(info.location.x / dayWidth)))
        let minute = max(0, min(1425, CalendarMath.snap(Double(info.location.y / WeekCalendarView.hourHeight) * 60)))
        return store.scheduleDebt(c, start: CalendarMath.date(on: CalendarMath.day(day, from: week), minute: minute), seconds: store.availableDebt(c))
    }
}
