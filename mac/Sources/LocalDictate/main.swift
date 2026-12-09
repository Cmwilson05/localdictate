import AppKit

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate

    signal(SIGTERM, SIG_IGN)
    signal(SIGINT, SIG_IGN)
    var sources: [DispatchSourceSignal] = []
    for sig in [SIGTERM, SIGINT] {
        let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
        src.setEventHandler {
            Log.write("signal \(sig) received")
            Task { @MainActor in
                await delegate.shutdown()
                exit(0)
            }
        }
        src.resume()
        sources.append(src)
    }

    app.run()
    withExtendedLifetime(sources) {}
}
