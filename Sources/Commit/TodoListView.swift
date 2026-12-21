import SwiftUI

struct TodoListView: View {
    let store: PlannerStore
    @State private var title = ""
    @State private var editingID: UUID?
    @State private var editingTitle = ""
    @FocusState private var editorFocused: Bool

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let items = store.visibleTodosToday(at: timeline.date)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("To-do", systemImage: "checklist").font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("\(items.filter { $0.isCompleted }.count)/\(items.count)")
                        .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                }
                Picker("Show to-dos", selection: Binding(get: { store.showsTodosDaily }, set: { store.setShowsTodosDaily($0) })) {
                    Text("Today").tag(true)
                    Text("All").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
                HStack(spacing: 6) {
                    TextField("Add a to-do…", text: $title).textFieldStyle(.plain)
                        .onSubmit { add() }
                    Button { add() } label: { Image(systemName: "plus.circle.fill") }
                        .buttonStyle(.plain).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .help("Add a to-do for today")
                }.font(.system(size: 12)).padding(9)
                    .background(.white, in: RoundedRectangle(cornerRadius: 6))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if items.isEmpty {
                            Text(store.showsTodosDaily ? "A fresh list for today." : "Your to-dos will appear here.")
                                .font(.system(size: 11)).foregroundStyle(.secondary).padding(.vertical, 10)
                        }
                        ForEach(items, id: \.id) { item in
                            HStack(alignment: .top, spacing: 8) {
                                Button { store.toggleTodo(item) } label: {
                                    Image(systemName: item.isCompleted ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(item.isCompleted ? Color.accentColor : Color.secondary)
                                }.buttonStyle(.plain).accessibilityLabel(item.isCompleted ? "Mark incomplete" : "Complete to-do")
                                VStack(alignment: .leading, spacing: 3) {
                                    if editingID == item.id {
                                        TextField("To-do", text: $editingTitle, axis: .vertical)
                                            .textFieldStyle(.plain).focused($editorFocused)
                                            .onSubmit { commitEdit(item) }
                                            .onExitCommand { editingID = nil }
                                            .onChange(of: editorFocused) { _, focused in if !focused { commitEdit(item) } }
                                    } else {
                                        Text(item.title).strikethrough(item.isCompleted)
                                            .foregroundStyle(item.isCompleted ? .secondary : .primary)
                                            .fixedSize(horizontal: false, vertical: true)
                                            .onTapGesture(count: 2) { beginEdit(item) }
                                    }
                                    if let event = store.event(for: item) {
                                        Label("\(event.title) · \(TimeText.range(event.start, event.end))", systemImage: "calendar")
                                            .font(.system(size: 10)).foregroundStyle(store.color(event)).lineLimit(1)
                                    }
                                    if !store.showsTodosDaily {
                                        Text(item.day.formatted(date: .abbreviated, time: .omitted))
                                            .font(.system(size: 10)).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }.font(.system(size: 12))
                            .contentShape(Rectangle())
                            .help("Double-click to edit · drag onto a calendar block to attach it")
                            .onDrag {
                                store.draggingDebtID = nil
                                store.draggingTodoID = item.id
                                return NSItemProvider(object: "commit-todo:\(item.id.uuidString)" as NSString)
                            } preview: {
                                Label(item.title, systemImage: "checklist").font(.system(size: 11, weight: .medium))
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                            }
                            .contextMenu {
                                Button("Edit") { beginEdit(item) }
                                Button(item.isCompleted ? "Mark Incomplete" : "Mark Complete") { store.toggleTodo(item) }
                                if item.eventID != nil { Button("Detach from Block") { store.assignTodo(item, to: nil) } }
                                Button("Delete To-Do", role: .destructive) { store.deleteTodo(item) }
                            }
                        }
                    }.padding(.vertical, 2)
                }.frame(minHeight: 70, maxHeight: 210)
            }.padding(22)
        }
    }
    private func beginEdit(_ item: TodoItem) {
        editingTitle = item.title
        editingID = item.id
        DispatchQueue.main.async { editorFocused = true }
    }
    private func commitEdit(_ item: TodoItem) {
        guard editingID == item.id else { return }
        // An emptied title keeps the old one rather than deleting the to-do.
        store.renameTodo(item, to: editingTitle)
        editingID = nil
    }
    private func add() {
        if store.addTodoToday(title: title) { title = "" }
    }
}
