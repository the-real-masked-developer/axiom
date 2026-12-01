# Decisions
- CONFIRMED: public GitHub repository, no local Mac, avoid personal paid Apple membership; standard macOS CI is preferred.
- PROPOSED: monorepo shared Swift modules and backend, Xcode 26.6 on macos-26 (runner inventory checked 2026-12-01); verify actual SDKs in CI.
- PROPOSED: prototype v0.4, not explicitly approved; native UI implementation blocked until approval.
- PROPOSED: budget guard, live API disabled initially. Prepaid credits and provider budgets are not guaranteed instantaneous hard stops; internal atomic reservations and conservative maximum-cost estimates required. No funds purchased.
- OPEN: physical iPhone/iPad/watch installation without paid membership or local Mac; investigate institutional distribution, free signing, and actual watch support; no claim that SideStore supports watchOS.
Sources checked 2026-12-01: https://docs.github.com/en/actions/reference/runners/github-hosted-runners ; https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md ; https://developer.apple.com/help/account/basics/about-your-developer-account/ .

- CONFIRMED (2026-12-01): use Gemini for development and migrate to OpenAI after validation. Supersedes OpenAI-first integration, not the zero-spend constraint. Candidate stable model gemini-3.8-flash (free tier listed by Google), subject to account availability and terms. Default runtime remains mock. No automatic fallback or billing activation.
- PROPOSED: Gemini Interactions API request codec, stateless, no tools. Only synthetic/authorized test data; verify free project status before live development and EEA paid-service requirement before distribution. Sources: https://aistudio.google.com/docs/models/gemini-3.8-flash ; https://aistudio.google.com/docs/pricing ; https://aistudio.google.com/docs/terms ; https://aistudio.google.com/docs/billing ; https://aistudio.google.com/docs/interactions-overview ; https://aistudio.google.com/docs/structured-output ; https://aistudio.google.com/docs/image-understanding .

- CONFIRMED: universal AI provider abstraction, Gemini first, OpenAI after validation; future providers via explicit adapters. IMPLEMENTED offline registry, two request codecs, canonical contract and replay; no live provider integration or UI change. See AI_ENGINE.md.

- CONFIRMED: prefer a combined IPA, SideStore and native Watch installation if supported; third-party Watch installer only after explicit evaluation. PROPOSED/IMPLEMENTED candidate alpha.2 unsigned PlugIns packaging with separate builds; structural validation does not establish signing/install compatibility. No changes to approved UI or paid services.
