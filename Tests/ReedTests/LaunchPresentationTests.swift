import Foundation
import Testing

@testable import ReedKit

@Suite("Launch presentation")
struct LaunchPresentationTests {
    @Test("Background launch stays silent when setup is complete and presents setup when needed")
    func backgroundLaunchOnlyPresentsWhenSetupNeeded() {
        #expect(
            LaunchPresentation.shouldPresentLaunchWindow(
                accessibilityTrusted: true,
                hasAPIKey: true,
                arguments: ["/Applications/Refine Reed.app/Contents/MacOS/RefineReed", "--background"],
                environment: [:]
            ) == false
        )
        #expect(
            LaunchPresentation.shouldPresentLaunchWindow(
                accessibilityTrusted: true,
                hasAPIKey: true,
                arguments: [],
                environment: ["REED_LAUNCH_BACKGROUND": "1"]
            ) == false
        )
        #expect(
            LaunchPresentation.shouldPresentLaunchWindow(
                accessibilityTrusted: false,
                hasAPIKey: true,
                arguments: ["--background"],
                environment: [:]
            )
        )
        #expect(
            LaunchPresentation.shouldPresentLaunchWindow(
                accessibilityTrusted: true,
                hasAPIKey: false,
                arguments: ["--background"],
                environment: [:]
            )
        )
        #expect(
            LaunchPresentation.shouldPresentLaunchWindow(
                accessibilityTrusted: false,
                hasAPIKey: false,
                arguments: [],
                environment: ["REED_LAUNCH_BACKGROUND": "1"]
            )
        )
    }

    @Test("Normal launch always presents the launch window")
    func normalLaunchAlwaysPresents() {
        #expect(
            LaunchPresentation.shouldPresentLaunchWindow(
                accessibilityTrusted: true,
                hasAPIKey: true,
                arguments: ["/Applications/Refine Reed.app/Contents/MacOS/RefineReed"],
                environment: [:]
            )
        )
        #expect(
            LaunchPresentation.shouldPresentLaunchWindow(
                accessibilityTrusted: false,
                hasAPIKey: false,
                arguments: [],
                environment: [:]
            )
        )
    }
}
