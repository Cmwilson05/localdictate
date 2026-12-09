import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

private func clock(_ seconds: Double) -> String {
    let t = Int(max(0, seconds))
    if t >= 3600 { return String(format: "%d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60) }
    return String(format: "%d:%02d", t / 60, t % 60)
}

/// The running timer while recording (counts up from `runningSince`), a static duration otherwise.
private struct ElapsedView: View {
    let state: DictationActivityAttributes.State

    var body: some View {
        if state.phase == .recording, let since = state.runningSince {
            Text(timerInterval: since...Date.distantFuture, countsDown: false)
                .monospacedDigit()
                .frame(maxWidth: 70, alignment: .trailing)
        } else {
            Text(clock(state.accumulatedSeconds)).monospacedDigit()
        }
    }
}

/// Lock screen content, reused in the expanded Dynamic Island.
private struct DictationActivityView: View {
    let state: DictationActivityAttributes.State

    var body: some View {
        switch state.phase {
        case .recording:
            HStack {
                Image(systemName: "mic.fill").foregroundStyle(.red)
                Text("Recording").font(.headline)
                Spacer()
                ElapsedView(state: state).font(.title3)
                Button(intent: StopFromLiveActivity()) { Label("Stop", systemImage: "stop.fill") }
                    .buttonStyle(.borderedProminent).tint(.red)
            }
        case .paused:
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: "pause.fill").foregroundStyle(.orange)
                    Text("Paused - \(state.pausedReason ?? "interrupted")").font(.headline)
                    Spacer()
                    ElapsedView(state: state)
                }
                HStack {
                    Button(intent: ResumeDictation()) { Label("Resume", systemImage: "mic.fill") }
                        .buttonStyle(.borderedProminent)
                    Button(intent: StopFromLiveActivity()) { Label("Stop", systemImage: "stop.fill") }
                        .buttonStyle(.bordered)
                }
            }
        case .finishing:
            HStack {
                Image(systemName: "text.badge.checkmark")
                Text("Transcribing \(state.piecesDone) of \(state.piecesTotal)").font(.headline)
                Spacer()
            }
        case .done:
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Saved - tap to open").font(.headline)
                Spacer()
            }
        }
    }
}

struct DictationLiveActivity: Widget {
    private static let openURL = URL(string: "localdictate://open")!

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DictationActivityAttributes.self) { context in
            DictationActivityView(state: context.state)
                .padding()
                .widgetURL(Self.openURL)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    DictationActivityView(state: context.state)
                }
            } compactLeading: {
                Image(systemName: "mic.fill")
                    .foregroundStyle(context.state.phase == .paused ? Color.orange : Color.red)
            } compactTrailing: {
                switch context.state.phase {
                case .recording: ElapsedView(state: context.state)
                case .paused: Text("II")
                case .finishing: Text("\(context.state.piecesDone)/\(context.state.piecesTotal)")
                case .done: Image(systemName: "checkmark")
                }
            } minimal: {
                Image(systemName: "mic.fill")
                    .foregroundStyle(context.state.phase == .paused ? Color.orange : Color.red)
            }
            .widgetURL(Self.openURL)
        }
    }
}
