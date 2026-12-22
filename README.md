# CloseAll - macOS Menu Bar App

CloseAll is a lightweight macOS menu bar app that lets you quit all running applications with a single click, with real-time system monitoring (memory, CPU, GPU, disk, thermal).

![CloseAll Screenshot](screenshot-v3.png)

## Install

1. Download `CloseAll.dmg` from the [latest release](https://github.com/Swallow74/closeall/releases/latest) and drag **CloseAll** to Applications.
2. Requires macOS 12+ on Apple Silicon. English and Italian, following the system language.
3. Updates: checked once a day; an alert offers **Install and Restart**, *Download Page*, *Later* or *Skip This Version*. Manual check from the right-click menu or Settings → About. Updates install only if signed by the same developer as the running copy.

## Project Structure

```
closeall/
├── Sources/
│   ├── main.swift                  # Entry point (manual NSApplication.run)
│   ├── AppDelegate.swift           # App delegate, setup StatusBarController
│   ├── AppSettings.swift           # UserDefaults-backed settings
│   ├── AppConstants.swift          # All constants: strings, keys, dimensions
│   ├── HotKeys.swift               # Configurable global shortcuts (model, persistence, registration)
│   ├── KeyboardShortcutManager.swift # Carbon RegisterEventHotKey wrapper
│   ├── LoginItemsManager.swift     # Launch at login (SMAppService)
│   ├── Notifier.swift              # User notifications (one place, with cooldown)
│   ├── ProcessManager.swift        # App list, quit, force quit, reopen, ignore
│   ├── ProcessScanner.swift        # libproc scan, process → app ownership, per-app memory and CPU
│   ├── UpdateChecker.swift         # Update check and signed self-update from GitHub Releases
│   ├── Models/AppInfo.swift
│   ├── Monitors/
│   │   ├── SystemMonitor.swift     # Base class: on/off setting, polling, debounced alert level
│   │   └── CPU / GPU / MemoryPressure / DiskSpace / ThermalState managers
│   └── Views/
│       ├── StatusBarController.swift   # NSStatusItem, percentages, context menu, popover
│       ├── PopoverContentView.swift    # Main view
│       ├── ListController.swift        # Keyboard navigation, stable row order, popover state
│       ├── AppRowView.swift            # App and process rows
│       ├── SettingsView.swift, ShortcutRow.swift, Components.swift
├── Tests/LogicTests.swift          # Unit tests of the pure logic
├── Resources/                      # Info.plist, icon, Italian strings, plural rules
├── project.yml                     # XcodeGen config
└── SPEC.md                         # Technical specification
```

## Build & Run

```bash
xcodegen generate --spec project.yml
xcodebuild -project CloseAll.xcodeproj -scheme CloseAll -destination 'platform=macOS,arch=arm64' build
```

Tests: `xcodebuild -project CloseAll.xcodeproj -scheme CloseAllTests -destination 'platform=macOS,arch=arm64' test`

The built app will be automatically copied to `/Applications/CloseAll.app`.

## Features

| Feature | Description |
|---------|-------------|
| **Quit All** | Closes all running apps at once |
| **Minimize All** | Hides all apps without closing them |
| **Reopen** | Brings back the apps closed by the last quit |
| **Quit All Except Front App** | From the right-click menu |
| **Keyboard Shortcuts** | `⌃⌥⌘Q` quit all, `⌃⌥⌘M` minimize all, plus one to open CloseAll — all configurable |
| **Keyboard Navigation** | `↑` `↓` choose, `↩` select, `⌘⌫` quit, `Esc` clear search or close |
| **Percentages in Menu Bar** | CPU, GPU, RAM and SSD usage next to the icon: any combination, or none |
| **Sorting** | By memory, CPU or name; rows stay still while the pointer is on the list |
| **Quit Selected** | Check apps, quit only those |
| **Force Quit** | Force close stubborn apps |
| **Ignore Apps** | Keep apps out of the list (Finder always ignored) |
| **Search** | Find running apps by name |
| **Hide Menu Icon** | Background-only mode, shortcuts still work |
| **Launch at Login** | Auto-start with your Mac |
| **Memory Pressure Monitor** | Real-time free RAM %, colored indicator + banner + critical alert + per-app memory (helpers included, same figure as Activity Monitor) |
| **CPU Monitor** | Global CPU % + per-app CPU usage shown in app list |
| **GPU Monitor** | GPU utilization % via IOKit AGXAccelerator, custom status bar icon |
| **Disk Space Monitor** | Free disk space GB/%, warning when below threshold |
| **Thermal State Monitor** | Tracks system thermal state (fair/serious/critical) |
| **Process Groups** | Shows child processes under each app with resident memory, expandable/collapsible |
| **Orphan Processes** | Lists non-system processes > 20 MB not tied to a visible app |
| **Auto-Free Memory** | When memory is low, quits the largest background apps, only as many as needed |
| **System Tray Icon** | Changes icon/color based on most critical system condition, tooltip shows all states |
| **No Dock Icon** | Runs silently in the menu bar |
| **Update Notifications** | Daily check, in-app install with signature verification |
| **Non-blocking quit** | Quits run in parallel without freezing the UI; apps that refuse are listed with a one-click Force Quit |
| **Row context menu** | Right-click an app: show, hide, reveal in Finder, protect, ignore, quit, force quit |
| **Localized** | English and Italian, follows the system language |
| **Zero Dependencies** | Pure Swift, no external libraries |

## Interactions

- **Left-click icon**: opens the app popover
- **Right-click icon**: quick actions (Minimize All, Quit All, Settings)
- **Click an app row**: select it for batch actions
- **Right-click an app row**: context menu (show, hide, reveal, protect, ignore, quit)
- **Reopen CloseAll** from Spotlight/Finder: opens the popover, even with the menu icon hidden
- **Hover on an app row**: shows quit and ignore buttons, plus CPU usage if > 5%
- **Hover on a process row**: shows terminate and force kill buttons with tooltips
- **Per-app memory**: memory of the app and its helpers shown as `X MB` or `X.X GB` next to each app
- **× button**: close the app gently
- **⚡ button**: force close unresponsive apps (asks first)
- **⌃⌥⌘Q**: quit all apps instantly
- **⌃⌥⌘M**: minimize all apps instantly

## Settings

- **Keyboard shortcuts**: enable/disable global shortcuts
- **Require confirmation**: confirmation dialog before Quit All
- **Hide menu icon**: hide from menu bar (shortcuts still work)
- **Memory pressure monitoring**: enable/disable memory monitor (on by default)
- **GPU monitoring**: enable/disable GPU monitor (off by default)
- **Thermal state monitoring**: enable/disable thermal monitor (off by default)
- **Disk space monitoring**: enable/disable disk space monitor (off by default)
- **CPU monitoring**: enable/disable CPU monitor (off by default)
- **Auto-free memory**: auto-quit background apps when memory is low (off by default)
- **Memory / disk thresholds**: choose when the warnings trigger
- **Usage % in menu bar**: which percentages to show, one or more
- **Notifications**: enable/disable all notifications
- **Check for updates daily**: enable/disable the automatic check
- **Launch at login**: auto-start with your Mac (macOS 13+: registered via SMAppService)

## Monitoring Levels

CPU and GPU alerts need about 9 seconds above the level, memory 10: short spikes raise no alarm. The menu bar icon shows the most severe alert.

Thresholds: the memory warning level (10–30%) and the disk warning level (5–100 GB) are configurable in Settings → Monitors. Values below are the defaults.

### Memory Pressure
| Level | Free Memory | Indicator |
|-------|-------------|-----------|
| Normal | > 20% | Green dot in header, standard menu bar icon |
| Warning | 10–20% | Orange dot, yellow triangle in menu bar |
| Critical | < 10% | Red dot, red octagon in menu bar |

### GPU Usage
| Level | Usage | Indicator |
|-------|-------|-----------|
| Normal | < 70% | White label, default icon |
| Warning | 70–90% | Orange label, orange icon in menu bar |
| Critical | > 90% | Red label, red icon in menu bar |

### CPU Usage
| Level | Usage | Indicator |
|-------|-------|-----------|
| Normal | < 80% | Green label |
| Warning | 80–95% | Orange label, orange CPU icon in menu bar |
| Critical | > 95% | Red label, red CPU icon in menu bar |

### Disk Space
| Level | Free Space | Indicator |
|-------|------------|-----------|
| Normal | > 10 GB | Green indicator |
| Warning | 5–10 GB | Orange indicator, disk icon in menu bar |
| Critical | < 5 GB | Red indicator |

### Thermal State
| Level | State | Indicator |
|-------|-------|-----------|
| Normal | Nominal/Fair | Green indicator |
| Warning | Serious | Orange indicator, thermometer icon in menu bar |
| Critical | Critical | Red indicator |

### Tooltip
The status bar icon tooltip shows a multi-line summary of all active monitors:

```
Memory: 45% free
Disk: 73% free
Thermal: Normal
CPU: 23%
```

Warning states are prefixed with ⚠ and shown in priority order.
