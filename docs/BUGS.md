# Bugs and verification
- BUG-001 (2026-12-01): CI 46615057124 failed compiling Swift Testing macro assertions calling mutating members. Fix fe08b8728e6d948061dd62c3335e68e50c0bed87 evaluates mutable operations before asserting returned results; no expected outcome removed. Verified by successful later runs 46615879671 and 46616088386, including iOS/watchOS cross-compilation.
- RISK-001: upstream XcodeGen issue #1613 remains open for single-target watch application embedding on Xcode 26. Native build preflight currently uses separate app targets, without claiming paired installation or signed packaging. Validate actual packaging rather than apply an unverified global project-file rewrite.
- RISK-002: experimental quality thresholds and exact OCR scene hashes can cause false negatives and duplicate captures. Hardware benchmark/calibration pending.
- RISK-003: Photos and local journal cannot commit together. Interrupted saves require explicit review before retry; originals retained. Recovery of a save without journal confirmation is not proof of failure.

- CI-002: parser workflow 46622697648 reported failure, only job cancelled, no step results; cause not established, do not classify as a code assertion failure. Replacement CI requested by ordered-document change.
