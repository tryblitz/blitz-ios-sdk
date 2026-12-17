import Foundation

/// What is sent to Blitz, and how its answer is read.
///
///     POST <endpoint>/api/sdk/events
///     { key, install, click?, code?, proof?, events: [{ type, transaction? }] }
///
///     200 { results: [...], test }   one word for each event, in order
///     400, 401                       it will never be taken: stop sending it
///     anything else                  send it again later
enum Wire {
    /// At most this many events in one request. Blitz reads no more.
    static let most = 20
    /// An event that keeps coming back unsettled is given up on after this many tries.
    static let tries = 5

    struct Event: Encodable {
        var type: String
        var transaction: String?
    }

    struct Body: Encodable {
        var key: String
        var install: String
        var click: String?
        var code: String?
        var proof: String?
        var events: [Event]
    }

    struct Answer: Decodable {
        var results: [String]
        var test: Bool?
    }

    static func body(key: String, saved: Saved, proof: String?, sending: [Pending]) -> Body {
        Body(key: key, install: saved.install, click: saved.click, code: saved.code, proof: proof, events: sending.map { Event(type: $0.type.rawValue, transaction: $0.transaction) })
    }

    static func request(endpoint: URL, body: Body) throws -> URLRequest {
        var request = URLRequest(url: endpoint.appendingPathComponent("api/sdk/events"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.timeoutInterval = 20
        request.httpBody = try JSONEncoder().encode(body)
        return request
    }

    /// What became of a send.
    enum Outcome: Equatable {
        /// Blitz answered: one word for each event sent.
        case answered([String])
        /// Blitz will never take these. Drop them.
        case refused
        /// Nothing settled. Keep them for next time.
        case later
    }

    static func outcome(status: Int, data: Data) -> Outcome {
        switch status {
        case 200:
            guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return .later }
            return .answered(answer.results)
        case 400, 401:
            return .refused
        default:
            return .later
        }
    }

    /// The queue after a send. `sent` is the front of the queue as it was sent.
    static func settle(_ pending: [Pending], sent: Int, outcome: Outcome) -> [Pending] {
        let count = min(sent, pending.count)
        let rest = Array(pending.dropFirst(count))
        switch outcome {
        case .refused:
            return rest
        case .later:
            return pending
        case .answered(let results):
            var kept: [Pending] = []
            for (index, item) in pending.prefix(count).enumerated() {
                // "unproven": Apple's proof of the download wasn't to hand yet. "failed": Blitz's fault.
                // Both may go through another time; every other word is final.
                let word = index < results.count ? results[index] : "failed"
                guard word == "unproven" || word == "failed" else { continue }
                var again = item
                again.tries += 1
                if again.tries < tries { kept.append(again) }
            }
            return kept + rest
        }
    }
}
