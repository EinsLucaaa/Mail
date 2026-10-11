# Mail for iPhone and iPad

The existing project now contains a native `MailMobile` target. It shares the IMAP/SMTP transports, MIME handling, SQLite/GRDB repository, offline operation queue, OAuth token service and on-device AI with the Mac app. The mobile interface uses SwiftUI navigation and UIKit rich-text editing; there is no web application shell.

## Requirements

- iOS/iPadOS 26 or newer; Xcode 26 or newer on a Mac.
- This checkout was verified with Xcode 27. Older Xcode versions have not been independently verified.
- An Apple Account is needed to sign for physical devices. A paid Developer Program membership is unnecessary for personal development installs.
- Apple Intelligence features require a supported device, Apple Intelligence enabled and the system model available. Ordinary mail works without AI.

## Simulator

```sh
./scripts/build-ios.sh
xcrun simctl install booted dist/iOSSimulator/Mail.app
xcrun simctl launch booted dev.lucaaa.mail
```

Output: `dist/iOSSimulator/Mail.app`. Simulator builds are ad-hoc signed with simulator-only application/Keychain entitlements; no Apple account or certificate is needed. Do not disable simulator signing: credential storage requires an application identifier. Physical-device builds use Xcode provisioning instead. Run tests with:

```sh
./scripts/test-ios.sh <simulator-UUID>
```

No production sample emails or fake AI responses are included. Start by adding an account.

## Install on your own iPhone/iPad for free

1. Open `Mail.xcodeproj` in Xcode. Add your Apple Account under **Xcode → Settings → Accounts**.
2. Select the **MailMobile** target, **Signing & Capabilities**, automatic signing and your **Personal Team**. Choose a unique bundle identifier, such as `dev.lucaaa.mail`.
3. Connect and trust your iPhone or iPad. Enable Developer Mode if requested, select it as the run destination and run the **MailMobile** scheme.
4. Trust your development identity on the device if iOS requests it.

Free Personal Team provisioning expires after seven days; rebuild/reinstall through Xcode when it expires. An unsigned `.app` cannot be installed on a normal physical iOS device. TestFlight/App Store distribution is a separate paid-membership workflow.

Alternatively, after configuring Xcode signing:

```sh
APPLE_TEAM_ID=YOUR_PERSONAL_TEAM_ID IOS_DEVICE_ID=DEVICE_ID IOS_BUNDLE_ID=dev.lucaaa.mail ./scripts/build-ios.sh device
xcrun devicectl device install app --device DEVICE_ID dist/iOSDevice/Mail.app
```

Use the Team ID for your **Personal Team**, not a company or school team. `IOS_DEVICE_ID` selects the connected device and lets Xcode register it for development provisioning. The script explicitly uses an Apple Development signature for device builds.

`./scripts/build-ios.sh unsigned-device` only verifies a device-architecture build and produces `dist/iOSUnsigned/Mail.app`; this is not an installable bypass for signing.

## Gmail OAuth on iOS

See the [step-by-step Google setup](Google-iOS.md). The supplied public iOS client ID is already stored in `Mobile/GoogleOAuth.xcconfig`; default builds register its callback automatically.

Create a separate **iOS OAuth client** in Google Auth Platform. Its bundle ID must match the mobile build. Enable/configure consent-screen access and Gmail's `https://mail.google.com/` scope, plus the requested OpenID profile scopes. Add yourself as a test user when necessary. Do not use the Mac's Desktop OAuth client or put a client secret in the mobile app.

Build with the iOS client ID:

```sh
GOOGLE_IOS_CLIENT_ID='YOUR_ID.apps.googleusercontent.com' ./scripts/build-ios.sh
# Or, for your device:
APPLE_TEAM_ID=YOUR_TEAM_ID IOS_BUNDLE_ID=dev.lucaaa.mail \
GOOGLE_IOS_CLIENT_ID='YOUR_ID.apps.googleusercontent.com' ./scripts/build-ios.sh device
```

