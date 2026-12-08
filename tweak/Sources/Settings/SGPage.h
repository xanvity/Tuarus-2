// The base of every Taurus settings page, hosted in an isolated UIKit navigation stack.
#import <UIKit/UIKit.h>

@interface SGPage : UITableViewController
@end

// Retained as a startup hook; Taurus pages no longer register with Spotify's private page router.
void SGRegisterPages(void);
// Pushes within Taurus's isolated stack, presents a new stack otherwise.
void SGShowPage(UIViewController *owner, UIViewController *page);
// Mod Settings, pushed onto the selected tab's stack; `source` is any view on the tab bar.
void SGOpenModSettings(UIView *source);
