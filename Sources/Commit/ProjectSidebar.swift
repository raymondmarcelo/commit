import SwiftUI

struct ProjectSidebar: View {
    let store: PlannerStore
    let manageCategories: () -> Void
    @State private var categoriesExpanded = false
    @State private var creating = false
    @State private var newName = ""
    @State private var renaming: UUID?
    @State private var renameText = ""
    @State private var confirmDelete: Project?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("PROJECTS").font(.system(size: 9, weight: .semibold)).tracking(1.3).foregroundStyle(.tertiary)
                Spacer()
                Button { creating = true; newName = "" } label: { Image(systemName: "plus") }
                    .buttonStyle(.plain).foregroundStyle(.secondary).help("New project")
            }.padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 12)
            ScrollView {
                VStack(spacing: 2) {
                    if creating {
                        HStack(spacing: 8) {
                            Circle().fill(Color(hex: nextColor)).frame(width: 8, height: 8)
                            TextField("Project name", text: $newName, onCommit: commitCreate)
                                .textFieldStyle(.plain).font(.system(size: 12))
                        }
                        .padding(.vertical, 7).padding(.horizontal, 9)
                        .background(.white, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(0.4), lineWidth: 1))
                        .onExitCommand { creating = false; newName = "" }
                    }
                    ForEach(store.projects, id: \.id) { project in
                        row(project)
                    }
                }.padding(.horizontal, 10)
            }
            Divider().padding(.horizontal, 18)
            HStack {
                Button { categoriesExpanded.toggle() } label: {
                    Label("Categories", systemImage: categoriesExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .medium))
                }.buttonStyle(.plain)
                Spacer()
                Button(action: manageCategories) { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.plain).help("Edit categories")
            }.foregroundStyle(.secondary).padding(18)
            if categoriesExpanded {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(store.categories, id: \.id) { category in
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2).fill(Color(hex: category.colorHex).opacity(0.65)).frame(width: 8, height: 8)
                                Text(category.name).font(.system(size: 11)).lineLimit(2)
                                Spacer(minLength: 0)
                                if category.tracksWork { Image(systemName: "timer").font(.system(size: 10)) }
                            }.foregroundStyle(.secondary)
                        }
                    }.padding(.horizontal, 18).padding(.bottom, 18)
                }.frame(maxHeight: 300)
            }
        }
        .frame(width: 180).background(Color(red: 0.965, green: 0.965, blue: 0.956))
        .alert("Delete “\(confirmDelete?.name ?? "")”?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } })) {
            Button("Cancel", role: .cancel) { confirmDelete = nil }
            Button("Delete", role: .destructive) {
                if let project = confirmDelete { store.deleteProject(project) }
                confirmDelete = nil
            }
        } message: { Text("This removes all its schedule blocks, commitments, to-dos, and templates. This can't be undone.") }
    }
    private func row(_ project: Project) -> some View {
        let selected = store.activeProjectID == project.id
        return Group {
            if renaming == project.id {
                TextField("Name", text: $renameText, onCommit: { store.renameProject(project, to: renameText); renaming = nil })
                    .textFieldStyle(.plain).padding(.vertical, 7).padding(.horizontal, 9)
            } else {
                HStack(spacing: 8) {
                    Circle().fill(Color(hex: project.colorHex)).frame(width: 8, height: 8)
                    Text(project.name).font(.system(size: 12, weight: selected ? .semibold : .regular)).lineLimit(1)
                    Spacer(minLength: 0)
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        Text(TimeText.duration(store.trackedSeconds(for: project, at: timeline.date)))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 7).padding(.horizontal, 9)
                .background(selected ? Color.black.opacity(0.06) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
                .onTapGesture { store.selectProject(project) }
                .contextMenu {
                    Button("Rename…") { renameText = project.name; renaming = project.id }
                    Button("Delete…", role: .destructive) { confirmDelete = project }.disabled(store.projects.count <= 1)
                }
            }
        }
    }
    private var palette: [String] { ["548FD0", "9275C6", "D7809A", "8BAE70", "D3A653", "67A4A8"] }
    private var nextColor: String { palette[store.projects.count % palette.count] }
    private func commitCreate() {
        guard !newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if store.createProject(name: newName, colorHex: nextColor) != nil { creating = false; newName = "" }
    }
}
