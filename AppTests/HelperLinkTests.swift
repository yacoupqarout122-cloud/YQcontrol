// Added for YQcontrol (2026).

import XCTest
@testable import Stardive

final class HelperLinkTests: XCTestCase {
    /// Read the way iCTRL reads it (`handleOneURL` in iCTRLUITests.swift).
    func testICTRLFindsTheWayBackInTheLink() throws {
        let link = try XCTUnwrap(URLComponents(url: HelperLink.open, resolvingAgainstBaseURL: false))
        XCTAssertEqual(link.scheme, "ictrl")
        XCTAssertEqual(link.host, "start")
        let callback = try XCTUnwrap(link.queryItems?.first { $0.name == "callback" }?.value)
        var answer = try XCTUnwrap(URLComponents(string: callback))
        answer.queryItems = (answer.queryItems ?? []) + [URLQueryItem(name: "status", value: "ready")]
        XCTAssertTrue(HelperLink.isReturn(try XCTUnwrap(answer.url)))
    }

    func testOtherLinksAreNotAReturn() throws {
        for link in ["yqcontrol://other", "https://ready", "ictrl://ready"] {
            XCTAssertFalse(HelperLink.isReturn(try XCTUnwrap(URL(string: link))), link)
        }
    }

    @MainActor
    func testAReturnNobodyAskedForStartsNothing() async throws {
        await SessionController.shared.helperOpened(try XCTUnwrap(URL(string: "yqcontrol://ready?status=ready")))
        XCTAssertFalse(SessionController.shared.isStarting)
        XCTAssertFalse(SessionController.shared.isRunning)
    }

    func testTheAppOwnsItsLink() {
        let types = Bundle.main.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]]
        XCTAssertEqual(types?.first?["CFBundleURLSchemes"] as? [String], ["yqcontrol"])
    }
}
