import SwiftUI
import UIKit

struct RecordingDetailView: View {
    @EnvironmentObject var controller: DictationController
    let id: String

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
                if let m = controller.message { Text(m).font(.footnote).foregroundStyle(.red) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
        .navigationTitle(rec.map { Text($0.createdAt, format: .dateTime.month().day().hour().minute()) } ?? Text("Recording"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .bottomBar) {
                Button("Copy") { UIPasteboard.general.string = current.text }
                    .disabled(current.text.isEmpty)
                Spacer()
                if controller.retryingID == id {
                    ProgressView()
                } else {
                    Button("Retry") { Task { await controller.retry(id) } }
                }
            }
        }
    }
}
