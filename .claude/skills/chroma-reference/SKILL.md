---
name: chroma-reference
description: Use when researching Chroma (skopevoj/spoti.pw) as a public reference for Taurus 2 feature discovery, visual behavior, release history, and compatibility analysis. Enforces the repository's license boundaries and prevents copying its implementation.
---

# Chroma reference workflow

## Canonical project

- Repository: https://github.com/skopevoj/spoti.pw
- Default branch: `main`
- Public repository source describes itself as Chroma 0.22.0 and the 0.23.0 beta.
- The README says development since 0.50 happens in a private repository. Do not assume this public snapshot represents current Chroma.
- Start with the README, releases, public documentation, screenshots, and changelog. Fetch source files only when the task genuinely requires source-level research.

## License boundary — mandatory

The repository's current public snapshot is under PolyForm Strict License 1.0.0. The README states that it may be read and used personally, but not changed, reused in other projects, or redistributed. Releases through v0.21.1 were GPL-3.0; later public source is not.

Therefore:

- Never copy, paste, port, translate, adapt, or generate derivative code from Chroma's PolyForm-licensed source into Taurus.
- Never vendor Chroma files, assets, headers, shaders, artwork, or implementation snippets into Taurus.
- Do not treat a public GitHub URL as permission to reuse its code.
- For Taurus implementation work, derive requirements from public feature descriptions, screenshots, observed behavior, Apple's public APIs/HIG, Spotify's documented or independently verified runtime behavior, and Taurus's own architecture.
- Keep notes at the level of feature behavior, user experience, compatibility questions, and independently developed design requirements. Avoid retaining source-code excerpts.
- If a request would require reusing restricted source, stop and explain the boundary. Prefer an independent implementation or ask the user for a separately licensed reference.

## Research procedure

1. Inspect Taurus first. Read root `AGENTS.md`, then the relevant Taurus files, existing skill notes, settings keys, hooks, tests, and build configuration.
2. Inspect Chroma's public README and release notes for the feature's intended user-facing behavior.
3. Use screenshots and documentation to understand layout and interaction. Do not infer undocumented internals from screenshots.
4. If source inspection is needed for personal study, keep it separate from Taurus implementation. Do not transfer source expression, structure, algorithms, or assets into Taurus.
5. Write a feature comparison with three columns: Chroma's publicly documented behavior, Taurus's current behavior (verified in Taurus source), and an independent Taurus implementation proposal.
6. Implement only against Taurus's own UIKit / Objective-C / Logos architecture and verified Spotify runtime APIs. Preserve existing behavior and mode gates.
7. Verify changes with focused checks and a build where available. Report what was actually verified; never imply Chroma's private/current code was inspected.

## Useful public feature areas

The public README describes word-by-word lyrics and translations, lock-screen lyrics, animated covers, custom cover selection, shaders, a Music-style tab bar and mini player, EQ and headphone corrections, speed/pitch/reverb, podcasts, landscape player, Live Activity, icons, fonts, accent color, true black, and localization. Treat this as a description of the 0.22/0.23 public snapshot, not a guarantee of current features.

## Taurus-specific safeguards

- Taurus remains its own project; do not rename it or change its version as part of reference research.
- Preserve Taurus's two UI modes and their gates. Do not leak Apple Music appearance changes into classic Spotify mode.
- Preserve the existing animated album and playlist page video system. Do not add motion to Home cards unless explicitly requested.
- Prefer UIKit, Core Animation, AVFoundation/Core Audio, Objective-C/Logos, Theos, and existing Taurus utilities. Do not replace architecture merely to resemble Chroma.
- Follow Taurus's root `AGENTS.md` and `spotipw-code-notes` before editing.
- Commit only actual Taurus changes, with a concise message naming the affected file(s). Never commit Chroma source or assets.
