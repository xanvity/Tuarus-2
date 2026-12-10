#import "Core/SGCore.h"
#import "SGRAccent.h"
#import "Core/SGUIMode.h"
#import "Settings/SGPageStyle.h"

static const uint32_t kGreens[] = {0x1ED760, 0x1DB954};

static NSInteger sg_accent = -1;   // 0xRRGGBB once chosen, read at launch

// The redesign's own green until another is picked; Spotify's is a pick of its own, stored as -1.
static const NSInteger kDefaultAccent = 0x37F200;

NSNotificationName const SGRAccentDidChangeNotification = @"spotifyglass.redesign.accent.didChange";

static NSInteger chosen(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    BOOL hasThemePreset = [defaults objectForKey:@"spotifyglass.theme.preset"] != nil;
    BOOL hasCustomAccent = [defaults objectForKey:SGRKeyAccent] != nil;
    NSInteger preset = MAX(0, MIN(7, SGInt(@"spotifyglass.theme.preset", 0)));

    // Preserve Apple Music's native red when no Taurus palette or custom accent
    // has been selected. Explicit theme presets then drive the redesigned accent.
    if (SGAppearanceModeStored() == SGAppearanceModeAppleMusic &&
        !hasThemePreset && !hasCustomAccent) return 0xFA243C;

    static const NSInteger themeAccents[] = {
        0x1ED760, 0x8B7CFF, 0x25C7E8, 0x159B58,
        0xFF9B55, 0x1ED760, 0xD65CFF, 0x658CFF
    };
    if (preset != 5 && !hasCustomAccent) return themeAccents[preset];

    NSInteger rgb = SGInt(SGRKeyAccent, kDefaultAccent);
    return rgb >= 0 && rgb <= 0xFFFFFF ? rgb : -1;
}

static void unpack(uint32_t rgb, CGFloat *r, CGFloat *g, CGFloat *b) {
    *r = ((rgb >> 16) & 0xFF) / 255.0;
    *g = ((rgb >> 8) & 0xFF) / 255.0;
    *b = (rgb & 0xFF) / 255.0;
}

UIColor *SGRAccentColor(void) {
    NSInteger rgb = chosen();
    if (rgb < 0) return nil;
    CGFloat r, g, b;
    unpack((uint32_t)rgb, &r, &g, &b);
    return [UIColor colorWithRed:r green:g blue:b alpha:1];
}

NSString *SGRAccentLabel(void) {
    NSInteger rgb = chosen();
    if (rgb < 0) return @"Spotify green";
    if (SGAppearanceModeStored() == SGAppearanceModeAppleMusic &&
        ![NSUserDefaults.standardUserDefaults objectForKey:SGRKeyAccent]) return @"Apple Music red";
    return [NSString stringWithFormat:@"#%06lX", (long)rgb];
}

#pragma mark - picker

static void storePickedAccent(UIColor *color) {
    if (!color) return;
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return;
    uint32_t rgb = ((uint32_t)lround(MIN(1, MAX(0, r)) * 255) << 16)
                 | ((uint32_t)lround(MIN(1, MAX(0, g)) * 255) << 8)
                 | (uint32_t)lround(MIN(1, MAX(0, b)) * 255);
    // The colour hooks read this cached value; update it immediately, not only at launch.
    sg_accent = rgb;
    SGSetInt(SGRKeyAccent, rgb);
    [NSNotificationCenter.defaultCenter postNotificationName:SGRAccentDidChangeNotification object:nil];
}

@interface SGRAccentPicker : NSObject <UIColorPickerViewControllerDelegate>
@end

@implementation SGRAccentPicker

- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)picker {
    storePickedAccent(picker.selectedColor);
}

- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)picker {
    storePickedAccent(picker.selectedColor);
}

@end

void SGRPickAccent(void) {
    static SGRAccentPicker *delegate;
    if (!delegate) delegate = [SGRAccentPicker new];
    UIColorPickerViewController *picker = [UIColorPickerViewController new];
    picker.supportsAlpha = NO;
    picker.selectedColor = SGRAccentColor() ?: [UIColor colorWithRed:0x1E / 255.0 green:0xD7 / 255.0 blue:0x60 / 255.0 alpha:1];
    picker.delegate = delegate;
    [SGTopController() presentViewController:picker animated:YES completion:nil];
}

// Keep Spotify's Home feed outside the global accent replacement. Theme presets
// may style Taurus surfaces elsewhere, but must not recolour Home's native palette.
static BOOL isHomePageVisible(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (!window.isKeyWindow || window.hidden || window.alpha < 0.01) continue;
            __block BOOL foundHome = NO;
            SGForEachView(window, ^(UIView *view) {
                if (foundHome ||
                    ![NSStringFromClass(object_getClass(view))
                        containsString:@"Home_EvoPageImpl13HomeStructure"]) return;
                for (UIView *ancestor = view; ancestor; ancestor = ancestor.superview) {
                    if (ancestor.hidden || ancestor.alpha < 0.01) return;
                }
                foundHome = (view.window == window);
            });
            if (foundHome) return YES;
        }
    }
    return NO;
}

