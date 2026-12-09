import SwiftUI
import UIKit

/// The actions shared by the list's long-press menu and the recording page:
/// Copy, Copy with, Share, Share with, Save to Note, Retry, Delete (no confirm).
struct RecordingMenuItems: View {
    @EnvironmentObject var controller: DictationController
    @EnvironmentObject var prompts: PromptStore
    let id: String
    let askDelete: () -> Void

    var body: some View {
        let text = controller.composedTranscript(for: id)
        Button { UIPasteboard.general.string = text } label: { Label("Copy", systemImage: "doc.on.doc") }
            .disabled(text.isEmpty)
        if !prompts.usable.isEmpty {
            Menu {
                ForEach(prompts.usable) { p in
                    Button(p.name) { UIPasteboard.general.string = p.applied(to: text) }
                }
            } label: { Label("Copy with", systemImage: "text.badge.plus") }
                .disabled(text.isEmpty)
        }
        ShareLink(item: text) { Label("Share", systemImage: "square.and.arrow.up") }
            .disabled(text.isEmpty)
        if !prompts.usable.isEmpty {
            Menu {
                ForEach(prompts.usable) { p in
                    ShareLink(item: p.applied(to: text)) { Text(p.name) }
                }
            } label: { Label("Share with", systemImage: "square.and.arrow.up.on.square") }
                .disabled(text.isEmpty)
        }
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

/// The share sheet for a toolbar button whose tap shares and whose hold opens the prompts.
enum ShareSheet {
    @MainActor
    static func present(_ text: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = scenes.flatMap(\.windows).first(where: \.isKeyWindow),
              var top = window.rootViewController else { return }
        while let p = top.presentedViewController { top = p }
        let vc = UIActivityViewController(activityItems: [text], applicationActivities: nil)
        vc.popoverPresentationController?.sourceView = top.view
        top.present(vc, animated: true)
    }
}
