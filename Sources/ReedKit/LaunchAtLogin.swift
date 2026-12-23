import Foundation
import ServiceManagement

public protocol LaunchAtLoginControlling: AnyObject {
    var isEnabled: Bool { get }
    var statusDescription: String { get }
    func setEnabled(_ enabled: Bool) throws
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
