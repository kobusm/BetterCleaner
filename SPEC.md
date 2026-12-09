# BetterCleaner — v1 Spec

A personal, free disk cleaner for macOS. It scans the disk, sorts what it finds into risk tiers, and moves only the files you approve to the Trash.

## 1. Platform & distribution
- **Stack:** Swift + SwiftUI, macOS 14+ (Observation, Swift concurrency).
- **Distribution:** direct download, Developer ID signed and notarized `.dmg`. **Not sandboxed.**
- **Permissions:**
  - **Full Disk Access.** Apps cannot request it in code. Onboarding detects whether it is missing (by trying to read a protected path such as `~/Library/Safari`) and opens System Settings › Privacy & Security › Full Disk Access.
  - **Privileged helper** for system paths: a launchd daemon registered with `SMAppService.daemon`. The user approves it once in System Settings › Login Items. The app talks to it over XPC, and the helper checks the caller's code signature.

## 2. Scan scope
- Whole disk: the home folder, `/Applications`, `/Library`, and `/private/var` (caches, logs, temp).
- SIP-protected paths (`/System`, `/usr` except `/usr/local`, etc.) are never scanned for deletion.
- The scanner runs files in parallel with `FileManager`/`URLResourceValues` (size, allocated size, dates, file type) and Spotlight `kMDItemLastUsedDate` for the last-opened date.
- It skips symlinks and firmlinks (to avoid counting files twice), stays on one volume per pass, and can be cancelled.

## 3. Categories
| Category | What it finds | Default tier |
|---|---|---|
| **Caches** | `~/Library/Caches/*`, `/Library/Caches/*` | Safe |
| **Logs & crash reports** | `~/Library/Logs`, `/Library/Logs`, `DiagnosticReports` | Safe |
| **Temp files** | `/private/var/folders/*/T` items older than 3 days | Safe |
| **Installers & DMGs** | `.dmg`, `.pkg`, `.mpkg`, and installer `.zip`s in Downloads/Desktop; "Install macOS *.app" | Review |
| **Developer junk** | Xcode DerivedData (Safe), Archives (Review), unavailable simulators (Safe), device support (Review); `node_modules` in projects untouched for over 90 days (Review); Homebrew/npm/pip/yarn/CocoaPods/Gradle caches (Safe); Docker (report only) | Mixed |
| **Large & old files** | Over 500 MB **or** not opened in 1 year (editable in Settings) | Review |
| **Duplicates** | Exact copies of the same content | Review (Risky if in Documents) |
| **App leftovers** | Support files, prefs, containers, and caches for apps that are no longer installed | Review |
| **Uninstaller** | Pick an installed app and remove it plus all its related files | Review |

### Duplicates
- Matching runs in stages: group by size, then hash the first and last 64 KB, then compute a full SHA-256 of what still matches.
- Ignores files under 1 MB and package contents (`.app`, `.photoslibrary`).
- The **oldest** copy (earliest creation date) is kept and locked. The other copies are offered for removal.

### App leftovers & uninstaller
- Builds a list of installed apps (bundle IDs) from `/Applications`, `~/Applications`, and Launch Services.
- Leftovers are matched by bundle ID or app name in `Application Support`, `Preferences`, `Containers`, `Group Containers`, `Caches`, `Saved Application State`, `HTTPStorages`, `WebKit`, `LaunchAgents`, and `/Library/LaunchDaemons`.
- Name-only matches (no bundle ID) are always Risky.
- The uninstaller asks the app to quit first and refuses Apple system apps.

## 4. Risk model
There are three tiers, set by a built-in rule table that is versioned as JSON in the app bundle. The table maps path pattern + file type → tier + reason.
- **Safe:** regenerated automatically (caches, logs, build products).
- **Review:** user data that is probably unneeded (installers, duplicates, old large files, leftovers).
- **Risky:** uncertain ownership or user documents (name-only matches, duplicates in Documents, system-level items).

Every item shows its tier badge and a one-line reason from the rule that matched.

## 5. Safety
- **Never-touch list** (hard-coded, cannot be overridden): Photos/Music/TV libraries, iCloud Drive (`~/Library/Mobile Documents`), Keychains, Mail, Messages, `~/.ssh`, `~/.gnupg`, any folder containing `.git`, Time Machine, and SIP paths.
- **Skip running apps:** caches belonging to running apps (matched via `NSWorkspace.runningApplications` bundle IDs) are shown greyed out with "Quit X to clean".
- **User exclusion list:** folders or files added in Settings, or via right-click › "Always ignore".
- **Cleanup history:** a local SQLite/SwiftData log of each run with every file path, its size, where it went in the Trash, and a timestamp. A History view in the app shows it.

