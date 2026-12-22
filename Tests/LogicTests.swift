import XCTest

/// Pure logic only: the sources are compiled into the test bundle, the app is never launched.
final class LogicTests: XCTestCase {
    private func proc(_ pid: pid_t, _ ppid: pid_t, responsible: pid_t = -1, start: UInt64 = 1, mem: UInt64 = 10, cpu: UInt64 = 0) -> ProcSnapshot {
        ProcSnapshot(pid: pid, ppid: ppid, responsible: responsible, startTime: start, name: "p\(pid)", isSystem: false, memory: mem, cpuNS: cpu)
    }

    func testVersionComparison() {
        XCTAssertTrue(UpdateChecker.isNewer("1.10.0", than: "1.9.9"))
        XCTAssertTrue(UpdateChecker.isNewer("2", than: "1.99"))
        XCTAssertFalse(UpdateChecker.isNewer("1.2", than: "1.2.0"))
        XCTAssertFalse(UpdateChecker.isNewer("1.1.9", than: "1.2.0"))
    }

    func testGateIgnoresSpikes() {
        var gate = AlertGate(samples: 3)
        for raw in [Level.critical, .critical, .normal, .critical, .critical, .normal] { XCTAssertFalse(gate.update(raw)) }
        XCTAssertEqual(gate.level, .normal)
    }

    func testGateRaisesSustainedLevelOnce() {
        var gate = AlertGate(samples: 3)
        // Swinging between warning and critical is a sustained warning.
        XCTAssertEqual([Level.critical, .warning, .critical].map { gate.update($0) }, [false, false, true])
        XCTAssertEqual(gate.level, .warning)
        XCTAssertEqual([Level.critical, .critical, .critical].map { gate.update($0) }, [false, false, false])
        XCTAssertEqual(gate.level, .critical)
        for _ in 0..<3 { _ = gate.update(.normal) }
        XCTAssertEqual(gate.level, .normal)
    }

    func testProcessOwnership() {
        // 100 = app; 101 child; 102 grandchild; 200 XPC helper launched by launchd; 300 unrelated
        let table = ProcessTable([proc(100, 1), proc(101, 100), proc(102, 101), proc(200, 1, responsible: 100), proc(300, 1)], roots: [100])
        XCTAssertEqual(Set(table.processes(ofApp: 100).map(\.pid)), [100, 101, 102, 200])
        XCTAssertEqual(table.memory(ofApp: 100), 40)
        XCTAssertNil(table.owner[300])
    }

    func testCPUIgnoresReusedPIDs() {
        let old = ProcessTable([proc(100, 1, cpu: 0), proc(101, 100, start: 1, cpu: 0)], roots: [100])
        let new = ProcessTable([proc(100, 1, cpu: 500_000_000), proc(101, 100, start: 2, cpu: 9_000_000_000)], roots: [100])
        XCTAssertEqual(new.cpu(since: old, elapsed: 1)[100]!, 50, accuracy: 0.001)
    }

    func testAutoFreeQuitsOnlyWhatIsNeeded() {
        let apps: [(pid: pid_t, bytes: UInt64)] = [(1, 100), (2, 500), (3, 300)]
        XCTAssertEqual(MemoryPressureManager.pick(apps, needed: 600), [2, 3])
        XCTAssertEqual(MemoryPressureManager.pick(apps, needed: 0), [])
    }

    func testRowOrderIsStable() {
        XCTAssertEqual(ListController.merge(sorted: ["c", "a", "d"], previous: ["a", "b", "c"]), ["a", "c", "d"])
    }

    func testShortcutRoundTrip() {
        let shortcut = HotKeyAction.quitAll.defaultShortcut!
        XCTAssertEqual(Shortcut(stored: shortcut.stored), shortcut)
        XCTAssertNil(Shortcut(stored: ""))
        XCTAssertTrue(shortcut.display.hasPrefix("⌃⌥⌘"))
    }

    func testLiveScanSeesThisProcess() {
        let me = ProcessScanner.scan().first { $0.pid == getpid() }
        XCTAssertNotNil(me)
        XCTAssertGreaterThan(me?.memory ?? 0, 0)
    }
}
