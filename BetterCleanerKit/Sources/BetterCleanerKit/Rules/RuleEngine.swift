import Foundation
import BetterCleanerShared

/// What a provider found, before it has a tier. The rule engine decides tier and reason.
public struct ScanCandidate: Sendable {
    public let url: URL
    /// File or folder name as on disk (rules match against this).
    public let name: String
    public let category: CleanupCategory
    public let ownerBundleID: String?
    /// Whole days since it was last changed or opened, when known. Fills `{days}`.
    public let ageDays: Int?
    /// Size in bytes, when known. Fills `{size}`.
    public let size: Int64?
    /// Labels set by the provider that rules can match ("old", "large", "node-modules", …).
    public let tags: Set<String>
    /// Extra `{key}` → value replacements for the reason text (e.g. `original`).
    public let placeholders: [String: String]

    public init(url: URL, name: String? = nil, category: CleanupCategory,
                ownerBundleID: String? = nil, ageDays: Int? = nil, size: Int64? = nil,
                tags: Set<String> = [], placeholders: [String: String] = [:]) {
        self.url = url
        self.name = name ?? url.lastPathComponent
        self.category = category
        self.ownerBundleID = ownerBundleID
        self.ageDays = ageDays
        self.size = size
        self.tags = tags
        self.placeholders = placeholders
    }
}

public struct Classification: Sendable, Equatable {
    public let tier: RiskTier
    public let reason: String
    /// The rule that matched; nil when no rule did.
    public let ruleID: String?
}

/// One row of the rule table. Every condition that is present must match; absent conditions match anything.
public struct RiskRule: Sendable, Decodable, Equatable {
    public let id: String
    public let categories: Set<CleanupCategory>?
    /// Exact names, case-insensitive.
    public let names: Set<String>?
    public let namePrefixes: [String]?
    /// File extensions without the dot, case-insensitive.
    public let extensions: Set<String>?
    /// `fnmatch` patterns matched against the full path, case-insensitive. A leading `~/` means the home folder.
    public let pathGlobs: [String]?
    /// Matches if the candidate has at least one of these tags.
    public let tags: Set<String>?
    public let tier: RiskTier
    /// Shown to the user. `{days}`, `{size}`, `{name}` and the candidate's placeholders are filled in.
    public let reason: String

    public init(id: String, categories: Set<CleanupCategory>? = nil, names: [String]? = nil,
                namePrefixes: [String]? = nil, extensions: [String]? = nil, pathGlobs: [String]? = nil,
                tags: [String]? = nil, tier: RiskTier, reason: String) {
        self.id = id
        self.categories = categories
        self.names = names.map { Set($0.map { $0.lowercased() }) }
        self.namePrefixes = namePrefixes?.map { $0.lowercased() }
        self.extensions = extensions.map { Set($0.map { $0.lowercased() }) }
        self.pathGlobs = pathGlobs
        self.tags = tags.map { Set($0) }
        self.tier = tier
        self.reason = reason
    }

    enum CodingKeys: String, CodingKey {
        case id, categories, names, namePrefixes, extensions, pathGlobs, tags, tier, reason
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let tierName = try c.decode(String.self, forKey: .tier)
        guard let tier = RiskTier(name: tierName) else {
            throw DecodingError.dataCorruptedError(
                forKey: .tier, in: c, debugDescription: "Unknown tier '\(tierName)'"
            )
        }
        self.init(
            id: try c.decode(String.self, forKey: .id),
            categories: try c.decodeIfPresent(Set<CleanupCategory>.self, forKey: .categories),
            names: try c.decodeIfPresent([String].self, forKey: .names),
            namePrefixes: try c.decodeIfPresent([String].self, forKey: .namePrefixes),
            extensions: try c.decodeIfPresent([String].self, forKey: .extensions),
            pathGlobs: try c.decodeIfPresent([String].self, forKey: .pathGlobs),
            tags: try c.decodeIfPresent([String].self, forKey: .tags),
            tier: tier,
            reason: try c.decode(String.self, forKey: .reason)
        )
    }
}

extension RiskTier {
    /// "safe" / "review" / "risky", as written in the rule table.
    public init?(name: String) {
        switch name.lowercased() {
        case "safe": self = .safe
        case "review": self = .review
        case "risky": self = .risky
        default: return nil
        }
    }
}

/// Assigns a tier and reason to each candidate. Rules are checked in order; the first match wins.
public struct RuleEngine: Sendable {
    public let version: Int
    public let rules: [RiskRule]

    /// Used when nothing matches: never guess "safe".
    public static let fallback = Classification(
        tier: .review, reason: "No rule covers this item. Check it before removing.", ruleID: nil
    )

    public init(version: Int = 1, rules: [RiskRule]) {
        self.version = version
        self.rules = rules
    }

    public init(jsonData: Data) throws {
        struct File: Decodable {
            let version: Int
            let rules: [RiskRule]
        }
        let file = try JSONDecoder().decode(File.self, from: jsonData)
        self.init(version: file.version, rules: file.rules)
    }

    /// The table shipped in the app (`Rules/RiskRules.json`).
    public static let bundled: RuleEngine = {
        guard let url = Bundle.module.url(forResource: "RiskRules", withExtension: "json") else {
            fatalError("RiskRules.json is missing from the BetterCleanerKit bundle")
        }
        do {
            return try RuleEngine(jsonData: Data(contentsOf: url))
        } catch {
            fatalError("RiskRules.json is invalid: \(error)")
        }
    }()

    public func classify(_ candidate: ScanCandidate, homeDirectory: URL) -> Classification {
        let name = candidate.name.lowercased()
        let path = PathNormalizer.normalize(candidate.url.path)
        let home = PathNormalizer.normalize(homeDirectory.path)

        guard let rule = rules.first(where: { matches($0, candidate, name: name, path: path, home: home) })
        else { return Self.fallback }

        var reason = rule.reason.replacingOccurrences(of: "{name}", with: candidate.name)
        if let days = candidate.ageDays {
            reason = reason.replacingOccurrences(of: "{days}", with: String(days))
        }
        for (key, value) in candidate.placeholders {
            reason = reason.replacingOccurrences(of: "{\(key)}", with: value)
        }
        if let size = candidate.size {
            reason = reason.replacingOccurrences(
                of: "{size}", with: ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            )
        }
        return Classification(tier: rule.tier, reason: reason, ruleID: rule.id)
    }

    private func matches(_ rule: RiskRule, _ candidate: ScanCandidate, name: String, path: String,
                         home: String) -> Bool {
        if let categories = rule.categories, !categories.contains(candidate.category) { return false }
        if let tags = rule.tags, tags.isDisjoint(with: candidate.tags) { return false }
        if let names = rule.names, !names.contains(name) { return false }
        if let prefixes = rule.namePrefixes, !prefixes.contains(where: { name.hasPrefix($0) }) { return false }
        if let extensions = rule.extensions, !extensions.contains((name as NSString).pathExtension) { return false }
        if let globs = rule.pathGlobs {
            let matched = globs.contains { glob in
                var pattern = glob.lowercased()
                if pattern.hasPrefix("~/") { pattern = home + pattern.dropFirst() }
                return fnmatch(pattern, path, 0) == 0
            }
            if !matched { return false }
        }
        return true
    }
}
