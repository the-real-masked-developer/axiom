# State — 2026-12-01
Initial public repository, main; initial README commit d328b102ea052f2829decc06e6799d5f9c188b46. Owner has Windows, no Mac. Standard hosted macOS CI is the proposed build path.
No native production app, live API, signing or device installation verified. UI prototypes v0.1–v0.4 presented in workspace; approval not established. Do not implement UI yet. Keep only fictional data in public repo. Next: verify SDK availability via CI; validate a minimal signing/install path for iOS AND watchOS; confirm prototype; implement and test in stages.
See REQUIREMENTS.md, ARCHITECTURE.md, DECISIONS.md, TESTING.md. No API costs authorized.

## CI checkpoint
Governance and requirements commit db6dbf96655dcf157842862130fdd3dbf72daa55; SDK preflight workflow commit 96cd178dfb23395738d191342ab9e7982399e14f. Workflow uses standard macos-26 runner, explicitly selects Xcode 26.6, compiles unsigned iOS/watchOS object probes; no secrets, external API or app signing. GitHub Actions run list returned zero at inspection; execution not yet confirmed. Can be launched manually via Actions > Apple SDK preflight. Physical-device installation remains unverified. Project-specific AGENTS.md is a concise adaptation; original universal protocol remains in workspace.
