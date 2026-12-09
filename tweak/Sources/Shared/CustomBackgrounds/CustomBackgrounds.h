#import <UIKit/UIKit.h>
FOUNDATION_EXPORT NSString *const SGCustomBackgroundDidChangeNotification;
FOUNDATION_EXPORT NSString *const SGCustomBackgroundThemeKey;
FOUNDATION_EXPORT NSString *const SGCustomBackgroundVideoKey;
FOUNDATION_EXPORT NSString *const SGCustomBackgroundMatchColorsKey;
UIViewController *SGCustomBackgroundSettingsPage(void);
void SGCustomBackgroundApplyToView(UIView *view);
UIColor *SGCustomBackgroundAccent(void);
BOOL SGCustomBackgroundIsEnabled(void);
