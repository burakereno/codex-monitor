import XCTest
@testable import CodexMonitor

final class ReleaseTransportTests: XCTestCase {
    func testOnlyStableTagsFromOurRepository() throws {
        let latest = try XCTUnwrap(URL(string: UpdateNetwork.base + "latest"))
        let tag = try XCTUnwrap(URL(string: UpdateNetwork.base + "tag/v1.2.3"))
        XCTAssertTrue(UpdateNetwork.allows(latest, tag, hop: 1))
        XCTAssertFalse(UpdateNetwork.allows(latest, tag, hop: 6))
        for suffix in ["1.2.3", "v1", "v1..2", "v01.0.1", "v1.2.3-beta", "v1.2.3?x"] {
            let next = try XCTUnwrap(URL(string: UpdateNetwork.base + "tag/" + suffix))
            XCTAssertFalse(UpdateNetwork.allows(latest, next, hop: 1))
        }
        let other = try XCTUnwrap(URL(string: "https://github.com/other/repo/releases/tag/v1.2.3"))
        XCTAssertFalse(UpdateNetwork.allows(latest, other, hop: 1))
    }

    @MainActor func testManualCheckJoinsPendingAutomaticCheck() async {
        let flight = UpdateFlight()
        var requests = 0
        let first = Task { @MainActor in
            await flight.run(manual: false) {
                requests += 1
                while !flight.report { await Task.yield() }
            }
        }
        while requests == 0 { await Task.yield() }
        await flight.run(manual: true) { requests += 1 }
        await first.value
        XCTAssertEqual(requests, 1)
    }
}
