import SwiftUI

/// The list behind the Prompts button: add, edit, delete (swipe, no confirm) and reorder.
struct PromptsView: View {
    @EnvironmentObject var store: PromptStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [UUID] = []

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    ForEach(store.prompts) { p in
                        NavigationLink(value: p.id) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.name.isEmpty ? "Untitled" : p.name)
                                Text(p.text.isEmpty ? "No text yet" : p.text)
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                    .onDelete { store.prompts.remove(atOffsets: $0) }
                    .onMove { store.prompts.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("Copy with and Share with put the prompt, a blank line, then the transcript. A prompt needs a name and some text to show in the menus. Save to Note always saves the transcript alone.")
                }
                Section {
                    Button {
                        let p = Prompt(name: "", text: "")
                        store.prompts.append(p)
                        path.append(p.id)
                    } label: {
                        Label("Add Prompt", systemImage: "plus")
                    }
                }
            }
            .navigationTitle("Prompts")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: UUID.self) { id in
                PromptEditor(prompt: store.binding(id))
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }
}

struct PromptEditor: View {
    @Binding var prompt: Prompt

    var body: some View {
        Form {
            Section("Name") {
                TextField("Shown in the menus", text: $prompt.name)
            }
            Section("Text") {
                TextEditor(text: $prompt.text).frame(minHeight: 180)
            }
        }
        .navigationTitle(prompt.name.isEmpty ? "New Prompt" : prompt.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}
