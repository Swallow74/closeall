import Foundation

final class ThermalStateManager: SystemMonitor {
    static let shared = ThermalStateManager()

    @Published private(set) var thermalState: ProcessInfo.ThermalState = .nominal

    var localizedState: String {
        switch thermalState {
        case .nominal: return L.thermalStateNominal
        case .fair: return L.thermalStateFair
        case .serious: return L.thermalStateSerious
        case .critical: return L.thermalStateCritical
        @unknown default: return "?"
        }
    }

    private init() {
        super.init(enabled: AppSettings.shared.$thermalStateMonitoringEnabled, interval: nil, samples: 1)
        NotificationCenter.default.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification,
                                               object: nil, queue: .main) { [weak self] _ in self?.refresh() }
    }

    override func refresh() {
        guard isRunning else { return }
        thermalState = ProcessInfo.processInfo.thermalState
        report(thermalState == .critical ? .critical : thermalState == .serious ? .warning : .normal)
    }

    override func alertText() -> (title: String, body: String) {
        (loc("Thermal Warning"), String(format: loc("System thermal state is %@"), localizedState))
    }
}
