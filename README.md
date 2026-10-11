# Mail

Native, local-first macOS, iOS and iPadOS mail client built with Swift 6, SwiftUI, AppKit, GRDB and Apple's Foundation Models. Three resizable columns, native windows and controls, system colors, light/dark appearance, a native Liquid Glass reading action bar, and an on-device assistant. Production views read real accounts and cached mail; synthetic data exists only in tests.

## Build and run

Requires Apple Silicon, macOS 26+ and Xcode 26+ with its command-line tools selected. This checkout was built and tested with Xcode 27 / Swift 6.4. Xcode 26 compatibility is intended through macOS 26 APIs but was not tested on a second Xcode installation.

```sh
cd Mail
./scripts/build.sh
open dist/Mail.app
```

The script runs `xcodebuild` in Release, disables development-team signing, creates `dist/Mail.app`, then applies an ad-hoc signature. No Apple Developer account, Apple ID, paid program, distribution certificate, App Store Connect, CloudKit or hosted backend is required to compile and launch. Set `ADHOC_SIGN=0` for unsigned output. First dependency resolution needs internet access; resolved Swift package versions are pinned.

Open `Mail.xcodeproj` to develop in Xcode. The checked-in project can be regenerated with `python3 scripts/generate-project.py`. AI needs the system's Apple Intelligence model to be available; the rest of Mail works without it. Model provisioning is managed by macOS, not this application.

## iPhone and iPad

The same Xcode project includes the native **MailMobile** scheme. Build the simulator app with `./scripts/build-ios.sh`; build a device-architecture check with `./scripts/build-ios.sh unsigned-device`. The mobile bundle ID is `dev.lucaaa.mail`; see [Google iOS OAuth setup](Docs/Google-iOS.md) and [iOS setup](Docs/iOS.md) for free Personal Team installation, seven-day signing limitations, mobile features and the separate Google iOS OAuth registration. The Mac build remains `./scripts/build.sh`.

## Connect email

Choose **Connect an account** or **Add Account**. Enter a display name, email address, username and password/app password, or configure OAuth. Presets cover Gmail, Outlook, iCloud, GMX, WEB.DE and IONOS. Google Workspace and Microsoft 365 use their corresponding provider settings; custom IMAP/SMTP servers can be entered manually. Server policy may require an app password or OAuth and may prohibit password login.

Use implicit TLS (typically IMAP 993 / SMTP 465) or STARTTLS (typically SMTP 587 / IMAP 143). Certificate and hostname verification are mandatory in production. Account verification connects to both servers; save without verification is available for offline configuration. Passwords, OAuth tokens and optional provider secrets are stored only in macOS Keychain.

Choose whether to save a Sent copy. Gmail's preset disables client-side Sent copies because Gmail normally saves submitted messages itself. Other providers can be configured according to their behavior. SMTP success means the server accepted DATA; it does not guarantee final recipient delivery. An interrupted DATA exchange is marked **delivery uncertain** and is never automatically retried.

### Optional OAuth setup

No provider client registrations or secrets are included. OAuth is not usable until an appropriate registration is configured in **Settings → Advanced**.

- **Google:** register a desktop/native OAuth client, enable Gmail access with `https://mail.google.com/`, configure the consent screen/test users and paste the client ID. Use a loopback redirect such as `http://127.0.0.1/`; Mail binds a one-shot BSD socket to IPv4 loopback on an ephemeral port, validates callback and state, and closes the listener after completion or timeout. The callback never listens on the LAN. Empty speculative browser connections have a two-second read deadline; unrelated requests and incorrect states are rejected without consuming the pending sign-in. Account setup shows separate browser, token exchange, IMAP and SMTP stages. Token requests have a 30-second timeout. If Google reports `invalid_request` mentioning `client_secret`, open **Google Auth Platform → Clients → your Desktop client**, copy its **Client Secret**, and paste it in **Mail → Settings → Advanced → Google OAuth → Google Client Secret**. Click **Save Google Client Secret** and confirm **Saved in Keychain**, then start a new sign-in. Mail also saves nonempty Google secret input when leaving Advanced settings. The secret must belong to the same Client ID. It is stored only in Keychain and used for both token exchange and refresh; never put it in the repository. Public distribution using restricted Gmail scopes may require Google's own verification.
- **Microsoft:** register a public/native Entra client, allow the appropriate personal/organizational accounts, configure `mailclient://oauth`, and grant delegated `https://outlook.office.com/IMAP.AccessAsUser.All`, `https://outlook.office.com/SMTP.Send`, `offline_access` and the requested identity scopes. Tenant policy and authenticated SMTP availability still apply. Enter the client ID and redirect URI in Advanced settings. No secret is bundled; an optional secret can be saved in Keychain if required by your registration.

