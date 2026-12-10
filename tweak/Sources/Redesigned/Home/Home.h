// Taurus Home: Spotify continues to own the live, personalized feed and all of its content.
// Taurus owns the presentation layer only. Unknown and newly introduced Spotify section types remain visible.
//
//     HomeSections.x   compatibility diagnostic; never filters or collapses feed sections
//     HomeHeader.x     localized Home title, profile control, optional Spotify filter pills and scroll treatment
//     HomeHeadings.x   larger shelf headings held to Spotify's labels and original touch/accessibility behavior
//     HomeCards.x      continuous cover corners, restrained glass backing for the enlarged first shelf, DJ card polish
//     HomeTiles.m      artwork-aware shortcut tiles with a subtle surface tint and sheen
//     HomeTopPicks.x   optional enlarged first shelf and artwork/song/custom gradient treatments
//     HomePerf.x       debug builds: Home scroll frame timing and hook cost diagnostics
//
// Do not add a second feed controller or hard-code a list of shelf names. Spotify's feed is personalized,
// changes by account and region, and can gain new section types. Keep its models, ordering, refresh,
// loading, navigation, and playback paths intact; style only the views that Spotify supplies.
//
// Every hook installs only while Redesigned UI is on (SGRedesignedUI).
// Threading: Home view mutations are main-thread only.
#import <UIKit/UIKit.h>
#import "Settings/SGModPage.h"

// Compatibility diagnostic. Taurus does not collapse any Spotify Home feed section.
BOOL SGRHomeSectionCollapsed(UIView *cell);

// Styles a shortcut tile (id=Shortcut.Card.Home) and keeps its picture in step with its cover (HomeTiles.m).
void SGRHomeStyleTile(UIView *tile);

// FLEX builds only (HomePerf.x): a hook takes the time as it starts and hands it back as it ends; outside
// a FLEX build Begin returns 0 and End does nothing.
typedef NS_ENUM(NSUInteger, SGRHomeProbe) {
    SGRHomeProbeSections,
    SGRHomeProbeHeader,
    SGRHomeProbeHeadings,
    SGRHomeProbeCards,
    SGRHomeProbeTiles,
    SGRHomeProbeCount,
};
CFTimeInterval SGRHomeProbeBegin(void);
void SGRHomeProbeEnd(SGRHomeProbe probe, CFTimeInterval began);

// The "Home page" switch of Appearance: on, the glass Home; off, the Home as it was.
// Read once at launch (HomeCards.x).
#define SGRKeyHomeGlass @"spotifyglass.redesign.home.glass"
#define SGRKeyHomeTopPicks @"spotifyglass.redesign.home.toppicks"
#define SGRKeyHomeGradientMode @"spotifyglass.redesign.home.gradient.mode"
#define SGRKeyHomeGradientColor @"spotifyglass.redesign.home.gradient.color"
BOOL SGRHomeGlassStyle(void);
SGModRow *SGRHomeStyleRow(void);
SGModRow *SGRHomeTopPicksRow(void);
NSArray<SGModRow *> *SGRHomeGradientRows(void);
void SGRHomeGradientRefresh(void);
void SGRHomeProfilePhotoPreferenceChanged(void);
// Temporarily restores Spotify's Home filter pills for Taurus navigation actions.
void SGRHomeRevealFilterPills(BOOL reveal);

// Whether the view sits in the shelf HomeTopPicks.x draws large (a card of it, or its cell).
BOOL SGRHomeShelfIsLarge(UIView *view);
