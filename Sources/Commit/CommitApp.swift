import SwiftUI
import SwiftData
import AppKit

@main
struct CommitApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let container: ModelContainer?
    private let startupError: String?
    init() {
        do {
            let schema = Schema([TodoItem.self, Project.self, Category.self, ScheduleEvent.self, WorkCommitment.self, WorkSession.self, RecurrenceRule.self, PlannerSettings.self, WeekTemplate.self, TemplateBlock.self, Goal.self])
            let root: URL
            if CommandLine.arguments.contains("--preview") {
                root = FileManager.default.temporaryDirectory.appendingPathComponent("CommitPreview")
            } else if let override = ProcessInfo.processInfo.environment["COMMIT_DATA_DIR"] {
                root = URL(fileURLWithPath: override, isDirectory: true)
            } else {
                root = URL.applicationSupportDirectory.appending(path: "Commit", directoryHint: .isDirectory)
            }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let configuration = ModelConfiguration("Commit", schema: schema, url: root.appending(path: "Commit.store"), cloudKitDatabase: .none)
            container = try ModelContainer(for: schema, configurations: [configuration]); startupError = nil
        } catch { container = nil; startupError = error.localizedDescription }
    }
    var body: some Scene {
        Window("Commit", id: "planner") {
            Group {
                if let container { PlannerRoot(container: container) }
                else {
                    ContentUnavailableView {
                        Label("Your planner couldn’t open", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text(startupError ?? "Unknown storage error")
                        Text("Your saved data has not been replaced. Quit and reopen after checking disk access.")
                    }
                }
            }
            .frame(minWidth: 1080, minHeight: 650).preferredColorScheme(.light)
        }
        .defaultSize(width: 1380, height: 900)
        .windowStyle(.titleBar)
        .commands {
            PlannerUndoCommands()
            CommandGroup(replacing: .newItem) {
                Button("New Schedule Block") { NotificationCenter.default.post(name: .newScheduleBlock, object: nil) }.keyboardShortcut("n")
            }
            CommandMenu("Schedule") {
                Button("Today") { NotificationCenter.default.post(name: .showToday, object: nil) }.keyboardShortcut("t")
                Button("Start Timer…") { NotificationCenter.default.post(name: .startWorkTimer, object: nil) }.keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Pause / Resume Timer") { NotificationCenter.default.post(name: .pauseWorkTimer, object: nil) }.keyboardShortcut("p", modifiers: [.command, .shift])
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) { NSApp.setActivationPolicy(.regular); NSApp.activate(ignoringOtherApps: true) }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

extension Notification.Name {
    static let newScheduleBlock = Notification.Name("commit.newBlock")
    static let showToday = Notification.Name("commit.today")
    static let startWorkTimer = Notification.Name("commit.startTimer")
    static let pauseWorkTimer = Notification.Name("commit.pauseTimer")
}

struct PlannerRoot: View {
    @State private var store: PlannerStore
    init(container: ModelContainer) {
        let value = PlannerStore(context: container.mainContext)
        if CommandLine.arguments.contains("--preview") { PreviewFixtures.populate(value) }
        _store = State(initialValue: value)
    }
    var body: some View {
        PlannerView(store: store).focusedSceneValue(\.plannerUndoStore, store)
    }
}

private struct PlannerUndoStoreKey: FocusedValueKey {
    typealias Value = PlannerStore
}
extension FocusedValues {
    fileprivate var plannerUndoStore: PlannerStore? {
        get { self[PlannerUndoStoreKey.self] }
        set { self[PlannerUndoStoreKey.self] = newValue }
    }
}

private struct PlannerUndoCommands: Commands {
    @FocusedValue(\.plannerUndoStore) private var store
    private var textEditor: NSTextView? { NSApp.keyWindow?.firstResponder as? NSTextView }
    private var manager: UndoManager? {
        _ = store?.revision
        return textEditor?.undoManager ?? store?.undoManager
    }
    var body: some Commands {
        CommandGroup(replacing: .undoRedo) {
            Button(manager?.undoMenuItemTitle ?? "Undo") {
                if let editor = textEditor { editor.undoManager?.undo() }
                else { store?.undoLastChange() }
            }
            .keyboardShortcut("z", modifiers: .command)
            .disabled(manager?.canUndo != true || (textEditor == nil && store?.activeSession != nil))
            Button(manager?.redoMenuItemTitle ?? "Redo") {
                if let editor = textEditor { editor.undoManager?.redo() }
                else { store?.redoLastChange() }
            }
            .keyboardShortcut("z", modifiers: [.command, .shift])
            .disabled(manager?.canRedo != true || (textEditor == nil && store?.activeSession != nil))
        }
    }
}
