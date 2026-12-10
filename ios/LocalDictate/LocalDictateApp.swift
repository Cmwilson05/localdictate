import SwiftUI
import UIKit

@main
struct LocalDictateApp: App {
    @StateObject private var controller = DictationController.shared
    @StateObject private var models = ModelStore.shared
    @StateObject private var prompts = PromptStore.shared

    init() {
        DictationController.shared.bootstrap()
        #if DEBUG
        DebugLaunch.run()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(controller)
                .environmentObject(models)
                .environmentObject(prompts)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    controller.handleDidBecomeActive()
                    Task { await prompts.refreshFromShared() }   // a shared Prompts.txt the Mac may have changed
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                    prompts.flushSharedInBackground()
                }
                .onOpenURL { _ in }  // localdictate://open from the Live Activity just opens the app
        }
    }
}
