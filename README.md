# BetterCleaner

A personal disk cleaner for macOS 14+. It scans for junk, sorts every item into **Safe / Review / Risky**, and moves only what you approve to the Trash. See [SPEC.md](SPEC.md) for the full plan.

## Status: all v1 milestones (1–7) done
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
- **Menu bar:** free space next to a drive icon. Click it for disk usage, what the last scan found (kept across launches), **Quick Scan** (caches, logs, temp files and developer junk, in seconds) and **Open BetterCleaner**. Quick Scan is also ⇧⌘R and a button on the Overview. Settings › General hides the free space or the whole item.
- **System files** (with the helper): `/Library/Caches` (Review), `/Library/Logs` and system crash reports (Safe), rotated logs in `/private/var/log` such as `system.log.0.gz` (Safe), and items in `/private/var/tmp` untouched for 3 days (Review). Items macOS protects with System Integrity Protection are never listed.
- **Privileged helper** (Settings › Helper): a small root launchd daemon, needed for anything your user account can't move: the system files above, system-wide launch daemons left by removed apps, and apps in /Applications that are owned by the system (App Store apps). Without it, those items are listed but greyed out. It only moves items from those folders into *your* Trash, and it re-checks every path itself. Everything else is still moved by the app as you.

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

Set your team once in `project.yml` (`DEVELOPMENT_TEAM`, near the top) and run `xcodegen generate` again, or choose it in Xcode under Signing & Capabilities for **both** the BetterCleaner and BetterCleanerHelper targets. Then press ⌘R.

**The helper needs a real team signature.** It only talks to an app signed by the same team, and it refuses everything if it was signed ad hoc ("Sign to Run Locally"). After installing it from Settings › Helper, allow it in System Settings › General › Login Items. If it misbehaves during development, remove it there (or with **Remove Helper**) and install it again. Its log lines are in Console.app under the process `BetterCleanerHelper`.

**Full Disk Access:** macOS ties the permission to the app's signature, so keep signing with the same team between builds. If the app keeps saying access is off after you've turned it on, remove BetterCleaner from the list in System Settings, add it again, and relaunch.

## Release (notarized DMG)

Needs a paid Apple Developer account: a **Developer ID Application** certificate in your keychain (Xcode › Settings › Accounts › Manage Certificates › + › Developer ID Application), and notary credentials saved once with an [app-specific password](https://support.apple.com/102654):

```bash
xcrun notarytool store-credentials BetterCleaner --apple-id <your Apple ID> --team-id <TEAMID>
```

Then:

```bash
TEAM_ID=<TEAMID> scripts/build-dmg.sh
```

The script generates the project, archives a Release build signed with Developer ID (hardened runtime, secure timestamp), checks that the app and the helper are signed correctly, notarizes and staples the app, then builds `build/BetterCleaner-<version>.dmg` (app plus an Applications shortcut), signs, notarizes and staples that too, and runs a Gatekeeper check. The version comes from `MARKETING_VERSION` in `project.yml`. Use `SKIP_NOTARIZE=1` to try it without waiting for Apple.

## Support and privacy pages

Hosted on Cloudflare Pages: support at https://bettercleaner-app.pages.dev/ and privacy policy at https://bettercleaner-app.pages.dev/privacy. The app's Help menu links to both. The pages are in `site/`; after editing them, deploy with:

```bash
npx wrangler pages deploy site --project-name=bettercleaner-app --branch=main
```

## Tests

The scanning and cleaning logic lives in the `BetterCleanerKit` Swift package. Its tests use a fake home folder and never touch your real files or Trash.

```bash
cd BetterCleanerKit && swift test
```

Or press ⌘U in Xcode.

## Layout
```
App/                    SwiftUI app: AppModel, History (SwiftData), HelperSupport (install, XPC client), Views/
Helper/                 BetterCleanerHelper: root launchd daemon, XPC listener, trash-move only
HelperLaunchd/          Its launchd plist, copied to Contents/Library/LaunchDaemons
BetterCleanerKit/       Swift package, no UI. Two libraries:
 BetterCleanerShared/   Used by the app *and* the helper: NeverTouchList, PathNormalizer,
                        helper XPC protocol, PrivilegedTrashPolicy/Mover, CodeSigning
 BetterCleanerKit/      Everything else:
  Model/                ScanItem, CleanupCategory, RiskTier
  Scanning/             DiskScanner, ScanProvider, DirectorySizer, Providers/
  Rules/                RiskRules.json + RuleEngine
  Safety/               ExclusionList, RunningApps
  Duplicates/           DuplicateFinder (hashing), Duplicates (items, keep another copy)
  Apps/                 AppInventory (installed apps, ownership), AppLeftovers (scan + uninstall plan)
  Cleaning/             Cleaner (+ Trasher protocol)
  System/               FullDiskAccess, DiskSpace, Spotlight last-used dates, simulators
project.yml             XcodeGen project definition
scripts/build-dmg.sh    Signed, notarized DMG build
site/                   Support and privacy pages (Cloudflare Pages)
```

To add a category, write a new `ScanProvider` (one provider can fill several categories), add it to `DiskScanner.standard`, and add rules for it (including a catch-all) to `RiskRules.json`. A test fails if a category has no catch-all rule.
