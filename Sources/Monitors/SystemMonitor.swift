import Foundation
import Combine

enum Level: Int, Comparable {
    case normal, warning, critical

    static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }

    /// Higher value = worse.
    static func rising(_ value: Double, warning: Double, critical: Double) -> Level {
        value > critical ? .critical : value > warning ? .warning : .normal
    }

    /// Lower value = worse.
    static func falling(_ value: Double, warning: Double, critical: Double) -> Level {
        value < critical ? .critical : value < warning ? .warning : .normal
    }
}

/// Changes level only after `samples` consecutive readings on the same side, so short spikes raise no alarm.
struct AlertGate {
    let samples: Int
    private(set) var level: Level = .normal
    private var streak = 0
    private var pending: Level = .normal

    init(samples: Int) { self.samples = samples }

    /// Returns true when the level leaves `.normal` (time to notify).
    mutating func update(_ raw: Level) -> Bool {
        guard raw != level else { streak = 0; return false }
        let sameSide = streak > 0 && (raw > level) == (pending > level)
        // Keep the mildest reading of the streak: that is the level actually sustained.
        if sameSide { pending = raw > level ? min(pending, raw) : max(pending, raw) } else { pending = raw; streak = 0 }
        streak += 1
        guard streak >= samples else { return false }
        let wasNormal = level == .normal
        level = pending
        streak = 0
        return wasNormal
    }
}

/// Base of all monitors: follows its on/off setting, polls, and turns readings into a debounced level.
class SystemMonitor: ObservableObject {
    @Published private(set) var level: Level = .normal
    private(set) var isRunning = false

    var isWarningActive: Bool { level != .normal }
    var isCritical: Bool { level == .critical }

    private let interval: TimeInterval?
    private let samples: Int
    private var gate: AlertGate
    private var timer: Timer?
    private var enabledObserver: AnyCancellable?

    /// `interval` nil: no polling, the subclass calls `refresh()` itself.
    init(enabled: Published<Bool>.Publisher, interval: TimeInterval?, samples: Int) {
        self.interval = interval
        self.samples = samples
        gate = AlertGate(samples: samples)
        enabledObserver = enabled.removeDuplicates().sink { [weak self] on in
            if on { self?.start() } else { self?.stop() }
        }
    }

    /// Subclasses: take a reading and call `report` on the main thread.
    func refresh() {}
    /// Subclasses: clear published readings.
    func reset() {}
    /// Subclasses: title and body of the notification.
    func alertText() -> (title: String, body: String) { ("", "") }
    /// Subclasses: extra work when an alert starts.
    func alertStarted() {}

    final func report(_ raw: Level) {
        guard isRunning else { return }
        let shouldNotify = gate.update(raw)
        if gate.level != level { level = gate.level }
        if shouldNotify {
            let text = alertText()
            Notifier.post(id: String(describing: type(of: self)), title: text.title, body: text.body)
            alertStarted()
        }
    }

    private func start() {
        isRunning = true
        refresh()
        guard let interval else { return }
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in self?.refresh() }
        t.tolerance = interval * 0.2
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stop() {
        guard isRunning else { return }
        isRunning = false
        timer?.invalidate()
        timer = nil
        gate = AlertGate(samples: samples)
        level = .normal
        reset()
    }
}
