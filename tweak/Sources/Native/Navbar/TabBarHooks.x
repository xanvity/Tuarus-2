#import "Core/SGCore.h"
#import "Navbar.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import <objc/message.h>

static BOOL sg_isThemeAccent(UIColor *color) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return NO;
    CGFloat ar = 0, ag = 0, ab = 0, aa = 0;
    [SGGreen() getRed:&ar green:&ag blue:&ab alpha:&aa];
    return fabs(r - ar) < 0.015 && fabs(g - ag) < 0.015 && fabs(b - ab) < 0.015;
}

// Spotify marks the selected stock tab with a white title. Reuse that state
// before recolouring it so the next layout pass can still identify selection.
static void applyNativeTabAccent(UIView *bar) {
    UIColor *accent = SGGreen();
    UIView *row = SGRowIn(bar);
    for (UIView *item in row.subviews) {
        __block UILabel *title = nil;
        __block UIView *icon = nil;
        SGForEachView(item, ^(UIView *view) {
            if (!title && [view isKindOfClass:UILabel.class] && ((UILabel *)view).text.length) title = (UILabel *)view;
            if (!icon && view != item && view.bounds.size.width > 1 &&
                ([NSStringFromClass(view.class) containsString:@"IconView"] || [view isKindOfClass:UIImageView.class])) icon = view;
        });
        if (!title) continue;
        UIColor *current = title.textColor;
        CGFloat white = 0, alpha = 0;
        BOOL selected = ([current getWhite:&white alpha:&alpha] && white > 0.95) || sg_isThemeAccent(current);
        if (!selected) continue;
        if (![title.textColor isEqual:accent]) title.textColor = accent;
        if ([icon isKindOfClass:UIImageView.class]) {
            UIImageView *image = (UIImageView *)icon;
            if (image.image && image.image.renderingMode != UIImageRenderingModeAlwaysOriginal) image.tintColor = accent;
        } else if ([icon respondsToSelector:@selector(setForegroundColor:)]) {
            ((void (*)(id, SEL, id))objc_msgSend)(icon, @selector(setForegroundColor:), accent);
        }
    }
}

@interface SGHomeHold : UILongPressGestureRecognizer
@end

@implementation SGHomeHold
+ (void)held:(SGHomeHold *)hold {
    if (hold.state == UIGestureRecognizerStateBegan) SGOpenModSettings(hold.view);
}
@end

// On Spotify's own bar a hold that begins fails the item's tap recognizer, so Home is not tapped too.
static void holdHome(UIView *stockBar) {
    UIView *home = SGRowIn(stockBar).arrangedSubviews.firstObject;
    if (!home) return;
    for (UIGestureRecognizer *recognizer in home.gestureRecognizers) {
        if ([recognizer isKindOfClass:SGHomeHold.class]) return;
    }
    [home addGestureRecognizer:[[SGHomeHold alloc] initWithTarget:SGHomeHold.class action:@selector(held:)]];
}

static UIView *tabBarOf(UIView *item) {
    Class barClass = NSClassFromString(@"_TtC23NavigationUI_TabBarImpl10TabBarView");
    for (UIView *v = item.superview; v; v = v.superview) if ([v isKindOfClass:barClass]) return v;
    return nil;
}

static void syncBarState(UIView *bar) {
    if (!bar) return;
    SGComposeTabBar(bar);
    if (!SGEnabled(SGKeyNavbar)) {
        bar.hidden = NO;
        bar.alpha = 1.0;
        applyNativeTabAccent(bar);
        holdHome(bar);
    }
    SGLogTabBarRow(bar);
}

%hook _TtC23NavigationUI_TabBarImpl10TabBarView
- (void)layoutSubviews {
    %orig;
    syncBarState((UIView *)self);
}
- (void)didMoveToWindow {
    %orig;
    syncBarState((UIView *)self);
}
%end

// The bar's own pass runs before Spotify has filled the row; the items lay out as they arrive.
static void itemDidLayOut(UIView *item) {
    UIView *bar = tabBarOf(item);
    if (!bar) return;
    syncBarState(bar);
}

%hook _TtC23NavigationUI_TabBarImpl21TabBarItemElementView
- (void)layoutSubviews {
    %orig;
    itemDidLayOut((UIView *)self);
}
%end

%hook _TtC25CreateMenu_TabBarItemImpl24CreateMenuTabBarItemView
- (void)layoutSubviews {
    %orig;
    itemDidLayOut((UIView *)self);
}
%end

%ctor {
    if (!SGNativeUI()) return;
    %init;
    SGRequireClasses(@[
        @"_TtC23NavigationUI_TabBarImpl10TabBarView",
        @"_TtC23NavigationUI_TabBarImpl21TabBarItemElementView",
        @"_TtC25CreateMenu_TabBarItemImpl24CreateMenuTabBarItemView",
    ]);
}
