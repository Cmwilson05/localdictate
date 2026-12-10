import SwiftUI
import UniformTypeIdentifiers

/// The list behind the Prompts button: add, edit, delete (swipe, no confirm) and reorder.
struct PromptsView: View {
    @EnvironmentObject var store: PromptStore
    @Environment(\.dismiss) private var dismiss
    @State private var path: [UUID] = []
    @State private var pickingFolder = false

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
                    Text("Copy with and Share with put the prompt, a blank line, then the transcript. A prompt needs a name and some text to show in the menus.")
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
                Section {
                    if let folder = store.sharedFolderName {
                        LabeledContent("Shared Folder", value: folder)
                        Button("Stop Sharing", role: .destructive) { store.stopSharing() }
                    } else {
                        Button {
                            pickingFolder = true
                        } label: {
                            Label("Share Prompts in a Folder...", systemImage: "folder")
                        }
                    }
                } header: {
                    Text("Sharing")
                } footer: {
                    if let error = store.shareError {
                        Text(error).foregroundStyle(.red)
                    } else {
                        Text("Keeps this list in a Prompts.txt file in a folder you pick, such as a LocalDictate folder in iCloud Drive, so the Mac app can use the same list. Whatever syncs that folder stores the prompt text. Transcripts never go there.")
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
            .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
                if case .success(let folder) = result { Task { await store.share(in: folder) } }
            }
            .task { await store.refreshFromShared() }
            .onDisappear { Task { await store.flushShared() } }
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
