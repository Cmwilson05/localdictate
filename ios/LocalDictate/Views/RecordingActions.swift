import SwiftUI
import UIKit

/// The actions shared by the list's long-press menu and the recording page:
/// Share, Copy, Save to Note, Retry, Delete (no confirm).
struct RecordingMenuItems: View {
    @EnvironmentObject var controller: DictationController
    let id: String
    let askDelete: () -> Void

    var body: some View {
        let text = controller.composedTranscript(for: id)
        ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
            .disabled(text.isEmpty)
        Button { UIPasteboard.general.string = text } label: { Label("Copy", systemImage: "doc.on.doc") }
            .disabled(text.isEmpty)
        Button { Task { await controller.saveToNote(id) } } label: { Label("Save to Note", systemImage: "note.text.badge.plus") }
            .disabled(text.isEmpty)
        if controller.hasAudio(id) {
            Button { Task { await controller.retry(id) } } label: { Label("Retry", systemImage: "arrow.clockwise") }
                .disabled(controller.retryingID != nil)
        }
        Button(role: .destructive, action: askDelete) { Label("Delete", systemImage: "trash") }
            .disabled(!controller.canDelete(id))
    }
}