Mail uses Authorization Code with PKCE (S256), random state, system authentication/browser presentation, validated redirect callbacks, token refresh and XOAUTH2. Microsoft uses `ASWebAuthenticationSession`; Google desktop loopback uses the system browser. These registrations are Google/Microsoft requirements, not an Apple Developer Program requirement. Live OAuth flows against user-created registrations have not been verified by the automated tests.

## Daily use and offline behavior

- Mailboxes are synchronized by account using UID/UIDVALIDITY. Headers are fetched in batches; flags and deletions are reconciled. Already cached bodies are not re-fetched. IMAP IDLE watches Inbox; periodic synchronization covers every folder.
- Read cached messages and search offline. Bodies are loaded lazily, with a limited recent-message prefetch; attachments are fetched on demand. A never-downloaded message or attachment needs its server connection.
- Read/unread, star, archive, delete and move operations update local state and enter a durable queue. Errors/conflicts remain visible in Advanced settings. UID validity changes block old operations rather than applying them to another message.
- Delete normally moves to Trash. Permanent deletion from Trash requires confirmation and UIDPLUS; broad EXPUNGE is not used. Safe move fallback requires UIDPLUS if MOVE is unavailable.
- Compose in independent native windows, with autosaved local drafts, rich text, lists, links, inline images, file attachments, signatures, spell checking and native undo. Accepted/uncertain sending states persist across relaunch. Undo Send delays require Mail to stay open; Mail prevents quitting during active/delayed sending. Scheduled sending is not implemented.
- Sent-copy uploads have a separate durable queue. Copies use a stable Message-ID and check for an existing copy before APPEND. APPEND failures require review/retry and never trigger SMTP re-sending.
- Attachment previews use Quick Look; filenames are reduced to safe basenames and exported temporary files receive quarantine metadata.

Search supports `from:`, `to:`, `subject:`, `after:`, `before:`, `has:attachment`, `has:pdf`, `is:unread`, `is:starred`, `is:needsreply`, `account:` and quoted terms. Search is local FTS5, across connected accounts, with pagination and debouncing. `before:` is exclusive. PDF searches need downloaded attachment metadata. Reply-needed searches cover previously analyzed messages only.

## Apple Intelligence

Use **Email AI** in the message toolbar to summarize, suggest a reply or analyze a message. **AI Assistant** opens a native inspector; its menu command uses ⌥⌘I. It can answer about the selected email or search/read cached mail through controlled tools.

- **Summaries:** original language by default, concise facts and stated deadlines; optional entire-conversation summaries. Large summaries use sequential chunks and reduction, with explicit context-limit errors if reduction cannot fit. Basic signatures and quoted reply lines are excluded.
- **Reply suggestions:** short, friendly and professional. Preview, copy, regenerate or insert into a separate reply composer. Mail never sends generated text automatically.
- **Writing tools:** improve writing, fix grammar, adjust tone/length, simplify, translate, or generate a subject. Accessible through the composer's native toolbar menu and NSTextView context menu. A selection limits the operation; otherwise the draft body is used. A preview supports Replace, Insert, Copy and Cancel. Replacing preserves the selection's initial style and native undo; mixed styles inside rewritten text may change. Draft changes invalidate an open replacement preview.
- **Analysis:** guided structured importance, reply requirement, category, evidence-backed tasks/deadlines, questions and next steps. Generated values are validated; tasks with invented evidence/deadlines are discarded. Results remain separate from original message data.
- **Classification:** optional and metadata-only, lazily triggered for viewed messages. Seven categories; no mailbox-wide startup scan, moves or deletion.
- **Natural-language search:** the inspector's Search action produces a guided `SearchIntent`, validates values/dates, and uses existing repository queries. The model never generates or executes SQL.
- **Read-only tools:** bounded `SearchEmails`, cached-body `ReadEmail` and `ListMailboxes`. Account boundaries and exact identifiers are checked; output excludes credentials and unnecessary server details. Search returns up to eight results; long read-tool output explicitly indicates truncation.
- **Assistant:** retains a bounded in-memory multi-turn session for the current selection/account scope. Streaming UI updates are throttled, cancellable and on the main actor. New selections/account scopes start a new conversation. Context-limit errors ask for a new conversation or shorter selection. No conversations are saved to disk.
- **Caching/concurrency:** message identifiers, content hashes and schema versions key SQLite AI results. Header/body changes invalidate results; an atomic source-hash check rejects results that became stale during generation. All application AI operations share a single inference gate. Independent tasks get independent model sessions.

