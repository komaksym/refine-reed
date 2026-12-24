import AppKit

@MainActor
public enum ReedAppPresentation {
    public static func activationPolicy(isProbe: Bool) -> NSApplication.ActivationPolicy {
        isProbe ? .accessory : .regular
    }

    public static func installsMainMenu(isProbe: Bool) -> Bool {
        !isProbe
    }
}

@MainActor
public enum ReedMainMenu {
    public struct Menus {
        public let main: NSMenu
        public let services: NSMenu
        public let windows: NSMenu
    }

    public static let applicationName = "Refine Reed"
    public static var pasteAction: Selector { selector("paste:") }

    public static func install(on application: NSApplication, settingsTarget: AnyObject?) {
        let menus = build(settingsTarget: settingsTarget)
        application.mainMenu = menus.main
        application.servicesMenu = menus.services
        application.windowsMenu = menus.windows
    }

    public static func build(settingsTarget: AnyObject?) -> Menus {
        let mainMenu = NSMenu(title: "MainMenu")
        let servicesMenu = NSMenu(title: "Services")
        let windowsMenu = NSMenu(title: "Window")

        mainMenu.addItem(
            topLevelMenu(
                title: applicationName,
                submenu: applicationMenu(servicesMenu: servicesMenu, settingsTarget: settingsTarget)
            )
        )
        mainMenu.addItem(topLevelMenu(title: "File", submenu: fileMenu()))
        mainMenu.addItem(topLevelMenu(title: "Edit", submenu: editMenu()))
        mainMenu.addItem(topLevelMenu(title: "Window", submenu: windowsMenu))
        populateWindowMenu(windowsMenu)

        return Menus(main: mainMenu, services: servicesMenu, windows: windowsMenu)
    }

    private static func topLevelMenu(title: String, submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    private static func applicationMenu(servicesMenu: NSMenu, settingsTarget: AnyObject?) -> NSMenu {
        let menu = NSMenu(title: applicationName)
        menu.addItem(menuItem("About \(applicationName)", action: "orderFrontStandardAboutPanel:"))
        menu.addItem(.separator())

        let settings = menuItem("Settings…", action: "showSettings:", key: ",", target: settingsTarget)
        menu.addItem(settings)
        menu.addItem(.separator())

        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        services.submenu = servicesMenu
        menu.addItem(services)
        menu.addItem(.separator())

        menu.addItem(menuItem("Hide \(applicationName)", action: "hide:", key: "h"))
        menu.addItem(
            menuItem("Hide Others", action: "hideOtherApplications:", key: "h", modifiers: [.command, .option])
        )
        menu.addItem(menuItem("Show All", action: "unhideAllApplications:"))
        menu.addItem(.separator())
        menu.addItem(menuItem("Quit \(applicationName)", action: "terminate:", key: "q"))
        return menu
    }

    private static func fileMenu() -> NSMenu {
        let menu = NSMenu(title: "File")
        menu.addItem(menuItem("Close", action: "performClose:", key: "w"))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        menu.addItem(menuItem("Undo", action: "undo:", key: "z"))
        menu.addItem(menuItem("Redo", action: "redo:", key: "z", modifiers: [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(menuItem("Cut", action: "cut:", key: "x"))
        menu.addItem(menuItem("Copy", action: "copy:", key: "c"))
        menu.addItem(menuItem("Paste", action: "paste:", key: "v"))
        menu.addItem(
            menuItem(
                "Paste and Match Style",
                action: "pasteAsPlainText:",
                key: "v",
                modifiers: [.command, .option, .shift]
            )
        )
        menu.addItem(menuItem("Delete", action: "delete:"))
        menu.addItem(.separator())
        menu.addItem(menuItem("Select All", action: "selectAll:", key: "a"))
        return menu
    }

    private static func populateWindowMenu(_ menu: NSMenu) {
        menu.addItem(menuItem("Minimize", action: "performMiniaturize:", key: "m"))
        menu.addItem(menuItem("Zoom", action: "performZoom:"))
        menu.addItem(.separator())
        menu.addItem(menuItem("Bring All to Front", action: "arrangeInFront:"))
    }

    private static func menuItem(
        _ title: String,
        action: String,
        key: String = "",
        modifiers: NSEvent.ModifierFlags = [.command],
        target: AnyObject? = nil
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector(action), keyEquivalent: key)
        item.keyEquivalentModifierMask = key.isEmpty ? [] : modifiers
        item.target = target
        return item
    }

    private static func selector(_ name: String) -> Selector {
        Selector(name)
    }
}
