import Foundation
#if canImport(StoreKit)
import StoreKit
#endif
#if canImport(UIKit) && !os(watchOS)
import UIKit
#endif

/// Everything that asks the phone or Apple for something. Kept in one file so
/// the rest can be read, and tested, without a phone.
enum Phone {
    /// Apple's signed word that this copy of the app came from the App Store
    /// (iOS 16 and later). Blitz counts an install only with it. Nil on an older
    /// phone, or when Apple can't be reached; nobody is ever asked to sign in.
    static func proof() async -> String? {
        #if canImport(StoreKit)
        if #available(iOS 16.0, macOS 13.0, tvOS 16.0, *) {
            guard let result = try? await AppTransaction.shared else { return nil }
            return result.jwsRepresentation
        }
        #endif
        return nil
    }

    /// What is on the clipboard, if it might be a link. Looking for "might be a
    /// link" shows the person nothing; only when there is one does iOS ask them
    /// whether the app may paste, and their no is the end of it.
    static func copied() async -> String? {
        #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
        await active()
        guard let found = try? await UIPasteboard.general.detectedPatterns(for: [\.probableWebURL]), found.contains(\.probableWebURL) else { return nil }
        return await MainActor.run { UIPasteboard.general.string }
        #else
        return nil
        #endif
    }

    #if canImport(UIKit) && !os(watchOS) && !os(tvOS)
    /// Wait until the app is on screen: the clipboard can't be read before.
    @MainActor
    private static func active() async {
        if UIApplication.shared.applicationState == .active { return }
        for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
            return
        }
    }
    #endif

    static func send(_ request: URLRequest) async throws -> (Data, Int) {
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    #if canImport(StoreKit)
    /// Tell Blitz about what Apple says this person has bought since the app was
    /// first opened with the SDK in it, and about every purchase from now on. The
    /// SDK only reads: it never finishes a transaction, so the app's own
    /// purchase code, or RevenueCat's, works as before.
    static func watchPurchases(since: Date, tell: @escaping (String, String) async -> Void) {
        Task.detached(priority: .utility) {
            for await result in StoreKit.Transaction.currentEntitlements {
                await pass(result, since: since, tell: tell)
            }
            for await result in StoreKit.Transaction.updates {
                await pass(result, since: since, tell: tell)
            }
        }
    }

    static func pass(_ result: VerificationResult<StoreKit.Transaction>, since: Date, tell: (String, String) async -> Void) async {
        // Only what Apple signed and hasn't taken back. Apple tells Blitz about refunds itself.
        guard case .verified(let transaction) = result, transaction.revocationDate == nil else { return }
        // Something bought before the SDK was there didn't come from a creator's link.
        guard transaction.purchaseDate >= since else { return }
        await tell(String(transaction.id), result.jwsRepresentation)
    }
    #endif
}
