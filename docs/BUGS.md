# Bugs and verification
- BUG-001 (2026-12-01): CI 46615057124 failed compiling Swift Testing macro assertions calling mutating members. Fix fe08b8728e6d948061dd62c3335e68e50c0bed87 evaluates mutable operations before asserting returned results; no expected outcome removed. Verified by successful later runs 46615879671 and 46616088386, including iOS/watchOS cross-compilation.
- RISK-001: upstream XcodeGen issue #1613 remains open for single-target watch application embedding on Xcode 26. Native build preflight currently uses separate app targets, without claiming paired installation or signed packaging. Validate actual packaging rather than apply an unverified global project-file rewrite.
- RISK-002: experimental quality thresholds and exact OCR scene hashes can cause false negatives and duplicate captures. Hardware benchmark/calibration pending.
- RISK-003: Photos and local journal cannot commit together. Interrupted saves require explicit review before retry; originals retained. Recovery of a save without journal confirmation is not proof of failure.

- CI-002: parser workflow 46622697648 reported failure, only job cancelled, no step results; cause not established, do not classify as a code assertion failure. Replacement CI requested by ordered-document change.

- BUG-002 (2026-12-01, reported, diagnosis pending): alpha.2 install reports `a provisioning profile for the app could not be found`. Native and packaging CI green. Need installer name, error domain/code and failing stage/bundle path; no assumption that phone or watch is the failing component. Investigate separate device-specific profiles and companion-ID rewrite. See STATE.md.

BUG-002 follow-up: SideStore installation stage confirmed; exact failing bundle and code still unknown. Diagnostic iPhone-only IPA derived from original release without recompiling or changing phone identifier/build. If it succeeds, isolate companion integration/provisioning; if it fails, investigate host signature/SideStore account. Not a fix or replacement for Watch delivery.

- BUG-003: phone diagnostic CI 46642432457 failed due to mutable ZipInfo passed to writestr, corrupting the source reader metadata in memory, not the source IPA on disk. Fixed by shallow-copying entry metadata before output, keeping exact payload validation; re-run pending.

BUG-002: additional signer compatibility hypothesis grounded in iloader bundle.rs at 2d13485: Watch apps detected under Watch/; alpha.2 embeds under PlugIns/. Separate legacy-layout diagnostic prepared, no claim of fix. Phone-only release available; user test result still unknown.

- BUG-004 (2026-12-04): user reports camera capture upside down by default; exact preview vs saved-photo symptom and device orientation not yet isolated. Code inspection found fixed UI-orientation angle mapping for preview separate from the existing capture rotation coordinator; OCR had no explicit EXIF orientation. Candidate technical repair uses device-aware preview coordinator with KVO updates, and explicit EXIF orientation for still OCR; preserves original bytes and capture rotation. No physical reproduction or confirmation yet. Verify portrait, both landscapes, launch/reopen, Photos, OCR, and zoom switches on supported iPhone/iPad. Apple reference: https://developer.apple.com/documentation/avfoundation/avcapturedevice/rotationcoordinator .
