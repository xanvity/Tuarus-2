# Chroma vs Taurus 2 — first feature audit

**Audit date:** 2026-12-19  
**Taurus ref:** `main`  
**Reference:** `skopevoj/spoti.pw` public README and LICENSE  
**Method:** Taurus source-tree inspection and focused source reads. No Chroma implementation code was copied or ported.

## Scope and confidence

The public Chroma README describes the repository snapshot as Chroma 0.22.0 / 0.23.0 beta and says development from 0.50 onward is private. The public snapshot is PolyForm Strict 1.0.0; releases through v0.21.1 are GPL-3.0. This audit therefore compares Taurus with public feature descriptions only. It does not claim access to current/private Chroma behavior.

Status labels:
- **Present** — a Taurus implementation is visible in current `main` source.
- **Partial** — related functionality exists, but the public Chroma description promises a broader or different experience.
- **Gap / unverified** — no convincing implementation was found in the inspected Taurus tree; this is not proof that Spotify itself lacks the behavior.

## Feature comparison

| Public Chroma feature | Taurus 2 status | Taurus evidence and notes |
|---|---|---|
| Word-by-word lyrics | **Present** | `Redesigned/Lyrics/SGRKaraokeView.m` implements word-level highlighting, line timing, pronunciation and translation presentation. Shared karaoke timing is consumed by player and lock-screen code. |
| Line translations and pronunciation | **Present, with dependencies** | `Shared/LyricsTranslation/OnDeviceTranslation.swift` supports Apple's Translation framework and Apple Intelligence on supported OS/device configurations. `LyricsTranslation.m` also supports optional Gemini translation with a user-provided API key. Language packs and platform availability affect the on-device path. |
| Lyrics on the lock screen | **Present** | `Shared/LockScreenLyrics/LockScreenLyrics.x` publishes the currently sung lyric line; `Shared/AnimatedArtwork/AnimatedArtworkSettings.m` exposes lock-screen lyrics and style/order settings. Some moving-artwork behavior has OS constraints. |
| Animated covers in player | **Present** | `Redesigned/Player/PlayerMotion.x` manages video/animated artwork, fallback, playback state, dimming, blur, and transitions. `Shared/AnimatedArtwork/SGMotionFollower.m` and `MotionSources.m` resolve motion sources. |
| Animated covers on album pages | **Present** | `Redesigned/Album/AlbumSettings.m` exposes animated covers; the album motion implementation is part of the existing animated-artwork system. |
| Animated covers on playlist pages | **Present, opt-in setting defaults on** | `Redesigned/Playlist/PlaylistMotion.m` enables animated playlist cover behavior by default and describes using the playing track's Canvas or supported animated artwork in the playlist header. |
| Animated covers in Home, Search and every list | **Partial / not established** | Chroma's public README claims broader coverage. Taurus has a substantial motion system, but this audit did not establish equivalent animated artwork across Home, Search and all list cells. Do not extend animation to Home cards as part of this audit; that is a separate product decision. |
| Choose another edition's animated cover or custom picture/clip | **Partial** | Taurus has custom track artwork handling in `Redesigned/Kit/SGRBridges.x` and local cover support. The inspected evidence does not establish Chroma-equivalent per-surface selection of another edition's animated cover or a custom video clip. |
| Album/artist name logos and sliding CD | **Gap / unverified** | No matching Taurus feature implementation was found in the inspected source tree. |
| Player visualizer and tab-bar shader | **Player: present; tab bar: gap / unverified** | `Redesigned/Player/PlayerVisualiser.m` implements five audio-reactive player styles (Hills, Nebula, Bars, Halo, Orbit) using Taurus's own rendering pipeline. `PlayerSettings.m` exposes the style picker. The tab bar has no corresponding audio-reactive shader surface in the inspected implementation. |
| Music-style tab bar and mini player | **Present** | `Redesigned/Navbar/TabBar.x` implements a custom tab-bar presentation, tab glyph handling and minimized dock transition; `Redesigned/NowPlayingBar/` contains mini-player behavior and settings. |
| EQ and sound effects | **Present** | `Shared/AudioEffects/AudioEffectsPage.m` and the DSP engine expose 15-band EQ, graphic EQ, bass, compander, convolver, DDC, reverb, crossfeed, stereo widening, 8D and Taurus Spatial processing. |
| Headphone corrections and presets | **Present** | `Shared/AudioEffects/AutoEq.m` and `AudioEffectsPresetsPage.m` provide AutoEq headphone corrections, remembered output-specific selections and presets. |
| Independent left/right output balance | **Present (new)** | `AudioEffectsSettings.m` stores balance separately for each active output route using the output port UID; `SGDSPEngine.m` applies a block-smoothed left/right attenuation before the output limiter. |
| Speed, pitch and reverb | **Present** | Taurus has shared Speed/Pitch functionality and DSP reverb controls. Reverb is exposed through the Audio Effects page. |
| Redesigned podcasts, show/episode pages and episode player | **Gap / unverified** | No podcast-specific source directory or page implementation was found in the recursive Taurus source tree. Spotify's native podcast playback may still work; this finding is about the dedicated redesign feature. |
| Landscape player | **Present** | `Redesigned/Player/PlayerLandscape.x` implements landscape player presentation and lyrics integration. |
| Live Activity with controls, queue and timer | **Present** | `Shared/LiveActivity/LiveActivity.x`, `LiveActivityBridge.swift`, `LiveActivityShared.swift` and the widget extension implement Live Activity states and controls, queue and sleep-timer surfaces. |
| App icons, fonts, accent colour and true black | **Present / verify each path independently** | Icon assets exist under `icons/`; `Shared/Fonts/Fonts.x` applies app-wide font choices; redesigned accent handling is under `Redesigned/Kit/SGRAccent.*`; appearance settings include dark/AMOLED options. |
| Ten-language app localization | **Gap / unverified** | No app-wide localization catalogue or ten-language UI localization system was established in this source-tree pass. Lyrics translation is not the same as localizing Taurus's interface. |

