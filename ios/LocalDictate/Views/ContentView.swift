import SwiftUI

struct ContentView: View {
    @EnvironmentObject var controller: DictationController
    @EnvironmentObject var models: ModelStore
    @EnvironmentObject var prompts: PromptStore
    @State private var confirmClear = false
    @State private var showPrompts = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            List {
                Section("Model") { modelRow }
                Section {
                    recordButton
                    if !controller.micPermissionGranted {
                        Button("Allow microphone") { Task { await controller.requestMicrophone() } }
                    }
                    if let m = controller.message { Text(m).font(.footnote).foregroundStyle(.red) }
                }
                Section("Recordings") {
                    if controller.rows.isEmpty {
                        Text("Nothing recorded yet.").foregroundStyle(.secondary)
                    }
                    ForEach(controller.rows) { row in
                        NavigationLink(value: row.id) { RecordingRowView(row: row) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                // No confirm (his call, 12-09): a swipe deletes at once.
                                Button(role: .destructive) { controller.delete(row.id) } label: { Label("Delete", systemImage: "trash") }
                                    .disabled(!controller.canDelete(row.id))
                            }
                            .swipeActions(edge: .leading, allowsFullSwipe: !row.firstLine.isEmpty) {
                                // A swipe right shares what Share in the long-press menu shares, with no prompt
                                // (his ask, 12-10). Off while the row has no transcript text: the grey is set by
                                // hand because a disabled swipe button keeps its tint, and the full swipe is off
                                // because one on a disabled button leaves the row stretched open.
                                Button { ShareSheet.present(controller.composedTranscript(for: row.id)) } label: {
                                    Label("Share", systemImage: "square.and.arrow.up")
                                }
                                .tint(row.firstLine.isEmpty ? .gray : .blue)
                                .disabled(row.firstLine.isEmpty)
                            }
                            .contextMenu {
                                RecordingMenuItems(id: row.id) { controller.delete(row.id) }
                            }
                    }
                }
            }
            .navigationTitle("LocalDictate")
            .toolbar {
                ToolbarItemGroup(placement: .topBarLeading) {
                    Button { showPrompts = true } label: { Label("Prompts", systemImage: "text.badge.plus") }
                    Button { showSettings = true } label: { Label("Settings", systemImage: "gearshape") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear All", role: .destructive) { confirmClear = true }
                        .disabled(controller.clearableCount == 0)
                }
            }
            .sheet(isPresented: $showPrompts, onDismiss: {
                // An added prompt left blank isn't worth keeping.
                prompts.prompts.removeAll { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && $0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            }) {
                PromptsView().environmentObject(prompts)
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .confirmationDialog("Delete all \(controller.clearableCount) recording\(controller.clearableCount == 1 ? "" : "s")?",
                                isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Delete All", role: .destructive) { controller.clearAll() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Transcripts and any audio still kept are deleted. This can't be undone.")
            }
            .navigationDestination(for: String.self) { id in RecordingDetailView(id: id) }
        }
        .onAppear { controller.refreshRows() }
    }

    @ViewBuilder private var modelRow: some View {
        switch models.state {
        case .notDownloaded:
            Button("Download model (about 530 MB)") { models.startDownload() }
        case .downloading(let p):
            VStack(alignment: .leading) {
                Text("Downloading \(Int(p * 100))%")
                ProgressView(value: p)
            }
        case .verifying:
            Label("Verifying", systemImage: "checkmark.shield")
        case .preparing:
            Label("Preparing model (first time only, up to about a minute)", systemImage: "gearshape")
        case .ready:
            Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let m):
            VStack(alignment: .leading) {
                Text(m).foregroundStyle(.red)
                Button("Retry") { models.startDownload() }
            }
        }
    }

    @ViewBuilder private var recordButton: some View {
        let live = controller.state.isRecordingOrPaused
        Button {
            Task { if live { await controller.stop(source: .app) } else { await controller.startFromUI() } }
        } label: {
            HStack {
                Spacer()
                Label(live ? "Stop" : "Record", systemImage: live ? "stop.circle.fill" : "mic.circle.fill")
                    .font(.title2.weight(.semibold))
                Spacer()
            }
            .padding(.vertical, 10)
        }
        .tint(live ? .red : .accentColor)
        .buttonStyle(.borderedProminent)
        .listRowInsets(EdgeInsets())
        .disabled(controller.state == .starting || controller.state == .stopping)
        if let since = controller.recordingSince {
            HStack(spacing: 4) {
                Text("Recording")
                Text(timerInterval: since...Date.distantFuture, countsDown: false).monospacedDigit()
            }
            .font(.subheadline).foregroundStyle(.red)
        }
        if case .paused(let reason) = controller.state {
            Text("Paused at \(RecordingRowView.duration(controller.pausedAt)): \(reason)").font(.footnote).foregroundStyle(.orange)
        }
    }
}

struct RecordingRowView: View {
    let row: RecordingRow

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(row.createdAt, format: .dateTime.month().day().hour().minute()).font(.headline)
                Spacer()
                Text(Self.duration(row.duration)).font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
            }
            Text(row.status.rawValue).font(.caption).foregroundStyle(.secondary)
            if !row.firstLine.isEmpty {
                Text(row.firstLine).font(.subheadline).lineLimit(2)
            }
        }
    }

    static func duration(_ s: Double) -> String {
        let t = Int(s)
        if t >= 3600 { return String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) }
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}
