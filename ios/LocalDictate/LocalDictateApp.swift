import SwiftUI
import UIKit

@main
struct LocalDictateApp: App {
    @StateObject private var controller = DictationController.shared
    @StateObject private var models = ModelStore.shared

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
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                    controller.handleDidBecomeActive()
                }
                .onOpenURL { _ in }  // localdictate://open from the Live Activity just opens the app
        }
    }
}
