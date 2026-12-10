#import "Core/SGCore.h"
#import "Appearance.h"

// Neutral dark surfaces, including charcoal fills such as #1F1F1F.
static BOOL isBaseGrey(CGColorRef color) {
    if (!color || CFGetTypeID(color) != CGColorGetTypeID()) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    if (n == 2) return c[0] > 0.01 && c[0] <= 0.22;
    if (n < 3) return NO;
    return c[0] > 0.01 && c[0] <= 0.22 && fabs(c[0] - c[1]) < 0.02 && fabs(c[1] - c[2]) < 0.02;
}

static UIColor *themeSurfaceColor(void) {
    if (SGFlag(@"spotifyglass.amoled", NO)) return UIColor.blackColor;
    NSInteger preset = MAX(0, MIN(7, SGInt(@"spotifyglass.theme.preset", 0)));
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

static BOOL isTaurusThemeSurface(CALayer *layer) {
    // Gradient and decorative layers are often sublayers, not UIView backing layers.
    // Walk upward to the owning page view so those surfaces receive the same theme.
    for (CALayer *cursor = layer; cursor; cursor = cursor.superlayer) {
        UIView *view = (UIView *)cursor.delegate;
        if (![view isKindOfClass:UIView.class] || view.layer != cursor) continue;
        for (UIView *parent = view; parent; parent = parent.superview) {
            NSString *name = NSStringFromClass(parent.class);
            if ([name containsString:@"BrowsePageImpl"] ||
                [name containsString:@"YourLibraryView"] ||
                [name containsString:@"FolderView"] ||
                [name containsString:@"YourLibrarySearchView"]) return YES;
        }
    }
    return NO;
}

%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    if (!isBaseGrey(color) || !isTaurusThemeSurface(self)) {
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
    if (!isTaurusThemeSurface(self)) {
        %orig(colors);
        return;
    }
    NSMutableArray *mapped = [[NSMutableArray alloc] initWithCapacity:colors.count];
    for (id entry in colors) {
        CGColorRef color = (__bridge CGColorRef)entry;
        if (!isBaseGrey(color)) {
            [mapped addObject:entry];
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
