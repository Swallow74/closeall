import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusBarController: StatusBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = Self.makeMainMenu()
        UNUserNotificationCenter.current().delegate = self

        let controller = StatusBarController()
        statusBarController = controller

        HotKeyCenter.shared.handler = { [weak controller] action in
            switch action {
            case .quitAll: QuitCoordinator.requestQuitAll()
            case .minimizeAll: ProcessManager.shared.minimizeAllApps()
            case .openPopover: controller?.togglePopover()
            }
        }
        HotKeyCenter.shared.sync()
        UpdateChecker.shared.start()

        if #available(macOS 13.0, *) {
            UserDefaults.standard.set(LoginItemsManager.isRegistered, forKey: AppConstants.UserDefaultsKeys.launchAtLogin)
        }

        NotificationCenter.default.addObserver(forName: .settingsChanged, object: nil, queue: .main) { _ in
            HotKeyCenter.shared.sync()
        }

        showPopoverOnFirstLaunch(controller)
    }

    func applicationWillTerminate(_ notification: Notification) {
        KeyboardShortcutManager.shared.unregisterAll()
    }

    /// Relaunching the app (Spotlight, Finder) opens the popover: the way back in when the icon is hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBarController?.revealPopover()
        return false
    }

    /// A menu bar app shows nothing at launch: on the very first one, open the popover so the user finds it.
    private func showPopoverOnFirstLaunch(_ controller: StatusBarController) {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: AppConstants.UserDefaultsKeys.didOnboard) else { return }
        defaults.set(true, forKey: AppConstants.UserDefaultsKeys.didOnboard)
        guard defaults.double(forKey: UpdateChecker.lastCheckKey) == 0 else { return } // updated from an older version
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { controller.revealPopover() }
    }

    /// Never visible (no Dock icon), but without an Edit menu ⌘C/⌘V/⌘X/⌘A/⌘Z do nothing in text fields.
    private static func makeMainMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        main.addItem(NSMenuItem())   // application menu slot
        let item = NSMenuItem()
        item.submenu = edit
        main.addItem(item)
        return main
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        DispatchQueue.main.async { self.statusBarController?.revealPopover() }
        completionHandler()
    }
}

/// Single entry point for bulk quits (button, menu, hotkey): honours the confirmation setting.
enum QuitCoordinator {
    static func requestQuitAll() {
        let pm = ProcessManager.shared
        pm.refreshRunningApps()
        guard !pm.runningApps.isEmpty else { return }
        confirmThen(title: L.quitAll, message: L.plural(L.quitAllMessage, pm.runningApps.count)) { pm.quitAllApps() }
    }

    static func requestQuitAll(except app: AppInfo) {
        confirmThen(title: L.quitAllExceptFront, message: String(format: L.quitExceptMessage, app.name)) {
            ProcessManager.shared.quitAllApps(except: app.pid)
        }
    }

    private static func confirmThen(title: String, message: String, _ action: () -> Void) {
        if !AppSettings.shared.requireQuitConfirmation || Confirm.ask(title: title, message: message, button: L.quit) { action() }
    }
}
