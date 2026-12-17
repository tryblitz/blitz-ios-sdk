import XCTest
@testable import BlitzSDK

final class MemoryKeeping: Keeping {
    var saved: Saved?
    func load() -> Saved? { saved }
    func save(_ saved: Saved) { self.saved = saved }
}

/// Stands in for Blitz: remembers what it was sent and answers as told.
final class Server: @unchecked Sendable {
    private let lock = NSLock()
    private var bodies: [[String: Any]] = []
    var answer: (Int, [String]?) = (200, nil)

    var sent: [[String: Any]] {
        lock.lock(); defer { lock.unlock() }
        return bodies
    }

    func take(_ request: URLRequest) throws -> (Data, Int) {
        let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any] ?? [:]
        lock.lock(); bodies.append(body); lock.unlock()
        let events = body["events"] as? [[String: Any]] ?? []
        let (status, words) = answer
        if status != 200 { return (Data("{\"error\":\"no\"}".utf8), status) }
        let results = words ?? events.map { _ in "recorded" }
        return (try JSONSerialization.data(withJSONObject: ["results": results, "test": false]), 200)
    }
}

let key = "blitz_app_" + String(repeating: "a", count: 32) + String(repeating: "b", count: 16)
let click = "0123456789abcdef0123"

func client(_ keeping: MemoryKeeping, _ server: Server, proof: String? = "signed.by.apple") -> Client {
    Client(key: key, endpoint: URL(string: "https://blitz.test")!, keeping: keeping, send: { try server.take($0) }, proof: { proof })
}

func types(_ body: [String: Any]) -> [String] {
    (body["events"] as? [[String: Any]] ?? []).compactMap { $0["type"] as? String }
}

final class TokenTests: XCTestCase {
    func testFindsTheTapInACopiedLink() {
        XCTAssertEqual(Token.click(in: "https://link.tryblitz.app/x/ab12cd34?blitz_click=\(click)"), click)
        XCTAssertEqual(Token.click(in: "myapp://open?a=1&blitz_click=\(click.uppercased())&b=2"), click)
        XCTAssertEqual(Token.click(in: "blitz_click=\(click)"), click)
    }

    func testLeavesEverythingElseAlone() {
        XCTAssertNil(Token.click(in: "https://example.com/?q=shoes"))
        XCTAssertNil(Token.click(in: "my password is hunter2"))
        // Too short, too long, not hex, and a name that only ends the same way.
        XCTAssertNil(Token.click(in: "?blitz_click=0123456789abcdef012"))
        XCTAssertNil(Token.click(in: "?blitz_click=\(click)0"))
        XCTAssertNil(Token.click(in: "?blitz_click=0123456789abcdefghij"))
        XCTAssertNil(Token.click(in: "?not_blitz_click=\(click)"))
        XCTAssertNil(Token.click(in: String(repeating: "x", count: 3_000) + "?blitz_click=\(click)"))
    }

    func testCodes() {
        XCTAssertEqual(Token.code("  MAYA20 \n"), "MAYA20")
        XCTAssertNil(Token.code("no"))
        XCTAssertNil(Token.code("two words"))
        XCTAssertNil(Token.code(String(repeating: "a", count: 41)))
    }

    func testAppKeys() {
        XCTAssertTrue(Token.isAppKey(key))
        XCTAssertFalse(Token.isAppKey("blitz_sk_live_abc"))
        XCTAssertFalse(Token.isAppKey("blitz_app_short"))
    }
}

final class WireTests: XCTestCase {
    func testReadsAnswers() {
        XCTAssertEqual(Wire.outcome(status: 200, data: Data("{\"results\":[\"recorded\"],\"test\":false}".utf8)), .answered(["recorded"]))
        XCTAssertEqual(Wire.outcome(status: 200, data: Data("<html>".utf8)), .later)
        XCTAssertEqual(Wire.outcome(status: 400, data: Data()), .refused)
        XCTAssertEqual(Wire.outcome(status: 401, data: Data()), .refused)
        XCTAssertEqual(Wire.outcome(status: 503, data: Data()), .later)
        XCTAssertEqual(Wire.outcome(status: 0, data: Data()), .later)
    }

