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


/*
 * Apply theme colours only when Spotify assigns a colour to a concrete view or
 * layer. UIColor construction is deliberately left untouched: Spotify creates
 * colours before Home cells are attached to their hierarchy, so constructor
 * hooks cannot reliably know which surface owns a colour.
 */
static BOOL swap(CGFloat *r, CGFloat *g, CGFloat *b) {
    NSInteger rgb = sg_accent;
    if (rgb < 0 || rgb > 0xFFFFFF) return NO;
    for (size_t i = 0; i < sizeof(kGreens) / sizeof(kGreens[0]); i++) {
        CGFloat gr, gg, gb;
        unpack(kGreens[i], &gr, &gg, &gb);
        if (fabs(*r - gr) > 0.01 || fabs(*g - gg) > 0.01 || fabs(*b - gb) > 0.01) continue;
        CGFloat ar, ag, ab;
        unpack((uint32_t)rgb, &ar, &ag, &ab);
        CGFloat factor = MAX(gr, MAX(gg, gb)) / (0xD7 / 255.0);
        *r = MIN(1, ar * factor);
        *g = MIN(1, ag * factor);
        *b = MIN(1, ab * factor);
        return YES;
    }
    return NO;
}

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

static UIColor *accentColorForAssignment(UIColor *color, BOOL home) {
    if (!color || home) return color;
    CGColorRef source = color.CGColor;
    if (!source || CGColorGetNumberOfComponents(source) != 4) return color;
    const CGFloat *components = CGColorGetComponents(source);
    CGFloat r = components[0], g = components[1], b = components[2];
    if (!swap(&r, &g, &b)) return color;
    CGColorRef changed = CGColorCreateGenericRGB(r, g, b, components[3]);
    UIColor *result = [UIColor colorWithCGColor:changed];
    CGColorRelease(changed);
    return result;
}

static CGColorRef accentCGColorForAssignment(CGColorRef color, BOOL home) {
    if (home || !color || CFGetTypeID(color) != CGColorGetTypeID() ||
        CGColorGetNumberOfComponents(color) != 4) return NULL;
    const CGFloat *components = CGColorGetComponents(color);
    CGFloat r = components[0], g = components[1], b = components[2];
    if (!swap(&r, &g, &b)) return NULL;
    return CGColorCreateGenericRGB(r, g, b, components[3]);
}


static void accentExistingLayerTree(CALayer *layer) {
    if (!layer) return;
    CGColorRef changed = accentCGColorForAssignment(layer.backgroundColor, NO);
    if (changed) { layer.backgroundColor = changed; CGColorRelease(changed); }
    if ([layer isKindOfClass:CAShapeLayer.class]) {
        CAShapeLayer *shape = (CAShapeLayer *)layer;
        changed = accentCGColorForAssignment(shape.fillColor, NO);
        if (changed) { shape.fillColor = changed; CGColorRelease(changed); }
        changed = accentCGColorForAssignment(shape.strokeColor, NO);
        if (changed) { shape.strokeColor = changed; CGColorRelease(changed); }
    }
    if ([layer isKindOfClass:CAGradientLayer.class]) {
        CAGradientLayer *gradient = (CAGradientLayer *)layer;
        NSMutableArray *mapped = nil;
        for (NSUInteger i = 0; i < gradient.colors.count; i++) {
            CGColorRef color = accentCGColorForAssignment((__bridge CGColorRef)gradient.colors[i], NO);
            if (!color) continue;
            if (!mapped) mapped = [gradient.colors mutableCopy];
            mapped[i] = (__bridge id)color;
            CGColorRelease(color);
        }
        if (mapped) gradient.colors = mapped;
    }
    // UIView's backing layer is visited by that view's own didMoveToWindow hook.
    // Crossing into it here makes every ancestor rescan the complete descendant tree.
    for (CALayer *child in layer.sublayers) {
        if ([child.delegate isKindOfClass:UIView.class]) continue;
        accentExistingLayerTree(child);
    }
}

static void accentExistingView(UIView *view) {
    if (!view || isHomeView(view)) return;
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        UIColor *text = accentColorForAssignment(label.textColor, NO);
        if (text != label.textColor) label.textColor = text;
    }
    UIColor *tint = accentColorForAssignment(view.tintColor, NO);
    if (tint != view.tintColor) view.tintColor = tint;
    UIColor *background = accentColorForAssignment(view.backgroundColor, NO);
    if (background != view.backgroundColor) view.backgroundColor = background;
    accentExistingLayerTree(view.layer);
}

%hook UILabel
- (void)setTextColor:(UIColor *)color {
    %orig(accentColorForAssignment(color, isHomeView((UIView *)self)));
}
%end

%hook UIView
- (void)didMoveToWindow {
    %orig;
    accentExistingView(self);
}
- (void)setTintColor:(UIColor *)color {
    %orig(accentColorForAssignment(color, isHomeView(self)));
}
- (void)setBackgroundColor:(UIColor *)color {
    %orig(accentColorForAssignment(color, isHomeView(self)));
}
%end

%hook CAShapeLayer
- (void)setFillColor:(CGColorRef)color {
    CGColorRef changed = accentCGColorForAssignment(color, isHomeLayer(self));
    %orig(changed ?: color);
    if (changed) CGColorRelease(changed);
}
- (void)setStrokeColor:(CGColorRef)color {
    CGColorRef changed = accentCGColorForAssignment(color, isHomeLayer(self));
    %orig(changed ?: color);
    if (changed) CGColorRelease(changed);
}
%end

%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    CGColorRef changed = accentCGColorForAssignment(color, isHomeLayer(self));
    %orig(changed ?: color);
    if (changed) CGColorRelease(changed);
}
%end

%hook CAGradientLayer
- (void)setColors:(NSArray *)colors {
    if (!colors.count || isHomeLayer(self)) {
        %orig(colors);
        return;
    }
    NSMutableArray *mapped = nil;
    for (NSUInteger i = 0; i < colors.count; i++) {
        CGColorRef changed = accentCGColorForAssignment((__bridge CGColorRef)colors[i], NO);
        if (!changed) continue;
        if (!mapped) mapped = [colors mutableCopy];
        mapped[i] = (__bridge id)changed;
        CGColorRelease(changed);
    }
    %orig(mapped ?: colors);
}
%end


%ctor {
    if (!SGRedesignedUI()) return;
    sg_accent = chosen();
    %init;
    [NSNotificationCenter.defaultCenter addObserverForName:SGRAccentDidChangeNotification
                                                      object:nil
                                                       queue:NSOperationQueue.mainQueue
                                                  usingBlock:^(NSNotification *note) {
        #pragma unused(note)
        sg_accent = chosen();
    }];
}
