import Foundation

/// UI state for the model: downloads through `ModelInstaller`, then prepares (plan 4.4).
@MainActor
final class ModelStore: ObservableObject {
    enum State: Equatable {
        case notDownloaded
        case downloading(Double)
        case verifying
        case preparing
        case ready
        case failed(String)
    }

    static let shared = ModelStore()
    @Published private(set) var state: State
    private var task: Task<Void, Never>?

    init() {
        state = ModelLocation.verifiedDirectory(base: ModelLocation.defaultBase) != nil ? .ready : .notDownloaded
    }

    var isReady: Bool { state == .ready }

    func startDownload() {
        guard task == nil else { return }
        if ModelLocation.verifiedDirectory(base: ModelLocation.defaultBase) != nil {
            prepareOnly()
            return
        }
        state = .downloading(0)
        task = Task { await self.run() }
    }

    private func prepareOnly() {
        task = Task {
            state = .preparing
            do {
                try await TranscriptionEngine.shared.loadModelsIfNeeded()
                state = .ready
                await TranscriptionEngine.shared.clearDeferral()
                await DictationController.shared.drainPending()
            } catch {
                state = .failed("Preparing the model failed: \(error.localizedDescription)")
            }
            task = nil
        }
    }

    private func run() async {
        defer { task = nil }
        do {
            _ = try await ModelInstaller().install { [weak self] phase in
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
        state = .preparing
        do {
            try await TranscriptionEngine.shared.loadModelsIfNeeded()
            state = .ready
        } catch {
            state = .failed("Preparing the model failed: \(error.localizedDescription)")
            return
        }
        await TranscriptionEngine.shared.clearDeferral()
        await DictationController.shared.drainPending()
    }
}
