# Verification

Environment: Apple Silicon, macOS 27, Xcode 27.0, Swift 6.4. Deployment target macOS 26.0.

- The existing app was launched before AI integration and its native windows/real cached mail were inspected.
- The native Liquid Glass reading actions and circular sender avatars were built with xcodebuild and visually inspected in the running app.
- Foundation Models core and native feature UI compiled with Swift 6 strict concurrency.
- The actual local Apple Intelligence model was available and generated a synthetic email summary successfully.
- Release xcodebuild completed successfully and produced the ARM64 ad-hoc signed `dist/Mail.app`, without a development team.
- All 54 tests in 13 suites passed, with the earlier optional run also verifying actual local Foundation Models summaries, guided generation, grounded read-only tool calls and streaming. Signature tests cover backward-compatible decoding, database persistence including image data, and unsafe-link rejection.
- The updated app was launched and the neutral main window and Settings/signature templates were visually checked. No live SMTP messages were sent during these checks.
- Arbitrary real-world signature images, recipient mail-client rendering and every supported email provider remain unverified; the existing local transport fixtures verify actual protocol exchanges.

Tests use temporary databases and synthetic messages. No real email is sent during verification. Optional model tests use only synthetic data. Live OAuth registrations, all provider policies, unavailable-device UI on a second physical Mac, older Xcode/macOS installations, large-scale Instruments profiling, S/MIME/BIMI verification, sandbox distribution, schedules, nested folder hierarchy and launch-at-login have not been verified or implemented as described in README.

- Persistent sender-domain image rules were tested for restart serialization, revocation, subdomain coverage, lookalike exclusion, public suffixes and private hosting-tenant separation. No rule for a real sender was activated during verification.

- Final running UI was visually inspected with one sidebar toggle, the neutral assistant inspector, selected-email context and actual generated three-style reply previews. Copy/insert/regenerate actions were visible. The user activated the local reply generation during this inspection; no reply was sent by the agent.

- Search highlighting tests cover operator filtering, Unicode/case matching, overlapping ranges, HTML attribute/raw-text preservation, entity integrity and injection-like queries.

- Search highlights were visually confirmed in real cached result rows, message headers and HTML mail; the dark draft list was inspected without changing drafts. SMTP regression tests passed all four local TLS cases. Composer failures now target the owning composer, and sync requests received during an active sync schedule another pass. This does not establish delivery of the user’s reported message to its recipient.

- Real TLS IMAP tests now verify APPEND, exact Message-ID confirmation, deduplication and fetched Sent headers. Missing accepted receipts recover an IMAP copy without SMTP resubmission. Confirmed copies are recorded separately, so a later deliberate Sent deletion does not recreate them.

- In the running app, the previously missing accepted receipt was recovered into the configured real IMAP Sent folder and matched by Message-ID in the local cache. Only the Sent copy was written; no SMTP message was sent by the agent. The user’s subsequent sent messages appeared in the Sent list. The updated quick-actions sheet was visually inspected, and the single custom sidebar toggle was tested.
