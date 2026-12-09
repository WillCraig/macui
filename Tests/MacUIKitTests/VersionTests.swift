import XCTest
@testable import MacUIKit

final class VersionTests: XCTestCase {
    func testVersionIsThreeNumericComponents() throws {
        let version = MacUIDefaults.version
        let regex = try NSRegularExpression(pattern: #"^\d+\.\d+\.\d+$"#)
        let match = regex.firstMatch(in: version, range: NSRange(version.startIndex..., in: version))
        XCTAssertNotNil(match, "version \"\(version)\" must be MAJOR.MINOR.PATCH")
    }

    func testVersionUsesCheckedInMajorMinorLine() {
        // Tracks MAJOR_MINOR in VERSION (see AGENTS.md). A deliberate
        // MINOR bump updates VERSION and this line together.
        XCTAssertTrue(MacUIDefaults.version.hasPrefix("0.1."))
    }
}
