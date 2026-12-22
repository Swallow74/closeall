import SwiftUI
import AppKit

struct PopoverContentView: View {
    @ObservedObject var processManager: ProcessManager
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var memoryManager = MemoryPressureManager.shared
    @ObservedObject private var thermalManager = ThermalStateManager.shared
    @ObservedObject private var diskManager = DiskSpaceManager.shared
    @ObservedObject private var cpuManager = CPUManager.shared
    @ObservedObject private var gpuManager = GPUManager.shared
    @ObservedObject private var updateChecker = UpdateChecker.shared
    @ObservedObject private var processMonitor = ProcessMonitor.shared
    @ObservedObject private var state = PopoverState.shared
    @StateObject private var list = ListController()
    @AppStorage(AppConstants.UserDefaultsKeys.sortOrder) private var sortOrder = SortOrder.memory
    var onDismiss: () -> Void = {}

    @State private var searchText = ""
    @State private var expandedApps: Set<String> = []
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            if state.showSettings {
                SettingsView(processManager: processManager, onBack: { state.showSettings = false })
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                mainView
                    .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.18), value: state.showSettings)
        .frame(width: AppConstants.popoverWidth, height: AppConstants.popoverHeight)
        .onAppear {
            prepareForOpening()
            list.onToggle = { processManager.toggleSelection($0) }
            list.onQuit = { id in
                if let app = processManager.runningApps.first(where: { $0.id == id }) { processManager.quitApp(app) }
            }
        }
        .onChange(of: searchText) { _ in list.highlighted = nil }
        .onChange(of: state.openCount) { _ in prepareForOpening() }
    }

    private func prepareForOpening() {
        searchText = ""
        list.highlighted = nil
        list.isPointerInside = false
        searchFocused = false   // still true from last time: setting it to true again would do nothing
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { searchFocused = !state.showSettings }
    }

    // MARK: - Main

    private var mainView: some View {
        VStack(spacing: 0) {
            banners
            headerView
            Divider()
            appListView
            footerView
        }
    }

    // MARK: - Banners

    private var banners: some View {
        VStack(spacing: 1) {
            if settings.memoryPressureMonitoringEnabled && memoryManager.isWarningActive {
                warningBanner(
                    icon: "exclamationmark.triangle.fill",
                    level: memoryManager.isCritical ? .critical : .warning,
                    text: String(format: L.memoryWarningMessage, memoryManager.freeMemoryPercentage * 100,
                                 memoryManager.freeMemoryGB, memoryManager.totalMemoryGB)
                )
            }
            if settings.thermalStateMonitoringEnabled && thermalManager.isWarningActive {
                warningBanner(
                    icon: "thermometer.sun.fill",
                    level: thermalManager.isCritical ? .critical : .warning,
                    text: String(format: L.thermalWarningMessage, thermalManager.localizedState)
                )
            }
            if settings.diskSpaceMonitoringEnabled && diskManager.isWarningActive {
                warningBanner(
                    icon: "externaldrive.badge.exclamationmark",
                    level: diskManager.isCritical ? .critical : .warning,
                    text: String(format: L.diskWarningMessage, diskManager.freeGB,
                                 diskManager.freePercentage * 100, diskManager.totalGB)
                )
            }
            if settings.cpuMonitoringEnabled && cpuManager.isWarningActive {
                warningBanner(
                    icon: "cpu.fill",
                    level: cpuManager.isCritical ? .critical : .warning,
                    text: String(format: L.cpuWarningMessage, cpuManager.globalCPUPercent)
                )
            }
            if settings.gpuMonitoringEnabled && gpuManager.isWarningActive {
                warningBanner(
                    image: Image(nsImage: GPUIconHelper.icon(tint: .white, size: NSSize(width: 12, height: 12))),
                    level: gpuManager.isCritical ? .critical : .warning,
                    text: String(format: L.gpuWarningMessage, gpuManager.gpuUtilizationPercent)
                )
            }
            if !processManager.failedApps.isEmpty {
                failureBanner
            }
            if let release = updateChecker.available {
                updateBanner(release)
            }
        }
    }

    private func warningBanner(icon: String, level: Level, text: String) -> some View {
        warningBanner(image: Image(systemName: icon), level: level, text: text)
    }

    private func warningBanner(image: Image, level: Level, text: String) -> some View {
        HStack(spacing: 8) {
            image
                .font(.system(size: 12))
                .foregroundColor(.white)
                .frame(width: 14, height: 14)
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(level.color.opacity(0.9))
        .accessibilityElement(children: .combine)
    }

    private var failureBanner: some View {
        let names = processManager.failedApps.map(\.name).joined(separator: ", ")
        return HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle.fill")
                .foregroundColor(.orange)
                .font(.system(size: 13))
            VStack(alignment: .leading, spacing: 0) {
                Text(L.plural(L.failedToQuit, processManager.failedApps.count))
                    .font(.system(size: 11, weight: .semibold))
                Text(names)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer()
            Button(L.forceQuit) {
                confirmOutside(title: L.forceQuit, message: String(format: L.forceQuitMessage, names), button: L.forceQuit) {
                    processManager.retryFailedWithForce()
                }
            }
            .controlSize(.small)
            IconButton(systemName: "xmark", label: L.dismiss, size: 10) { processManager.dismissFailures() }
        }
        .padding(.horizontal, AppConstants.headerPaddingH)
        .padding(.vertical, 6)
        .background(Color.orange.opacity(0.14))
    }

    private func updateBanner(_ release: UpdateChecker.Release) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 12))
                .foregroundColor(.accentColor)
            Text(String(format: L.updateAvailable, release.version))
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.accentColor)
            Spacer()
            Button(L.releaseNotes) { updateChecker.openReleasePage() }
                .buttonStyle(.plain)
                .font(.system(size: 11))
                .foregroundColor(.secondary)
            Button(updateChecker.installLabel) {
                updateChecker.installOrOpen()
            }
            .controlSize(.small)
            .disabled(updateChecker.installing)
        }
        .padding(.horizontal, AppConstants.headerPaddingH)
        .padding(.vertical, 5)
        .background(Color.accentColor.opacity(0.1))
    }

    // MARK: - Header

    private var headerView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 5) {
                metricChips
                Spacer(minLength: 0)
                IconButton(systemName: "gearshape", label: L.settings, size: 14) { state.showSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
            }

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                TextField(L.searchPlaceholder, text: $searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .focused($searchFocused)
                    .onExitCommand { if searchText.isEmpty { onDismiss() } else { searchText = "" } }
                    .tooltip(L.keyboardHint)
                if !searchText.isEmpty {
                    Button(action: { searchText = "" }) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L.clearSearch)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color(NSColor.textBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(searchFocused ? 0.25 : 0.1), lineWidth: 1))

            HStack {
                Text(summaryText)
                    .lineLimit(1)
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Spacer()
                Menu {
                    Picker(L.sortBy, selection: $sortOrder) {
                        ForEach(availableSorts, id: \.self) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Text(effectiveSort.title).font(.system(size: 10))
                }
                .menuStyle(.borderlessButton)
                .foregroundColor(.secondary)
                .fixedSize()
                .tooltip(L.sortBy)
                .accessibilityLabel("\(L.sortBy): \(effectiveSort.title)")
                Button(action: {
                    if allVisibleSelected { processManager.deselectAll() } else { processManager.select(visibleApps.map(\.id)) }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: allVisibleSelected ? "checkmark.circle.fill" : "circle")
                        Text(allVisibleSelected ? L.deselectAll : L.selectAll)
                    }
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .fixedSize()
                }
                .buttonStyle(.plain)
                .disabled(visibleApps.isEmpty)
            }
        }
        .padding(.horizontal, AppConstants.headerPaddingH)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private var summaryText: String {
        let sel = processManager.selectedAppIds.count
        let apps = L.plural(L.appsCount, visibleApps.count)
        return sel > 0 ? "\(apps) · \(L.plural(L.selectedCount, sel))" : apps
    }

    private var allVisibleSelected: Bool {
        let ids = visibleApps.map(\.id)
        return !ids.isEmpty && processManager.selectedAppIds.isSuperset(of: ids)
    }

    @ViewBuilder
    private var metricChips: some View {
        if settings.cpuMonitoringEnabled {
            MetricChip(icon: Image(systemName: "cpu"),
                       text: String(format: "%.0f%%", cpuManager.globalCPUPercent),
                       level: cpuManager.isCritical ? .critical : cpuManager.isWarningActive ? .warning : .normal,
                       help: String(format: L.cpuPressureGood, cpuManager.globalCPUPercent))
        }
        if settings.gpuMonitoringEnabled {
            let tint: NSColor? = gpuManager.isCritical ? .systemRed : gpuManager.isWarningActive ? .systemOrange : nil
            MetricChip(icon: Image(nsImage: GPUIconHelper.icon(tint: tint, size: NSSize(width: 12, height: 12))).renderingMode(tint == nil ? .template : .original),
                       text: String(format: "%.0f%%", gpuManager.gpuUtilizationPercent),
                       level: gpuManager.isCritical ? .critical : gpuManager.isWarningActive ? .warning : .normal,
                       help: String(format: L.gpuPressureGood, gpuManager.gpuUtilizationPercent))
        }
        if settings.memoryPressureMonitoringEnabled {
            MetricChip(icon: Image(systemName: "memorychip"),
                       text: String(format: "%.0f%%", (1 - memoryManager.freeMemoryPercentage) * 100),
                       level: memoryManager.isCritical ? .critical : memoryManager.isWarningActive ? .warning : .normal,
                       help: String(format: L.memoryDetail, (1 - memoryManager.freeMemoryPercentage) * 100,
                                    memoryManager.usedMemoryGB, memoryManager.freeMemoryGB, memoryManager.totalMemoryGB))
        }
        if settings.diskSpaceMonitoringEnabled && diskManager.totalGB > 0 {
            MetricChip(icon: Image(systemName: "externaldrive"),
                       text: String(format: "%.0f GB", diskManager.freeGB),
                       level: diskManager.isCritical ? .critical : diskManager.isWarningActive ? .warning : .normal,
                       help: String(format: L.diskDetail, diskManager.freeGB, diskManager.totalGB))
        }
        if settings.thermalStateMonitoringEnabled {
            MetricChip(icon: Image(systemName: "thermometer"),
                       text: thermalManager.thermalState == .nominal ? "OK" : thermalManager.localizedState,
                       level: thermalManager.isCritical ? .critical : thermalManager.isWarningActive ? .warning : .normal,
                       help: String(format: L.thermalGood, thermalManager.localizedState))
        }
    }

    // MARK: - List

    private var query: String { searchText.trimmingCharacters(in: .whitespaces) }

    private func matches(_ name: String) -> Bool {
        query.isEmpty || name.localizedCaseInsensitiveContains(query)
    }

    private func helpers(of app: AppInfo) -> [ProcSnapshot] {
        processMonitor.reading.table.processes(ofApp: app.pid).filter { $0.pid != app.pid }
    }

    private var availableSorts: [SortOrder] {
        SortOrder.allCases.filter {
            switch $0 {
            case .memory: return settings.memoryPressureMonitoringEnabled
            case .cpu: return settings.cpuMonitoringEnabled
            case .name: return true
            }
        }
    }

    private var effectiveSort: SortOrder { availableSorts.contains(sortOrder) ? sortOrder : .name }

    /// Apps matching the search (by name or by one of their processes), in display order.
    private var visibleApps: [AppInfo] {
        let reading = processMonitor.reading
        let apps = processManager.runningApps.filter { app in
            matches(app.name) || helpers(of: app).contains { matches($0.name) }
        }
        let sorted: [AppInfo]
        switch effectiveSort {
        case .name:
            sorted = apps.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        case .memory:
            sorted = Self.descending(apps) { Double(reading.table.memory(ofApp: $0.pid)) }
        case .cpu:
            sorted = Self.descending(apps) { reading.cpu[$0.pid] ?? 0 }
        }
        return list.stabilize(sorted, key: "\(effectiveSort)|\(query)")
    }

    private static func descending(_ apps: [AppInfo], by value: (AppInfo) -> Double) -> [AppInfo] {
        let values = Dictionary(apps.map { ($0.id, value($0)) }, uniquingKeysWith: { a, _ in a })
        return apps.sorted { a, b in
            let va = values[a.id] ?? 0, vb = values[b.id] ?? 0
            return va == vb ? a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending : va > vb
        }
    }

    /// User processes above 20 MB that belong to no app.
    private var backgroundProcesses: [ProcSnapshot] {
        guard settings.memoryPressureMonitoringEnabled else { return [] }
        let table = processMonitor.reading.table
        let ownPID = getpid()
        let found = table.byPID.values.filter { proc in
            guard table.owner[proc.pid] == nil, proc.pid != ownPID, !proc.isSystem, !proc.name.isEmpty else { return false }
            return proc.memory > 20 * 1_048_576 && matches(proc.name)
        }
        return found.sorted { a, b in a.memory == b.memory ? a.pid < b.pid : a.memory > b.memory }
    }

    private var appListView: some View {
        let apps = visibleApps
        let background = backgroundProcesses
        list.ids = apps.map(\.id)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(apps) { appSection($0) }

                    if !background.isEmpty {
                        SectionLabel(text: L.backgroundProcesses)
                        ForEach(background, id: \.pid) { processRow($0, indent: false) }
                    }

                    if apps.isEmpty && background.isEmpty {
                        emptyState(searching: !query.isEmpty)
                    }
                }
                .padding(.horizontal, AppConstants.listPaddingH)
                .padding(.vertical, 6)
            }
            .onChange(of: list.highlighted) { id in
                if let id { proxy.scrollTo(id) }
            }
        }
        .frame(maxHeight: .infinity)
        .onHover { list.isPointerInside = $0 }
    }

    @ViewBuilder
    private func appSection(_ app: AppInfo) -> some View {
        let children = helpers(of: app).sorted { a, b in a.memory > b.memory }
        let foundInside = !query.isEmpty && !matches(app.name)   // listed only because one of its processes matches
        let expanded = foundInside || expandedApps.contains(app.id)
        appRow(app, hasChildren: !children.isEmpty, expanded: expanded)
        if expanded {
            ForEach(children, id: \.pid) { processRow($0, indent: true) }
        }
    }

    private func processRow(_ proc: ProcSnapshot, indent: Bool) -> some View {
        ProcessRowView(proc: proc, indent: indent) { force in
            guard force else { return processManager.terminateProcess(proc, force: false) }
            confirmOutside(title: L.forceKill, message: String(format: L.forceKillMessage, proc.name, proc.pid), button: L.forceKill) {
                processManager.terminateProcess(proc, force: true)
            }
        }
    }

    private func appRow(_ app: AppInfo, hasChildren: Bool, expanded: Bool) -> some View {
        AppRowView(
            app: app,
            isIgnored: processManager.ignoredBundleIdentifiers.contains(app.bundleIdentifier),
            isSelected: processManager.selectedAppIds.contains(app.id),
            isQuitting: processManager.isQuitting(app.id),
            isProtected: processManager.isAutoQuitProtected(app.bundleIdentifier),
            cpuPercent: settings.cpuMonitoringEnabled ? processMonitor.reading.cpu[app.pid] : nil,
            memoryUsage: settings.memoryPressureMonitoringEnabled ? processMonitor.reading.table.memory(ofApp: app.pid) : nil,
            hasChildren: hasChildren,
            isExpanded: expanded,
            isHighlighted: list.highlighted == app.id,
            onToggleExpand: {
                if expandedApps.contains(app.id) { expandedApps.remove(app.id) } else { expandedApps.insert(app.id) }
            },
            actions: AppRowActions(
                quit: { force in
                    guard force else { return processManager.quitApp(app) }
                    confirmOutside(title: L.forceQuit, message: String(format: L.forceQuitMessage, app.name), button: L.forceQuit) {
                        processManager.quitApp(app, force: true)
                    }
                },
                toggleSelect: { processManager.toggleSelection(app.id) },
                toggleIgnore: { processManager.toggleIgnored(app.bundleIdentifier) },
                toggleProtect: { processManager.toggleAutoQuitProtection(app.bundleIdentifier) },
                toggleHidden: { processManager.toggleHidden(app) },
                reveal: { processManager.revealInFinder(app) },
                activate: { processManager.activate(app); onDismiss() }
            )
        )
    }

    /// Closes the popover first: a modal alert over a transient popover would leave it half-dismissed.
    private func confirmOutside(title: String, message: String, button: String, _ action: @escaping () -> Void) {
        onDismiss()
        DispatchQueue.main.async {
            if Confirm.ask(title: title, message: message, button: button) { action() }
        }
    }

    private func emptyState(searching: Bool) -> some View {
        VStack(spacing: 8) {
            Image(systemName: searching ? "magnifyingglass" : "checkmark.circle")
                .font(.system(size: 28))
                .foregroundColor(.secondary)
            Text(searching ? String(format: L.noMatch, searchText) : L.nothingToQuit)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 120)
    }

    // MARK: - Footer

    private var footerView: some View {
        let hasSelection = !processManager.selectedAppIds.isEmpty
        let count = processManager.selectedAppIds.count
        return VStack(spacing: 0) {
            Divider()
            VStack(spacing: 8) {
                if hasSelection {
                    HStack(spacing: 6) {
                        Button(action: quitSelected) {
                            Label("\(L.quitSelected) (\(count))", systemImage: "xmark.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.accentColor)

                        Button(action: forceQuitSelected) {
                            Image(systemName: "bolt.fill").frame(width: 14)
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)
                        .tooltip(L.forceQuit)
                        .accessibilityLabel(L.forceQuit)

                        Button(action: {
                            onDismiss()
                            DispatchQueue.main.async { processManager.minimizeSelectedApps() }
                        }) {
                            Image(systemName: "eye.slash").frame(width: 14)
                        }
                        .buttonStyle(.bordered)
                        .tooltip(L.hide)
                        .accessibilityLabel(L.hide)
                    }
                    .controlSize(.regular)
                } else {
                    HStack(spacing: 8) {
                        Button(action: {
                            onDismiss()
                            DispatchQueue.main.async { processManager.minimizeAllApps() }
                        }) {
                            Label(L.minimizeAll, systemImage: "eye.slash")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tooltip([L.minimizeAll, HotKeyCenter.shared.display(.minimizeAll)].compactMap { $0 }.joined(separator: "  "))

                        Button(action: {
                            onDismiss()
                            DispatchQueue.main.async { QuitCoordinator.requestQuitAll() }
                        }) {
                            Label("\(L.quitAll) (\(processManager.runningApps.count))", systemImage: "xmark.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.red)
                        .disabled(processManager.runningApps.isEmpty)
                        .tooltip([L.quitAll, HotKeyCenter.shared.display(.quitAll)].compactMap { $0 }.joined(separator: "  "))
                    }
                    .controlSize(.regular)
                }

                HStack {
                    if !processManager.lastClosedPaths.isEmpty {
                        Button(action: { processManager.reopenLastClosed() }) {
                            Label("\(L.reopenLast) (\(processManager.lastClosedPaths.count))", systemImage: "arrow.uturn.backward")
                        }
                        Spacer()
                    }
                    Button(action: { NSApplication.shared.terminate(nil) }) {
                        Label(L.quitCloseAll, systemImage: "power")
                    }
                    .keyboardShortcut("q", modifiers: .command)
                }
                .font(.system(size: 10))
                .foregroundColor(.secondary)
                .buttonStyle(.plain)
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, AppConstants.footerPaddingH)
            .padding(.vertical, 10)
        }
    }

    private func quitSelected() {
        let count = processManager.selectedAppIds.count
        onDismiss()
        DispatchQueue.main.async {
            if !settings.requireQuitConfirmation
                || Confirm.ask(title: L.quitSelectedTitle, message: L.plural(L.quitSelectedMessage, count), button: L.quit) {
                processManager.quitSelectedApps(force: false)
            }
        }
    }

    private func forceQuitSelected() {
        confirmOutside(title: L.forceQuitSelectedTitle,
                       message: L.plural(L.forceQuitSelectedMessage, processManager.selectedAppIds.count),
                       button: L.forceQuit) {
            processManager.quitSelectedApps(force: true)
        }
    }
}