## 6. Deletion
- **Everything goes to the Trash.** Nothing is deleted outright.
  - User-owned files use `FileManager.trashItem(at:resultingItemURL:)`.
  - Root-owned files go through the helper, which moves them into the calling user's `~/.Trash` (on the boot volume that *is* the Trash Finder shows; `/.Trashes/<uid>` is only used on other volumes). The move is a single `renameatx_np(RENAME_EXCL)` between folder descriptors opened with `O_NOFOLLOW`, so nothing can be swapped for a symlink between the check and the move.
- Every path is checked again just before it is moved (it still exists, is not on the never-touch list, is not excluded, and its app is not running).

## 7. UI
**Main window** (`NavigationSplitView`)
- **Sidebar:** Overview, then each category with its reclaimable size, then Uninstaller, History, Settings.
- **Overview:** disk usage bar, a Scan button with progress (by category), and total reclaimable space by tier.
- **Review screen:** one list grouped by category. Columns: name, path, size, last opened, tier badge, reason. Expanding a row shows its files, and items can be revealed in Finder or shown with Quick Look.
  - **Safe items start checked. Review and Risky items start unchecked.**
  - One **Clean** button shows the size to be freed and opens a confirmation sheet with a summary by tier.

**Menu bar extra** (`MenuBarExtra`)
- Free and total disk space, reclaimable space from the last scan with its date, a **Quick Scan** button, and **Open BetterCleaner**.
- **Quick Scan** = caches, logs, temporary files (user and system) and developer junk. It skips the home-folder walk (installers, large & old, duplicates) and app leftovers, so it takes seconds. The other categories show "Not scanned". Results fill the main window like a full scan, and nothing is cleaned from the menu bar.
- The icon shows free space (optional), and the whole item can be hidden in Settings › General. The last scan's totals are kept across launches.

## 8. Architecture sketch
```
BetterCleaner.app
├─ App/            SwiftUI scenes (WindowGroup, MenuBarExtra, Settings)
├─ Scanning/       Scanner actor, per-category ScanProviders (protocol), DuplicateFinder
├─ Rules/          RiskRules.json + RuleEngine
├─ Safety/         NeverTouchList, ExclusionStore, RunningAppGuard
├─ Cleaning/       Cleaner (user trash) + HelperClient (XPC)
├─ History/        SwiftData models + HistoryView
└─ Helper/         BetterCleanerHelper (launchd daemon, XPC listener, trash-move only)
```
- `ScanProvider` protocol: `func scan(context) async throws -> [ScanItem]`. `DiskScanner` runs all providers in parallel and reports progress as an `AsyncStream<ScanEvent>`. Each category is one provider, so new categories can be added without touching the rest.
- Scanning, safety and cleaning logic live in the `BetterCleanerKit` Swift package (no UI, unit-tested); the app target holds SwiftUI views and SwiftData history.
- The helper's only XPC method is `moveToTrash(paths:)`. It runs the same never-touch and SIP checks itself and never trusts the app's checks alone.
- The helper only acts inside `/Library/Caches`, `/Library/Logs`, `/Library/LaunchDaemons`, `/Library/LaunchAgents`, `/private/var/log`, `/private/var/tmp` and on `.app` bundles in `/Applications` (one folder deep at most). It refuses the folders themselves, `..` and relative paths, symlinked parents that lead elsewhere, anything with the SIP `restricted` flag on it or inside it, and anything on the never-touch list of the calling user.
- Both ends check signatures: the helper only accepts `com.bettercleaner.app` signed by its own team (and accepts nothing if it has no team signature), and the app only talks to `com.bettercleaner.helper` signed by its team. The helper exits after 30 s idle so an updated app gets its updated helper.

## 9. Milestones
1. ✅ Project skeleton, Full Disk Access onboarding, scanner engine, and Caches/Logs/Temp (user level) with Trash deletion and History.
2. ✅ Rule engine with tiers/reasons, review screen with default selections, exclusions, and running-app guard.
3. ✅ Installers/DMGs, Large & old, Developer junk.
4. ✅ Duplicates.
5. ✅ App leftovers and uninstaller.
6. ✅ Privileged helper and system paths.
7. ✅ Menu bar extra, notarized DMG build (`scripts/build-dmg.sh`).

## 10. Open questions (later)
- Should Docker cleanup go further than reporting sizes (e.g. run `docker system prune`)?
- Should the History view have a "restore from Trash" button?
- Should the user be able to edit the rule table in Settings?
