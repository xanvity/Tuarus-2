#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Appearance.h"

// Neutral and darker than #1A1A1A, but not already black.
static BOOL isBaseGrey(CGColorRef color) {
    if (!color || CFGetTypeID(color) != CGColorGetTypeID()) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    if (n == 2) return c[0] > 0.01 && c[0] <= 0.10;
    if (n < 3) return NO;
    return c[0] > 0.01 && c[0] <= 0.10 && fabs(c[0] - c[1]) < 0.02 && fabs(c[1] - c[2]) < 0.02;
}

static UIColor *themeSurfaceColor(void) {
    if (SGFlag(@"spotifyglass.amoled", NO)) return UIColor.blackColor;
    NSInteger preset = MAX(0, MIN(7, SGInt(@"spotifyglass.theme.preset", 0)));
    if (preset == 4) return UIColor.clearColor;
    static const uint32_t backgrounds[] = {0x101410, 0x0C0B18, 0x07141B, 0x160D10, 0x17100A, 0x101010, 0x12091B, 0x080D1A};
    uint32_t rgb = backgrounds[preset];
    if (preset == 5) {
        NSInteger custom = SGInt(@"spotifyglass.theme.custom.background", 0x101010);
        if (custom >= 0 && custom <= 0xFFFFFF) rgb = (uint32_t)custom;
    }
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0 alpha:1];
}

// Theme the neutral Spotify base surfaces while preserving their original alpha.
static CGColorRef copyThemeBackground(CGColorRef color) {
    CGFloat alpha = CGColorGetAlpha(color);
    if (SGFlag(@"spotifyglass.amoled", NO)) return CGColorCreateGenericGray(0, alpha);
    NSInteger preset = MAX(0, MIN(7, SGInt(@"spotifyglass.theme.preset", 0)));
    if (preset == 4) return CGColorCreateGenericRGB(0, 0, 0, 0);
    static const uint32_t backgrounds[] = {0x101410, 0x0C0B18, 0x07141B, 0x160D10, 0x17100A, 0x101010, 0x12091B, 0x080D1A};
    uint32_t rgb = backgrounds[preset];
    if (preset == 5) {
        NSInteger custom = SGInt(@"spotifyglass.theme.custom.background", 0x101010);
        if (custom >= 0 && custom <= 0xFFFFFF) rgb = (uint32_t)custom;
    }
    return CGColorCreateGenericRGB(((rgb >> 16) & 0xFF) / 255.0,
                                   ((rgb >> 8) & 0xFF) / 255.0,
                                   (rgb & 0xFF) / 255.0, alpha);
}

static char kSGSunsetGradientKey;
static UIColor *sunsetColor(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0
                           green:((rgb >> 8) & 255) / 255.0
                            blue:(rgb & 255) / 255.0 alpha:1];
}
static void applySunsetCanvas(UIViewController *controller) {
    if (SGFlag(@"spotifyglass.amoled", NO) || SGInt(@"spotifyglass.theme.preset", 0) != 4) return;
    UIView *root = controller.viewIfLoaded;
    if (!root || root.bounds.size.width < 1 || root.bounds.size.height < 1) return;
    CAGradientLayer *gradient = objc_getAssociatedObject(root, &kSGSunsetGradientKey);
    if (!gradient) {
        gradient = [CAGradientLayer layer];
        gradient.name = @"com.taurus.sunset.spotify.canvas";
        gradient.startPoint = CGPointMake(0.5, 0);
        gradient.endPoint = CGPointMake(0.5, 1);
        gradient.colors = @[
            (__bridge id)sunsetColor(0xA20D0D).CGColor,
            (__bridge id)sunsetColor(0x79170F).CGColor,
            (__bridge id)sunsetColor(0x431B12).CGColor,
            (__bridge id)sunsetColor(0x17100A).CGColor
        ];
        gradient.locations = @[@0, @0.30, @0.66, @1];
        gradient.actions = @{@"bounds": NSNull.null, @"position": NSNull.null, @"colors": NSNull.null, @"locations": NSNull.null};
        objc_setAssociatedObject(root, &kSGSunsetGradientKey, gradient, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [root.layer insertSublayer:gradient atIndex:0];
    }
    gradient.frame = root.bounds;
    root.backgroundColor = UIColor.clearColor;
}
%hook UIViewController
- (void)viewDidLayoutSubviews {
    %orig;
    applySunsetCanvas((UIViewController *)self);
}
%end

%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    if (!isBaseGrey(color)) {
        %orig;
        return;
    }
    CGColorRef themed = copyThemeBackground(color);
    %orig(themed);
    CGColorRelease(themed);
}
%end

%hook CAGradientLayer
- (void)setColors:(NSArray *)colors {
    NSMutableArray *mapped = [[NSMutableArray alloc] initWithCapacity:colors.count];
    for (id entry in colors) {
        CGColorRef color = (__bridge CGColorRef)entry;
        if (!isBaseGrey(color)) {
            [mapped addObject:entry];
            continue;
        }
        if (SGInt(@"spotifyglass.theme.preset", 0) == 4 && !SGFlag(@"spotifyglass.amoled", NO)) {
            [mapped addObject:(__bridge id)UIColor.clearColor.CGColor];
            continue;
        }
        CGColorRef themed = copyThemeBackground(color);
        [mapped addObject:(__bridge id)themed];
        CGColorRelease(themed);
    }
    %orig(colors ? mapped : nil);
}
%end

%hook _TtC21Settings_PlatformImpl26SettingsListViewController
- (void)viewDidLayoutSubviews {
    %orig;
    for (UIView *sub in ((UIViewController *)self).view.subviews) {
        if ([sub isKindOfClass:UICollectionView.class]) sub.backgroundColor = themeSurfaceColor();
    }
}
%end

%ctor {
    if (SGNativeUI()) {
        %init;
    }
}
