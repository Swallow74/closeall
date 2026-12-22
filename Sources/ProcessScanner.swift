import Foundation
import AppKit
import Darwin

struct ProcSnapshot {
    let pid: pid_t
    let ppid: pid_t
    /// Process macOS holds responsible for this one (links XPC helpers such as WebKit to their app).
    let responsible: pid_t
    let startTime: UInt64
    let name: String
    let isSystem: Bool
    let memory: UInt64
    let cpuNS: UInt64
}

/// Reads every process via libproc. Works without task_for_pid (no root/entitlement needed).
enum ProcessScanner {
    private static let timebase: mach_timebase_info_data_t = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return tb
    }()

    // Not in the public headers; when missing, grouping falls back to parent PIDs only.
    private static let responsiblePID: (@convention(c) (pid_t) -> pid_t)? = {
        guard let sym = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(sym, to: (@convention(c) (pid_t) -> pid_t).self)
    }()

    private static let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/"]

    static func scan() -> [ProcSnapshot] {
        let estimate = Int(proc_listallpids(nil, 0))
        var pids = [pid_t](repeating: 0, count: max(estimate * 2, 4096))
        let count = Int(proc_listallpids(&pids, Int32(MemoryLayout<pid_t>.size * pids.count)))
        guard count > 0 else { return [] }

        var out: [ProcSnapshot] = []
        out.reserveCapacity(count)
        var pathBuffer = [CChar](repeating: 0, count: 4096)

        for pid in pids.prefix(count) where pid > 0 {
            guard var info = taskInfo(pid) else { continue }

            let name: String
            var isSystem = false
            if proc_pidpath(pid, &pathBuffer, UInt32(pathBuffer.count)) > 0 {
                let path = String(cString: pathBuffer)
                name = (path as NSString).lastPathComponent
                isSystem = systemPrefixes.contains { path.hasPrefix($0) }
            } else {
                name = withUnsafeBytes(of: &info.pbsd.pbi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            }

            let ticks = info.ptinfo.pti_total_user &+ info.ptinfo.pti_total_system
            out.append(ProcSnapshot(
                pid: pid,
                ppid: pid_t(info.pbsd.pbi_ppid),
                responsible: responsiblePID?(pid) ?? -1,
                startTime: startTime(info),
                name: name,
                isSystem: isSystem,
                memory: footprint(pid) ?? info.ptinfo.pti_resident_size,
                cpuNS: ticks &* UInt64(timebase.numer) / UInt64(max(timebase.denom, 1))
            ))
        }
        return out
    }

    /// Sends the signal only if `pid` is still the process that was scanned (PIDs get reused).
    static func signal(_ proc: ProcSnapshot, _ sig: Int32) -> Bool {
        guard let info = taskInfo(proc.pid), startTime(info) == proc.startTime else { return true } // already gone
        return kill(proc.pid, sig) == 0
    }

    private static func startTime(_ info: proc_taskallinfo) -> UInt64 {
        info.pbsd.pbi_start_tvsec &* 1_000_000 &+ info.pbsd.pbi_start_tvusec
    }

    private static func taskInfo(_ pid: pid_t) -> proc_taskallinfo? {
        var info = proc_taskallinfo()
        let size = Int32(MemoryLayout<proc_taskallinfo>.size)
        return proc_pidinfo(pid, PROC_PIDTASKALLINFO, 0, &info, size) == size ? info : nil
    }

    /// The "Memory" column of Activity Monitor.
    private static func footprint(_ pid: pid_t) -> UInt64? {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        return result == 0 ? usage.ri_phys_footprint : nil
    }
}

/// One scan, with every process assigned to the app it belongs to.
struct ProcessTable {
    let byPID: [pid_t: ProcSnapshot]
    let owner: [pid_t: pid_t]
    private let members: [pid_t: [ProcSnapshot]]

    static let empty = ProcessTable([], roots: [])

    init(_ snapshots: [ProcSnapshot], roots: Set<pid_t>) {
        let byPID = Dictionary(snapshots.map { ($0.pid, $0) }, uniquingKeysWith: { a, _ in a })
        var owner: [pid_t: pid_t] = [:]
        for snap in snapshots {
            var cur = snap.pid
            for _ in 0..<32 {
                if roots.contains(cur) { owner[snap.pid] = cur; break }
                guard let p = byPID[cur]?.ppid, p > 1, p != cur else { break }
                cur = p
            }
            if owner[snap.pid] == nil, roots.contains(snap.responsible) { owner[snap.pid] = snap.responsible }
        }
        self.byPID = byPID
        self.owner = owner
        members = Dictionary(grouping: snapshots.filter { owner[$0.pid] != nil }, by: { owner[$0.pid]! })
    }

    /// Every regular app, ignored ones included: their helpers are not "background processes". Main thread.
    static func currentRoots() -> Set<pid_t> {
        Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
    }

    func processes(ofApp pid: pid_t) -> [ProcSnapshot] { members[pid] ?? [] }

    func memory(ofApp pid: pid_t) -> UInt64 { processes(ofApp: pid).reduce(0) { $0 + $1.memory } }

    /// CPU % per app (100 = one core) between two scans, helpers included.
    func cpu(since previous: ProcessTable, elapsed: TimeInterval) -> [pid_t: Double] {
        guard elapsed > 0 else { return [:] }
        var out: [pid_t: Double] = [:]
        for (app, procs) in members {
            var ns: UInt64 = 0
            for p in procs {
                if let old = previous.byPID[p.pid], old.startTime == p.startTime, p.cpuNS >= old.cpuNS { ns += p.cpuNS - old.cpuNS }
            }
            out[app] = Double(ns) / (elapsed * 1e9) * 100
        }
        return out
    }
}

/// Live per-process data. Scans only while the popover is open.
final class ProcessMonitor: ObservableObject {
    static let shared = ProcessMonitor()

    struct Reading {
        var table = ProcessTable.empty
        var cpu: [pid_t: Double] = [:]
    }

    @Published private(set) var reading = Reading()
    private(set) var isActive = false

    private let queue = DispatchQueue(label: "closeall.processes", qos: .userInitiated)
    private var last: (table: ProcessTable, time: Date)?   // queue only
    private var timer: Timer?

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        timer?.invalidate()
        timer = nil
        guard active else {
            queue.async { self.last = nil }
            return
        }
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.refresh() } // CPU needs two samples
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func refresh() {
        guard isActive else { return }
        let roots = ProcessTable.currentRoots()
        queue.async {
            let table = ProcessTable(ProcessScanner.scan(), roots: roots)
            let now = Date()
            var cpu: [pid_t: Double]?
            if let last = self.last {
                let elapsed = now.timeIntervalSince(last.time)
                if elapsed >= 0.5 {
                    cpu = table.cpu(since: last.table, elapsed: elapsed)
                    self.last = (table, now)
                }
            } else {
                self.last = (table, now)
            }
            DispatchQueue.main.async { self.reading = Reading(table: table, cpu: cpu ?? self.reading.cpu) }
        }
    }
}