// Global colour construction happens before Spotify sometimes attaches Home's
// views to their page. A visibility check alone cannot undo a colour that was
// already converted and then reused by a Home cell. Restore only the exact
// Taurus-mapped Spotify greens inside Home, leaving every other Home colour alone.
static BOOL isHomeView(UIView *view) {
    for (UIView *cursor = view; cursor; cursor = cursor.superview) {
        if ([NSStringFromClass(object_getClass(cursor))
                containsString:@"Home_EvoPageImpl13HomeStructure"]) return YES;
    }
    return NO;
}

static BOOL isHomeLayer(CALayer *layer) {
    for (CALayer *cursor = layer; cursor; cursor = cursor.superlayer) {
        id delegate = cursor.delegate;
        if ([delegate isKindOfClass:UIView.class] && isHomeView((UIView *)delegate)) return YES;
    }
    return NO;
}

static CGColorRef homeNativeGreenCopy(CGColorRef color) {
    if (sg_accent < 0 || !color || CFGetTypeID(color) != CGColorGetTypeID() ||
        CGColorGetNumberOfComponents(color) != 4) return NULL;
    const CGFloat *components = CGColorGetComponents(color);
    CGFloat ar, ag, ab;
    unpack((uint32_t)sg_accent, &ar, &ag, &ab);
    for (size_t i = 0; i < sizeof(kGreens) / sizeof(kGreens[0]); i++) {
        CGFloat gr, gg, gb;
        unpack(kGreens[i], &gr, &gg, &gb);
        CGFloat factor = MAX(gr, MAX(gg, gb)) / (0xD7 / 255.0);
        if (fabs(components[0] - MIN(1, ar * factor)) > 0.012 ||
            fabs(components[1] - MIN(1, ag * factor)) > 0.012 ||
            fabs(components[2] - MIN(1, ab * factor)) > 0.012) continue;
        return CGColorCreateGenericRGB(gr, gg, gb, components[3]);
    }
    return NULL;
}

static UIColor *homeNativeGreenColor(UIColor *color) {
    if (!color) return nil;
    CGColorRef restored = homeNativeGreenCopy(color.CGColor);
    if (!restored) return nil;
    UIColor *result = [UIColor colorWithCGColor:restored];
    CGColorRelease(restored);
    return result;
}

static void restoreHomeLayerTree(CALayer *layer) {
    if (!layer) return;
    CGColorRef background = homeNativeGreenCopy(layer.backgroundColor);
    if (background) {
        layer.backgroundColor = background;
        CGColorRelease(background);
    }
    if ([layer isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (CAShapeLayer *)layer;
        CGColorRef fill = homeNativeGreenCopy(shape.fillColor);
        if (fill) { shape.fillColor = fill; CGColorRelease(fill); }
        CGColorRef stroke = homeNativeGreenCopy(shape.strokeColor);
        if (stroke) { shape.strokeColor = stroke; CGColorRelease(stroke); }
    }
    if ([layer isKindOfClass:CAGradientLayer.class]) {
        CAGradientLayer *gradient = (CAGradientLayer *)layer;
        NSMutableArray *colors = [NSMutableArray arrayWithCapacity:gradient.colors.count];
        BOOL changed = NO;
        for (id value in gradient.colors) {
            CGColorRef restored = homeNativeGreenCopy((__bridge CGColorRef)value);
            if (restored) {
                [colors addObject:(__bridge id)restored];
                CGColorRelease(restored);
                changed = YES;
            } else {
                [colors addObject:value];
            }
        }
        if (changed) gradient.colors = colors;
    }
    for (CALayer *child in layer.sublayers) restoreHomeLayerTree(child);
}

static void restoreHomePalette(UIView *root) {
    if (!root) return;
    SGForEachView(root, ^(UIView *view) {
        if (view != root && !isHomeView(view)) return;
        if ([view isKindOfClass:UILabel.class]) {
            UIColor *native = homeNativeGreenColor(((UILabel *)view).textColor);
            if (native) ((UILabel *)view).textColor = native;
        }
        UIColor *tint = homeNativeGreenColor(view.tintColor);
        if (tint) view.tintColor = tint;
        UIColor *background = homeNativeGreenColor(view.backgroundColor);
        if (background) view.backgroundColor = background;
        restoreHomeLayerTree(view.layer);
    });
}

static BOOL swap(CGFloat *r, CGFloat *g, CGFloat *b) {
    if (sg_accent < 0) return NO;
    for (size_t i = 0; i < sizeof(kGreens) / sizeof(kGreens[0]); i++) {
        CGFloat gr, gg, gb;
        unpack(kGreens[i], &gr, &gg, &gb);
        if (fabs(*r - gr) > 0.01 || fabs(*g - gg) > 0.01 || fabs(*b - gb) > 0.01) continue;
        // Match Native/Appearance/Accent.x: never run the global accent swap on Home.
        if (isHomePageVisible()) return NO;
        CGFloat ar, ag, ab;
        unpack((uint32_t)sg_accent, &ar, &ag, &ab);
        CGFloat factor = MAX(gr, MAX(gg, gb)) / (0xD7 / 255.0);
        *r = MIN(1, ar * factor);
        *g = MIN(1, ag * factor);
        *b = MIN(1, ab * factor);
        return YES;
    }
    return NO;
}

%hook UIColor
- (UIColor *)initWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    swap(&r, &g, &b);
    return %orig(r, g, b, a);
}
+ (UIColor *)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    swap(&r, &g, &b);
    return %orig(r, g, b, a);
}
%end

