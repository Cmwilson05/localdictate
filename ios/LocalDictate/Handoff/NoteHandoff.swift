import UIKit

/// Puts the text on the clipboard and runs the "LocalDictate to Note" shortcut with it (plan 4.8).
enum NoteHandoff {
    static let shortcutName = "LocalDictate to Note"

    static var url: URL {
        URL(string: "shortcuts://run-shortcut?name=LocalDictate%20to%20Note&input=clipboard")!
    }

    /// Returns a notice to show when the shortcut could not be opened, nil otherwise.
    @MainActor
    static func perform(text: String) async -> String? {
        UIPasteboard.general.string = text
        let opened = await UIApplication.shared.open(url)
        return opened ? nil : "Shortcut '\(shortcutName)' not found. The text is on the clipboard."
    }
}
