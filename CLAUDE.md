# BetterCleaner — notes for Claude

A personal macOS 14+ disk cleaner (SwiftUI, not sandboxed, direct download). `SPEC.md` is the plan; `README.md` covers features, build and release. Read both before larger changes.

## Current state

- All seven v1 milestones in `SPEC.md` are written, **but the code has never been compiled**: it was written in a Linux container without a Swift compiler. Expect compile errors across the project.
- **First job:** get `cd BetterCleanerKit && swift test` building and passing, then `xcodegen generate` and build the app in Xcode. Fix errors without weakening any safety check below. If a test's expectation looks wrong rather than the code, say so before changing the test.
- Nothing has been run on a real Mac yet: Full Disk Access, the privileged helper (SMAppService, XPC, code-signing requirements), the menu bar extra and `scripts/build-dmg.sh` all need testing by hand.

## Build and test

```bash
brew install xcodegen
xcodegen generate              # BetterCleaner.xcodeproj is generated, never committed
cd BetterCleanerKit && swift test
```

- Tests use a `Fixture` (fake home, tmp, /Applications, /Library, /private/var under a temp dir) and `FakeTrasher`. They must stay hermetic: never touch the real home folder, Trash, Spotlight or `xcrun`.
- Signing needs a real team (`DEVELOPMENT_TEAM` in `project.yml`): Full Disk Access is tied to the signature, and the helper refuses ad-hoc-signed builds.
- Release: `TEAM_ID=<TEAMID> scripts/build-dmg.sh` (Developer ID certificate plus a `BetterCleaner` notarytool keychain profile; see README › Release).

## Layout

- `App/` — SwiftUI app: `AppModel` (scan, selection, cleaning), `UninstallerModel`, `HelperSupport` (SMAppService, XPC client, `AppTrasher`), `History` (SwiftData), `Views/` including `MenuBarView`.
- `BetterCleanerKit/` — Swift package, two libraries:
  - `BetterCleanerShared`: code the **root helper** also runs: `NeverTouchList`, `PathNormalizer`, `HelperProtocol`, `PrivilegedTrashPolicy`/`Mover`, `CodeSigning`. Keep it small and dependency-free.
  - `BetterCleanerKit`: scanning (`DiskScanner`, `ScanProvider`s), `RuleEngine` + `RiskRules.json`, safety, duplicates, app leftovers/uninstaller, `Cleaner`.
- `Helper/main.swift` — `BetterCleanerHelper` launchd daemon. `HelperLaunchd/` — its plist, copied into `Contents/Library/LaunchDaemons`.

## Safety rules (do not weaken)

- **Never delete.** Everything goes to the Trash: `FileManager.trashItem` as the user, or the helper's move into the caller's `~/.Trash`.
- **NeverTouchList** is hard-coded and the user can't override it. It is checked during the scan *and* again in `Cleaner` right before each move, together with exclusions, running apps, report-only items and the kept copy of duplicates.
- **Unknown means Review, never Safe**: if no rule matches, `RuleEngine` falls back to Review. Every category has a catch-all rule, and a test enforces it.
- **The helper trusts nothing from the app.** It only acts inside `PrivilegedTrashPolicy.standardRoots`. It refuses `..`, relative paths, symlinked parents leading elsewhere, SIP-restricted items or contents, and never-touch paths. It moves with `renameatx_np(RENAME_EXCL)` between `O_NOFOLLOW` descriptors. It accepts only `com.bettercleaner.app` signed by its own team, and nothing at all when unsigned. Its only operation is "move to Trash"; don't add others.
- The review screen starts with **only Safe items checked**. Nothing is cleaned from the menu bar.

## Decisions that differ from or refine the spec

- The helper moves to `~/.Trash`, not `/.Trashes/<uid>`: on the boot volume that is the Trash Finder shows.
- `node_modules` is exempt from the "inside a git repo" rule only; every other never-touch rule still applies.
- "Old" files also need to be at least 50 MB, so the list isn't thousands of tiny files.
- Caches and logs of uninstalled apps stay in the Caches/Logs categories, not App leftovers.
- App leftovers: matches by name only are Risky. Anything changed in the last 30 days is skipped. Launch agents and daemons shared by one developer's apps (e.g. updaters) are not leftovers while any of that developer's apps is installed.
- Duplicates keep the oldest copy. Hard links don't count as duplicates. Possible APFS clones are tagged, because trashing one frees nothing.
- Quick Scan = caches, logs, temp files (user and system) and developer junk; it skips the home-folder walk and app leftovers.

## Conventions

- Swift 5 language mode, `@Observable` models on the main actor, providers are `Sendable` structs.
- To add a category: write a `ScanProvider`, add it to `DiskScanner.standard` (and `.quick` if it's fast), and add rules plus a catch-all to `RiskRules.json`. Rule order matters: the first match wins.
- User-facing text: plain, short sentences; say what will happen and whether it can be undone.
