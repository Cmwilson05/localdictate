import ActivityKit
import SwiftUI
import WidgetKit

struct DictationLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DictationActivityAttributes.self) { _ in
            Text("LocalDictate")
        } dynamicIsland: { _ in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { Text("LocalDictate") }
            } compactLeading: {
                Image(systemName: "mic.fill")
            } compactTrailing: {
                Text("")
            } minimal: {
                Image(systemName: "mic.fill")
            }
        }
    }
}
