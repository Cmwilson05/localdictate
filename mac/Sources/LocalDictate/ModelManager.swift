import DictateCore
import DictateEngine
import Foundation

/// The one transcription engine of the Mac app. It keeps the model loaded: the user's decision
/// on 12-09, reversing the 10-minute idle unload of D7, after a reload took 30 s.
enum MacEngine {
    static let shared = TranscriptionEngine(unloadDelay: nil)
}

@MainActor
final class ModelManager {
    enum State: Equatable {
        case notDownloaded
        case downloading(Double)
        case verifying
        case loading
        case ready
        case failed(String)
    }

    private(set) var state: State = .notDownloaded {
        didSet {
            guard state != oldValue else { return }
            // Progress ticks are not logged one by one.
            if case .downloading = state, case .downloading = oldValue {} else { Log.write("model: \(state)") }
            onChange?()
        }
    }
    var onChange: (() -> Void)?
    /// Called when the model is ready, so recordings waiting on it can go on.
    var onReady: (() -> Void)?
    /// True while a dictation, a transcription or a Retry is running (keeps the idle unload from arming).
    var dictationActive: () -> Bool = { false }

    private let engine: TranscriptionEngine
    private var downloading = false

    init(engine: TranscriptionEngine = MacEngine.shared) {
        self.engine = engine
    }

    var canRecord: Bool { state == .ready || state == .loading }

    func launch() {
        if ModelLocation.verifiedDirectory(base: Config.modelBase) != nil {
            Task { await load() }
        } else {
            download()
        }
    }

    func download() {
        guard !downloading else { return }
        downloading = true
        state = .downloading(0)
        Task { [self] in
            defer { downloading = false }
            do {
                _ = try await ModelInstaller(base: Config.modelBase).install { [weak self] phase in
                    Task { @MainActor in
                        switch phase {
                        case .downloading(let f): self?.state = .downloading(f)
                        case .verifying: self?.state = .verifying
                        }
                    }
                }
            } catch let error as ModelInstallError {
                state = .failed(error.localizedDescription)
                return
            } catch {
                state = .failed("Model download failed: \(error.localizedDescription)")
                return
            }
            await load()
        }
    }

    /// Loads the model at launch. It stays loaded.
    private func load() async {
        state = .loading
        await engine.setActive(true)
        do {
            try await engine.loadModelsIfNeeded()
        } catch {
            state = .failed("Loading the model failed: \(error.localizedDescription)")
            if !dictationActive() { await engine.setActive(false) }
            return
        }
        state = .ready
        await engine.clearDeferral()
        if !dictationActive() { await engine.setActive(false) }
        onReady?()
    }

    /// If the model isn't loaded when a dictation starts, bring it back. The menu shows "Loading".
    func reloadIfNeeded() {
        guard state == .ready else { return }
        Task {
            if await engine.isLoaded { return }
            state = .loading
            do {
                try await engine.loadModelsIfNeeded()
                state = .ready
            } catch {
                state = .failed("Loading the model failed: \(error.localizedDescription)")
            }
        }
    }
}
