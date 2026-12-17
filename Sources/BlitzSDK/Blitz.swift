import Foundation
#if canImport(StoreKit)
import StoreKit
#endif

/// Blitz for apps: tells Blitz which creator an install, a sign-up or a
/// purchase came from, so the creator is paid for it.
///
///     Blitz.configure(appKey: "blitz_app_…")     // once, when the app starts
///     Blitz.trackSignUp()                         // when somebody makes an account
///
/// Purchases made through the App Store are picked up without any code.
public enum Blitz {
    /// How the SDK behaves. The defaults suit most apps.
    public struct Options {
        /// Where Blitz is. Only change it to try the SDK against a server of your own.
        public var endpoint = URL(string: "https://tryblitz.app")!
        /// Look at the clipboard once, on the first open, for the creator's link the person tapped.
        /// iOS asks them "Allow Paste?" when a link is there, and never when none is. Turn it off to
        /// ask in your own time instead, with a paste button that hands its text to `Blitz.handle(text:)`.
        public var readsClipboard = true
        /// Pick up App Store purchases by itself. Turn it off to report each one with `Blitz.track(purchase:)`.
        public var watchesPurchases = true
        /// Print what the SDK does to the console. For while you are putting it in.
        public var logs = false

        public init() {}
    }

    private static let lock = NSLock()
    private static var shared: Client?
    private static var logs = false

    private static var client: Client? {
        lock.lock()
        defer { lock.unlock() }
        return shared
    }

    private static func say(_ words: String) {
        if logs { print("[Blitz] \(words)") }
    }

    /// Start the SDK. Call it once, as early as the app starts. `appKey` is on
    /// the Connections page of the Blitz dashboard; it is not a secret.
    public static func configure(appKey: String, options: Options = Options()) {
        lock.lock()
        if shared != nil {
            lock.unlock()
            return
        }
        logs = options.logs
        guard Token.isAppKey(appKey) else {
            lock.unlock()
            print("[Blitz] That isn't an app key. Copy it from Connections in the Blitz dashboard.")
            return
        }
        let made = Client(key: appKey, endpoint: options.endpoint, keeping: DefaultsKeeping(), send: Phone.send, proof: Phone.proof, log: { say($0) })
        shared = made
        lock.unlock()

        Task.detached(priority: .utility) {
            await made.start(copied: options.readsClipboard ? Phone.copied : { nil })
            #if canImport(StoreKit)
            if options.watchesPurchases {
                let since = await made.state.since
                Phone.watchPurchases(since: since) { id, signed in await made.bought(id: id, signed: signed) }
            }
            #endif
        }
    }

    /// Hand over a link that opened the app (a universal link or your own scheme).
    /// True if it was a creator's link, so you can tell whether to handle it yourself.
    @discardableResult
    public static func handle(_ url: URL) -> Bool {
        handle(text: url.absoluteString)
    }

    /// Hand over text the person pasted, when you ask for the link yourself. True if it was a creator's link.
    @discardableResult
    public static func handle(text: String) -> Bool {
        guard Token.click(in: text) != nil, let client else { return false }
        Task.detached(priority: .utility) { await client.came(from: text) }
        return true
    }

    /// A creator's code somebody typed into your app. True if it could be a code;
    /// Blitz decides whether it is one.
    @discardableResult
    public static func applyCode(_ code: String) -> Bool {
        guard Token.code(code) != nil, let client else { return false }
        Task.detached(priority: .utility) { await client.typed(code: code) }
        return true
    }

    /// Somebody made an account. Call it once for each new account.
    public static func trackSignUp() {
        guard let client else { return }
        Task.detached(priority: .utility) { await client.signedUp() }
    }

    #if canImport(StoreKit)
    /// A purchase, as StoreKit handed it back. Only needed for things bought
    /// more than once (coins, credits), or with `watchesPurchases` off.
    public static func track(purchase: VerificationResult<StoreKit.Transaction>) {
        guard case .verified(let transaction) = purchase, let client else { return }
        let signed = purchase.jwsRepresentation
        Task.detached(priority: .utility) { await client.bought(id: String(transaction.id), signed: signed) }
    }

    /// The same, straight from `product.purchase()`.
    public static func track(purchase result: Product.PurchaseResult) {
        if case .success(let purchase) = result { track(purchase: purchase) }
    }
    #endif

    /// Stop or start reporting, for an app that asks its users first. Off, the
    /// SDK sends nothing and forgets what was waiting. It stays as set between launches.
    public static func setEnabled(_ enabled: Bool) {
        guard let client else { return }
        Task.detached(priority: .utility) { await client.turn(off: !enabled) }
    }

    /// Send anything that is still waiting. The SDK does this itself whenever
    /// there is something new; call it when the app comes back to the front if you like.
    public static func flush() {
        guard let client else { return }
        Task.detached(priority: .utility) { await client.flush() }
    }
}
