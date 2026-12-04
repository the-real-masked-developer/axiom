# AXIOM — Repository governance
Adaptation of the owner's universal AGENTS.md v1.1; the full original remains authoritative in the project workspace.
- Read this file, docs/STATE.md, relevant requirements and decisions, and inspect the actual Git head before substantial work. Never assume unobserved state.
- Prioritize security, explicit requirements, approved behavior, correctness, quality, latency, resource efficiency, maintainability. No unrelated changes.
- Maintain requirements, decisions (proposed/confirmed/implemented/verified/rejected), checkpoints, bugs, tests and metrics in versioned docs; preserve superseded decisions and reasons.
- Check stable compatible toolchains and official sources before implementation; pin reproducible builds, use idiomatic formatted typed code and automated tests.
- Before any visible design or interaction change: research current UI/UX, audit relevant flows, present a high-fidelity interactive HTML prototype in ChatGPT, obtain explicit approval of that version, archive it, then implement faithfully. No production UI or assets before approval.
- Public repository: never commit private teaching materials, real captures, user data, credentials, signing files or API keys. Only fictional examples and authorized public sources. Authorized educational correction sessions only.
- Mock/replay AI by default; no paid API, paid infrastructure, or paid signing without explicit authorization. Live API must use a protected backend with budget reservations, bounded retries, and fail-closed controls.
- Document and test before delivery; distinguish build, signature, installation, testing and release. No fabricated results. No destructive Git operations. Use main as integration branch; avoid unreviewed consequential changes.
- Report actual commits, tests, limitations and unresolved blockers. No assumed background maintenance.
- Permanent AXIOM quality gates: responsiveness, answer reliability, intuitive UX, and Watch connectivity (REQ-016–019 in docs/REQUIREMENTS.md). Review their acceptance measurements for every relevant intervention; never trade correctness or readable capture for latency, and distinguish observed results from objectives.
