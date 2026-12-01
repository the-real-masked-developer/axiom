# Distribution feasibility — 2026-12-01
Verified: GitHub Actions run 46607226311 compiled unsigned iOS and watchOS objects with Xcode 26.6 (17F113), Swift 6.3.3, SDKs iOS/watchOS 26.5. Deployment probes target 26.0. This does not produce installable apps.
- iPhone/iPad: free Personal Team provisioning is temporary (7 days). Windows-side signing tools are candidates; test an actual app, refresh, and storage persistence.
- Watch: requires a signed watchOS bundle and a provisioning profile for the watch. SideStore documentation does not establish support. Do not promise this path, use unsupported signing bypasses, or expose Apple credentials. No local Mac available.
- Preferred official alternative: university Developer Program membership, potentially fee-waived if eligible, then authorized TestFlight distribution on iPhone/iPad/watch. Institution must agree and obtain approval; no assumption of eligibility or credentials.
- No paid service or personal subscription authorized. No signed release or device installation verified.
Acceptance: launch native apps on physical devices, verify renewal and WatchConnectivity. Keep unsigned builds distinctly labeled.
Sources checked 2026-12-01:
https://developer.apple.com/help/account/basics/about-your-developer-account/
https://help.apple.com/xcode/mac/current/en.lproj/dev5a825a1ca.html
https://developer.apple.com/help/account/membership/fee-waivers/
https://testflight.apple.com/
https://docs.sidestore.io/docs/faq

## User choice and experimental IPA
Prefer iPhone signing via SideStore and Apple Watch native installation if supported. User approved combined unsigned IPA. XcodeGen issue #1613 reports Xcode 26 rejects legacy Watch/ placement for single-target Watch app and expects PlugIns/; use candidate PlugIns/ layout and verify physically, not a certified distribution format. WatchBridge v0.1.8 explicitly expects Watch/*.app and is not yet security-audited or compatible with our candidate. No automatic third-party fallback. Separate signed profiles and matching companion identifiers required. Sources: https://github.com/yonaskolb/XcodeGen/issues/1613 ; https://github.com/AdminZachary/WatchBridge/releases/tag/v0.1.8 ; https://developer.apple.com/documentation/watchos-apps/setting-up-a-watchos-project .

## iloader experimental candidate
Review documented in WATCH_LAYOUT_DIAGNOSTIC.md. The pinned source explicitly detects Watch/ and supports Watchos profile acquisition. Original PlugIns/ layout is retained; separate diagnostic variant tests legacy Watch/ without code changes. Issue #54's custom CLI is not equivalent to published GUI; login and device compatibility unverified, automatic renewal only phone-only. No recommendation to revoke existing certificates. Security review required before credentials.

## Windows signer review (2026-12-01)
WatchBridge v0.1.8 candidate: https://github.com/AdminZachary/WatchBridge/releases/tag/v0.1.8 . Source main observed e6663aeddb1ae9c5f4c2c67ce43f9a4cc9e2ed2b; not proof this exact commit produced the binary. README supports mode preparation, Watch/*.app, one paired watch, USB initial setup. Source remote_v3/mod.rs fetches client_info from selected anisette service; default https://ani.jkcoxson.com. util/keyring_storage.rs uses OS keyring APIs. This is a targeted review, not complete credential/network/dependency or binary audit. Unsigned Windows executable; dependency license unresolved per docs/LICENSE_REVIEW.md. docs/automatic-renewal.md explicitly excludes automatic Watch renewal; do not promise it. Archive release SHA256 4ec89c48ce1a62ff5d73abe5b890648be4083053adf099b25bd8b5583c48c3ab checks download integrity, not trustworthiness. Prefer manual test with separate developer test account only if user accepts tool risk; never revoke SideStore certificate automatically. Stop on revocation prompt. Official Apple Personal Team profiles expire after 7 days: https://developer.apple.com/help/account/basics/about-your-developer-account/ . No physical verification.