static CGColorRef swappedCopy(CGColorRef color) {
    if (!color || CFGetTypeID(color) != CGColorGetTypeID() || CGColorGetNumberOfComponents(color) != 4) return NULL;
    const CGFloat *c = CGColorGetComponents(color);
    CGFloat r = c[0], g = c[1], b = c[2];
    if (!swap(&r, &g, &b)) return NULL;
    CGFloat out[] = {r, g, b, c[3]};
    return CGColorCreate(CGColorGetColorSpace(color), out);
}

static id swappedValue(id value) {
    CGColorRef swapped = swappedCopy((__bridge CGColorRef)value);
    if (!swapped) return value;
    id boxed = (__bridge_transfer id)swapped;
    return boxed;
}

%hook UILabel
- (void)setTextColor:(UIColor *)color {
    if (isHomeView((UIView *)self)) {
        UIColor *native = homeNativeGreenColor(color);
        %orig(native ?: color);
        return;
    }
    %orig(color);
}
%end

%hook UIView
- (void)setTintColor:(UIColor *)color {
    if (isHomeView(self)) {
        UIColor *native = homeNativeGreenColor(color);
        %orig(native ?: color);
        return;
    }
    %orig(color);
}
- (void)setBackgroundColor:(UIColor *)color {
    if (isHomeView(self)) {
        UIColor *native = homeNativeGreenColor(color);
        %orig(native ?: color);
        return;
    }
    %orig(color);
}
%end

%hook CAShapeLayer
- (void)setFillColor:(CGColorRef)color {
    if (isHomeLayer(self)) {
        CGColorRef native = homeNativeGreenCopy(color);
        %orig(native ?: color);
        if (native) CGColorRelease(native);
        return;
    }
    CGColorRef swapped = swappedCopy(color);
    CGColorRef used = swapped ?: color;
    %orig(used);
    if (swapped) CGColorRelease(swapped);
}
- (void)setStrokeColor:(CGColorRef)color {
    if (isHomeLayer(self)) {
        CGColorRef native = homeNativeGreenCopy(color);
        %orig(native ?: color);
        if (native) CGColorRelease(native);
        return;
    }
    CGColorRef swapped = swappedCopy(color);
    CGColorRef used = swapped ?: color;
    %orig(used);
    if (swapped) CGColorRelease(swapped);
}
%end

%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    if (isHomeLayer(self)) {
        CGColorRef native = homeNativeGreenCopy(color);
        %orig(native ?: color);
        if (native) CGColorRelease(native);
        return;
    }
    CGColorRef swapped = swappedCopy(color);
    CGColorRef used = swapped ?: color;
    %orig(used);
    if (swapped) CGColorRelease(swapped);
}
%end

%hook CAGradientLayer
- (void)setColors:(NSArray *)colors {
    if (!isHomeLayer(self) || !colors.count) {
        %orig(colors);
        return;
    }
    NSMutableArray *restored = [NSMutableArray arrayWithCapacity:colors.count];
    for (id value in colors) {
        CGColorRef native = homeNativeGreenCopy((__bridge CGColorRef)value);
        if (native) {
            [restored addObject:(__bridge id)native];
            CGColorRelease(native);
        } else {
            [restored addObject:value];
        }
    }
    %orig(restored);
}
%end

%hook _TtC12Element_List18CollectionViewCell
- (void)layoutSubviews {
    %orig;
    UIView *content = ((UICollectionViewCell *)self).contentView.subviews.firstObject;
    if (content && isHomeView(content)) restoreHomePalette((UIView *)self);
}
%end

%hook CABasicAnimation
- (void)setFromValue:(id)value {
    id used = swappedValue(value);
    %orig(used);
}
- (void)setToValue:(id)value {
    id used = swappedValue(value);
    %orig(used);
}
%end

%hook CAKeyframeAnimation
- (void)setValues:(NSArray *)values {
    NSMutableArray *mapped = nil;
    for (NSUInteger i = 0; i < values.count; i++) {
        id swapped = swappedValue(values[i]);
        if (swapped == values[i] && !mapped) continue;
        if (!mapped) mapped = [values mutableCopy];
        mapped[i] = swapped;
    }
    NSArray *used = mapped ?: values;
    %orig(used);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    sg_accent = chosen();
    // Install the hooks even when Spotify green is selected so a custom colour can be chosen later.
    %init;
    [NSNotificationCenter.defaultCenter addObserverForName:SGRAccentDidChangeNotification
                                                      object:nil
                                                       queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(NSNotification *note) {
        #pragma unused(note)
        sg_accent = chosen();
    }];
}
