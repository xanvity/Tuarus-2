#import <UIKit/UIKit.h>

#define SGRHideBarConnect @"spotifyglass.redesign.hide.barConnect" // the device button on the card
#define SGRKeyNowPlayingRoundedArtwork @"spotifyglass.redesign.nowPlayingBar.roundedArtwork"
#define SGRKeyNowPlayingProgressEnabled @"spotifyglass.redesign.nowPlayingBar.progressEnabled"
#define SGRKeyNowPlayingProgressThickness @"spotifyglass.redesign.nowPlayingBar.progressThickness"

@class SGModRow;

UIViewController *SGRNowPlayingBarSettingsPage(void);
NSArray<SGModRow *> *SGRNowPlayingBarRows(void); // the Mini player section on the redesign's Player page

CGRect SGRNowPlayingCardFrameIn(UIView *host, CGFloat *radius);
// The artwork on that card in `host`'s coordinates; CGRectNull when none was found.
CGRect SGRNowPlayingArtworkFrameIn(UIView *host);
void SGRNowPlayingBarRefresh(void);

// Taurus owns the visible mini-player in both states. Expanded, its view occupies the native card's frame;
// minimized, the same view moves into the row between the tab bar's two round buttons. Spotify's native card
// remains a hidden geometry/artwork source; playback and player-state reporting remain Spotify-owned.
void SGRDockNowPlayingCard(BOOL docked, CGRect row, UIView *host, BOOL animated);

// Whether a track is playing or paused on the card, so there is something for the minimized pill to show. The glass bar
// only minimizes while there is, and is left whole otherwise.
BOOL SGRNowPlayingAvailable(void);