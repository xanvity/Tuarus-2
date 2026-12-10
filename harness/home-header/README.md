# Home header harness

Exercises the real `HomeHeader.x` hooks against a controller arrangement that reflects the documented Spotify Home ownership split:

- `FunkisViewController` owns the Home header.
- `EvoLoadableResourceViewController` is a child controller and owns the page's `TouchCancellingCollectionView`.
- The feed retains its 112pt top content inset for the header; the test uses the real resting scroll offset (`-adjustedContentInset.top`), not zero.

The harness asserts that the feed remains in its own controller, the 112pt inset is preserved, the title recovers from a zero-width first pass, the title makes room for Spotify's current `Components.UI.SideDrawerButton` identifier, width changes are handled, and scrolling fades/returns the title. It runs with the Home page style on and off.

    THEOS=/path/to/theos sh harness/home-header/build.sh
    xcrun simctl install booted harness/home-header/build/HomeHeaderHarness.app
    xcrun simctl launch --terminate-running-process booted com.taurus.homeheaderharness home-off
    xcrun simctl launch --terminate-running-process booted com.taurus.homeheaderharness

Wait for the `[header-test] PASS` log after each launch. `HEADER_SOURCE=/path/to/HomeHeader.x` and
`OUT=/temporary/build` let the same scenario exercise another hook source without changing the checkout.
This remains a UIKit harness: it validates the controller relationship and scroll geometry but does not run
Spotify's proprietary element framework or prove behavior inside the Spotify app.
