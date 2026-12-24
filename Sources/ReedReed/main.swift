import AppKit
import ReedKit

@MainActor
private func runRefineReed() {
    let arguments = CommandLine.arguments
    if let probeIndex = arguments.firstIndex(of: "--idle-probe") {
        let outputPath = arguments.count > probeIndex + 1 ? arguments[probeIndex + 1] : "idle-rss.json"
        let seconds = arguments.count > probeIndex + 2 ? (Double(arguments[probeIndex + 2]) ?? 1.5) : 1.5
        let app = NSApplication.shared
        app.setActivationPolicy(ReedAppPresentation.activationPolicy(isProbe: true))
        let delegate = ReedAppDelegate(probeMode: true, probeOutputPath: outputPath, probeSeconds: seconds)
        app.delegate = delegate
        app.run()
        exit(0)
    }

    if let probeIndex = arguments.firstIndex(of: "--paste-probe") {
        let outputPath = arguments.count > probeIndex + 1 ? arguments[probeIndex + 1] : "paste-probe.json"
        let app = NSApplication.shared
        app.setActivationPolicy(ReedAppPresentation.activationPolicy(isProbe: false))
        let delegate = ReedPasteProbeDelegate(outputPath: outputPath)
        app.delegate = delegate
        app.run()
        exit(0)
    }

    let app = NSApplication.shared
    app.setActivationPolicy(ReedAppPresentation.activationPolicy(isProbe: false))
    let delegate = ReedAppDelegate()
    app.delegate = delegate
    ReedMainMenu.install(on: app, settingsTarget: delegate)
    app.run()
}

MainActor.assumeIsolated {
    runRefineReed()
}
