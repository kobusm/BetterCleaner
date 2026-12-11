# BetterCleaner — notes for Claude

A personal macOS 14+ disk cleaner (SwiftUI, not sandboxed, direct download). `SPEC.md` is the plan; `README.md` covers features, build and release. Read both before larger changes.

## Current state

- All seven v1 milestones in `SPEC.md` are done. The package tests pass (`swift test`, 89 tests) and the app builds and launches, signed with team `Y273835UA7`.
- `scripts/build-dmg.sh` works: 1.0.4 (build 6) is the current release, published as `v1.0.4` on GitHub (v1.0 has the Quick Scan bug; v1.0 and v1.0.1 can freeze cleaning when the helper is not allowed); the support page links to its DMG, so update that link with each release (now 1.0.4). Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`: `Info.plist` reads both (XcodeGen would otherwise write a fixed 1.0 / 1). The Developer ID Application certificate (team `Y273835UA7`, valid to Jan 2028) and the `BetterCleaner` notarytool profile are in the login keychain. The script wipes `build/` on every run, so don't send its output to a log file inside `build/`.
- Still to test by hand on a real Mac: Full Disk Access onboarding, the privileged helper (SMAppService, XPC, code-signing requirements) and the menu bar extra. A Developer ID build counts as a different app from a development build, so switching between them means granting Full Disk Access and installing the helper again.
- Support and privacy pages: `site/`, live at https://bettercleaner-app.pages.dev/ (Cloudflare Pages project `bettercleaner-app`). Redeploy after editing: `npx wrangler pages deploy site --project-name=bettercleaner-app --branch=main`. Keep `privacy.html` true to what the app does: it makes no network connections, so any change that adds one needs the policy updated.
- App icon: `App/Assets.xcassets/AppIcon.appiconset`, drawn by `swift scripts/make-icon.swift`. Edit the script and re-run it rather than editing the PNGs.

## Build and test

```bash
brew install xcodegen
xcodegen generate              # BetterCleaner.xcodeproj is generated, never committed
cd BetterCleanerKit && swift test
```

- Also run `swift test -c release` before a release: with Swift 6.4.2, `withTaskGroup` returned wrong or no results in release builds only, so `DiskScanner` uses plain tasks feeding a stream instead. Don't switch it back to a task group.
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
- **Never wait on the helper without a time limit.** `HelperClient` waits at most 20 s (`HelperReply`), and `AppTrasher` stops asking for the rest of a cleanup once it hasn't answered. A helper that isn't allowed in Login Items is never started by launchd, yet its XPC name still accepts messages, so a synchronous proxy waits forever (this froze cleaning in 1.0.1).
- **Never read or download online-only files.** iCloud's "Optimize Mac Storage" (and Dropbox/OneDrive) leave placeholder files; reading one makes macOS download it and the read waits until it's done, which hung full scans in 1.0.3. Skip them with `CloudFiles.isOnlineOnly` before opening, hashing or listing anything, and keep `CloudFiles.preventDownloads()` in `AppModel.init` and `DiskScanner.scan`.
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