**Settings → AI** controls AI features, summaries, lazy classification, action-item extraction, reply style and output language, and clears AI cache/conversations. The actual framework availability distinguishes unsupported devices, disabled Apple Intelligence, and an unready system model. There is no fake activation/download button. Availability can change at runtime and is checked before inference.

AI runs only through `SystemLanguageModel.default`, `LanguageModelSession`, `@Generable`, `@Guide` and `Tool`. No OpenAI/Anthropic API, API keys, custom LLM runtime, external AI dependency or mandatory backend. Received mail/tool results are treated as untrusted data in model instructions. Tools cannot send/delete/archive/move mail, execute code, access arbitrary files or change accounts. Generated results may still be incorrect: users must review facts, deadlines and commitments.

## Privacy and appearance

Passwords/tokens stay in Keychain. Mail and AI cache live in `~/Library/Application Support/Mail/Mail.sqlite`. No analytics or telemetry is added. Private prompts and email bodies are not logged by the AI subsystem. Assistant conversation history is memory-only.

Email HTML uses a nonpersistent WKWebView with JavaScript disabled, restrictive CSP, navigation handling and resource blocking. External images are blocked by default and can be loaded manually; frames, forms, scripts, remote fonts/stylesheets stay blocked. Plain text uses native selectable text. The original sender's HTML appearance remains its own design.

Sender photos use already-authorized macOS Contacts images without requesting permission when reading. **Privacy → Load Sender Domain Icons** optionally fetches `favicon.ico` over HTTPS from the email domain, then its registrable base domain determined by a bundled Public Suffix List. Requests use an ephemeral session without cookies, forbid redirects, reject private/local addresses during DNS preflight, limit bytes/time/concurrency and cache small decoded images only in memory. Remote icons default off because the contacted domains learn the reader's IP address. Logos are decorative and prove no identity. S/MIME signing-chain verification, BIMI/VMC verification and verified-sender checkmarks are **not implemented**; Mail deliberately shows no misleading verification badge. Mailserver TLS certificates authenticate server connections, not email authors.

Uses system fonts/colors/SF Symbols and native macOS 26 glass APIs. Reduced transparency/motion and VoiceOver remain system-controlled. English and German localization are provided; less common dynamic error/provider text can appear in English. Folder expansion is per account with server folder labels; a nested folder tree is not yet implemented. Launch-at-login integration and scheduled send are not implemented.

The local build uses hardened runtime and ad-hoc signing. App Sandbox is currently disabled because the OAuth loopback flow and locally compiled development workflow have not been sandbox-qualified. Required network/Contacts/user-selected-file entitlements are provided for evaluation; no Apple-only distribution capabilities are added.

## Tests and verification

```sh
swift test --scratch-path .build/out
# Optional actual on-device tests; skipped unless the system model is available:
MAIL_TEST_ON_DEVICE_AI=1 swift test --scratch-path .build/out
```

Ordinary AI tests inject a test-only provider and do not need Apple Intelligence. Coverage includes availability mapping, structured validation, evidence filtering, search intent conversion, classification mapping, cache invalidation/stale-write rejection, account permission boundaries, tool argument limits, inference concurrency/cancellation and sanitized failures. Optional tests exercise real local summaries, guided analysis/replies/search/writing and streaming with grounded mailbox tool calls against synthetic cached mail.

Mail tests cover MIME Unicode/attachments/BCC, account configuration, PKCE, database FTS/pagination, queue conflicts, incremental sync, Sent receipts, offline delete and cache clearing. Real TLS IMAP/SMTP integration tests launch a loopback Python fixture: LIST, UID fetch/flags/body/attachment/move, STARTTLS, SMTP acceptance/rejection/ambiguous delivery, and production rejection of an untrusted certificate. Self-signed verification bypass exists only in internal test fixtures; production transports always verify certificates. Tests never access live account credentials or the user's database.

See [verification notes](Docs/Verification.md) for the actual latest results and limits. A successful local fixture exchange does not establish compatibility with every provider/server or replace live OAuth testing.

## Code layout and dependencies

`App` owns shared state and scenes. `Features` contains native UI/composer/settings/AI views. `Core` contains models, GRDB repositories, validated search and security. `Mail` contains IMAP/SMTP/MIME/provider/sync code. `AI` contains the provider/service, guided models and read-only tools. `Integrations` contains Contacts, notifications, attachment handling and sender images. Network/database operations stay outside views; actors protect services and repositories.