## Highest-value independent Taurus opportunities

1. **Evaluate an optional tab-bar visualizer.** The player already has five audio-reactive styles. A tab-bar effect would be a separate, opt-in design decision and should not compromise icon legibility, Liquid Glass, battery life or scrolling.
2. **Verify output-specific balance.** The control is now implemented and persisted by output UID. Build and test route changes, mono playback, and transitions between left, center and right before calling it device-verified.
3. **Finish artwork choice and coverage deliberately.** Consider a native cover picker for supported alternate artwork and custom still images first. Custom video clips and list-wide motion require separate storage, lifecycle, bandwidth and battery decisions. Preserve the already-working Album/Playlist page video behavior; no Home-card animation is implied.
4. **Evaluate interface localization.** Inventory user-visible strings and define supported languages before introducing a localization layer. Do not confuse lyric translation with UI localization.
5. **Decide whether podcast pages are worth building.** This is a larger Spotify-runtime integration, not just a visual reskin; verify podcast model and player surfaces before planning implementation.
6. **Consider album presentation extras.** Album artist logos and a sliding CD are optional polish, lower priority than playback, audio correctness and core navigation.

## Build and verification notes

- This was a source audit, not a build or device test. No runtime behavior is newly certified by this document.
- The supplied build log reports `AudioEffectsSettings.m` calling `store()` before its declaration. The current `main` version fetched during this audit already contains `static NSUserDefaults *store(void);` near the top of that file. The log and current source therefore appear to represent different source snapshots; rebuild the exact current `main` commit before treating that diagnostic as still reproducible.
- The project documentation records Spotify runtime tree evidence for 9.1.90 in at least one redesigned Home hook. Chroma's public README says its public release was tested on Spotify 9.2.4. These are not interchangeable compatibility proofs. Revalidate Taurus's private Spotify selectors and view-tree assumptions against the actual Spotify build being targeted.

## License and implementation boundary

Chroma's current public source is PolyForm Strict 1.0.0. Do not copy, port, adapt, or vendor its source, shaders, artwork, assets or implementation structure into Taurus. Use its public feature descriptions and screenshots as product requirements, then design and implement independently against Taurus's own UIKit / Objective-C / Logos / Theos code and verified Spotify runtime behavior.
