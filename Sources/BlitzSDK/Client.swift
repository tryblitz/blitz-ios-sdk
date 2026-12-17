import Foundation

/// The part that does the work: remembers where this install came from, queues
/// what there is to tell, and tells Blitz. Everything that touches the phone is
/// handed in, so the tests run it as it is.
actor Client {
    typealias Send = (URLRequest) async throws -> (Data, Int)

    private let key: String
    private let endpoint: URL
    private let keeping: Keeping
    private let send: Send
    /// Apple's signed word that this copy came from the App Store, when it can be had.
    private let proof: () async -> String?
    private let log: (String) -> Void

    private var saved: Saved
    /// Nothing is sent until the first look for a tap is over, so an install never goes out ahead of what it came from.
    private var ready = false
    private var sending = false

    init(key: String, endpoint: URL, keeping: Keeping, send: @escaping Send, proof: @escaping () async -> String?, log: @escaping (String) -> Void = { _ in }) {
        self.key = key
        self.endpoint = endpoint
        self.keeping = keeping
        self.send = send
        self.proof = proof
        self.log = log
        self.saved = keeping.load() ?? .fresh()
    }

    var state: Saved { saved }

    /// The first thing done on every launch. `copied` is asked for only on the
    /// very first one: it hands back what is on the clipboard, or nil.
    func start(copied: () async -> String?) async {
        if !saved.looked {
            let text = saved.off ? nil : await copied()
            if saved.click == nil, let text, let click = Token.click(in: text) {
                saved.click = click
                log("came from a creator's link")
            }
            saved.looked = true
        }
        if !saved.announced {
            saved.queue(Pending(type: .install))
            saved.announced = true
        }
        keeping.save(saved)
        ready = true
        await flush()
    }

    /// A link that opened the app, or text the person pasted. True if it named a tap.
    @discardableResult
    func came(from text: String) async -> Bool {
        guard let click = Token.click(in: text) else { return false }
        let hadNothing = saved.click == nil && saved.code == nil
        if saved.click == nil { saved.click = click }
        if hadNothing && saved.announced { saved.queue(Pending(type: .install)) }
        keeping.save(saved)
        await flush()
        return true
    }

    /// A creator's code the person typed. True if it could be one.
    @discardableResult
    func typed(code: String) async -> Bool {
        guard let code = Token.code(code) else { return false }
        let hadNothing = saved.click == nil && saved.code == nil
        saved.code = code
        if hadNothing && saved.announced { saved.queue(Pending(type: .install)) }
        keeping.save(saved)
        await flush()
        return true
    }

    func signedUp() async {
        saved.queue(Pending(type: .signup))
        keeping.save(saved)
        await flush()
    }

    /// A purchase, as Apple signed it. `id` is Apple's id for it, so the same one is not told twice.
    func bought(id: String, signed: String) async {
        guard !saved.told.contains(id), saved.queue(Pending(type: .purchase, transaction: signed)) else { return }
        _ = saved.tell(id)
        keeping.save(saved)
        await flush()
    }

    func turn(off: Bool) async {
        saved.off = off
        if off { saved.pending.removeAll() }
        keeping.save(saved)
        if !off { await flush() }
    }

    /// Tell Blitz what is waiting. Safe to call at any time; one send runs at a time.
    func flush() async {
        guard ready, !sending, !saved.off, !saved.pending.isEmpty else { return }
        sending = true
        defer { sending = false }
        let signed = await proof()
        // Up to three requests in a row, so a long queue empties without one launch sending without end.
        for _ in 0..<3 {
            let batch = Array(saved.pending.prefix(Wire.most))
            guard !batch.isEmpty, !saved.off else { return }
            let outcome: Wire.Outcome
            do {
                let request = try Wire.request(endpoint: endpoint, body: Wire.body(key: key, saved: saved, proof: signed, sending: batch))
                let (data, status) = try await send(request)
                outcome = Wire.outcome(status: status, data: data)
                if status == 401 { log("Blitz didn't know this app key. Copy it again from Connections in the Blitz dashboard.") }
                if case .answered(let results) = outcome { log("told Blitz: \(zip(batch, results).map { "\($0.type.rawValue) \($1)" }.joined(separator: ", "))") }
            } catch {
                outcome = .later
            }
            // Whatever was queued while the send was away stays behind the batch, so the front is still the batch.
            saved.pending = Wire.settle(saved.pending, sent: batch.count, outcome: outcome)
            keeping.save(saved)
            if outcome == .later { return }
            if case .answered = outcome, saved.pending.contains(where: { $0.tries > 0 }) { return }
        }
    }
}
