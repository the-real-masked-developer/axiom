# Decisions
- CONFIRMED: public GitHub repository, no local Mac, avoid personal paid Apple membership; standard macOS CI is preferred.
- PROPOSED: monorepo shared Swift modules and backend, Xcode 26.6 on macos-26 (runner inventory checked 2026-12-01); verify actual SDKs in CI.
- PROPOSED: prototype v0.4, not explicitly approved; native UI implementation blocked until approval.
- PROPOSED: budget guard, live API disabled initially. Prepaid credits and provider budgets are not guaranteed instantaneous hard stops; internal atomic reservations and conservative maximum-cost estimates required. No funds purchased.
- OPEN: physical iPhone/iPad/watch installation without paid membership or local Mac; investigate institutional distribution, free signing, and actual watch support; no claim that SideStore supports watchOS.
Sources checked 2026-12-01: https://docs.github.com/en/actions/reference/runners/github-hosted-runners ; https://github.com/actions/runner-images/blob/main/images/macos/macos-26-arm64-Readme.md ; https://developer.apple.com/help/account/basics/about-your-developer-account/ .
