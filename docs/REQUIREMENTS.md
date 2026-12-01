# Confirmed product requirements
- REQ-001: capture printed/projected questions for authorized teaching and correction sessions.
- REQ-002: correctness before speed; mark ambiguity and incomplete questions, preserve original wording and numbering.
- REQ-003: native iOS/iPadOS and watchOS clients; clean legible corrections.
- REQ-004: no personal paid Apple Developer subscription; feasibility of installation remains to be verified.
- REQ-005: watch-only use via explicit input or authorized shared session; watch has no camera.
- REQ-006: automatic capture after focus, stability and image-quality checks; minimize local latency without lowering image quality.
- REQ-007: single page containing multiple questions, multipage, successive projected questions; progressive correction, no waiting for entire session.
- REQ-008: QCM single/multiple and open questions; complete original prompt, choices, answer, and developed explanation appropriate to instruction.
- REQ-009 (revised 2026-12-01): all corrections always available on associated iPhone/iPad and Watch after synchronization; no destination selector, no Watch toggle or manual transfer. Each device has an accessible complete correction list and independent selection/reading position. Respect OS reachability and notification restrictions; persist pending deliveries.
- REQ-010: save each intentional captured still to Photos in every mode regardless of AI/network outcome; if permission denied or save fails, report it and retain pending image privately when feasible. Never silently claim a save.
- REQ-011 (revised 2026-12-01): Gemini first for development testing, OpenAI after validation and explicit switch. Official APIs through a protected backend, no unexpected charges, mock/replay default, no key in apps or repo. No paid calls authorized.
- REQ-012: public monorepo, no local Mac, free standard GitHub-hosted macOS compilation.
- REQ-013: immediate access to camera from app launch after initial permissions; eliminate separate start-scanner step. Keep camera visibly active only during foreground authorized capture; pause control and avoid unintended captures. One-page mode stops after a successful page capture; multipage/projection continue until paused (proposed exact UI behavior).
- REQ-014: configurable remembered zoom presets based on actual camera hardware, direct switching in viewfinder; propose saved presets per mode and fallback when unavailable. No claim that every device supports all focal lengths.
Initial native apps and modules compile; capture, persistence, paired synchronization and reader are wired, but device behavior and installation are unverified. Local question segmentation and offline budget ledger are implemented; live AI, full multipage reconstruction, independent Watch and iPad sync remain outstanding. Use only synthetic or explicitly authorized data in development.

- REQ-015 (confirmed 2026-12-01): interchangeable provider/model engine, common correction contract; switch server-side without changing Apple clients, preserve cost and privacy controls. No automatic paid fallback.
