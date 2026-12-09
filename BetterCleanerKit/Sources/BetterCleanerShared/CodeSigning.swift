import Foundation
#if canImport(Security)
import Security
#endif

/// Code-signing requirements used on both ends of the helper connection: the helper only accepts
/// BetterCleaner.app, and the app only talks to a helper signed by the same team.
public enum CodeSigning {
    /// The team ID in this process's own signature. Nil when unsigned or ad-hoc signed.
    public static func ownTeamIdentifier() -> String? {
        #if canImport(Security) && os(macOS)
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSSigningInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &info) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let team = dictionary[kSecCodeInfoTeamIdentifier as String] as? String,
              !team.isEmpty
        else { return nil }
        return team
        #else
        return nil
        #endif
    }

    /// A requirement for code with `identifier`, signed with an Apple-issued certificate of `team`.
    public static func requirement(identifier: String, team: String) -> String? {
        // Team IDs are 10 upper-case letters and digits; refuse anything else rather than quote it.
        guard team.count == 10, team.allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) else {
            return nil
        }
        return "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
}
