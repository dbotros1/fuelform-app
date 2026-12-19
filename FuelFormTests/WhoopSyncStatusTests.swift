import XCTest
@testable import FuelForm

/// WHOOP sync must tell the user when it fails, and a dead refresh
/// token must read as signed out rather than a silent no-op.
final class WhoopSyncStatusTests: XCTestCase {

    func testNetworkFailureKeepsLastDataMessage() {
        let message = AppState.whoopUserMessage(for: WhoopError.network, stillConnected: true)
        XCTAssertTrue(message.contains("last saved"), message)
    }

    func testClearedTokensAskToConnectAgain() {
        let message = AppState.whoopUserMessage(for: WhoopError.http(401), stillConnected: false)
        XCTAssertTrue(message.contains("Connect again"), message)
    }

    func testRateLimitDoesNotClaimDisconnect() {
        let message = AppState.whoopUserMessage(for: WhoopError.rateLimited, stillConnected: true)
        XCTAssertFalse(message.contains("signed out"), message)
        XCTAssertTrue(message.contains("last saved"), message)
    }
}
