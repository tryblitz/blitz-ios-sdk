# Blitz SDK for iOS

Tells Blitz which creator an install, a sign-up or a purchase in your app came from, so the creator is paid for it.

iOS 15 and later. No other packages. No IDFA, no fingerprinting.

## Add it

1. In Xcode: **File → Add Package Dependencies**, and paste this repository's address.
2. In the Blitz dashboard, open **Connections → Blitz SDK**, add your app's bundle ID and copy the app key.
3. Start the SDK when your app starts:

```swift
import BlitzSDK

@main
struct MyApp: App {
    init() {
        Blitz.configure(appKey: "blitz_app_…")
    }
    var body: some Scene { WindowGroup { ContentView() } }
}
```

4. In App Store Connect, open your app, then **App Information → App Store Server Notifications**, and set the **Production Server URL** to `https://tryblitz.app/api/sdk/apple` (Version 2). This is how Blitz hears about renewals and refunds.

That is all an app needs for installs and App Store purchases.

## What else you can tell it

```swift
Blitz.trackSignUp()                 // somebody made an account
Blitz.applyCode("MAYA20")           // somebody typed a creator's code
Blitz.handle(url)                   // a link opened the app; true if it was a creator's link
Blitz.track(purchase: result)       // the result of product.purchase(); only needed for things bought more than once
Blitz.setEnabled(false)             // stop reporting, if you ask your users first
```

Subscriptions and one-off unlocks are picked up by themselves, whether you sell them with StoreKit or through RevenueCat. The SDK only reads purchases and never finishes a transaction. Report coins, credits and anything else bought again and again with `Blitz.track(purchase:)`.

## How an install is matched

A tap on a creator's link stops at a Blitz page on its way to the App Store. Its **Get the app** button copies the link, then opens the App Store. The first time your app is opened, the SDK looks at the clipboard for that link and tells Blitz which tap the install came from.

- iOS shows **"Allow Paste?"** once, and only when a link is on the clipboard. Someone who says no still gets your app; that install is nobody's.
- The clipboard is looked at once, on the first open, never again.
- To ask in your own time instead, turn it off and use a paste button:

```swift
var options = Blitz.Options()
options.readsClipboard = false
Blitz.configure(appKey: "blitz_app_…", options: options)

// iOS 16 and later
PasteButton(payloadType: String.self) { Blitz.handle(text: $0.first ?? "") }
```

## What counts

Blitz doesn't take the app's word for anything, because the app key ships inside your app.

- An install or sign-up counts only with Apple's signed proof that this copy came from the App Store (iOS 16 and later).
- A purchase counts only from the transaction Apple signed.
- Copies from Xcode and TestFlight are answered with `test` and earn nothing. Use them to check your set-up.

To see what the SDK does while you put it in:

```swift
var options = Blitz.Options()
options.logs = true
```

## What it sends

To `tryblitz.app`, and nowhere else:

- a random id this copy of your app made for itself (not the phone's, and gone when the app is deleted)
- the creator's link or code the install came from, if any
- Apple's signed proof of the download, and signed transactions

It keeps a few values in your app's `UserDefaults`. A privacy manifest is included. Whether your app needs to ask before attributing installs is for you to decide under your own App Store listing and the laws you work under; `Blitz.setEnabled(false)` is there for when the answer is no.

## Licence

MIT.
