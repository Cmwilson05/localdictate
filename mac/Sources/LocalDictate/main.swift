import AppKit

// A first argument starting with "--" runs a test mode with no UI (see CLI.swift).
if CommandLine.arguments.count > 1, CommandLine.arguments[1].hasPrefix("--") {
    Config.cliMode = true
    Log.toStderr = true
    let args = Array(CommandLine.arguments.dropFirst())
    Task { @MainActor in exit(await CLI.run(args)) }
    RunLoop.main.run()
}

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
