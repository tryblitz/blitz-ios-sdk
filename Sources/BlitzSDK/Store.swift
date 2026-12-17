import Foundation

/// One thing waiting to be told to Blitz.
struct Pending: Codable, Equatable {
    enum Kind: String, Codable {
        case install, signup, purchase
    }

    var type: Kind
    /// For a purchase: the transaction as Apple signed it.
    var transaction: String?
    /// How many times it has been sent and not settled.
    var tries: Int = 0
}

/// What this copy of the app remembers between launches. It all lives in the
/// app's own storage and goes when the app is deleted.
struct Saved: Codable, Equatable {
    /// A random id this copy of the app made for itself. It is not the phone's and no other app can see it.
    var install: String
    /// When the app was first opened with the SDK in it. Nothing bought before then is told.
    var since = Date()
    /// The tap this install came from, if one was found.
    var click: String?
    /// The creator's code somebody typed, if any.
    var code: String?
    /// Whether the clipboard has been looked at. It is looked at once, ever.
    var looked = false
    /// Whether the install has been queued.
    var announced = false
    /// Whether the person has turned reporting off.
    var off = false
    var pending: [Pending] = []
    /// Apple's ids of purchases already told, so none is told twice.
    var told: [String] = []
}

/// Where `Saved` is kept. A protocol so the tests can keep it in memory.
protocol Keeping: AnyObject {
    func load() -> Saved?
    func save(_ saved: Saved)
}

final class DefaultsKeeping: Keeping {
    private let defaults: UserDefaults
    private let name = "app.tryblitz.sdk.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> Saved? {
        guard let data = defaults.data(forKey: name) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }

    func save(_ saved: Saved) {
        guard let data = try? JSONEncoder().encode(saved) else { return }
        defaults.set(data, forKey: name)
    }
}

extension Saved {
    static func fresh() -> Saved {
        Saved(install: UUID().uuidString.lowercased())
    }

    /// Queue something. False if it is already waiting, or the queue is full: an app
    /// left offline for a year should not send a year at once.
    @discardableResult
    mutating func queue(_ item: Pending) -> Bool {
        if item.type != .purchase, pending.contains(where: { $0.type == item.type }) { return false }
        if let transaction = item.transaction, pending.contains(where: { $0.transaction == transaction }) { return false }
        guard pending.count < 50 else { return false }
        pending.append(item)
        return true
    }

    /// Note a purchase as told. True if it was new.
    mutating func tell(_ id: String) -> Bool {
        if told.contains(id) { return false }
        told.append(id)
        if told.count > 200 { told.removeFirst(told.count - 200) }
        return true
    }
}
