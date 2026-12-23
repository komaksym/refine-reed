import Foundation
import ReedCore
import ServiceManagement

public protocol LaunchAtLoginControlling: AnyObject {
    var isEnabled: Bool { get }
    var statusDescription: String { get }
    func setEnabled(_ enabled: Bool) throws
}

public enum LaunchAtLoginDefaultPolicy {
    public static func shouldAttempt(
        isPackagedApp: Bool,
        isProbe: Bool,
        hasSavedConfig: Bool
    ) -> Bool {
        !isProbe && isPackagedApp && !hasSavedConfig
    }

    public static func isPackagedApplication(bundleURL: URL, bundleIdentifier: String?) -> Bool {
        bundleURL.pathExtension.lowercased() == "app" && bundleIdentifier != nil
    }

    public static func isRunningPackagedApplication(bundle: Bundle = .main) -> Bool {
        isPackagedApplication(bundleURL: bundle.bundleURL, bundleIdentifier: bundle.bundleIdentifier)
    }
}

public final class LaunchAtLoginFirstRunEnroller {
    private let configStore: ConfigStore
    private let controller: LaunchAtLoginControlling

    public init(configStore: ConfigStore, controller: LaunchAtLoginControlling) {
        self.configStore = configStore
        self.controller = controller
    }

    @discardableResult
    public func applyIfNeeded(isPackagedApp: Bool, isProbe: Bool) -> Bool {
        guard
            LaunchAtLoginDefaultPolicy.shouldAttempt(
                isPackagedApp: isPackagedApp,
                isProbe: isProbe,
                hasSavedConfig: configStore.hasSavedConfig
            )
        else { return false }

        var config = configStore.load()
        do {
            try controller.setEnabled(true)
        } catch {
            // macOS can deny registration or require approval; persist actual state below.
        }
        config.launchAtLogin = controller.isEnabled
        configStore.save(config)
        return true
    }
}

public final class SystemLaunchAtLoginController: LaunchAtLoginControlling {
    public init() {}

    public var isEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public var statusDescription: String {
        switch SMAppService.mainApp.status {
        case .enabled: return "On"
        case .notRegistered: return "Off"
        case .requiresApproval: return "Needs approval in System Settings"
        case .notFound: return "Available in the packaged app"
        @unknown default: return "Unknown"
        }
    }

    public func setEnabled(_ enabled: Bool) throws {
        if enabled {
            if SMAppService.mainApp.status != .enabled {
                try SMAppService.mainApp.register()
            }
        } else if SMAppService.mainApp.status == .enabled || SMAppService.mainApp.status == .requiresApproval {
            try SMAppService.mainApp.unregister()
        }
    }
}
