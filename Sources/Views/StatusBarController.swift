import AppKit
import SwiftUI
import Combine

@MainActor final class StatusBarController: NSObject {
    private var statusItem: NSStatusItem
    private weak var button: NSStatusBarButton?
    private let contextMenu: NSMenu = NSMenu()
    private var popover: NSPopover
    private let processManager = ProcessManager.shared
    private let memoryManager = MemoryPressureManager.shared
    private let thermalManager = ThermalStateManager.shared
    private let diskManager = DiskSpaceManager.shared
    private let cpuManager = CPUManager.shared
    private let gpuManager = GPUManager.shared
    private var cancellables = Set<AnyCancellable>()
    private let clickMenu = NSMenu()
    private var shownImage = ""

    override init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        popover = NSPopover()

        super.init()

        setupStatusBarButton()
        setupPopover()
        applyIconVisibility()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleSettingsChanged),
            name: .settingsChanged,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(popoverDidClose),
            name: NSPopover.didCloseNotification,
            object: popover
        )

        Publishers.MergeMany([memoryManager, thermalManager, diskManager, cpuManager, gpuManager].map(\.objectWillChange))
            .debounce(for: .seconds(0.1), scheduler: RunLoop.main)
            .sink { [weak self] in self?.updateButton() }
            .store(in: &cancellables)
    }

    private func setupStatusBarButton() {
        guard let btn = statusItem.button else { return }
        button = btn
        updateButton()

        clickMenu.delegate = self
        statusItem.menu = clickMenu

        let rightClick = NSClickGestureRecognizer(target: self, action: #selector(handleRightClick))
        rightClick.buttonMask = 1 << 1
        btn.addGestureRecognizer(rightClick)
    }

    private func updateButton() {
        guard let btn = button else { return }
        updateImage(btn)
        btn.toolTip = tooltipText
        btn.setAccessibilityLabel("\(L.appName), \(tooltipText)")
    }

    /// Icon of the most severe alert (the tooltip lists the others), followed by the chosen percentages.
    private func updateImage(_ btn: NSStatusBarButton) {
        let sources: [(level: Level, symbol: String)] = [
            (memoryManager.level, "exclamationmark.triangle.fill"),
            (thermalManager.level, "thermometer.sun.fill"),
            (diskManager.level, "externaldrive.badge.exclamationmark"),
            (cpuManager.level, "cpu.fill"),
            (gpuManager.level, "_gpu"),
        ]
        let worst = sources.map(\.level).max() ?? .normal
        let symbol = worst == .normal ? L.statusBarSymbol : sources.first { $0.level == worst }!.symbol
        let tint: NSColor? = worst == .critical ? .systemRed : worst == .warning ? .systemOrange : nil
        let metrics = shownMetrics

        let key = "\(symbol)-\(worst.rawValue)-\(metrics)"
        guard key != shownImage else { return }
        shownImage = key

        var icon: NSImage?
        if symbol == "_gpu" {
            icon = GPUIconHelper.icon(tint: tint)
        } else {
            var config = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            if let tint { config = config.applying(.init(paletteColors: [tint])) }
            icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(config)
            icon?.isTemplate = tint == nil
        }
        btn.image = icon.map { metrics.isEmpty ? $0 : Self.compose(icon: $0, metrics: metrics) }
    }

    private var shownMetrics: [(label: String, value: Int)] {
        MenuBarMetric.allCases.filter(AppSettings.shared.isShownInMenuBar).map { metric in
            let used: Double
            switch metric {
            case .cpu: used = cpuManager.globalCPUPercent
            case .gpu: used = gpuManager.gpuUtilizationPercent
            case .memory: used = (1 - memoryManager.freeMemoryPercentage) * 100
            case .disk: used = (1 - diskManager.freePercentage) * 100
            }
            return (metric.label, Int(used.rounded()))
        }
    }

    /// Smallest readable layout: tiny label over the number, no "%" sign, fixed columns so the menu bar doesn't jitter.
    private static func compose(icon: NSImage, metrics: [(label: String, value: Int)]) -> NSImage {
        let column: CGFloat = 17, height: CGFloat = 20, gap: CGFloat = 3
        let size = NSSize(width: icon.size.width + gap + column * CGFloat(metrics.count), height: height)
        // Drawn on demand: labelColor follows the menu bar appearance when the image is not a template.
        let image = NSImage(size: size, flipped: false) { _ in
            icon.draw(in: NSRect(x: 0, y: (height - icon.size.height) / 2, width: icon.size.width, height: icon.size.height))
            func draw(_ text: String, _ font: NSFont, centerX: CGFloat, y: CGFloat) {
                let s = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.labelColor])
                s.draw(at: NSPoint(x: centerX - s.size().width / 2, y: y))
            }
            for (i, metric) in metrics.enumerated() {
                let x = icon.size.width + gap + column * (CGFloat(i) + 0.5)
                draw(metric.label, .systemFont(ofSize: 6.5, weight: .semibold), centerX: x, y: 11)
                draw("\(metric.value)", .monospacedDigitSystemFont(ofSize: metric.value > 99 ? 8.5 : 10.5, weight: .semibold), centerX: x, y: 0)
            }
            return true
        }
        image.isTemplate = icon.isTemplate
        return image
    }

    private var tooltipText: String {
        let s = AppSettings.shared
        var lines: [String] = []
        func add(_ monitor: SystemMonitor, _ good: String, _ bad: String, _ value: CVarArg) {
            lines.append(String(format: monitor.isWarningActive ? bad : good, value))
        }
        if s.memoryPressureMonitoringEnabled {
            add(memoryManager, L.memoryPressureGood, L.memoryPressureBad, memoryManager.freeMemoryPercentage * 100)
        }
        if s.diskSpaceMonitoringEnabled && diskManager.totalGB > 0 {
            add(diskManager, L.diskPressureGood, L.diskPressureBad, diskManager.freePercentage * 100)
        }
        if s.thermalStateMonitoringEnabled {
            add(thermalManager, L.thermalGood, L.thermalBad, thermalManager.localizedState)
        }
        if s.cpuMonitoringEnabled { add(cpuManager, L.cpuPressureGood, L.cpuPressureBad, cpuManager.globalCPUPercent) }
        if s.gpuMonitoringEnabled { add(gpuManager, L.gpuPressureGood, L.gpuPressureBad, gpuManager.gpuUtilizationPercent) }
        return lines.isEmpty ? L.appName : lines.joined(separator: "\n")
    }

    /// Rebuilt at every opening: titles and items depend on the running apps.
    private func buildContextMenu() {
        contextMenu.removeAllItems()
        func add(_ title: String, _ symbol: String, _ action: Selector, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            contextMenu.addItem(item)
        }
        let hasApps = !processManager.runningApps.isEmpty
        add(L.openCloseAll, "macwindow", #selector(openAction))
        contextMenu.addItem(.separator())
        add(L.minimizeAll, "eye.slash", #selector(minimizeAllAction), enabled: hasApps)
        add(L.quitAll, "xmark.circle.fill", #selector(quitAllAction), enabled: hasApps)
        add(L.quitAllExceptFront, "xmark.circle", #selector(quitAllExceptFrontAction), enabled: frontApp != nil && processManager.runningApps.count > 1)
        if !processManager.lastClosedPaths.isEmpty {
            add("\(L.reopenLast) (\(processManager.lastClosedPaths.count))", "arrow.uturn.backward", #selector(reopenAction))
        }
        contextMenu.addItem(.separator())
        add(L.settings, "gearshape", #selector(openSettingsAction))
        let updater = UpdateChecker.shared
        add(updater.available.map { String(format: L.updateTo, $0.version) } ?? L.checkForUpdates,
            "arrow.down.circle", #selector(updateAction), enabled: !updater.installing && !updater.checking)
        add(L.quitCloseAll, "power", #selector(quitAppAction))
    }

    private var frontApp: AppInfo? {
        let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier
        return processManager.runningApps.first { $0.pid == pid }
    }

    private func setupPopover() {
        popover.contentSize = NSSize(width: AppConstants.popoverWidth, height: AppConstants.popoverHeight)
        popover.animates = true
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(
            rootView: PopoverContentView(processManager: processManager, onDismiss: { [weak self] in self?.closePopover() })
        )
    }

    @objc private func popoverDidClose() {
        PopoverState.shared.didClose()
        statusItem.menu = clickMenu
        ProcessMonitor.shared.setActive(false)
        applyIconVisibility()
    }

    @objc private func handleRightClick() {
        closePopover()
        guard let btn = button else { return }
        processManager.refreshRunningApps()
        buildContextMenu()
        contextMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: btn.bounds.height), in: btn)
    }

    @objc private func minimizeAllAction() {
        DispatchQueue.main.async { self.processManager.minimizeAllApps() }
    }

    @objc private func quitAllAction() {
        DispatchQueue.main.async { QuitCoordinator.requestQuitAll() }
    }

    @objc private func quitAllExceptFrontAction() {
        guard let app = frontApp else { return }
        DispatchQueue.main.async { QuitCoordinator.requestQuitAll(except: app) }
    }

    @objc private func reopenAction() {
        processManager.reopenLastClosed()
    }

    @objc private func updateAction() {
        Task {
            let updater = UpdateChecker.shared
            if updater.available != nil { await updater.offer() } else { await updater.check(.menu) }
        }
    }

    @objc private func openAction() {
        DispatchQueue.main.async { self.showPopover() }
    }

    @objc private func quitAppAction() {
        NSApplication.shared.terminate(nil)
    }

    @objc private func openSettingsAction() {
        showPopover(settings: true)
    }

    /// Opens the popover even if the menu bar icon is hidden.
    func revealPopover() {
        showPopover()
    }

    func togglePopover() {
        if popover.isShown { closePopover() } else { showPopover() }
    }

    private func showPopover(settings: Bool = false) {
        guard let btn = button else { return }
        if popover.isShown { return }
        if btn.isHidden { btn.isHidden = false }
        statusItem.menu = nil
        ProcessMonitor.shared.setActive(true)
        PopoverState.shared.willOpen(settings: settings)
        popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()

        if let mainScreen = NSScreen.main,
           let popoverWin = popover.contentViewController?.view.window {
            let targetFrame = popoverWin.frame
            let visibleFrame = mainScreen.visibleFrame
            let x = min(max(targetFrame.origin.x, visibleFrame.minX + 4),
                        visibleFrame.maxX - targetFrame.width - 4)
            let y = visibleFrame.maxY - targetFrame.height - 4
            popoverWin.setFrameOrigin(NSPoint(x: x, y: y))
        }

        processManager.refreshRunningApps()
    }

    private func closePopover() {
        guard popover.isShown else { return }
        popover.performClose(nil)
        statusItem.menu = clickMenu
    }

    private func applyIconVisibility() {
        button?.isHidden = AppSettings.shared.hideMenuBarIcon && !popover.isShown
    }

    @objc private func handleSettingsChanged() {
        applyIconVisibility()
        updateButton()
    }
}

extension StatusBarController: NSMenuDelegate {
    func menuWillOpen(_ menu: NSMenu) {
        menu.cancelTracking()
        if popover.isShown {
            closePopover()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.showPopover()
            }
        }
    }
}
