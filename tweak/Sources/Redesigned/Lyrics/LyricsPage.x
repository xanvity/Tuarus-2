#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRRepaint.h"
#import "Settings/SGPageStyle.h"

static char kPageGlassKey;
static char kLyricsThemeRimKey;
static char kSavedColorsKey; // Key to store original colors

static UIView *clearAncestors(UIView *view, NSMutableArray *savedColors) {
    UIView *top = view;
    for (UIView *v = view; v && ![v isKindOfClass:UIWindow.class]
            && ![NSStringFromClass(v.class) hasPrefix:@"UITransition"]; v = v.superview) {
        
        // Save the original color if it exists and hasn't been saved yet
        if (v.layer.backgroundColor != NULL) {
            BOOL alreadySaved = NO;
            for (NSDictionary *dict in savedColors) {
                if (dict[@"view"] == v) {
                    alreadySaved = YES;
                    break;
                }
            }
            if (!alreadySaved) {
                // Store the view and its original CGColorRef
                CGColorRef original = CGColorCreateCopy(v.layer.backgroundColor);
                if (original) [savedColors addObject:@{@"view": v, @"color": (__bridge_transfer id)original}];
            }
        }
        
        v.layer.backgroundColor = NULL;
        top = v;
    }
    return top;
}

%hook _TtC32Lyrics_FullscreenElementPageImpl14FullscreenView

// A colour kept here is re-applied whenever UIKit feels like it, so it is refused outright.
- (void)setBackgroundColor:(UIColor *)color {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ SGLog(@"lyrics page paints itself %@ through UIView", color); });
    %orig(nil);
}

- (void)layoutSubviews {
    %orig;
    UIView *page = (UIView *)self;
    if (page.bounds.size.height < 200) return;

    page.layer.backgroundColor = NULL;
    
    // Retrieve or create the storage array for original colors
    NSMutableArray *savedColors = objc_getAssociatedObject(page, &kSavedColorsKey);
    if (!savedColors) {
        savedColors = [NSMutableArray array];
        objc_setAssociatedObject(page, &kSavedColorsKey, savedColors, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    
    sgr_lyricsPageRoot = clearAncestors(page, savedColors);

    UIVisualEffectView *glass = SGGlassFor(page, &kPageGlassKey);
    if (glass.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    glass.frame = page.bounds;
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    // Full bleed, so the shape is spelled out: a fresh pane does not promise square corners.
    SGShapeGlass(glass, 0, NO);
    CAGradientLayer *themeRim = objc_getAssociatedObject(glass, &kLyricsThemeRimKey);
    if (!themeRim) {
        themeRim = [CAGradientLayer layer];
        themeRim.startPoint = CGPointMake(0, 0);
        themeRim.endPoint = CGPointMake(1, 0);
        [glass.layer addSublayer:themeRim];
        objc_setAssociatedObject(glass, &kLyricsThemeRimKey, themeRim, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    themeRim.frame = CGRectMake(0, 0, page.bounds.size.width, 2.0);
    themeRim.colors = @[(id)[SGGreen() colorWithAlphaComponent:0.56].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0.12].CGColor,
                        (id)[SGGreen() colorWithAlphaComponent:0.08].CGColor];
}

// NEW: Cleanup when the view is removed from the screen to fix ghosting
- (void)willMoveToWindow:(UIWindow *)newWindow {
    %orig;
    
    // If newWindow is nil, the view is being dismissed and removed from the screen
    if (newWindow == nil) {
        UIView *page = (UIView *)self;
        
        // 1. Remove the injected glass effect view immediately
        UIVisualEffectView *glass = objc_getAssociatedObject(page, &kPageGlassKey);
        if (glass) {
            [glass removeFromSuperview];
            objc_setAssociatedObject(page, &kPageGlassKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        // 2. Restore the background colors of the ancestors we stripped
        NSMutableArray *savedColors = objc_getAssociatedObject(page, &kSavedColorsKey);
        if (savedColors) {
            for (NSDictionary *dict in savedColors) {
                UIView *v = dict[@"view"];
                id retainedColor = dict[@"color"];
                v.layer.backgroundColor = retainedColor ? (__bridge CGColorRef)retainedColor : NULL;
            }
            // Clean up memory
            [savedColors removeAllObjects];
            objc_setAssociatedObject(page, &kSavedColorsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"_TtC32Lyrics_FullscreenElementPageImpl14FullscreenView"]);
}