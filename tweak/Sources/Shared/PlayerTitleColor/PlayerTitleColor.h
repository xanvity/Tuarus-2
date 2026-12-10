#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#define SGKeyPlayerTitleColor @"spotifyglass.playerTitleColor.rgb"
#define SGKeyPlayerTitleColorMode @"spotifyglass.playerTitleColor.mode"
extern NSNotificationName const SGPlayerTitleColorDidChangeNotification;
UIViewController *SGPlayerTitleColorSettingsPage(void);
void SGApplyPlayerTitleColorToLabel(UILabel *label);
void SGTrackNowPlayingBarTitleLabel(UILabel *label);
void SGSetNowPlayingBarTitleHost(UIView *host);
