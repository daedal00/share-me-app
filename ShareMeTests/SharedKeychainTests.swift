import Security
import XCTest
@testable import ShareMe

/// The real Keychain, which only exists on Apple's systems.
final class SharedKeychainTests: XCTestCase {
    private let keychain = SharedKeychain(service: "ShareMe.shared.tests")

    override func setUpWithError() throws {
        do {
            try keychain.set(Data([0]), for: "x")
            for name in try keychain.all().keys { try keychain.set(nil, for: name) }
        } catch let failure as SharedKeychain.Failure where failure.status == errSecMissingEntitlement {
            throw XCTSkip("an unsigned build has no Keychain")
        }
    }

    func testKeepsReplacesAndRemoves() throws {
        try keychain.set(Data([1]), for: "a")
        try keychain.set(Data([2]), for: "b")
        try keychain.set(Data([3]), for: "a")
        XCTAssertEqual(try keychain.all(), ["a": Data([3]), "b": Data([2])])
        try keychain.set(nil, for: "a")
        try keychain.set(nil, for: "a")
        XCTAssertEqual(try keychain.all(), ["b": Data([2])])
        XCTAssertEqual(try SharedKeychain(service: "ShareMe.shared.others").all(), [:])

        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: keychain.service,
                                    kSecAttrSynchronizable as String: kSecAttrSynchronizableAny, kSecReturnAttributes as String: true]
        var result: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &result), errSecSuccess)
        let item = try XCTUnwrap(result as? [String: Any])
        XCTAssertEqual(item[kSecAttrAccessible as String] as? String, kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String)
        XCTAssertNotEqual(item[kSecAttrSynchronizable as String] as? Bool, true)
        try keychain.set(nil, for: "b")
    }
}
