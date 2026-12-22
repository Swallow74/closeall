import SwiftUI
import AppKit

/// Settings row that records a global shortcut.
struct ShortcutRow: View {
    let action: HotKeyAction
    @ObservedObject private var center = HotKeyCenter.shared
    @State private var monitor: Any?

    private var isRecording: Bool { monitor != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(action.title).foregroundColor(.secondary)
                Spacer()
                Button(isRecording ? L.pressKeys : center.shortcuts[action]?.display ?? L.recordShortcut) {
                    if isRecording { stop() } else { start() }
                }
                .controlSize(.small)
                .accessibilityLabel("\(action.title), \(center.shortcuts[action]?.display ?? L.recordShortcut)")
                if center.shortcuts[action] != nil {
                    IconButton(systemName: "xmark.circle.fill", label: L.clearShortcut, size: 11) {
                        stop()
                        _ = center.set(nil, for: action)
                    }
                }
            }
            if center.rejected.contains(action) {
                Text(L.shortcutRejected).font(.system(size: 10)).foregroundColor(.orange)
            }
        }
        .padding(.leading, 4)
        .onDisappear(perform: stop)
        .onReceive(NotificationCenter.default.publisher(for: NSPopover.didCloseNotification)) { _ in stop() }
    }

    private func start() {
        guard !center.isRecording else { return }   // one row at a time
        center.isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {   // Esc
                stop()
            } else if let shortcut = Shortcut(event: event), center.set(shortcut, for: action) {
                stop()
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func stop() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
        center.isRecording = false
    }
}