    func testSettlesTheQueue() {
        let queue = [Pending(type: .install), Pending(type: .signup), Pending(type: .purchase, transaction: "t")]
        // Final words drop an event; "unproven" and "failed" keep it for another go.
        XCTAssertEqual(Wire.settle(queue, sent: 2, outcome: .answered(["unproven", "duplicate"])), [Pending(type: .install, tries: 1), Pending(type: .purchase, transaction: "t")])
        XCTAssertEqual(Wire.settle(queue, sent: 3, outcome: .answered(["recorded", "test", "unmatched"])), [])
        XCTAssertEqual(Wire.settle(queue, sent: 3, outcome: .refused), [])
        XCTAssertEqual(Wire.settle(queue, sent: 3, outcome: .later), queue)
        // A short answer leaves the rest to try again, and nothing is tried for ever.
        XCTAssertEqual(Wire.settle(queue, sent: 2, outcome: .answered(["recorded"])).map(\.type), [.signup, .purchase])
        XCTAssertEqual(Wire.settle([Pending(type: .install, tries: Wire.tries - 1)], sent: 1, outcome: .answered(["failed"])), [])
    }
}

final class ClientTests: XCTestCase {
    func testFirstOpenSendsTheInstallWithTheTap() async {
        let keeping = MemoryKeeping(), server = Server()
        let made = client(keeping, server)
        await made.start(copied: { "https://link.tryblitz.app/x/ab12cd34?blitz_click=\(click)" })

        XCTAssertEqual(server.sent.count, 1)
        let body = server.sent[0]
        XCTAssertEqual(body["key"] as? String, key)
        XCTAssertEqual(body["click"] as? String, click)
        XCTAssertEqual(body["proof"] as? String, "signed.by.apple")
        XCTAssertEqual(types(body), ["install"])
        let install = body["install"] as? String ?? ""
        XCTAssertNotNil(install.range(of: "^[0-9a-f-]{36}$", options: .regularExpression))
        XCTAssertEqual(keeping.saved?.pending, [])
    }

    func testTheClipboardIsLookedAtOnceEver() async {
        let keeping = MemoryKeeping(), server = Server()
        await client(keeping, server).start(copied: { "nothing of ours" })
        var looks = 0
        // The next launch: same storage, a new client.
        await client(keeping, server).start(copied: { looks += 1; return "?blitz_click=\(click)" })
        XCTAssertEqual(looks, 0)
        XCTAssertEqual(server.sent.count, 1)
        XCTAssertNil(server.sent[0]["click"])
    }

    func testOfflineKeepsTheInstallForNextTime() async {
        let keeping = MemoryKeeping(), server = Server()
        server.answer = (503, nil)
        await client(keeping, server).start(copied: { "?blitz_click=\(click)" })
        XCTAssertEqual(keeping.saved?.pending.map(\.type), [.install])

        server.answer = (200, nil)
        await client(keeping, server).start(copied: { nil })
        XCTAssertEqual(server.sent.count, 2)
        XCTAssertEqual(server.sent[1]["click"] as? String, click)
        XCTAssertEqual(keeping.saved?.pending, [])
    }

    func testARefusedKeyStopsTheResends() async {
        let keeping = MemoryKeeping(), server = Server()
        server.answer = (401, nil)
        let made = client(keeping, server)
        await made.start(copied: { nil })
        await made.flush()
        XCTAssertEqual(server.sent.count, 1)
        XCTAssertEqual(keeping.saved?.pending, [])
    }

