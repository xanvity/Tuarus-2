#import "Core/SGCore.h"
#import "SGRGlass.h"
#import "SGRTokens.h"
#import "Settings/SGPageStyle.h"

typedef NS_ENUM(NSInteger, SGRGlassMode) {
    SGRGlassModeGlass,
    SGRGlassModeBlur,
    SGRGlassModeSolid,
};

static SGRGlassMode glassMode(void) {
    if (SGRReduceTransparency()) return SGRGlassModeSolid;
    if (@available(iOS 26.0, *)) return SGRGlassModeGlass;
    return SGRGlassModeBlur;
}

static UIView *newShape(SGRGlassMode mode) {
    UIView *shape;
    switch (mode) {
        case SGRGlassModeGlass:
            shape = [[UIVisualEffectView alloc] initWithEffect:SGGlassInteractiveEffect()];
            break;
        case SGRGlassModeBlur:
            shape = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
            break;
        case SGRGlassModeSolid:
            shape = [UIView new];
            shape.backgroundColor = SGRSolidGlassFill();
            break;
    }
    shape.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    shape.userInteractionEnabled = NO;
    return shape;
}

// A restrained specular sweep gives custom UIKit glass controls a readable reflected edge.
// UIGlassEffect supplies the live material/refraction; this layer adds only a fixed studio-light
// catchlight, never a fake blur or an opaque white card.
static char kReflectionLayerKey;
static void applyReflectionFinish(UIView *shape, SGRGlassMode mode) {
    if (mode != SGRGlassModeGlass) return;
    if (@available(iOS 26.0, *)) {
        UIView *content = [shape isKindOfClass:UIVisualEffectView.class] ? ((UIVisualEffectView *)shape).contentView : shape;
        CAGradientLayer *reflection = objc_getAssociatedObject(shape, &kReflectionLayerKey);
        if (!reflection) {
            reflection = [CAGradientLayer layer];
            reflection.startPoint = CGPointMake(0.5, 0.0);
            reflection.endPoint = CGPointMake(0.5, 1.0);
            UIColor *themeAccent = SGGreen();
            reflection.colors = @[
                (id)[UIColor colorWithWhite:1 alpha:0.19].CGColor,
                (id)[UIColor colorWithWhite:1 alpha:0.075].CGColor,
                (id)[themeAccent colorWithAlphaComponent:0.10].CGColor,
                (id)[UIColor colorWithWhite:1 alpha:0.0].CGColor,
                (id)[UIColor colorWithWhite:1 alpha:0.035].CGColor
            ];
            reflection.locations = @[@0.0, @0.12, @0.44, @0.62, @1.0];
            reflection.masksToBounds = YES;
            objc_setAssociatedObject(shape, &kReflectionLayerKey, reflection, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [content.layer addSublayer:reflection];
        }
        reflection.frame = content.bounds;
        reflection.cornerRadius = MIN(content.bounds.size.width, content.bounds.size.height) * 0.5;
        shape.layer.borderWidth = 0.65;
        shape.layer.borderColor = [SGGreen() colorWithAlphaComponent:0.34].CGColor;
    }
}

#pragma mark - inside a control

static char kInsideModeKey, kFilmKey;

// The film that makes a shape prominent, inside the effect's own content view so the corners clip it.
static void keepFilm(UIView *shape, BOOL prominent, SGRGlassMode mode) {
    if (mode == SGRGlassModeSolid) {
        shape.backgroundColor = prominent ? [SGRSolidGlassFill() colorWithAlphaComponent:0.26] : SGRSolidGlassFill();
        return;
    }
    UIView *film = objc_getAssociatedObject(shape, &kFilmKey);
    if (!prominent) {
        film.hidden = YES;
        return;
    }
    UIView *content = [shape isKindOfClass:UIVisualEffectView.class] ? ((UIVisualEffectView *)shape).contentView : shape;
    if (!film) {
        film = [UIView new];
        film.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
        film.userInteractionEnabled = NO;
        film.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(shape, &kFilmKey, film, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    film.hidden = NO;
    if (film.superview != content) [content addSubview:film];
    if (!CGRectEqualToRect(film.frame, content.bounds)) {
        film.frame = content.bounds;
        film.layer.cornerRadius = MIN(content.bounds.size.width, content.bounds.size.height) / 2;
        film.layer.cornerCurve = kCACornerCurveContinuous;
    }
}

static UIView *glassInside(UIView *control, const void *key, CGSize size, BOOL capsule, BOOL prominent) {
    if (!control || !key) return nil;
    SGRGlassMode mode = glassMode();
    UIView *shape = objc_getAssociatedObject(control, key);
    if (shape && [objc_getAssociatedObject(shape, &kInsideModeKey) integerValue] != mode) {
        [shape removeFromSuperview];
        shape = nil;
    }
    if (!shape) {
        shape = newShape(mode);
        shape.accessibilityElementsHidden = YES;
        shape.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                               | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        objc_setAssociatedObject(shape, &kInsideModeKey, @(mode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(control, key, shape, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (shape.superview != control) [control addSubview:shape];
    if (control.subviews.firstObject != shape) [control insertSubview:shape atIndex:0];
    shape.hidden = size.width <= 0 || size.height <= 0;
    CGRect bounds = CGRectMake(0, 0, size.width, size.height);
    if (!CGRectEqualToRect(shape.bounds, bounds)) {
        shape.bounds = bounds;
        SGShapeGlass(shape, MIN(size.width, size.height) / 2, capsule);
    }
    keepFilm(shape, prominent, mode);
    applyReflectionFinish(shape, mode);
    CGPoint middle = CGPointMake(CGRectGetMidX(control.bounds), CGRectGetMidY(control.bounds));
    if (!CGPointEqualToPoint(shape.center, middle)) shape.center = middle;
    return shape;
}

UIView *SGRGlassInside(UIView *control, const void *key, CGFloat side) {
    return glassInside(control, key, CGSizeMake(side, side), YES, NO);
}

UIView *SGRGlassBehind(UIView *control, const void *key, CGFloat side) {
    if (!control || !control.superview || !key || side <= 0) return nil;
    SGRGlassMode mode = glassMode();
    UIView *shape = objc_getAssociatedObject(control, key);
    if (shape && [objc_getAssociatedObject(shape, &kInsideModeKey) integerValue] != mode) {
        [shape removeFromSuperview];
        shape = nil;
    }
    if (!shape) {
        shape = newShape(mode);
        shape.accessibilityElementsHidden = YES;
        shape.isAccessibilityElement = NO;
        objc_setAssociatedObject(shape, &kInsideModeKey, @(mode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(control, key, shape, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UIView *host = control.superview;
    if (shape.superview != host) [host insertSubview:shape belowSubview:control];
    else if ([host.subviews indexOfObject:shape] > [host.subviews indexOfObject:control]) {
        [host insertSubview:shape belowSubview:control];
    }

    CGRect controlRect = [control convertRect:control.bounds toView:host];
    CGFloat diameter = MIN(side, MIN(controlRect.size.width, controlRect.size.height));
    if (diameter <= 0) {
        shape.hidden = YES;
        return shape;
    }
    shape.hidden = NO;
    CGRect bounds = CGRectMake(0, 0, diameter, diameter);
    if (!CGRectEqualToRect(shape.bounds, bounds)) shape.bounds = bounds;
    SGShapeGlass(shape, diameter / 2, YES);
    applyReflectionFinish(shape, mode);
    shape.center = CGPointMake(CGRectGetMidX(controlRect), CGRectGetMidY(controlRect));
    return shape;
}

UIView *SGRGlassCapsuleInside(UIView *control, const void *key, CGSize size, BOOL prominent) {
    return glassInside(control, key, size, YES, prominent);
}

static UIVisualEffect *shapeEffect(SGRGlassMode mode) {
    switch (mode) {
        case SGRGlassModeGlass: return SGGlassInteractiveEffect();
        case SGRGlassModeBlur: return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark];
        case SGRGlassModeSolid: return nil;
    }
    return nil;
}

void SGRShowGlass(UIView *shape, BOOL shown) {
    if (!shape) return;
    if (![shape isKindOfClass:UIVisualEffectView.class]) {
        shape.alpha = shown ? 1 : 0;
        return;
    }
    ((UIVisualEffectView *)shape).effect = shown ? shapeEffect(glassMode()) : nil;
}
