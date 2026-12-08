// The base of every Taurus settings page, registered for Spotify's native page navigation when available.
#import <UIKit/UIKit.h>

@interface SGPage : UITableViewController
@end

// Registers SGPage with Spotify's private page protocol when that runtime protocol is available.
void SGRegisterPages(void);
// Pushes onto Spotify's native stack when available; otherwise uses a safe UIKit fallback.
void SGShowPage(UIViewController *owner, UIViewController *page);
// Mod Settings, pushed onto the selected tab's stack; `source` is any view on the tab bar.
void SGOpenModSettings(UIView *source);
