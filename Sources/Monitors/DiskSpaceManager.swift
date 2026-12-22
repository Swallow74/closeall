import Foundation

/// Free space of the startup volume, in decimal GB like Finder.
final class DiskSpaceManager: SystemMonitor {
    static let shared = DiskSpaceManager()

    @Published private(set) var freeGB: Double = 0
    @Published private(set) var totalGB: Double = 0

    var freePercentage: Double { totalGB > 0 ? min(freeGB / totalGB, 1) : 1 }

    private init() {
        super.init(enabled: AppSettings.shared.$diskSpaceMonitoringEnabled, interval: 60, samples: 1)
    }

    override func refresh() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [
                .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey,
            ])
            guard let total = values?.volumeTotalCapacity, total > 0,
                  let free = values?.volumeAvailableCapacityForImportantUsage else { return }
            DispatchQueue.main.async {
                guard let self, self.isRunning else { return }
                self.freeGB = Double(free) / 1e9
                self.totalGB = Double(total) / 1e9
                let threshold = AppSettings.shared.diskSpaceThreshold
                self.report(.falling(self.freeGB, warning: threshold, critical: threshold / 2))
            }
        }
    }

    override func reset() {
        freeGB = 0
        totalGB = 0
    }

    override func alertText() -> (title: String, body: String) {
        (loc("Low Disk Space Warning"),
         String(format: loc("Free disk space: %.1f GB (%.0f%% of %.0f GB)"), freeGB, freePercentage * 100, totalGB))
    }
}
