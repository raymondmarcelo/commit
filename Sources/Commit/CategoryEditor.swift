import SwiftUI

struct CategoryEditor: View {
    let store: PlannerStore
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var name = ""
    @State private var color = Color(hex: "548FD0")
    @State private var tracks = false
    @State private var creating = false
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text("Categories").font(.headline); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }.padding(20)
            Divider()
            HStack(spacing: 0) {
                VStack(spacing: 0) {
                    List(selection: $selected) {
                        ForEach(store.categories, id: \.id) { category in
                            HStack {
                                Circle().fill(Color(hex: category.colorHex)).frame(width: 9, height: 9); Text(category.name); Spacer()
                                if category.tracksWork { Image(systemName: "timer").foregroundStyle(.secondary) }
                            }.tag(category.id)
                        }
                    }.onChange(of: selected) { _, id in load(id) }
                    HStack {
                        Button { selected = nil; creating = true; name = ""; color = Color(hex: "548FD0"); tracks = false } label: { Image(systemName: "plus") }
                        Button {
                            if let category = store.category(selected) { store.deleteCategory(category); selected = store.categories.first?.id; load(selected) }
                        } label: { Image(systemName: "minus") }.disabled(selected == nil)
                        Spacer()
                    }.padding(12)
                }.frame(width: 210)
                Divider()
                VStack(alignment: .leading, spacing: 18) {
                    Text(creating ? "New Category" : "Category Details").font(.title3).fontWeight(.semibold)
                    TextField("Name", text: $name)
                    ColorPicker("Block color", selection: $color, supportsOpacity: false)
                    Toggle("Track work with the timer", isOn: $tracks)
                    Text("Tracking applies to new blocks. Existing commitments and recorded work are preserved when a category changes or is deleted.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Save Category") { saveCategory() }
                        .buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.padding(24).frame(width: 300)
            }.frame(height: 355)
        }.onAppear { selected = store.categories.first?.id; load(selected); if selected == nil { creating = true } }
    }
    private func saveCategory() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let category: Category
        if let existing = store.category(selected), !creating {
            category = existing; category.name = trimmed; category.colorHex = color.hex; category.tracksWork = tracks
        } else {
            category = Category(name: trimmed, colorHex: color.hex, tracksWork: tracks, order: (store.categories.map(\.order).max() ?? -1) + 1)
            store.context.insert(category); selected = category.id
        }
        store.save(); creating = false
    }
    private func load(_ id: UUID?) {
        guard let category = store.category(id) else { return }
        creating = false; name = category.name; color = Color(hex: category.colorHex); tracks = category.tracksWork
    }
}
