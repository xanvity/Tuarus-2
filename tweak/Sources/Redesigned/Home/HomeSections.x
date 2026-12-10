// Taurus Home keeps Spotify's complete, server-driven Home feed intact.
//
// Spotify owns the feed's section models, ordering, visibility and sizing. Do not collapse or remove
// section cells here: that can hide newly introduced Spotify sections, podcasts, video previews,
// seasonal shelves, DJ features and personalized recommendations. Taurus styles the presentation in
// HomeHeader.x, HomeHeadings.x, HomeCards.x, HomeTiles.m and HomeTopPicks.x without filtering content.
//
// Kept as a small compatibility function for HomePerf.x diagnostics.
#import <UIKit/UIKit.h>
#import "Home.h"

BOOL SGRHomeSectionCollapsed(UIView *cell) {
    #pragma unused(cell)
    return NO;
}
