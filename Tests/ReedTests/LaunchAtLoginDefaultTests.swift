import Foundation
import ReedCore
import Testing

@testable import ReedKit

private enum FakeLaunchAtLoginDefaultError: Error {
    case denied
}

private final class FakeLaunchAtLoginDefaultController: LaunchAtLoginControlling {
    var isEnabled: Bool
    var statusDescription: String
    var errorToThrow: Error?
    var enablesOnSet = true
    private(set) var setCalls: [Bool] = []

    init(isEnabled: Bool = false, statusDescription: String? = nil) {
        self.isEnabled = isEnabled
        self.statusDescription = statusDescription ?? (isEnabled ? "On" : "Off")
    }

    func setEnabled(_ enabled: Bool) throws {
        setCalls.append(enabled)
        if let errorToThrow { throw errorToThrow }
        guard enablesOnSet else {
            statusDescription = "Needs approval in System Settings"
            return
        }
        isEnabled = enabled
        statusDescription = enabled ? "On" : "Off"
    }
}

@Suite("Launch-at-login first-run default")
struct LaunchAtLoginDefaultTests {
    @Test("First normal packaged start enables the login item and records preferences once")
    func firstPackagedStartEnablesOnce() {
        let store = InMemoryConfigStore(hasSavedConfig: false)
        let controller = FakeLaunchAtLoginDefaultController()
        let enroller = LaunchAtLoginFirstRunEnroller(configStore: store, controller: controller)

        #expect(enroller.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(controller.setCalls == [true])
        #expect(controller.isEnabled)
        #expect(store.hasSavedConfig)
        #expect(store.saveCount == 1)
        #expect(store.config.launchAtLogin)
        #expect(store.config.modelID == AppConfig.defaultConfig.modelID)

        #expect(!enroller.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(controller.setCalls == [true])
        #expect(store.saveCount == 1)
    }

    @Test("Probe and unpackaged starts never register or consume the first-run default")
    func probeAndUnpackagedStartsSkipRegistration() {
        let store = InMemoryConfigStore(hasSavedConfig: false)
        let controller = FakeLaunchAtLoginDefaultController()
        let enroller = LaunchAtLoginFirstRunEnroller(configStore: store, controller: controller)

        #expect(!enroller.applyIfNeeded(isPackagedApp: true, isProbe: true))
        #expect(!enroller.applyIfNeeded(isPackagedApp: false, isProbe: false))
        #expect(!enroller.applyIfNeeded(isPackagedApp: false, isProbe: true))
        #expect(controller.setCalls.isEmpty)
        #expect(store.saveCount == 0)
        #expect(!store.hasSavedConfig)

        #expect(enroller.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(controller.setCalls == [true])
        #expect(store.config.launchAtLogin)
    }

    @Test("Existing saved launch-at-login preferences are left untouched")
    func existingSavedPreferencesArePreserved() {
        let savedOff = AppConfig(launchAtLogin: false)
        let offStore = InMemoryConfigStore(config: savedOff, hasSavedConfig: true)
        let offController = FakeLaunchAtLoginDefaultController()
        let offEnroller = LaunchAtLoginFirstRunEnroller(configStore: offStore, controller: offController)

        #expect(!offEnroller.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(offController.setCalls.isEmpty)
        #expect(!offController.isEnabled)
        #expect(offStore.saveCount == 0)
        #expect(offStore.config == savedOff)

        let savedOn = AppConfig(modelID: "vendor/model-v2", launchAtLogin: true)
        let onStore = InMemoryConfigStore(config: savedOn, hasSavedConfig: true)
        let onController = FakeLaunchAtLoginDefaultController()
        let onEnroller = LaunchAtLoginFirstRunEnroller(configStore: onStore, controller: onController)

        #expect(!onEnroller.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(onController.setCalls.isEmpty)
        #expect(!onController.isEnabled)
        #expect(onStore.saveCount == 0)
        #expect(onStore.config == savedOn)
    }

    @Test("Registration denial is recorded once and never retried")
    func denialIsRecordedAndNotRetried() {
        let store = InMemoryConfigStore(hasSavedConfig: false)
        let controller = FakeLaunchAtLoginDefaultController()
        controller.errorToThrow = FakeLaunchAtLoginDefaultError.denied
        let enroller = LaunchAtLoginFirstRunEnroller(configStore: store, controller: controller)

        #expect(enroller.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(controller.setCalls == [true])
        #expect(!controller.isEnabled)
        #expect(store.hasSavedConfig)
        #expect(store.saveCount == 1)
        #expect(!store.config.launchAtLogin)

        controller.errorToThrow = nil
        let nextLaunch = LaunchAtLoginFirstRunEnroller(configStore: store, controller: controller)
        #expect(!nextLaunch.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(controller.setCalls == [true])
        #expect(store.saveCount == 1)
        #expect(!store.config.launchAtLogin)
    }

    @Test("Approval-required result records actual off state once and is not retried")
    func approvalRequiredIsRecordedAndNotRetried() {
        let store = InMemoryConfigStore(hasSavedConfig: false)
        let controller = FakeLaunchAtLoginDefaultController()
        controller.enablesOnSet = false
        let enroller = LaunchAtLoginFirstRunEnroller(configStore: store, controller: controller)

        #expect(enroller.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(controller.setCalls == [true])
        #expect(!controller.isEnabled)
        #expect(store.saveCount == 1)
        #expect(!store.config.launchAtLogin)

        let nextLaunch = LaunchAtLoginFirstRunEnroller(configStore: store, controller: controller)
        #expect(!nextLaunch.applyIfNeeded(isPackagedApp: true, isProbe: false))
        #expect(controller.setCalls == [true])
        #expect(store.saveCount == 1)
    }

    @Test("Only app bundles with a bundle identifier qualify as packaged starts")
    func packagedApplicationDetection() {
        let appURL = URL(fileURLWithPath: "/Applications/Refine Reed.app")
        #expect(
            LaunchAtLoginDefaultPolicy.isPackagedApplication(
                bundleURL: appURL,
                bundleIdentifier: "com.refinereed.app"
            )
        )
        #expect(
            !LaunchAtLoginDefaultPolicy.isPackagedApplication(
                bundleURL: appURL,
                bundleIdentifier: nil
            )
        )
        #expect(
            !LaunchAtLoginDefaultPolicy.isPackagedApplication(
                bundleURL: URL(fileURLWithPath: "/tmp/.build/debug/RefineReed"),
                bundleIdentifier: "com.example.tool"
            )
        )
        #expect(
            LaunchAtLoginDefaultPolicy.isPackagedApplication(
                bundleURL: URL(fileURLWithPath: "/tmp/Refine Reed.APP"),
                bundleIdentifier: "com.refinereed.app"
            )
        )
    }

    @Test("UserDefaults config store distinguishes a fresh install from saved preferences")
    func userDefaultsStoreTracksSavedPreferences() {
        let suiteName = "RefineReedTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let store = UserDefaultsConfigStore(defaults: defaults, key: "refineReed.test.config")

        #expect(!store.hasSavedConfig)
        var config = store.load()
        #expect(!config.launchAtLogin)
        config.launchAtLogin = true
        config.modelID = "vendor/model-v2"
        store.save(config)
        #expect(store.hasSavedConfig)

        let reopened = UserDefaultsConfigStore(defaults: defaults, key: "refineReed.test.config")
        #expect(reopened.hasSavedConfig)
        #expect(reopened.load() == config)
    }
}
