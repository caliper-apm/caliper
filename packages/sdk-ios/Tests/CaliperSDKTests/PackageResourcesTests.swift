import Foundation
import XCTest
@testable import CaliperSDK

final class PackageResourcesTests: XCTestCase {
    func testPrivacyManifestShipsWithSDK() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let value = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let manifest = try XCTUnwrap(value as? [String: Any])
        XCTAssertEqual(manifest["NSPrivacyTracking"] as? Bool, false)
        let entries = try XCTUnwrap(manifest["NSPrivacyAccessedAPITypes"] as? [[String: Any]])
        let clock = entries.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategorySystemBootTime" }
        XCTAssertEqual(clock?["NSPrivacyAccessedAPITypeReasons"] as? [String], ["35F9.1"])
        let files = entries.first { $0["NSPrivacyAccessedAPIType"] as? String == "NSPrivacyAccessedAPICategoryFileTimestamp" }
        XCTAssertEqual(files?["NSPrivacyAccessedAPITypeReasons"] as? [String], ["C617.1"])
    }
}
