# BetterCleaner

A personal disk cleaner for macOS 14+. It scans for junk, sorts every item into **Safe / Review / Risky**, and moves only what you approve to the Trash. See [SPEC.md](SPEC.md) for the full plan.

## Status: milestones 1–2 done
- Scans `~/Library/Caches`, `~/Library/Logs` (including crash reports), and old items in your temp folder.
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
  Cleaning/             Cleaner (+ Trasher protocol)
  System/               FullDiskAccess, DiskSpace
project.yml             XcodeGen project definition
```

To add a category, write a new `ScanProvider`, add it to `DiskScanner.standard`, and add rules for it (including a catch-all) to `RiskRules.json`. A test fails if a category has no catch-all rule.
