import Foundation
import IOKit

final class GPUManager: SystemMonitor {
    static let shared = GPUManager()

    @Published private(set) var gpuUtilizationPercent: Double = 0

    private init() {
        super.init(enabled: AppSettings.shared.$gpuMonitoringEnabled, interval: 3, samples: 3)
    }

    override func refresh() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let util = Self.readUtilization()
            DispatchQueue.main.async {
                guard let self, self.isRunning else { return }
                self.gpuUtilizationPercent = util
                self.report(.rising(util, warning: 70, critical: 90))
            }
        }
    }

    override func reset() { gpuUtilizationPercent = 0 }

    override func alertText() -> (title: String, body: String) {
        (loc("High GPU Usage Warning"), String(format: loc("GPU usage is at %.0f%%"), gpuUtilizationPercent))
    }

    private static func readUtilization() -> Double {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AGXAccelerator"), &iterator) == KERN_SUCCESS else {
            return 0
        }
        defer { IOObjectRelease(iterator) }

        var values: [Double] = []
        var service = IOIteratorNext(iterator)
        while service != 0 {
            if let stats = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any], let util = stats["Device Utilization %"] as? Int {
                values.append(Double(util))
            }
            IOObjectRelease(service)
            service = IOIteratorNext(iterator)
        }
        return values.isEmpty ? 0 : values.reduce(0, +) / Double(values.count)
    }
}
