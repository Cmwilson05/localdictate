import Foundation
import SwiftUI

/// The saved prompts for Copy with and Share with, kept in UserDefaults as JSON.
/// Until the list is first edited, it is `Prompt.defaults`.
@MainActor
final class PromptStore: ObservableObject {
    static let shared = PromptStore()
    private static let key = "prompts"

    @Published var prompts: [Prompt] {
        didSet {
            if let data = try? JSONEncoder().encode(prompts) { UserDefaults.standard.set(data, forKey: Self.key) }
        }
    }

    /// The ones the menus show: each has a name and some text.
    var usable: [Prompt] { prompts.filter(\.isUsable) }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([Prompt].self, from: data) {
            prompts = saved
        } else {
            prompts = Prompt.defaults
        }
    }

    /// A binding that looks the prompt up by id each time, so a delete elsewhere can't leave it pointing at the wrong row.
    func binding(_ id: UUID) -> Binding<Prompt> {
        Binding(
            get: { self.prompts.first { $0.id == id } ?? Prompt(id: id, name: "", text: "") },
            set: { new in
                if let i = self.prompts.firstIndex(where: { $0.id == id }) { self.prompts[i] = new }
            })
    }
}
