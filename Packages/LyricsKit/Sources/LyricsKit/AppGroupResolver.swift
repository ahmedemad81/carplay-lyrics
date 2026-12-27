import Foundation

/// Finds the App Group this process may really use.
///
/// Sideloading tools that sign with a free Apple ID (Sideloadly, SideStore) register the
/// group under a new name, usually the original plus the team ID, and leave Info.plist
/// alone. The granted name is only in the provisioning profile inside each signed bundle,
/// so the app and the widget extension each read it from their own.
enum AppGroupResolver {
    static let entitlementKey = "com.apple.security.application-groups"

    /// The configured group when it is usable, else a renamed copy of it, else any other
    /// group in the profile. Falls back to the configured name when nothing is usable.
    static func resolve(configured: String, profile: Data?, isUsable: (String) -> Bool) -> String {
        // Sorted, so the app and the extension choose the same group.
        let granted = profile.map(groups(inProfile:))?.sorted() ?? []
        let isRenamed = { (group: String) in group.hasPrefix(configured + ".") }
        let candidates = [configured] + granted.filter(isRenamed) + granted.filter { !isRenamed($0) }
        return candidates.first(where: isUsable) ?? configured
    }

    /// App Groups listed in a provisioning profile: a signed (CMS) container around an XML plist.
    static func groups(inProfile data: Data) -> [String] {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex) else { return [] }
        let xml = Data(data[start.lowerBound..<end.upperBound])
        guard let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any] else { return [] }
        return entitlements[entitlementKey] as? [String] ?? []
    }

    /// iOS returns a container only for groups the signature grants.
    static func hasContainer(_ group: String) -> Bool {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group) != nil
    }

    static func embeddedProfile(in bundle: Bundle = .main) -> Data? {
        bundle.url(forResource: "embedded", withExtension: "mobileprovision").flatMap { try? Data(contentsOf: $0) }
    }
}