Dependency evaluation: **SwiftMail 1.12.0** supplies maintained SwiftNIO-based async IMAP/SMTP, STARTTLS, MIME parsing/encoding, XOAUTH2, IDLE and safe UID operations compatible with Swift 6. Transport behavior is verified with real fixture exchanges rather than mocked production responses. **GRDB 7.11.1** provides async DatabasePool, migrations and SQLite FTS5. Their resolved transitive versions are checked in. **Public Suffix List** is an offline data snapshot from https://publicsuffix.org/list/ under MPL-2.0; its license/version/source are retained in the data file. Foundation Models is an Apple system framework, not an external AI dependency.

### Neutral appearance and signature templates

All app windows use a shared neutral background and grayscale control accents, including the native toolbar, composer, Settings and account setup. Light mode remains supported. The macOS screen-sharing indicator is managed by the operating system.

Settings → Signatures includes editable Compact and Professional templates per account: name, job title, company, phone, email, website, LinkedIn, address, closing and an optional local image. Initial templates use the account’s existing name/address. Existing signatures remain intact; deleting templates does not recreate them. Choose “Use by Default” to change the automatic signature. Rich templates are inserted into the existing editor, saved with drafts, and sent as HTML/plain-text MIME alternatives. Images are resized locally and embedded as CID attachments; no image host is used. A custom plain-text mode remains available.

Interactive buttons, mailbox filters, reading actions and the AI result panel use native `glassEffect` with system-managed accessibility fallbacks. Their underlying window/editor surfaces remain neutral and opaque.

### Persistent image permissions

In the message header, “Image Privacy” offers “Load Images for This Message” and “Always Load Images from [domain]”. Domain rules use the sender’s registrable domain and include its subdomains; the Public Suffix List keeps unrelated domains and private hosting tenants separate. Manage/revoke rules in Settings → Privacy → Trusted Image Domains. This is a sender-address convenience rule, not cryptographic authentication. Allowed HTTPS images can reveal the reader’s IP address/open event to the image host. JavaScript, external styles, frames and other remote resources remain blocked.

The assistant inspector includes a selected-email reply action with Short/Friendly/Professional previews, regeneration, copying and explicit insertion into a separate reply composer. Generated text and the existing rich signature are assembled before the initial draft save, preserving embedded signature images. Sending remains a separate user action.

Action buttons use one persistent native Liquid Glass surface. The additional shared toolbar backgrounds are disabled through macOS 26’s public toolbar API to avoid overlapping glass layers. Draft rows share the neutral message-list appearance.

Search matches are highlighted in sender names, subjects, previews and the opened message. HTML highlighting modifies visible text only; attributes, scripts, styles and entities remain intact and JavaScript stays disabled. Matches spanning HTML tags or encoded entities are not highlighted.

The Sent-copy queue verifies the exact Message-ID after IMAP APPEND. Accepted receipts missing a confirmed copy are recovered through IMAP without resending over SMTP; verified copies have a durable completion marker. Sending failures are shown in the owning composer. Quick actions use the shared neutral appearance, native icons, a single glass search field and arrow/Return keyboard navigation.


### Sender logos, account photos and reading appearance

Sender domain icons now try `default._bimi` TXT records using the macOS DNS service. Mail first extracts the embedded SVG from a published PEM mark certificate (including bounded GZIP decoding), then tries the published SVG logo, then the exact/base-domain favicon. SVG external resources, scripts and entities are rejected. Contact photos take precedence. This is published branding only: full VMC/CMC trust-chain, certificate-transparency and per-message DMARC validation are not implemented, so Mail does not display a verified-sender checkmark. Domain icons can be disabled in Privacy settings.

Google OAuth requests `openid`, `email`, and `profile` alongside Gmail access. Account photos come from Google's UserInfo endpoint and are shown only when the verified profile email matches the configured account. Existing Google accounts must sign in again to grant these scopes. Microsoft/other provider account-photo endpoints are not integrated; authorized local Contacts images and initials remain available.

The sun action in the message header switches that message's reading surface to light appearance without changing the rest of Mail. HTML retains sender-authored brand colors; JavaScript and remote-resource protections remain active. The message-list footer keeps a fixed height, delays short database-loading indicators, and exposes synchronization errors through a details popover.

Optional live logo verification (public PayPal DNS/certificate, no credentials):

```sh
MAIL_BIMI_INTEGRATION=1 swift test --scratch-path .build/out --filter publicBIMICertificateLoadsThroughNativeDNSAndSVGDecoder
```

The shared layered Icon Composer source and native appearance choices are documented in [Design](Docs/Design.md).