The script registers the reversed client ID URL scheme in `Info.plist`. In Xcode, set **GOOGLE_IOS_CLIENT_ID** and **GOOGLE_REVERSED_CLIENT_ID** in the MailMobile target's build settings. For `123-abc.apps.googleusercontent.com`, the reversed scheme is `com.googleusercontent.apps.123-abc`. Mail uses its `:/oauthredirect` callback, PKCE and a system authentication session. Changing only the in-app client ID cannot register a new URL scheme: rebuild first. The app refuses sign-in when the configured callback scheme is absent.

Microsoft requires its own native/public client configuration with `mailclient-ios://oauth` registered and the appropriate IMAP/SMTP delegated permissions. Provider policy and restricted-scope verification still apply. OAuth end-to-end against a user-created registration has not been verified in simulator tests.

## Available mobile features

- iPhone stacked navigation and iPad three-column navigation; global cached search, highlights, date groups and paging.
- Real IMAP/SMTP, account setup/editing, Keychain secrets, cached bodies, queued offline read/star/move/delete operations, Sent-copy retry and delivery-uncertainty handling.
- Native rich-text composer, CC/BCC/Reply-To, attachments, Contacts suggestions, editable profile signatures, autosaved local drafts and Undo Send.
- HTML rendering with JavaScript disabled, external resources blocked by default, domain image trust, optional light message rendering, Quick Look attachments and sender/account artwork.
- Real Foundation Models summaries, suggested replies, writing previews, structured analysis, lazy classification, natural-language search and a streaming read-only assistant. Generated replies require review and explicit sending.
- Settings for accounts, composing, appearance, privacy, notifications, AI and OAuth.

## Boundaries and verification

The device has its own local database and Keychain. Mac accounts, tokens, drafts and caches are not automatically transferred. Configure each device independently; IMAP synchronizes server mail.

Sync and IDLE run while Mail is active and pause in the background. There is no push relay/backend or guarantee of new-mail notifications while the app is suspended. Undo Send is an in-process delay; background suspension is not a guaranteed scheduled send. Drafts remain cached for review/retry. Scheduled sending, server-synced drafts and a default-mail-provider entitlement are not implemented.

BIMI artwork is fetched and safely rendered, but a published image is not proof of sender identity. VMC/CMC certificate-chain, trademark and DMARC validation are not implemented; no verified-sender badge is claimed.

Automated mobile tests exercise attributed-text export, inline attachment generation, selected-text replacement, real Keychain write/read/update/delete, protection of accepted drafts, and real SQLite offline caching/search/queued operations. Mac core tests cover protocol handling and the shared services. Simulator launch is a smoke test, not verification of a physical-device account, provider OAuth consent or actual Apple Intelligence inference. Real-device signing and installation require your Personal Team and device and cannot be confirmed by an unsigned build.

Official references: [Apple membership comparison](https://developer.apple.com/support/compare-memberships/), [Google native-app OAuth](https://developers.google.com/identity/protocols/oauth2/native-app), [Apple background strategies](https://developer.apple.com/documentation/backgroundtasks/choosing-background-strategies-for-your-app).

### Verification for this port

Verified with Xcode 27 on 11 October 2026: iPhone 17 Pro and iPad Pro 11-inch simulator launch (iOS/iPadOS 26.5), eight hosted iOS tests passing (including bundled Google callback and PKCE configuration), 66 shared core tests passing, macOS Release/ad-hoc build and ARM64 unsigned iOS device Release compilation. Simulator Keychain operations are covered by a real Security.framework test, not a mock credential store. Physical-device installation, live Gmail authorization and on-device model generation remain unverified.

## Movable iPad navigation

On iPad, the floating navigation dock starts at the bottom center. Drag its grip to the left or right edge to dock it vertically; drag back toward the center to restore the horizontal dock. Its position is saved across launches. Mailboxes, search, compose, assistant and settings remain directly accessible. The dock has one native Liquid Glass surface and plain buttons, with no layered button backgrounds. Long-press the dock for position choices; VoiceOver exposes equivalent position actions on the grip. The iPhone retains its native toolbar navigation.
