import SwiftUI
import UIKit

struct RecordingDetailView: View {
    @EnvironmentObject var controller: DictationController
    let id: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let rec = controller.recording(id)
        let current = controller.currentText(for: id)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let rec {
                    Text("\(rec.status.rawValue) - \(RecordingRowView.duration(rec.durationSeconds))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if current.text.isEmpty {
                    Text("No text yet.").foregroundStyle(.secondary)
                } else {
                    Text(current.text).textSelection(.enabled)
                }
                if let line = current.statusLine {
                    Text(line).font(.footnote).foregroundStyle(.orange).textSelection(.enabled)
                }
                if let note = controller.audioNote(for: id) {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                if let m = controller.message { Text(m).font(.footnote).foregroundStyle(.red) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle(rec.map { Text($0.createdAt, format: .dateTime.month().day().hour().minute()) } ?? Text("Recording"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                let text = controller.composedTranscript(for: id)
                Button { UIPasteboard.general.string = text } label: { Label("Copy", systemImage: "doc.on.doc") }
                    .disabled(text.isEmpty)
                Spacer()
                ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
                    .disabled(text.isEmpty)
                Spacer()
                Button { Task { await controller.saveToNote(id) } } label: { Label("Save to Note", systemImage: "note.text.badge.plus") }
                    .disabled(text.isEmpty)
                Spacer()
                if controller.retryingID == id {
                    ProgressView()
                } else if controller.hasAudio(id) {
                    Button { Task { await controller.retry(id) } } label: { Label("Retry", systemImage: "arrow.clockwise") }
                        .disabled(controller.retryingID != nil)
                }
                Spacer()
                Button(role: .destructive) { controller.delete(id); dismiss() } label: { Label("Delete", systemImage: "trash") }
                    .disabled(!controller.canDelete(id))
            }
        }
    }
}
