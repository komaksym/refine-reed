import AppKit
import Testing

@testable import ReedKit

private final class MenuTarget: NSObject {}

private func menuSelector(_ name: String) -> Selector {
    Selector(name)
}

@Suite("Standard macOS main menu and activation")
@MainActor
struct MainMenuTests {
    private func builtMenus(settingsTarget: AnyObject? = nil) -> ReedMainMenu.Menus {
        ReedMainMenu.build(settingsTarget: settingsTarget)
    }

    private func submenu(_ title: String, in main: NSMenu) -> NSMenu? {
        main.items.first { $0.submenu?.title == title }?.submenu
    }

    private func item(_ title: String, in menu: NSMenu?) -> NSMenuItem? {
        menu?.items.first { $0.title == title }
    }

    @Test("Accessory app policy hides Dock and Cmd-Tab presence while keeping the main menu")
    func activationPolicy() {
        #expect(ReedAppPresentation.activationPolicy(isProbe: false) == .accessory)
        #expect(ReedAppPresentation.activationPolicy(isProbe: true) == .accessory)
        #expect(ReedAppPresentation.installsMainMenu(isProbe: false))
        #expect(!ReedAppPresentation.installsMainMenu(isProbe: true))
    }

    @Test("Main menu provides standard app, file, edit and window menus")
    func menuStructure() {
        let menus = builtMenus()
        #expect(menus.main.items.compactMap { $0.submenu?.title } == ["Refine Reed", "File", "Edit", "Window"])
        #expect(menus.services.title == "Services")
        #expect(menus.windows.title == "Window")
    }

    @Test("App menu exposes About, Settings, Services, Hide and Quit shortcuts")
    func appMenu() {
        let target = MenuTarget()
        let menus = builtMenus(settingsTarget: target)
        let appMenu = submenu("Refine Reed", in: menus.main)

        let about = item("About Refine Reed", in: appMenu)
        #expect(about?.action == menuSelector("orderFrontStandardAboutPanel:"))
        #expect(about?.target == nil)

        let settings = item("Settings…", in: appMenu)
        #expect(settings?.action == menuSelector("showSettings:"))
        #expect(settings?.target === target)
        #expect(settings?.keyEquivalent == ",")
        #expect(settings?.keyEquivalentModifierMask == [.command])

        let services = item("Services", in: appMenu)
        #expect(services?.submenu === menus.services)

        let hide = item("Hide Refine Reed", in: appMenu)
        #expect(hide?.action == menuSelector("hide:"))
        #expect(hide?.keyEquivalent == "h")
        #expect(hide?.keyEquivalentModifierMask == [.command])

        let hideOthers = item("Hide Others", in: appMenu)
        #expect(hideOthers?.action == menuSelector("hideOtherApplications:"))
        #expect(hideOthers?.keyEquivalent == "h")
        #expect(hideOthers?.keyEquivalentModifierMask == [.command, .option])

        let showAll = item("Show All", in: appMenu)
        #expect(showAll?.action == menuSelector("unhideAllApplications:"))
        #expect(showAll?.keyEquivalent == "")

        let quit = item("Quit Refine Reed", in: appMenu)
        #expect(quit?.action == menuSelector("terminate:"))
        #expect(quit?.keyEquivalent == "q")
        #expect(quit?.keyEquivalentModifierMask == [.command])
        #expect(quit?.target == nil)
    }

    @Test("Edit menu routes standard editing selectors and shortcuts to the first responder")
    func editMenu() {
        let menus = builtMenus()
        let edit = submenu("Edit", in: menus.main)
        let expected: [(String, Selector, String, NSEvent.ModifierFlags)] = [
            ("Undo", menuSelector("undo:"), "z", [.command]),
            ("Redo", menuSelector("redo:"), "z", [.command, .shift]),
            ("Cut", menuSelector("cut:"), "x", [.command]),
            ("Copy", menuSelector("copy:"), "c", [.command]),
            ("Paste", ReedMainMenu.pasteAction, "v", [.command]),
            ("Paste and Match Style", menuSelector("pasteAsPlainText:"), "v", [.command, .option, .shift]),
            ("Delete", menuSelector("delete:"), "", []),
            ("Select All", menuSelector("selectAll:"), "a", [.command]),
        ]

        for (title, action, key, modifiers) in expected {
            let menuItem = item(title, in: edit)
            #expect(menuItem?.action == action)
            #expect(menuItem?.keyEquivalent == key)
            #expect(menuItem?.keyEquivalentModifierMask == modifiers)
            #expect(menuItem?.target == nil)
        }
    }

    @Test("File and Window menus carry standard close, minimize, zoom and front commands")
    func fileAndWindowMenus() {
        let menus = builtMenus()
        let file = submenu("File", in: menus.main)
        let close = item("Close", in: file)
        #expect(close?.action == menuSelector("performClose:"))
        #expect(close?.keyEquivalent == "w")
        #expect(close?.keyEquivalentModifierMask == [.command])

        let window = submenu("Window", in: menus.main)
        #expect(window === menus.windows)
        let minimize = item("Minimize", in: window)
        #expect(minimize?.action == menuSelector("performMiniaturize:"))
        #expect(minimize?.keyEquivalent == "m")
        #expect(minimize?.keyEquivalentModifierMask == [.command])

        let zoom = item("Zoom", in: window)
        #expect(zoom?.action == menuSelector("performZoom:"))
        #expect(zoom?.keyEquivalent == "")

        let front = item("Bring All to Front", in: window)
        #expect(front?.action == menuSelector("arrangeInFront:"))
        #expect(front?.keyEquivalent == "")
    }

    @Test("Install registers main, Services and Window menus on the application")
    func installRegistersMenus() {
        let app = NSApplication.shared
        let previousMain = app.mainMenu
        let previousServices = app.servicesMenu
        let previousWindows = app.windowsMenu
        defer {
            app.mainMenu = previousMain
            app.servicesMenu = previousServices
            app.windowsMenu = previousWindows
        }

        ReedMainMenu.install(on: app, settingsTarget: MenuTarget())
        #expect(app.mainMenu?.items.compactMap { $0.submenu?.title } == ["Refine Reed", "File", "Edit", "Window"])
        #expect(app.servicesMenu?.title == "Services")
        #expect(app.windowsMenu?.title == "Window")
    }
}
