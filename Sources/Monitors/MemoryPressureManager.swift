import Foundation
import AppKit

final class MemoryPressureManager: SystemMonitor {
    static let shared = MemoryPressureManager()

    @Published private(set) var freeMemoryPercentage: Double = 1
    @Published private(set) var freeMemoryGB: Double = 0
    let totalMemoryGB = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824

    var usedMemoryGB: Double { totalMemoryGB - freeMemoryGB }

    private init() {
        super.init(enabled: AppSettings.shared.$memoryPressureMonitoringEnabled, interval: 5, samples: 2)
    }

    override func refresh() {
        guard let used = Self.usedBytes() else { return }
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        let free = max(total - used, 0)
        freeMemoryGB = free / 1_073_741_824
        freeMemoryPercentage = free / total
        report(.falling(freeMemoryPercentage, warning: AppSettings.shared.memoryPressureThreshold, critical: 0.1))
    }

    override func reset() {
        freeMemoryPercentage = 1
        freeMemoryGB = 0
    }

    override func alertText() -> (title: String, body: String) {
        (loc("Low Memory Warning"),
         String(format: loc("Free memory is at %.0f%% (%.1f GB / %.1f GB)"), freeMemoryPercentage * 100, freeMemoryGB, totalMemoryGB))
    }

    override func alertStarted() {
        if AppSettings.shared.autoFreeMemoryEnabled { autoFree() }
    }

    /// Same definition as Activity Monitor's "Memory Used": app memory + wired + compressed.
    private static func usedBytes() -> Double? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let app = Double(vm.internal_page_count) - Double(vm.purgeable_count)
        return (max(app, 0) + Double(vm.wire_count) + Double(vm.compressor_page_count)) * Double(vm_page_size)
    }

    // MARK: - Auto-free

    /// Quits the largest background apps, only as many as needed to get 5 points above the threshold.
    private func autoFree() {
        let target = AppSettings.shared.memoryPressureThreshold + 0.05
        let needed = UInt64(max(target - freeMemoryPercentage, 0) * totalMemoryGB * 1_073_741_824)
        let pm = ProcessManager.shared
        let candidates = pm.runningApps.filter {
            !$0.bundleIdentifier.isEmpty
                && $0.pid != NSWorkspace.shared.frontmostApplication?.processIdentifier
                && !pm.isAutoQuitProtected($0.bundleIdentifier)
        }
        let roots = ProcessTable.currentRoots()
        DispatchQueue.global(qos: .utility).async {
            let table = ProcessTable(ProcessScanner.scan(), roots: roots)
            let picked = Set(Self.pick(candidates.map { ($0.pid, table.memory(ofApp: $0.pid)) }, needed: needed))
            DispatchQueue.main.async {
                pm.quit(candidates.filter { picked.contains($0.pid) }, force: false) { closed in
                    guard !closed.isEmpty else { return }
                    let mb = closed.reduce(0.0) { $0 + Double(table.memory(ofApp: $1.pid)) } / 1_048_576
                    Notifier.post(id: "auto-free", title: loc("Memory Auto-Freed"),
                                  body: String.localizedStringWithFormat(loc("Quit %d app(s), freed %.0f MB of memory"), closed.count, mb),
                                  cooldown: 0)
                }
            }
        }
    }

    static func pick(_ apps: [(pid: pid_t, bytes: UInt64)], needed: UInt64) -> [pid_t] {
        var sum: UInt64 = 0
        var out: [pid_t] = []
        for app in apps.sorted(by: { $0.bytes > $1.bytes }) where sum < needed {
            out.append(app.pid)
            sum += app.bytes
        }
        return out
    }
}
