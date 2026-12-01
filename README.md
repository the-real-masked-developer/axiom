# AXIOM

Native Apple-platform assistant for authorized educational correction sessions.

## Status — development preview
The repository contains Swift data and persistence modules, native AVFoundation capture, local Vision OCR/Photos processing, paired-watch synchronization and initial SwiftUI iOS/iPadOS and watchOS application targets. Initial native application bundle preflight succeeded for iOS and watchOS. This is not a signed release. Local OCR question candidates are displayed as pending, not actual corrections. Live AI is disabled; the universal AI engine (Gemini and OpenAI request codecs, offline replay, budget protection) has passed 25 offline server tests. Latest multipage native CI was cancelled; no current signed build is available.

## Goals
- Accurate transcription and evidence-informed corrections for printed or projected questions.
- Native iOS/iPadOS and watchOS clients.
- Correctness before latency; clear uncertainty and human review.
- No personal paid Apple Developer membership, subject to physical-device installation feasibility.
- Development from Windows with standard macOS GitHub-hosted CI; no live API costs during local testing.

## Build
On a compatible Mac, use Xcode 26.6 and XcodeGen 2.49.0 to generate AXIOM.xcodeproj from project.yml. The separate AXIOM and AXIOMWatch schemes build the native applications; the CI intentionally builds unsigned bundles. Do not treat them as installable on physical hardware. See docs/NATIVE_APPS.md and docs/DISTRIBUTION.md.

No actual exam material, private courses, credentials or user information belongs in this public repository. Use only in authorized teaching and correction sessions.

See AGENTS.md, docs/STATE.md and the approved v0.6 prototype in docs/design/approved/AXIOM_design_v06.html.

## Source previews
See [CHANGELOG.md](CHANGELOG.md) and [docs/RELEASES.md](docs/RELEASES.md). Source-only pre-releases are not installable Apple binaries.
