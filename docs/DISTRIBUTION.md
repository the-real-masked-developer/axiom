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
