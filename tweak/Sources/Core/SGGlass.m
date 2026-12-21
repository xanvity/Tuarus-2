#import "SGGlass.h"
#import "SGRuntime.h"
#import <objc/message.h>

// UIKit exposes UIGlassEffect through init(style:), which is initWithStyle: in Objective-C.
// Resolve it dynamically so the tweak still loads on iOS versions that predate Liquid Glass.
static UIVisualEffect *newSystemGlassEffect(void) {
    if (@available(iOS 26.0, *)) {
        Class glassClass = NSClassFromString(@"UIGlassEffect");
        if (glassClass) {
            SEL clearSel = NSSelectorFromString(@"clearEffect");
            if ([glassClass respondsToSelector:clearSel]) {
                id effect = ((id (*)(id, SEL))objc_msgSend)(glassClass, clearSel);
                if ([effect isKindOfClass:UIVisualEffect.class]) return effect;
            }
            SEL regularSel = NSSelectorFromString(@"regularEffect");
            if ([glassClass respondsToSelector:regularSel]) {
                id effect = ((id (*)(id, SEL))objc_msgSend)(glassClass, regularSel);
                if ([effect isKindOfClass:UIVisualEffect.class]) return effect;
            }
            SEL initializer = NSSelectorFromString(@"initWithStyle:");
            if ([glassClass instancesRespondToSelector:initializer]) {
                id allocated = ((id (*)(id, SEL))objc_msgSend)(glassClass, @selector(alloc));
                id effect = ((id (*)(id, SEL, NSInteger))objc_msgSend)(allocated, initializer, 0);
                if ([effect isKindOfClass:UIVisualEffect.class]) return effect;
            }
        }
    }
    return nil;
}

UIVisualEffect *SGGlassEffect(void) {
    UIVisualEffect *effect = newSystemGlassEffect();
    if (effect) {
        SEL tintSel = NSSelectorFromString(@"setTintColor:");
        if ([effect respondsToSelector:tintSel]) {
            ((void (*)(id, SEL, id))objc_msgSend)(effect, tintSel, nil);
        }
        return effect;
    }
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterialDark];
}

// Interactive Liquid Glass gives touch-responsive highlights and material movement on controls.
// Non-control panes keep the standard, non-interactive material through SGGlassEffect().
UIVisualEffect *SGGlassInteractiveEffect(void) {
    UIVisualEffect *effect = SGGlassEffect();
    SEL setter = NSSelectorFromString(@"setInteractive:");
    if ([effect respondsToSelector:setter]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, setter, YES);
    }
    return effect;
}

static UIVisualEffectView *newPane(void) {
    UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:SGGlassEffect()];
    glass.userInteractionEnabled = NO;
    glass.layer.zPosition = -1;
    return glass;
}

UIVisualEffectView *SGGlassFor(UIView *host, const void *key) {
    UIVisualEffectView *glass = objc_getAssociatedObject(host, key);
    if (!glass) {
        glass = newPane();
        objc_setAssociatedObject(host, key, glass, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (glass.superview != host) [host insertSubview:glass atIndex:0];
    return glass;
}

static char kPanesKey;

UIVisualEffectView *SGGlassAt(UIView *host, NSUInteger index) {
    NSMutableArray<UIVisualEffectView *> *panes = objc_getAssociatedObject(host, &kPanesKey);
    if (!panes) {
        panes = [NSMutableArray array];
        objc_setAssociatedObject(host, &kPanesKey, panes, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    while (panes.count <= index) [panes addObject:newPane()];
    UIVisualEffectView *glass = panes[index];
    glass.hidden = NO;
    if (glass.superview != host) [host insertSubview:glass atIndex:0];
    return glass;
}

void SGHideGlassFrom(UIView *host, NSUInteger count) {
    NSArray<UIVisualEffectView *> *panes = objc_getAssociatedObject(host, &kPanesKey);
    for (NSUInteger i = count; i < panes.count; i++) panes[i].hidden = YES;
}

void SGShapeGlass(UIView *glass, CGFloat radius, BOOL capsule) {
    if (!glass) return;

    // Keep UIKit's layer mask as the reliable clipping boundary for every effect view.
    // cornerConfiguration improves the native iOS 26 glass silhouette, but must not be
    // allowed to disable clipping: some private Spotify-hosted effect views otherwise
    // render the material as a square even while their content appears rounded.
    CGFloat resolvedRadius = capsule ? glass.bounds.size.height / 2.0 : MAX(0, radius);
    glass.layer.cornerRadius = resolvedRadius;
    glass.layer.cornerCurve = kCACornerCurveContinuous;
    glass.clipsToBounds = YES;

    if (@available(iOS 26.0, *)) {
        Class config = NSClassFromString(@"UICornerConfiguration");
        Class cornerRadius = NSClassFromString(@"UICornerRadius");
        id shape = nil;
        if (config && [glass respondsToSelector:@selector(setCornerConfiguration:)]) {
            if (capsule && [config respondsToSelector:@selector(capsuleConfiguration)]) {
                shape = [config capsuleConfiguration];
            } else if ([config respondsToSelector:@selector(configurationWithUniformRadius:)]
                       && [cornerRadius respondsToSelector:@selector(fixedRadius:)]) {
                shape = [config configurationWithUniformRadius:[cornerRadius fixedRadius:resolvedRadius]];
            }
        }
        if (shape) [glass setCornerConfiguration:shape];
    }
}
