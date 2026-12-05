import XCTest
@testable import CleanCore

final class CleanCoreTests: XCTestCase {
    func testMenuBarRateFormatting() {
        XCTAssertEqual(ByteFormatter.formatMenuBarRate(0), "0.0K")
        XCTAssertEqual(ByteFormatter.formatMenuBarRate(1_000), "1.0K")
        XCTAssertEqual(ByteFormatter.formatMenuBarRate(99_000), "99K")
        XCTAssertEqual(ByteFormatter.formatMenuBarRate(100_000), "0.1M")
        XCTAssertEqual(ByteFormatter.formatMenuBarRate(1_500_000), "1.5M")
    }

    func testNavigationModulesOnlyThree() {
        XCTAssertEqual(NavigationTab.allCases, [.clean, .uninstall, .status])
    }

    func testSafetyGuardBlocksCriticalPaths() {
        let home = "/Users/tester"
        XCTAssertFalse(NativeFileSystemHelpers.isSafeToDelete(path: "/", homePath: home))
        XCTAssertFalse(NativeFileSystemHelpers.isSafeToDelete(path: "/System/Library", homePath: home))
        XCTAssertFalse(NativeFileSystemHelpers.isSafeToDelete(path: home, homePath: home))
        XCTAssertTrue(NativeFileSystemHelpers.isSafeToDelete(path: "\(home)/Library/Caches/com.example.app", homePath: home))
    }
}
