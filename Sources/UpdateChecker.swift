import AppKit
import Security

/// Same update system as File Explorer and TranslateIt: compares the latest GitHub release with the running version
/// once a day and offers to install it. Downloads the zip, verifies the signature, swaps the bundle and relaunches.
@MainActor final class UpdateChecker: ObservableObject {
    static let shared = UpdateChecker()

    struct Release {
        let tag: String
        let page: URL
        /// The .zip asset with the app, when the release has one: enables in-app install.
        let zip: URL?

        init?(_ json: [String: Any]) {
            guard let tag = json["tag_name"] as? String,
                  let page = (json["html_url"] as? String).flatMap(URL.init(string:)) else { return nil }
            self.tag = tag
            self.page = page
            zip = (json["assets"] as? [[String: Any]] ?? [])
                .first { ($0["name"] as? String)?.hasSuffix(".zip") == true }
                .flatMap { ($0["browser_download_url"] as? String).flatMap(URL.init(string:)) }
        }

        var version: String { tag.hasPrefix("v") ? String(tag.dropFirst()) : tag }
    }

    enum Trigger {
        case automatic
        /// Context menu: every outcome is an alert.
        case menu
        /// Settings page: outcomes are shown inline.
        case settings
    }

    /// Newest release found: stays offered in banner and menu even after "Later".
    @Published private(set) var available: Release?
    @Published private(set) var checking = false
    @Published private(set) var installing = false
    @Published private(set) var error: String?
    @Published private(set) var upToDate = false

    nonisolated static let lastCheckKey = "CloseAllLastUpdateCheck"
    private let skippedKey = "CloseAllSkippedVersion"

    let currentVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    /// Overridable from Info.plist (key CAUpdateURL), for forks and tests.
    private let endpoint = Bundle.main.object(forInfoDictionaryKey: "CAUpdateURL") as? String
        ?? "https://api.github.com/repos/Swallow74/closeall/releases/latest"

    private init() {}

    var installLabel: String { installing ? L.installing : canInstall ? L.installAndRestart : L.download }

    private var canInstall: Bool { available?.zip != nil && canSelfUpdate }

    /// "v1.2.0" > "1.1". Numeric, dot-separated; missing parts count as 0.
    nonisolated static func isNewer(_ remote: String, than local: String) -> Bool {
        func parts(_ s: String) -> [Int] {
            s.trimmingCharacters(in: CharacterSet(charactersIn: "vV")).split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
        }
        var (r, l) = (parts(remote), parts(local))
        while r.count < l.count { r.append(0) }
        while l.count < r.count { l.append(0) }
        return l.lexicographicallyPrecedes(r)
    }

    // MARK: - Check

