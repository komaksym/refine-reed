# Clean-room pure SwiftPM native macOS 14+ app

We are building a clean-room native macOS 14+ desktop app managed purely with Swift Package Manager (SwiftPM), targeting `<50 MB` idle RAM with no Xcode project files, Sparkle auto-updater, notarization pipeline, iCloud sync, or browser plugins. The app is modeled on Refine's observable UX while authoring all code, prompts, and visual assets from scratch so no proprietary binaries or assets are copied.

## Considered Options

- **Electron or Tauri shell**: Rejected because webview runtimes routinely exceed the `<50 MB` idle memory budget and add friction around native macOS Accessibility APIs.
- **Xcode project with Sparkle, notarization, and iCloud**: Rejected because this is a locally built personal tool where distribution ceremony and cloud sync add maintenance overhead without user value.
- **Per-browser extensions**: Rejected because macOS Accessibility APIs cover native and web text fields from one desktop process without maintaining separate browser plugins.

## Consequences

- Builds, tests, and local app packaging run strictly from `swift` CLI commands without maintaining an `.xcodeproj`.
- Accessibility permissions must be granted manually to the locally built binary, and updates happen via local rebuilds rather than an auto-updater.
