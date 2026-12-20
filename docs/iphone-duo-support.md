# iPhone Duo compatibility

Taurus uses UIKit and must adapt to the space its current scene and views actually receive. Do not branch on a guessed device model or fixed screen dimensions.

## Implemented in this pass

- The redesigned landscape lyrics window checks the active scene's horizontal size class before requesting a rotation.
- On a regular-width scene (including iPhone Duo's unfolded inner display), it keeps the current orientation and lays out against live view bounds and safe-area insets. The existing two-column lyrics stage can use the available width without forcing the inner display to rotate.
- On compact-width iPhone scenes, existing explicit landscape/portrait behavior remains unchanged.

## Siri and Shortcuts

The project already packages App Intents metadata for its host Spotify bundle. This pass adds two Taurus actions:

- **Reshuffle Queue** — re-requests Spotify context shuffle while leaving the current track alone.
- **Show Lyrics** — opens the current track's lyrics when lyrics are available.

Spotify's native Siri playback commands remain Spotify-owned. These App Shortcuts extend Taurus commands; they do not replace Spotify's own media intents.

## SDK and verification requirements

Apple recommends adaptive UIKit layouts driven by size classes, view/scene bounds, and safe areas, and testing both displays, folded poses, and Split View. Full edge-to-edge Duo optimization requires building with the iOS 27.1 SDK or later. The repository uses Theos' clang:latest SDK selector and an iOS 16 deployment target; the actual SDK is selected by the Codemagic/Xcode image.

This source change is not a claim of full-device certification. Verify on an iPhone Duo simulator/device with the current Xcode SDK, including outer display, unfolded inner display, rotated poses, partial fold, and Split View. Other screens still need a full pose-by-pose layout audit.
