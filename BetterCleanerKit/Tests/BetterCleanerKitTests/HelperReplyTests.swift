import XCTest
@testable import BetterCleanerKit

final class HelperReplyTests: XCTestCase {
    struct Boom: Error {}

    /// Regression: cleaning stuck at "Moving 8/91…" because the reply from a helper that macOS
    /// wouldn't start never came, and the app waited for it with no limit.
    func testGivesUpWhenNoAnswerComes() {
        let reply = HelperReply<Int>()
        let start = Date()
        XCTAssertNil(reply.wait(timeout: 0.2))
        let waited = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(waited, 0.15)
        XCTAssertLessThan(waited, 2, "returns soon after the limit")
    }

    func testReturnsAnswerFromAnotherThread() throws {
        let reply = HelperReply<String>()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) { reply.deliver(.success("trashed")) }
        XCTAssertEqual(try reply.wait(timeout: 5)?.get(), "trashed")
    }

    func testAnswerAlreadyThereReturnsAtOnce() throws {
        let reply = HelperReply<Int>()
        reply.deliver(.success(7))
        XCTAssertEqual(try reply.wait(timeout: 0)?.get(), 7)
    }

    /// XPC can report a connection error after (or as well as) a reply; the first answer stands.
    func testFirstAnswerWins() throws {
        let reply = HelperReply<Int>()
        reply.deliver(.success(1))
        reply.deliver(.failure(Boom()))
        reply.deliver(.success(2))
        XCTAssertEqual(try reply.wait(timeout: 1)?.get(), 1)
    }

    func testErrorIsPassedOn() {
        let reply = HelperReply<Int>()
        reply.deliver(.failure(Boom()))
        guard case .failure = reply.wait(timeout: 1) else { return XCTFail("expected the error") }
    }

    func testGateKeepsFirstReason() {
        let gate = HelperGate()
        XCTAssertNil(gate.skipReason)
        gate.markUnreachable("no answer")
        gate.markUnreachable("something else")
        XCTAssertEqual(gate.skipReason, "no answer")
    }
}
