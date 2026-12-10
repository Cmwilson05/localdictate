import Foundation
import SwiftUI
import UIKit

/// The saved prompts for Copy with and Share with, kept in UserDefaults as JSON.
/// Until the list is first edited, it is `Prompt.defaults`.
///
/// The list can also be shared with the Mac app through a `Prompts.txt` in a folder picked in
/// Files, such as one in iCloud Drive. The folder's own service does the syncing. This store
/// reads the file when the app comes forward and writes it a moment after an edit, and the
/// UserDefaults copy is what the app uses whenever the folder can't be reached.
///
/// The other text files in that folder are prompts too (`PromptFiles`): read with the list, shown
/// after it, and not edited here.
@MainActor
final class PromptStore: ObservableObject {
    static let shared = PromptStore()
    private static let key = "prompts"
    private static let bookmarkKey = "promptsFolderBookmark"
    private static let folderNameKey = "promptsFolderName"

    @Published var prompts: [Prompt] {
        didSet {
            if let data = try? JSONEncoder().encode(prompts) { UserDefaults.standard.set(data, forKey: Self.key) }
            if !takingShared { scheduleSharedWrite() }
        }
    }

    /// The shared folder's name, or nil when the list is this iPhone's alone.
    @Published private(set) var sharedFolderName: String?
    /// Why the shared file couldn't be read or written, shown on the Prompts screen.
    @Published private(set) var shareError: String?

    /// The text files in the shared folder, each a prompt of its own. Kept in a file as well, so
    /// they still work when the folder can't be reached.
    @Published private(set) var filePrompts: [Prompt] = []

    /// The ones the menus show: each has a name and some text. The shared folder's files come last.
    var usable: [Prompt] { prompts.filter(\.isUsable) + filePrompts }

    private var takingShared = false
    private var pendingWrite: Task<Void, Never>?

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([Prompt].self, from: data) {
            prompts = saved
        } else {
            prompts = Prompt.defaults
        }
        if UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil {
            sharedFolderName = UserDefaults.standard.string(forKey: Self.folderNameKey) ?? "Folder"
            if let data = try? Data(contentsOf: Self.filesCache),
               let saved = try? JSONDecoder().decode([Prompt].self, from: data) {
                filePrompts = saved
            }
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

    // MARK: sharing through a folder

    /// Starts sharing through the folder picked in Files. A `Prompts.txt` already there is taken,
    /// with this iPhone's own extras added to it. With none, this iPhone's list becomes the file.
    func share(in picked: URL) async {
        let scoped = picked.startAccessingSecurityScopedResource()
        let bookmark = try? picked.bookmarkData()
        // The name Files shows ("On My iPhone", "iCloud Drive"), not the folder's name on disk.
        let name = (try? picked.resourceValues(forKeys: [.localizedNameKey]).localizedName) ?? picked.lastPathComponent
        if scoped { picked.stopAccessingSecurityScopedResource() }
        guard let bookmark else {
            shareError = "Couldn't keep access to that folder. Pick it again."
            return
        }
        let local = prompts
        do {
            let (list, _) = try await Self.inFolder(bookmark) { try SharedPrompts.link(local: local, folder: $0) }
            UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
            UserDefaults.standard.set(name, forKey: Self.folderNameKey)
            sharedFolderName = name
            shareError = nil
            take(list)
            await refreshFiles(bookmark)
        } catch {
            shareError = "Couldn't share prompts there: \(error.localizedDescription)"
        }
    }

    /// Back to a list of this iPhone's own, as it stands. The shared file stays where it is.
    func stopSharing() {
        pendingWrite?.cancel()
        pendingWrite = nil
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        UserDefaults.standard.removeObject(forKey: Self.folderNameKey)
        sharedFolderName = nil
        shareError = nil
        takeFiles([])   // they belong to the folder, so they go with it
    }

    /// Takes the shared file's list if it differs. Called when the app comes forward and when
    /// the Prompts screen opens. An edit still waiting to be written goes first, so it isn't lost.
    func refreshFromShared() async {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return }
        await refreshFiles(bookmark)
        guard pendingWrite == nil else { return }
        do {
            let (list, fresh) = try await Self.inFolder(bookmark) { try SharedPrompts.read(folder: $0) }
            if let fresh { UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey) }
            shareError = nil
            guard pendingWrite == nil else { return }
            if let list {
                take(list)
            } else {
                await writeShared()   // the file is gone from the folder: put this list back
            }
        } catch {
            shareError = "Couldn't read the shared Prompts.txt, so this iPhone is using its last copy. \(error.localizedDescription)"
        }
    }

    /// Writes an edit that is still waiting, now. Called on leaving the Prompts screen and the app.
    func flushShared() async {
        guard pendingWrite != nil else { return }
        pendingWrite?.cancel()
        pendingWrite = nil
        await writeShared()
    }

    /// The same, held open with a background task so it finishes as the app leaves the screen.
    func flushSharedInBackground() {
        guard pendingWrite != nil else { return }
        var id = UIBackgroundTaskIdentifier.invalid
        id = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(id) }
        Task {
            await flushShared()
            UIApplication.shared.endBackgroundTask(id)
        }
    }

    /// Reads the folder's text files. When the folder can't be listed, the last copies stay.
    private func refreshFiles(_ bookmark: Data) async {
        let old = filePrompts
        guard let (files, _) = try? await Self.inFolder(bookmark, { try PromptFiles.read(folder: $0, keeping: old) }) else { return }
        guard UserDefaults.standard.data(forKey: Self.bookmarkKey) != nil else { return }   // sharing stopped meanwhile
        takeFiles(files)
    }

    private static var filesCache: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PromptFiles.json")
    }

    private func takeFiles(_ files: [Prompt]) {
        guard files != filePrompts else { return }
        filePrompts = files
        let url = Self.filesCache
        if files.isEmpty {
            try? FileManager.default.removeItem(at: url)
        } else {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(files).write(to: url, options: .atomic)
        }
    }

    private func take(_ list: [Prompt]) {
        guard !PromptFile.sameContent(prompts, list) else { return }
        takingShared = true
        prompts = list
        takingShared = false
    }

    /// Typing changes the list on every key, so the file is written once it has been still for a second.
    private func scheduleSharedWrite() {
        guard sharedFolderName != nil else { return }
        pendingWrite?.cancel()
        pendingWrite = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.pendingWrite = nil
            await self.writeShared()
        }
    }

    private func writeShared() async {
        guard let bookmark = UserDefaults.standard.data(forKey: Self.bookmarkKey) else { return }
        let list = prompts
        do {
            let (_, fresh) = try await Self.inFolder(bookmark) { try SharedPrompts.write(list, folder: $0) }
            if let fresh { UserDefaults.standard.set(fresh, forKey: Self.bookmarkKey) }
            shareError = nil
        } catch {
            shareError = "Couldn't write the shared Prompts.txt. \(error.localizedDescription)"
        }
    }

    /// Runs `body` on the bookmarked folder, off the main thread, since a file still in the cloud
    /// is fetched first. Also returns a fresh bookmark when the saved one has gone stale.
    private nonisolated static func inFolder<T: Sendable>(
        _ bookmark: Data, _ body: @escaping @Sendable (URL) throws -> T
    ) async throws -> (T, Data?) {
        try await Task.detached(priority: .userInitiated) {
            var stale = false
            let folder = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            let fresh = stale ? try? folder.bookmarkData() : nil
            return (try body(folder), fresh)
        }.value
    }
}
