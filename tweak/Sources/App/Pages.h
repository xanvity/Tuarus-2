#import <UIKit/UIKit.h>

// Redesigned UI, the one switch between the two looks, and what its ⓘ reads out.
void SGSetRedesignedUI(BOOL on);
extern NSString *const SGRedesignedUIInfo;

UIViewController *SGAppearanceSettingsPage(void);   // Appearance controls, separate from theme presets
UIViewController *SGTaurusThemesPage(void);
UIViewController *SGPlayerSettingsPage(void);
UIViewController *SGLyricsSettingsPage(void);  // its sources in either look, and the redesign's display
UIViewController *SGNavbarPage(void);       // the tab editor of whichever look is stored
UIViewController *SGModSettingsPage(void);
UIColor *SGAquaColor(void);
CAGradientLayer *SGAquaGradient(CGRect frame);
