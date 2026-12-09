import AppIntents

struct LocalDictateShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartDictation(),
            phrases: ["Start dictation in \(.applicationName)"],
            shortTitle: "Start Dictation",
            systemImageName: "mic.fill"
        )
        AppShortcut(
            intent: StopDictation(),
            phrases: ["Stop dictation in \(.applicationName)"],
            shortTitle: "Stop Dictation",
            systemImageName: "stop.fill"
        )
    }
}