    /// Shortly after launch, then hourly; `checkIfDue` limits it to once a day.
    func start() {
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            await checkIfDue()
        }
        let t = Timer(timeInterval: 3600, repeats: true) { _ in Task { @MainActor in await UpdateChecker.shared.checkIfDue() } }
        RunLoop.main.add(t, forMode: .common)
    }

    private func checkIfDue() async {
        let last = UserDefaults.standard.double(forKey: Self.lastCheckKey)
        if AppSettings.shared.autoUpdateEnabled, Date().timeIntervalSince1970 - last >= 86_400 { await check(.automatic) }
    }

    func check(_ trigger: Trigger) async {
        guard !checking, !installing, let url = URL(string: endpoint) else { return }
        checking = true
        error = nil
        upToDate = false
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let reply = try? await URLSession.shared.data(for: req)
        checking = false

        guard let (data, resp) = reply, (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let release = Release(json) else {
            if trigger != .automatic { error = L.updateCheckFailed }
            if trigger == .menu { Self.alert(L.updateCheckFailed, L.updateUnreachable) }
            return
        }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastCheckKey)

        guard Self.isNewer(release.tag, than: currentVersion) else {
            available = nil
            upToDate = true
            if trigger == .menu { Self.alert(L.upToDate, String(format: L.isLatestVersion, currentVersion)) }
            return
        }

        switch trigger {
        case .settings:
            available = release
        case .menu:
            available = release
            await offer()
        case .automatic:
            guard UserDefaults.standard.string(forKey: skippedKey) != release.tag else { return }
            available = release
            // Never steal focus from someone typing: Return would confirm the install.
            while CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) < 10 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
            }
            // The open popover already shows the banner.
            if !ProcessMonitor.shared.isActive && !installing && NSApp.modalWindow == nil { await offer() }
        }
    }

    func offer() async {
        guard let release = available, !installing else { return }
        let auto = canInstall
        let choice = Self.alert(String(format: L.updateTitle, release.version), String(format: L.updateYouHave, currentVersion),
                                buttons: (auto ? [L.installAndRestart] : []) + [L.downloadPage, L.later, L.skipVersion])
        switch choice + (auto ? 0 : 1) {
        case 0: await install()
        case 1: openReleasePage()
        case 3:
            UserDefaults.standard.set(release.tag, forKey: skippedKey)
            available = nil
        default: break
        }
    }

    func openReleasePage() {
        if let page = available?.page { NSWorkspace.shared.open(page) }
    }

    /// Installs in place when possible, otherwise opens the release page.
    func installOrOpen() {
        if canInstall { Task { await install() } } else { openReleasePage() }
    }

    // MARK: - Signature

    /// What an update must satisfy: same identifier and Team ID as this copy.
    /// Nil for ad-hoc builds: with no identity to compare, only the download page is offered.
    nonisolated private static let requirement: SecRequirement? = {
        var code: SecCode?, own: SecStaticCode?, info: CFDictionary?, req: SecRequirement?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &own) == errSecSuccess, let own,
              SecCodeCopySigningInformation(own, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] != nil,
              SecCodeCopyDesignatedRequirement(own, [], &req) == errSecSuccess else { return nil }
        return req
    }()

    /// Replaceable in place: signed .app in a writable folder (not a disk image nor a translocated copy).
    private var canSelfUpdate: Bool {
        let bundle = Bundle.main.bundleURL
        return bundle.pathExtension == "app"
            && FileManager.default.isWritableFile(atPath: bundle.deletingLastPathComponent().path)
            && Self.requirement != nil
    }

    nonisolated private static func isTrusted(_ app: URL) -> Bool {
        var code: SecStaticCode?
        guard let requirement, SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    // MARK: - Install

    private struct Failure: Error { let why: String }

    private func install() async {
        guard let release = available, let zip = release.zip, !installing else { return }
        installing = true
        defer { installing = false }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("CloseAllUpdate-\(UUID().uuidString)")
        do {
            guard let (tmp, resp) = try? await URLSession.shared.download(from: zip),
                  (resp as? HTTPURLResponse)?.statusCode == 200 else { throw Failure(why: L.updateDownloadFailed) }
            let current = currentVersion
            let app = try await Task.detached { try Self.unpack(tmp, into: work, newerThan: current) }.value
            try Self.launchSwap(to: app, work: work)
            NSApp.terminate(nil)
        } catch {
            try? FileManager.default.removeItem(at: work)
            let why = (error as? Failure)?.why ?? L.updatePrepareFailed
            self.error = why
            Self.alert(L.updateFailed, why + ". " + L.updateOpeningPage)
            openReleasePage()
        }
    }

    /// Unzips and checks it is this same app, newer, and signed by the same developer.
    nonisolated private static func unpack(_ tmp: URL, into work: URL, newerThan current: String) throws -> URL {
        let fm = FileManager.default
        let archive = work.appendingPathComponent("update.zip"), out = work.appendingPathComponent("x")
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        try fm.moveItem(at: tmp, to: archive)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", archive.path, out.path]
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0,
              let app = try fm.contentsOfDirectory(at: out, includingPropertiesForKeys: nil).first(where: { $0.pathExtension == "app" }),
              let info = NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              let version = info["CFBundleShortVersionString"] as? String, isNewer(version, than: current),
              isTrusted(app) else { throw Failure(why: L.updateNotVerified) }
        return app
    }

    /// The script outlives the app: waits for its exit, swaps the bundles (restores the old one if the copy fails), reopens.
    private static func launchSwap(to app: URL, work: URL) throws {
        let script = work.appendingPathComponent("swap.sh")
        try """
        #!/bin/bash
        while kill -0 "$1" 2>/dev/null; do sleep 0.2; done
        if mv "$2" "$4"; then
          if ditto "$3" "$2"; then rm -rf "$4"; else rm -rf "$2"; mv "$4" "$2"; fi
        fi
        xattr -dr com.apple.quarantine "$2" 2>/dev/null
        open "$2"
        # If the restore failed too, the old copy is still here: keep it.
        [ -e "$4" ] || rm -rf "$5"
        """.write(to: script, atomically: true, encoding: .utf8)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = [script.path, String(getpid()), Bundle.main.bundlePath, app.path,
                       work.appendingPathComponent("old.app").path, work.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
    }

    /// Returns the index of the pressed button.
    @discardableResult
    private static func alert(_ title: String, _ text: String, buttons: [String] = ["OK"]) -> Int {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        buttons.forEach { a.addButton(withTitle: $0) }
        return a.runModal().rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
    }
}
