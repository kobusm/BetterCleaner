# BetterCleaner

A personal disk cleaner for macOS 14+. It scans for junk, sorts every item into **Safe / Review / Risky**, and moves only what you approve to the Trash. See [SPEC.md](SPEC.md) for the full plan.

## Status: milestones 1–5 done
- Scans `~/Library/Caches`, `~/Library/Logs` (including crash reports), and old items in your temp folder.
- **Installers & DMGs:** `.dmg`, `.pkg`, `.mpkg`, `.xip` and installer-named zips anywhere in your home folder, plus "Install macOS …" apps in /Applications. Review in Downloads/Desktop, Risky elsewhere.
- **Large & old files:** in your home folder (not `~/Library`), files of 500 MB or more, or of 50 MB or more that haven't been opened for a year. "Opened" uses Spotlight's last-used date, and a file you just downloaded or moved doesn't count as old. Risky in Documents, Review elsewhere. Limits are in Settings › Scanning.
- **Duplicates:** files of 1 MB or more in your home folder with identical content, matched by size, then the first and last 64 KB, then a full SHA-256. Hard links don't count. The oldest copy is kept and locked; right-click another copy and choose **Keep This Copy Instead** to change that. Copies are Review (Risky in Documents) and start unchecked. Before a copy is trashed, BetterCleaner checks that the kept copy is still there with the same size.
- **App leftovers:** files named after apps that are no longer installed, in Application Support, Preferences, Containers, Group Containers, Application Scripts, Saved Application State, web storage, cookies, and launch agents and daemons. An app counts as installed if it's in /Applications, ~/Applications or /System/Applications, or Launch Services knows it. Anything changed in the last 30 days is left alone, because something is still using it. Matches by name only (no bundle ID) and system-wide launch daemons are Risky. Caches and logs stay in their own categories.
- **Uninstaller** (sidebar › Tools): pick an app to see it and every file tied to its bundle ID, including helpers and its own containers, but not containers shared with the developer's other apps. Folders that only match the app's name are Risky and start unchecked. The app is asked to quit first, and everything goes to the Trash and History. Apps that come with macOS are not listed and are refused.
- **Developer junk:** Xcode DerivedData (Safe), archives and device support (Review), simulators for OS versions no longer installed (Safe), Homebrew/pip/Yarn/CocoaPods/Go/SwiftPM/npm/Gradle download caches (Safe), `node_modules` of projects untouched for 90 days (Review), and Docker's disk image (shown for information, never cleaned).
- **Risk rules:** every item's tier and reason come from a rule table, `BetterCleanerKit/Sources/BetterCleanerKit/Rules/RiskRules.json`. The first matching rule wins. If no rule matches, the item is marked Review rather than Safe.
- **Review screen:** Safe items start checked, one **Clean** button, a confirmation sheet with totals by tier. Right-click an item for Quick Look, Reveal in Finder, Always Ignore, or Quit (for an app that's open).
- **Open apps:** items that belong to an app that's open are greyed out and can't be selected, until you quit the app.
- **Exclusions:** Settings (⌘,) › Exclusions. An excluded folder hides itself, everything inside it, and any folder that contains it.
- Everything goes to the Trash. A hard-coded never-touch list (Keychains, Mail, Messages, iCloud Drive, Photos/Music libraries, `.ssh`, git repos, system folders…) is checked during the scan *and* again just before each move, along with exclusions and open apps. Settings › Protected shows the list.
- History of every cleanup, including where each item went in the Trash.
- Full Disk Access onboarding.

## Build

Requirements: Xcode 15.3 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
brew install xcodegen
```

```bash
xcodegen generate
```

```bash
open BetterCleaner.xcodeproj
```

In Xcode, select the **BetterCleaner** target › Signing & Capabilities and choose your team (a free Apple ID works). Then press ⌘R.

**Full Disk Access:** macOS ties the permission to the app's signature, so keep signing with the same team between builds. If the app keeps saying access is off after you've turned it on, remove BetterCleaner from the list in System Settings, add it again, and relaunch.

## Tests

The scanning and cleaning logic lives in the `BetterCleanerKit` Swift package. Its tests use a fake home folder and never touch your real files or Trash.

```bash
cd BetterCleanerKit && swift test
```

Or press ⌘U in Xcode.

## Layout
```
App/                    SwiftUI app: AppModel, History (SwiftData), Views/
BetterCleanerKit/       Swift package, no UI
  Model/                ScanItem, CleanupCategory, RiskTier
  Scanning/             DiskScanner, ScanProvider, DirectorySizer, Providers/
  Rules/                RiskRules.json + RuleEngine
  Safety/               NeverTouchList, ExclusionList, RunningApps
  Duplicates/           DuplicateFinder (hashing), Duplicates (items, keep another copy)
  Apps/                 AppInventory (installed apps, ownership), AppLeftovers (scan + uninstall plan)
  Cleaning/             Cleaner (+ Trasher protocol)
  System/               FullDiskAccess, DiskSpace, Spotlight last-used dates, simulators
project.yml             XcodeGen project definition
```

To add a category, write a new `ScanProvider` (one provider can fill several categories), add it to `DiskScanner.standard`, and add rules for it (including a catch-all) to `RiskRules.json`. A test fails if a category has no catch-all rule.
