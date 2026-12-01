# Releases

## 0.1.0-alpha.1
Authorized source-only development preview, prepared from main at 2a85d6e70e61f0399bace81d5324f143880c5705. Version aligns with the native marketing version 0.1.0; alpha suffix distinguishes an incomplete, unsigned source release. Publishing workflow repeats all offline server tests before creating the pre-release for the exact workflow commit. No application binary or paid backend deployment. Latest native CI cancelled; no production readiness or installation claim. Actual publication must be confirmed from GitHub Releases. See CHANGELOG.md for included scope.

## Release policy
Use immutable versions and exact tested commits. Source previews may be published with explicitly documented native verification gaps, only when labelled non-installable. Stable application delivery requires current native CI, signed bundles, correct Watch embedding, physical launch, verified update/distribution path and actual functional acceptance. Live provider and paid operations require separate authorization.

## Publication verification
Published non-draft prerelease v0.1.0-alpha.1, tag e93f65394b503a9e180774455fbcc021c52f9aa1. Both jobs succeeded in https://github.com/the-real-masked-developer/axiom/actions/runs/46635473930 . Release: https://github.com/the-real-masked-developer/axiom/releases/tag/v0.1.0-alpha.1 . No binary assets. Native CI reruns requested; no installation claim.

## 0.1.0-alpha.2 (candidate)
Authorized unsigned combined IPA experiment, version 0.1.0 build 2. Separate native builds then structurally checked companion embedding under PlugIns/. CI requires both test suites, real device binaries, archive integrity and SHA256 before publishing a new immutable prerelease. No installation or signature claim, no live AI. Actual release pending verification. Source alpha.1 untouched.

Alpha.2 publication verified 2026-12-01: https://github.com/the-real-masked-developer/axiom/releases/tag/v0.1.0-alpha.2 contains unsigned IPA and SHA256SUMS.txt. Workflow 46641136524 and native preflight 46641136526 succeeded. Physical installation blocked by reported provisioning profile error (BUG-002). Not an install-validated release.

## Alpha.2 phone-only diagnostic (candidate)
Separate non-latest prerelease v0.1.0-alpha.2-phone-test, generated from verified alpha.2 unsigned archive by removing only companion. Original build unchanged, no Watch capability in diagnostic. Publication pending CI. See PHONE_DIAGNOSTIC.md.

Phone-only diagnostic publication verified: https://github.com/the-real-masked-developer/axiom/releases/tag/v0.1.0-alpha.2-phone-test .

Watch-layout diagnostic candidate: v0.1.0-alpha.2-watch-layout-test. Same unsigned payload bytes, relocated companion, no signed installation claim. Pending CI; see WATCH_LAYOUT_DIAGNOSTIC.md.

Watch-layout diagnostic publication verified: https://github.com/the-real-masked-developer/axiom/releases/tag/v0.1.0-alpha.2-watch-layout-test ; CI 46649403937 success, unsigned IPA 866543 bytes, digest bf16ededf6bd0538c7843612688ba553fbfbdfd31dad2f8c0b6756a084dff33b. No device/signature validation.