    func testUnprovenIsTriedAgainButNotForEver() async {
        let keeping = MemoryKeeping(), server = Server()
        server.answer = (200, ["unproven"])
        let made = client(keeping, server, proof: nil)
        await made.start(copied: { nil })
        XCTAssertEqual(keeping.saved?.pending, [Pending(type: .install, tries: 1)])
        for _ in 0..<10 { await made.flush() }
        XCTAssertEqual(server.sent.count, Wire.tries)
        XCTAssertEqual(keeping.saved?.pending, [])
        XCTAssertNil(server.sent[0]["proof"])
    }

    func testNothingGoesOutBeforeTheFirstLook() async {
        let keeping = MemoryKeeping(), server = Server()
        let made = client(keeping, server)
        await made.signedUp()
        XCTAssertEqual(server.sent.count, 0)
        await made.start(copied: { "?blitz_click=\(click)" })
        XCTAssertEqual(server.sent.count, 1)
        XCTAssertEqual(types(server.sent[0]), ["signup", "install"])
        XCTAssertEqual(server.sent[0]["click"] as? String, click)
    }

    func testACodeTypedLaterSendsTheInstallAgain() async {
        let keeping = MemoryKeeping(), server = Server()
        let made = client(keeping, server)
        await made.start(copied: { nil })
        let bad = await made.typed(code: "no")
        XCTAssertFalse(bad)
        let good = await made.typed(code: " MAYA20 ")
        XCTAssertTrue(good)
        XCTAssertEqual(server.sent.count, 2)
        XCTAssertEqual(server.sent[1]["code"] as? String, "MAYA20")
        XCTAssertEqual(types(server.sent[1]), ["install"])
        // It already came from somewhere now: a link later changes nothing and sends nothing.
        let later = await made.came(from: "myapp://x?blitz_click=\(click)")
        XCTAssertTrue(later)
        XCTAssertEqual(server.sent.count, 2)
    }

    func testAPurchaseIsToldOnce() async {
        let keeping = MemoryKeeping(), server = Server()
        let made = client(keeping, server)
        await made.start(copied: { nil })
        await made.bought(id: "2000000123", signed: "a.b.c")
        await made.bought(id: "2000000123", signed: "a.b.c")
        XCTAssertEqual(server.sent.count, 2)
        let events = server.sent[1]["events"] as? [[String: Any]] ?? []
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0]["type"] as? String, "purchase")
        XCTAssertEqual(events[0]["transaction"] as? String, "a.b.c")
        // And not again after a relaunch.
        let next = client(keeping, server)
        await next.start(copied: { nil })
        await next.bought(id: "2000000123", signed: "a.b.c")
        XCTAssertEqual(server.sent.count, 2)
    }

    func testOffSendsNothingAndForgetsTheQueue() async {
        let keeping = MemoryKeeping(), server = Server()
        server.answer = (503, nil)
        let made = client(keeping, server)
        await made.start(copied: { "?blitz_click=\(click)" })
        await made.turn(off: true)
        server.answer = (200, nil)
        await made.signedUp()
        await made.flush()
        XCTAssertEqual(server.sent.count, 1)
        XCTAssertEqual(keeping.saved?.pending.map(\.type), [.signup])
        // Off before the first open: the clipboard isn't touched at all.
        let fresh = MemoryKeeping()
        fresh.saved = { var saved = Saved.fresh(); saved.off = true; return saved }()
        var looks = 0
        await client(fresh, server).start(copied: { looks += 1; return nil })
        XCTAssertEqual(looks, 0)
    }

    func testALongQueueGoesInTwenties() async {
        let keeping = MemoryKeeping(), server = Server()
        var saved = Saved.fresh()
        saved.looked = true
        saved.announced = true
        for index in 0..<45 { saved.queue(Pending(type: .purchase, transaction: "t\(index)")) }
        keeping.saved = saved
        await client(keeping, server).start(copied: { nil })
        XCTAssertEqual(server.sent.map { types($0).count }, [20, 20, 5])
        XCTAssertEqual(keeping.saved?.pending, [])
    }
}
