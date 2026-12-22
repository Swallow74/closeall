import Foundation
import Combine

final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    @Published var keyboardShortcutsEnabled: Bool {
        didSet { UserDefaults.standard.set(keyboardShortcutsEnabled, forKey: AppConstants.UserDefaultsKeys.keyboardShortcuts) }
    }

    @Published var requireQuitConfirmation: Bool {
        didSet { UserDefaults.standard.set(requireQuitConfirmation, forKey: AppConstants.UserDefaultsKeys.requireConfirmation) }
    }

    @Published var hideMenuBarIcon: Bool {
        didSet { UserDefaults.standard.set(hideMenuBarIcon, forKey: AppConstants.UserDefaultsKeys.hideMenuBarIcon) }
    }

    @Published var memoryPressureMonitoringEnabled: Bool {
        didSet { UserDefaults.standard.set(memoryPressureMonitoringEnabled, forKey: AppConstants.UserDefaultsKeys.memoryPressure) }
    }

    @Published var thermalStateMonitoringEnabled: Bool {
        didSet { UserDefaults.standard.set(thermalStateMonitoringEnabled, forKey: AppConstants.UserDefaultsKeys.thermalState) }
    }

    @Published var diskSpaceMonitoringEnabled: Bool {
        didSet { UserDefaults.standard.set(diskSpaceMonitoringEnabled, forKey: AppConstants.UserDefaultsKeys.diskSpace) }
    }

    @Published var cpuMonitoringEnabled: Bool {
        didSet { UserDefaults.standard.set(cpuMonitoringEnabled, forKey: AppConstants.UserDefaultsKeys.cpuMonitoring) }
    }

    @Published var gpuMonitoringEnabled: Bool {
        didSet { UserDefaults.standard.set(gpuMonitoringEnabled, forKey: AppConstants.UserDefaultsKeys.gpuMonitoring) }
    }

    @Published var autoFreeMemoryEnabled: Bool {
        didSet { UserDefaults.standard.set(autoFreeMemoryEnabled, forKey: AppConstants.UserDefaultsKeys.autoFreeMemory) }
    }

    @Published var notificationsEnabled: Bool {
        didSet { UserDefaults.standard.set(notificationsEnabled, forKey: AppConstants.UserDefaultsKeys.notifications) }
    }

    @Published var autoUpdateEnabled: Bool {
        didSet { UserDefaults.standard.set(autoUpdateEnabled, forKey: AppConstants.UserDefaultsKeys.autoUpdate) }
    }

    @Published var menuBarMetrics: Set<MenuBarMetric> {
        didSet { UserDefaults.standard.set(menuBarMetrics.map(\.rawValue).sorted(), forKey: AppConstants.UserDefaultsKeys.menuBarMetrics) }
    }

    /// The monitor each menu bar value comes from.
    static func monitorSetting(for metric: MenuBarMetric) -> ReferenceWritableKeyPath<AppSettings, Bool> {
        switch metric {
        case .cpu: return \.cpuMonitoringEnabled
        case .gpu: return \.gpuMonitoringEnabled
        case .memory: return \.memoryPressureMonitoringEnabled
        case .disk: return \.diskSpaceMonitoringEnabled
        }
    }

    func isShownInMenuBar(_ metric: MenuBarMetric) -> Bool {
        menuBarMetrics.contains(metric) && self[keyPath: Self.monitorSetting(for: metric)]
    }

    /// Showing a value turns its monitor on: without it there is nothing to show.
    func setShownInMenuBar(_ metric: MenuBarMetric, _ shown: Bool) {
        if shown {
            self[keyPath: Self.monitorSetting(for: metric)] = true
            menuBarMetrics.insert(metric)
        } else {
            menuBarMetrics.remove(metric)
        }
    }

    var memoryPressureThreshold: Double {
        UserDefaults.standard.double(forKey: AppConstants.UserDefaultsKeys.memoryPressureThreshold)
    }

    var diskSpaceThreshold: Double {
        let val = UserDefaults.standard.double(forKey: AppConstants.UserDefaultsKeys.diskSpaceThreshold)
        return val > 0 ? val : AppConstants.defaultDiskSpaceThreshold
    }

    private var cancellables = Set<AnyCancellable>()

    private init() {
        UserDefaults.standard.register(defaults: [
            AppConstants.UserDefaultsKeys.keyboardShortcuts: true,
            AppConstants.UserDefaultsKeys.requireConfirmation: false,
            AppConstants.UserDefaultsKeys.hideMenuBarIcon: false,
            AppConstants.UserDefaultsKeys.memoryPressure: true,
            AppConstants.UserDefaultsKeys.memoryPressureThreshold: AppConstants.defaultMemoryPressureThreshold,
            AppConstants.UserDefaultsKeys.thermalState: false,
            AppConstants.UserDefaultsKeys.diskSpace: false,
            AppConstants.UserDefaultsKeys.diskSpaceThreshold: AppConstants.defaultDiskSpaceThreshold,
            AppConstants.UserDefaultsKeys.cpuMonitoring: false,
            AppConstants.UserDefaultsKeys.gpuMonitoring: false,
            AppConstants.UserDefaultsKeys.autoFreeMemory: false,
            AppConstants.UserDefaultsKeys.notifications: true,
            AppConstants.UserDefaultsKeys.autoUpdate: true,
        ])
        
        keyboardShortcutsEnabled = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.keyboardShortcuts)
        requireQuitConfirmation = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.requireConfirmation)
        hideMenuBarIcon = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.hideMenuBarIcon)
        memoryPressureMonitoringEnabled = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.memoryPressure)
        thermalStateMonitoringEnabled = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.thermalState)
        diskSpaceMonitoringEnabled = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.diskSpace)
        cpuMonitoringEnabled = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.cpuMonitoring)
        gpuMonitoringEnabled = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.gpuMonitoring)
        autoFreeMemoryEnabled = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.autoFreeMemory)

        notificationsEnabled = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.notifications)
        autoUpdateEnabled = UserDefaults.standard.bool(forKey: AppConstants.UserDefaultsKeys.autoUpdate)
        menuBarMetrics = Set((UserDefaults.standard.stringArray(forKey: AppConstants.UserDefaultsKeys.menuBarMetrics) ?? []).compactMap(MenuBarMetric.init))

        // receive(on:) matters: @Published fires before the new value is stored, observers would read the old one.
        Publishers.CombineLatest3($keyboardShortcutsEnabled, $hideMenuBarIcon, $menuBarMetrics)
        .dropFirst()
        .receive(on: DispatchQueue.main)
        .sink { _, _, _ in
            NotificationCenter.default.post(name: .settingsChanged, object: nil)
        }
        .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &cancellables)
    }

    /// Pulls values changed outside this object (e.g. @AppStorage, `defaults write`). Assigns only on difference: no feedback loop.
    func reload() {
        let d = UserDefaults.standard
        func sync(_ keyPath: ReferenceWritableKeyPath<AppSettings, Bool>, _ key: String) {
            let v = d.bool(forKey: key)
            if self[keyPath: keyPath] != v { self[keyPath: keyPath] = v }
        }
        typealias K = AppConstants.UserDefaultsKeys
        sync(\.keyboardShortcutsEnabled, K.keyboardShortcuts)
        sync(\.requireQuitConfirmation, K.requireConfirmation)
        sync(\.hideMenuBarIcon, K.hideMenuBarIcon)
        sync(\.memoryPressureMonitoringEnabled, K.memoryPressure)
        sync(\.thermalStateMonitoringEnabled, K.thermalState)
        sync(\.diskSpaceMonitoringEnabled, K.diskSpace)
        sync(\.cpuMonitoringEnabled, K.cpuMonitoring)
        sync(\.gpuMonitoringEnabled, K.gpuMonitoring)
        sync(\.autoFreeMemoryEnabled, K.autoFreeMemory)
        sync(\.notificationsEnabled, K.notifications)
        sync(\.autoUpdateEnabled, K.autoUpdate)
    }
}

/// Usage percentages that can be shown next to the menu bar icon, in display order.
enum MenuBarMetric: String, CaseIterable, Identifiable {
    case cpu, gpu, memory, disk

    var id: String { rawValue }

    /// Short label, needed to tell the numbers apart.
    var label: String {
        switch self {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .memory: return "RAM"
        case .disk: return "SSD"
        }
    }
}

extension Notification.Name {
    static let settingsChanged = Notification.Name("settingsChanged")
}
