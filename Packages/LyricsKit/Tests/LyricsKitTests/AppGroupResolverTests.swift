import Foundation
import Testing
@testable import LyricsKit

@Suite struct AppGroupResolverTests {
    private let configured = "group.com.example.lyricar"
    private let renamed = "group.com.example.lyricar.TEAM123456"

    /// A profile like Apple's: binary signature bytes around an XML plist.
    private func profile(groups: [String]) throws -> Data {
        let plist: [String: Any] = ["Entitlements": [AppGroupResolver.entitlementKey: groups]]
        let xml = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        return Data([0x30, 0x82, 0xFF, 0x00]) + xml + Data([0x00, 0xA0, 0x82, 0xFE])
    }

    @Test func readsGroupsFromSignedProfile() throws {
        let data = try profile(groups: [renamed])
        #expect(AppGroupResolver.groups(inProfile: data) == [renamed])
    }

    @Test func returnsNoGroupsForUnreadableProfile() {
        #expect(AppGroupResolver.groups(inProfile: Data()).isEmpty)
        #expect(AppGroupResolver.groups(inProfile: Data("<?xml broken".utf8)).isEmpty)
        #expect(AppGroupResolver.groups(inProfile: Data("<?xml broken</plist>".utf8)).isEmpty)
    }

    @Test func keepsConfiguredGroupWhenUsable() throws {
        let group = AppGroupResolver.resolve(configured: configured, profile: try profile(groups: [renamed])) { _ in true }
        #expect(group == configured)
    }

    @Test func usesRenamedGroupAfterSideloading() throws {
        let data = try profile(groups: ["group.another", renamed])
        let group = AppGroupResolver.resolve(configured: configured, profile: data) { $0 != configured }
        #expect(group == renamed)
    }

    @Test func choosesSameGroupWhateverTheProfileOrder() throws {
        let names = ["group.b", "group.a"]
        let picks = try [names, names.reversed()].map { order in
            AppGroupResolver.resolve(configured: configured, profile: try profile(groups: order)) { $0 != configured }
        }
        #expect(picks == ["group.a", "group.a"])
    }

    @Test func fallsBackToConfiguredGroup() throws {
        #expect(AppGroupResolver.resolve(configured: configured, profile: nil) { _ in false } == configured)
        let data = try profile(groups: [renamed])
        #expect(AppGroupResolver.resolve(configured: configured, profile: data) { _ in false } == configured)
    }
}
