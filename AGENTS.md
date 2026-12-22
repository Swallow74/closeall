# CloseAll - Agent Instructions

## Build & Run
- **Generate project**: `xcodegen generate --spec project.yml` (always run before building)
- **Build**: `xcodebuild -project CloseAll.xcodeproj -scheme CloseAll -destination 'platform=macOS,arch=arm64' build`
- **Test**: `xcodebuild -project CloseAll.xcodeproj -scheme CloseAllTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build/dd test` (pure logic; sources compiled into the bundle, app not launched). `release.sh` runs them.
- **UI test safely**: build with `PRODUCT_BUNDLE_IDENTIFIER=com.closeall.uitest PRODUCT_NAME=CloseAllUITest`: separate defaults. Set `CloseAllKeyboardShortcutsEnabled` false there, never press Quit All.
- **Deployment target**: macOS 12.0+, arm64 only, Swift 5.9

## Architecture
- **Menu bar app** (`LSUIElement = YES`), no Dock icon, no main window
- **Entry point**: `Sources/main.swift` → `AppDelegate` → `StatusBarController` → popover with SwiftUI
- **MVVM**: `ProcessManager` (singleton, @Published) drives all UI via Combine
- **Key files**:
  - `AppDelegate.swift` — keyboard shortcut registration, settings change observer
  - `ProcessManager.swift` — running apps list, quit/minimize logic, ignored apps persistence
  - `StatusBarController.swift` — status bar button, popover lifecycle, right-click context menu
  - `PopoverContentView.swift` — main UI: app list, settings toggles, footer actions
  - `AppSettings.swift` — UserDefaults-backed settings (keyboard shortcuts, confirmation, hide icon)
  - `HotKeys.swift` — configurable shortcuts (`HotKeyAction`, `HotKeyCenter`); hotkeys are suspended while recording
  - `Monitors/SystemMonitor.swift` — base of the 5 monitors: setting, timer, `AlertGate` debounce. New monitor = subclass with `refresh/reset/alertText`
  - `UpdateChecker.swift` — same system as TranslateIt/File Explorer: hourly timer, once a day, alert; the update must satisfy the running copy's designated requirement (ad-hoc builds only get the download page). `CAUpdateURL` in Info.plist overrides the endpoint for tests
  - `Notifier.swift` — only place that posts notifications
  - `ListController.swift` — keyboard navigation, frozen row order under the pointer, `PopoverState`
  - `KeyboardShortcutManager.swift` — global hotkeys via Carbon `RegisterEventHotKey` (no Accessibility permission)
  - `ProcessScanner.swift` — libproc scan (footprint, CPU time), `ProcessTable` assigns processes to apps by parent PID, then by responsible PID (WebKit/XPC helpers); no `task_for_pid`
  - `LoginItemsManager.swift` — launch at login via `SMAppService` (macOS 13+), fallback opens Login Items pane
  - `Views/SettingsView.swift`, `Views/Components.swift` — settings page, shared chips/badges/tooltips
  - `AppConstants.swift` — all string keys, dimensions, UserDefaults keys, key combos

## Settings (UserDefaults)
- `CloseAllKeyboardShortcutsEnabled` — toggle global shortcuts on/off
- `CloseAllRequireQuitConfirmation` — require dialog before "Quit All"
- `CloseAllHideMenuBarIcon` — hide status bar icon (shortcuts still work)
- `CloseAllIgnoredApps` — persisted array of bundle identifiers (Finder always included)

## Keyboard Shortcuts
- Defaults `^⌥⌘Q` quit all, `^⌥⌘M` minimize all, none for open; stored in `CloseAllHotKey.<action>` as `keyCode:modifiers`, empty = cleared
- Re-launching the app (Spotlight/Finder) opens the popover: way back in when the icon is hidden

## Right-Click Context Menu
- Rebuilt at each opening (`buildContextMenu`): open, minimize, quit all, quit all except front, reopen last closed, settings, updates

## Release
**Regola: a ogni sessione che modifica il codice dell'app, pubblica sempre una nuova release** (bump versione + `Tools/release.sh`): è l'unico modo in cui le app degli utenti si aggiornano (updater in-app legge la release GitHub). Commit sul repo non basta.

1. Bump `MARKETING_VERSION` in `project.yml`, commit (the script pushes)
2. `./Tools/release.sh "v<version>: short title"` — fully automatic: build Release, Developer ID signature, notarization (keychain profile `dev-notary`, shared by all apps), staple, `CloseAll.zip` + `CloseAll.dmg`, git tag, `gh release create` with both assets (notes = commit subjects since the previous tag). `DRY=1` stops before tag/publish.
3. The `gh` CLI is already authenticated: do not read token files. The zip is what the in-app updater downloads, the DMG is for manual installs.

## Screenshot (README)
- File: `screenshot-v3.png` (riferito in README.md come `![CloseAll Screenshot](screenshot-v3.png)`)
- **Attenzione**: gli screenshot di macOS sono in formato HEIF/HEIC anche se l'estensione è `.png`. Vanno convertiti in vero PNG con `sips -s format png <input> --out <output>` prima di committarli.
- Se il CDN di GitHub continua a servire la vecchia versione, rinominare il file (es. `screenshot-v3.png`) e aggiornare il README per forzare il refresh.

## Localization
- Strings: `AppConstants.Localizable` (alias `L`) wraps `loc()` = `NSLocalizedString`; key = English text. Italian in `Resources/it.lproj/Localizable.strings`. New string: add to `Localizable` + the `.strings` file.
- XcodeGen: `Resources/` must be a `sources` entry with `buildPhase: resources` (a `resources:` key is ignored and ships nothing, not even the icon).

## Quirks
- `NSStatusBarItem.button` is read-only — cannot replace with custom button subclass; use gesture recognizers or `button.menu` property
- Minimize uses `NSRunningApplication.hide()` (not AppleScript)
- Quit is non-blocking: `terminate()` on all targets, poll `isTerminated` on main; apps that don't quit within 5s land in `ProcessManager.failedApps` (banner with Force Quit). Never block main with a semaphore: termination notifications arrive on main
- Settings live in `AppSettings` (observes `UserDefaults.didChangeNotification`); views bind to it, not `@AppStorage`, for monitor toggles
- Per-process data scans only while the popover is open (`ProcessMonitor.setActive`)
- `@Published` fires in willSet: a sink that re-reads the property gets the OLD value; use the emitted one or `receive(on:)`
- The popover's SwiftUI view is mounted at first opening: pass data through `PopoverState`, not notifications
- Plurals: `L.plural` + `Localizable.stringsdict` (both languages)
- `INFOPLIST_KEY_*` settings are ignored (Info.plist is a real file): put keys in `Resources/Info.plist`
- Verify without touching /Applications: `xcodebuild ... -configuration Release -derivedDataPath <tmp>` (post-build copy runs only for Debug)
- All LSP "cannot find X" errors are false positives — single target, no modules. Trust `xcodebuild` output only
- Popover is 340×540pt
