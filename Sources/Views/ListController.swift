import SwiftUI
import AppKit

enum SortOrder: String, CaseIterable {
    case memory, cpu, name

    var title: String {
        switch self {
        case .memory: return L.sortMemory
        case .cpu: return L.sortCPU
        case .name: return L.sortName
        }
    }
}

/// Set by StatusBarController, read by the views. A state and not a notification: the view is mounted
/// only when the popover first opens, and would miss anything posted before.
final class PopoverState: ObservableObject {
    static let shared = PopoverState()

    @Published var showSettings = false
    @Published private(set) var openCount = 0
    private(set) var isShown = false

    var isShowingList: Bool { isShown && !showSettings }

    func willOpen(settings: Bool) {
        showSettings = settings
        isShown = true
        openCount += 1
    }

    func didClose() { isShown = false }
}

/// Keyboard navigation of the app list, and a stable row order under the pointer.
final class ListController: ObservableObject {
    @Published var highlighted: String?
    /// Rows on screen, top to bottom.
    var ids: [String] = []
    var isPointerInside = false
    var onToggle: (String) -> Void = { _ in }
    var onQuit: (String) -> Void = { _ in }

    private var frozen: (key: String, ids: [String]) = ("", [])
    private var monitor: Any?

    init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, PopoverState.shared.isShowingList, NSApp.modalWindow == nil, self.handle(event) else { return event }
            return nil
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
    }

    /// Keeps the previous order while the pointer is on the list: rows must not move under a quit button.
    func stabilize(_ apps: [AppInfo], key: String) -> [AppInfo] {
        let order = isPointerInside && key == frozen.key ? Self.merge(sorted: apps.map(\.id), previous: frozen.ids) : apps.map(\.id)
        frozen = (key, order)
        let byID = Dictionary(apps.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return order.compactMap { byID[$0] }
    }

    /// `previous` order for what is still there, new items at the end.
    static func merge(sorted: [String], previous: [String]) -> [String] {
        let alive = Set(sorted), known = Set(previous)
        return previous.filter(alive.contains) + sorted.filter { !known.contains($0) }
    }

    private func handle(_ event: NSEvent) -> Bool {
        // An input method is composing text: arrows and Return belong to it.
        if let editor = event.window?.firstResponder as? NSTextView, editor.hasMarkedText() { return false }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch (Int(event.keyCode), mods) {
        case (125, []): move(1)                                                     // ↓
        case (126, []): move(-1)                                                    // ↑
        case (36, []):  guard let id = current else { return false }; onToggle(id)  // ↩
        case (51, [.command]): guard let id = current else { return false }; onQuit(id) // ⌘⌫
        default: return false
        }
        return true
    }

    private var current: String? { highlighted.flatMap { ids.contains($0) ? $0 : nil } }

    private func move(_ step: Int) {
        guard !ids.isEmpty else { return }
        guard let now = current, let i = ids.firstIndex(of: now) else {
            highlighted = step > 0 ? ids.first : ids.last
            return
        }
        highlighted = ids[min(max(i + step, 0), ids.count - 1)]
    }
}
