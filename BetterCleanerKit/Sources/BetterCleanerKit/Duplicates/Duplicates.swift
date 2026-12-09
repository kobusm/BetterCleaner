import Foundation

/// Turns duplicate groups into review items, and changes which copy is kept.
///
/// Every copy becomes an item with the group's hash in `duplicateGroup`. The kept copy is
/// report-only (locked); every other copy points at it with `duplicateOf`.
public enum Duplicates {
    public static let keptTag = "duplicate-kept"
    public static let copyTag = "duplicate"
    public static let mayShareTag = "may-share-content"

    public static func items(for group: DuplicateGroup, rules: RuleEngine, homeDirectory: URL) -> [ScanItem] {
        let keeper = group.files[0].url
        return group.files.map { file in
            var tags: Set<String> = []
            if file.mayShareContent { tags.insert(mayShareTag) }
            return item(
                url: file.url, displayName: file.url.lastPathComponent, size: file.allocatedSize,
                lastModified: file.modified, extraTags: tags, group: group.hash, keeper: keeper,
                rules: rules, homeDirectory: homeDirectory
            )
        }
    }

    /// Makes `newKeeper` the kept copy of its group. Items of other groups are returned unchanged.
    public static func keep(_ newKeeper: ScanItem, in items: [ScanItem], rules: RuleEngine,
                            homeDirectory: URL) -> [ScanItem] {
        guard let group = newKeeper.duplicateGroup else { return items }
        return items.map { existing in
            guard existing.duplicateGroup == group else { return existing }
            return item(
                url: existing.url, displayName: existing.displayName, size: existing.size,
                lastModified: existing.lastModified,
                extraTags: existing.tags.subtracting([keptTag, copyTag]),
                group: group, keeper: newKeeper.url, rules: rules, homeDirectory: homeDirectory
            )
        }
    }

    private static func item(
        url: URL, displayName: String, size: Int64, lastModified: Date?, extraTags: Set<String>,
        group: String, keeper: URL, rules: RuleEngine, homeDirectory: URL
    ) -> ScanItem {
        let isKept = url == keeper
        let tags = extraTags.union([isKept ? keptTag : copyTag])
        let candidate = ScanCandidate(
            url: url, category: .duplicates, size: size, tags: tags,
            placeholders: ["original": abbreviate(keeper, home: homeDirectory)]
        )
        let classification = rules.classify(candidate, homeDirectory: homeDirectory)
        return ScanItem(
            url: url, displayName: displayName, category: .duplicates, size: size, fileCount: 1,
            lastModified: lastModified, tier: classification.tier, reason: classification.reason,
            isReportOnly: isKept, tags: tags, duplicateGroup: group,
            duplicateOf: isKept ? nil : keeper
        )
    }

    /// "/Users/me/Documents/a.mov" → "~/Documents/a.mov"
    static func abbreviate(_ url: URL, home: URL) -> String {
        let path = url.path
        for homePath in [home.standardizedFileURL.path, FileSystem.canonical(home).path] {
            let prefix = homePath.hasSuffix("/") ? homePath : homePath + "/"
            if path.hasPrefix(prefix) { return "~/" + path.dropFirst(prefix.count) }
        }
        return path
    }
}
