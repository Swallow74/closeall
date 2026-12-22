import Foundation

final class CPUManager: SystemMonitor {
    static let shared = CPUManager()

    @Published private(set) var globalCPUPercent: Double = 0

    private let queue = DispatchQueue(label: "closeall.cpu", qos: .utility)
    private var previousTicks: host_cpu_load_info?   // queue only

    private init() {
        super.init(enabled: AppSettings.shared.$cpuMonitoringEnabled, interval: 3, samples: 3)
    }

    override func refresh() {
        queue.async { [weak self] in
            guard let self, let percent = self.sample() else { return }
            DispatchQueue.main.async {
                guard self.isRunning else { return }
                self.globalCPUPercent = percent
                self.report(.rising(percent, warning: 80, critical: 95))
            }
        }
    }

    override func reset() {
        globalCPUPercent = 0
        queue.async { [weak self] in self?.previousTicks = nil }
    }

    override func alertText() -> (title: String, body: String) {
        (loc("High CPU Usage Warning"), String(format: loc("CPU usage is at %.0f%%"), globalCPUPercent))
    }

    /// CPU load since the previous call; nil on the first one.
    private func sample() -> Double? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        defer { previousTicks = load }
        guard let prev = previousTicks else { return nil }

        let user = Double(load.cpu_ticks.0 &- prev.cpu_ticks.0)
        let system = Double(load.cpu_ticks.1 &- prev.cpu_ticks.1)
        let idle = Double(load.cpu_ticks.2 &- prev.cpu_ticks.2)
        let nice = Double(load.cpu_ticks.3 &- prev.cpu_ticks.3)
        let total = user + system + idle + nice
        return total > 0 ? (user + system + nice) / total * 100 : nil
    }
}
