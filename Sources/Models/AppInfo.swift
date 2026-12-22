import Foundation
import AppKit

struct AppInfo: Identifiable, Equatable {
    /// Includes the PID: two instances of one app are two rows.
    let id: String
    let name: String
    let bundleIdentifier: String
    let pid: pid_t
    let icon: NSImage
    let isActive: Bool
    let isHidden: Bool
    let bundleURL: URL?

    init(from runningApp: NSRunningApplication) {
        pid = runningApp.processIdentifier
        bundleIdentifier = runningApp.bundleIdentifier ?? ""
        id = "\(bundleIdentifier)#\(pid)"
        name = runningApp.localizedName ?? runningApp.bundleURL?.deletingPathExtension().lastPathComponent ?? "PID \(pid)"
        icon = runningApp.icon ?? NSWorkspace.shared.icon(forFile: runningApp.bundleURL?.path ?? "")
        isActive = runningApp.isActive
        isHidden = runningApp.isHidden
        bundleURL = runningApp.bundleURL
    }

    static func == (lhs: AppInfo, rhs: AppInfo) -> Bool {
        lhs.id == rhs.id && lhs.name == rhs.name && lhs.isActive == rhs.isActive && lhs.isHidden == rhs.isHidden
    }
}
