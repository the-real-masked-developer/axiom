# AXIOM 0.1.0-alpha.2 — unsigned IPA experiment

This package is an actual unsigned iPhone/iPad + Watch device build, if the release workflow succeeds. It is not installable until appropriately signed and provisioned, and not a validated release for real use. Contains a single-target watchOS companion under PlugIns/ (Xcode 26 candidate). Installation and signing by SideStore and Apple's native Watch app have NOT been established. WatchBridge v0.1.8 documents a legacy Watch/ requirement, so compatibility with this layout is unverified. Do not duplicate the companion or change its platform to satisfy an installer. If signing fails, collect redacted diagnostics and investigate before trying alternate layouts.

Version 0.1.0, build 2. Requires iOS/iPadOS/watchOS 26.0 or later. No live AI or backend; corrections remain pending; educational authorized testing only. No signing secrets included. SHA256SUMS.txt checks archive integrity, not Apple signature authenticity.

Checks before publication: offline server and Swift tests; separate actual device app builds; plist, companion identifier, deployment target, build/version, Mach-O platform and architecture, archive layout and ZIP integrity. These checks do not prove physical launch or native installation. No App Store validation.
