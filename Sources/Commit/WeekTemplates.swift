import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct ImportTemplateView: View {
    let store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var fileURL: URL?
    @State private var errorText: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Import Template from CSV").font(.title3).fontWeight(.semibold)
            VStack(alignment: .leading, spacing: 8) {
                Text("First row is a header and is skipped. Columns, in order:")
                    .font(.callout).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 3) {
                    formatRow("Day", "Full weekday name — Monday…Sunday")
                    formatRow("Name", "Block title (required)")
                    formatRow("Subtitle", "Optional, not imported")
                    formatRow("Time", "h:mm AM/PM-h:mm AM/PM, e.g. 9:00 AM-10:30 AM")
                    formatRow("Category", "Reuses a category with this name if one exists")
                    formatRow("Color", "Used only when Category is new; unrecognized names default to gray")
                    formatRow("Track time", "Yes to enable the timer, blank otherwise")
                }
                Text("Day,Name,Subtitle,Time,Category,Color,Track time\nMonday,Deep work,,8:00 AM-11:00 AM,Deep work,Navy blue,Yes")
                    .font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                    .padding(8).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 6))
            }
            HStack {
                Button("Choose CSV File…", action: chooseFile)
                Text(fileURL?.lastPathComponent ?? "No file chosen").font(.callout).foregroundStyle(.secondary)
            }
            TextField("Template name", text: $name)
            if let errorText { Text(errorText).font(.caption).foregroundStyle(.red) }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Import", action: doImport).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(fileURL == nil || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 460)
    }
    private func formatRow(_ column: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(column).font(.system(size: 11, weight: .semibold)).frame(width: 68, alignment: .leading)
            Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }
    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url {
            fileURL = url
            if name.isEmpty { name = url.deletingPathExtension().lastPathComponent }
        }
    }
    private func doImport() {
        guard let fileURL, let text = try? String(contentsOf: fileURL, encoding: .utf8) else {
            errorText = "Couldn't read that file."; return
        }
        if store.importTemplate(name: name, csvText: text) != nil { dismiss() }
        else { errorText = store.errorMessage ?? "Import failed." }
    }
}

struct SaveTemplateView: View {
    let store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    private var blockCount: Int { store.eventsInWeek(store.week).count }
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Save This Week as a Template").font(.title3).fontWeight(.semibold)
            Text(blockCount == 0 ? "This week has no blocks yet." : "Captures \(blockCount) block\(blockCount == 1 ? "" : "s") by day and time. Dates aren't saved, so you can apply it to any week.")
                .font(.callout).foregroundStyle(.secondary)
            TextField("Template name", text: $name)
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save Template") {
                    if store.saveCurrentWeekAsTemplate(name: name) != nil { dismiss() }
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || blockCount == 0)
            }
        }.padding(24).frame(width: 380)
    }
}

struct TemplateManagerView: View {
    let store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var name = ""
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("Week Templates").font(.headline); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }.padding(20)
            Divider()
            HStack(spacing: 0) {
                List(selection: $selected) {
                    ForEach(store.templates, id: \.id) { template in
                        HStack {
                            Image(systemName: "rectangle.stack").foregroundStyle(.secondary)
                            Text(template.name)
                            Spacer()
                            Text("\(store.blocks(for: template).count)").font(.caption).foregroundStyle(.tertiary)
                        }.tag(template.id)
                    }
                }.onChange(of: selected) { _, id in load(id) }
                    .frame(width: 220)
                Divider()
                VStack(alignment: .leading, spacing: 16) {
                    if let template = store.templates.first(where: { $0.id == selected }) {
                        Text("Template Details").font(.title3).fontWeight(.semibold)
                        TextField("Name", text: $name)
                        Text("\(store.blocks(for: template).count) block\(store.blocks(for: template).count == 1 ? "" : "s"), created \(template.createdAt.formatted(date: .abbreviated, time: .omitted)).")
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        HStack {
                            Button("Delete Template", role: .destructive) {
                                store.deleteTemplate(template); selected = store.templates.first?.id; load(selected)
                            }
                            Spacer()
                            Button("Rename") { store.renameTemplate(template, to: name) }
                                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name == template.name)
                        }
                    } else {
                        Spacer()
                        Text("No templates yet. Save a week from the Template menu to create one.")
                            .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .center)
                        Spacer()
                    }
                }.padding(24).frame(width: 300)
            }.frame(height: 320)
        }.onAppear { selected = store.templates.first?.id; load(selected) }
    }
    private func load(_ id: UUID?) {
        guard let template = store.templates.first(where: { $0.id == id }) else { name = ""; return }
        name = template.name
    }
}
