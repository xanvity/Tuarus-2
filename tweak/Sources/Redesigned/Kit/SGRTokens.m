#import <CoreText/SFNTLayoutTypes.h>
#import <math.h>
#import "Core/SGCore.h"
#import "SGRTokens.h"
#import "SGRAccent.h"

const CGFloat SGRSideMargin = 16;
const CGFloat SGRGrid = 8;
const CGFloat SGRRadiusArtwork = 12;
const CGFloat SGRRadiusCard = 16;
const CGFloat SGRRadiusCover = 8;
const CGFloat SGRRadiusThumb = 6;
const CGFloat SGRGlassCircleSize = 44;
const CGFloat SGRActionHeight = 48;
const CGFloat SGRActionSpacing = 12;
const CGFloat SGRGlassSpacing = 16;
const NSTimeInterval SGRCrossfade = 0.35;

// A layout spring settles in about this long without overshooting; a press gives a little back.
static const NSTimeInterval kLayoutDuration = 0.45, kPressDuration = 0.32;
// A tap bringing something back answers a touch slower and with a little bounce; something leaving goes quickly.
static const NSTimeInterval kRespondDuration = 0.4, kExitDuration = 0.26;
static const CGFloat kPressDamping = 0.62, kRespondDamping = 0.78, kExitDamping = 1;
static NSMutableSet<UIViewPropertyAnimator *> *sg_runningAnimators;

UIColor *SGRPrimary(void) { return UIColor.whiteColor; }
UIColor *SGRSecondary(void) { return [UIColor colorWithWhite:1 alpha:SGRIncreaseContrast() ? 0.80 : 0.65]; }
UIColor *SGRTertiary(void) { return [UIColor colorWithWhite:1 alpha:SGRIncreaseContrast() ? 0.60 : 0.40]; }
// Read per call: the accent is stored as it is picked, and the colour row reads it the same way.
UIColor *SGRAccent(void) { return SGRAccentColor() ?: [UIColor colorWithRed:0x1E / 255.0 green:0xD7 / 255.0 blue:0x60 / 255.0 alpha:1]; }

NSInteger SGRAccentRGB(void) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![SGRAccent() getRed:&r green:&g blue:&b alpha:&a]) return -1;
    return ((NSInteger)lround(r * 255) << 16) | ((NSInteger)lround(g * 255) << 8) | (NSInteger)lround(b * 255);
}

NSString *const SGRPlainCheckIdentifier = @"sg.plaincheck";
UIColor *SGRNeutralField(void) { return [UIColor colorWithRed:0x12 / 255.0 green:0x12 / 255.0 blue:0x12 / 255.0 alpha:1]; }
UIColor *SGRSolidGlassFill(void) { return [UIColor colorWithWhite:1 alpha:0.16]; }
UIColor *SGRHairline(void) { return [UIColor colorWithWhite:1 alpha:SGRIncreaseContrast() ? 0.20 : 0.12]; }

// 12% towards white keeps a card on a black field clear of the greys SGRAmoled.x turns black.
UIColor *SGRElevated(UIColor *field) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![field getRed:&r green:&g blue:&b alpha:&a]) return [UIColor colorWithWhite:1 alpha:0.08];
    CGFloat lift = 0.12;
    return [UIColor colorWithRed:r + (1 - r) * lift green:g + (1 - g) * lift blue:b + (1 - b) * lift alpha:1];
}

UIFont *SGRFont(UIFontTextStyle style, UIFontWeight weight, UIContentSizeCategory largest) {
    UIContentSizeCategory current = UIApplication.sharedApplication.preferredContentSizeCategory;
    if (largest && UIContentSizeCategoryCompareToCategory(current, largest) == NSOrderedDescending) current = largest;
    UITraitCollection *traits = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:current];
    CGFloat size = [UIFont preferredFontForTextStyle:style compatibleWithTraitCollection:traits].pointSize;
    return [UIFont systemFontOfSize:size weight:weight];
}

UIFont *SGRMonospacedDigitsFont(UIFont *font) {
    if (!font) return nil;
    NSArray *features = @[@{UIFontFeatureTypeIdentifierKey: @(kNumberSpacingType), UIFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)}];
    UIFontDescriptor *descriptor = [font.fontDescriptor fontDescriptorByAddingAttributes:@{UIFontDescriptorFeatureSettingsAttribute: features}];
    return [UIFont fontWithDescriptor:descriptor size:font.pointSize];
}

BOOL SGRReduceMotion(void) { return UIAccessibilityIsReduceMotionEnabled(); }
BOOL SGRReduceTransparency(void) { return UIAccessibilityIsReduceTransparencyEnabled(); }
BOOL SGRIncreaseContrast(void) { return UIAccessibilityDarkerSystemColorsEnabled(); }

static NSTimeInterval durationForMotion(SGRMotion motion) {
    switch (motion) {
        case SGRMotionLayout: return kLayoutDuration;
        case SGRMotionPress: return kPressDuration;
        case SGRMotionFade: return SGRCrossfade;
        case SGRMotionRespond: return kRespondDuration;
        case SGRMotionExit: return kExitDuration;
    }
    return SGRCrossfade;
}

static id<UITimingCurveProvider> timingForMotion(SGRMotion motion) {
    switch (motion) {
        case SGRMotionLayout:
            return [[UISpringTimingParameters alloc] initWithDampingRatio:1 initialVelocity:CGVectorMake(0, 0)];
        case SGRMotionPress:
            return [[UISpringTimingParameters alloc] initWithDampingRatio:kPressDamping initialVelocity:CGVectorMake(0, 0)];
        case SGRMotionFade:
            return [[UICubicTimingParameters alloc] initWithAnimationCurve:UIViewAnimationCurveEaseInOut];
        case SGRMotionRespond:
            return [[UISpringTimingParameters alloc] initWithDampingRatio:kRespondDamping initialVelocity:CGVectorMake(0, 0)];
        case SGRMotionExit:
            return [[UISpringTimingParameters alloc] initWithDampingRatio:kExitDamping initialVelocity:CGVectorMake(0, 0)];
    }
    return [[UICubicTimingParameters alloc] initWithAnimationCurve:UIViewAnimationCurveEaseInOut];
}

UIViewPropertyAnimator *SGRPropertyAnimator(SGRMotion motion, void (^animations)(void)) {
    if (!animations) return nil;
    if ((motion != SGRMotionFade && SGRReduceMotion()) || !UIView.areAnimationsEnabled) {
        [UIView performWithoutAnimation:animations];
        return nil;
    }

    UIViewPropertyAnimator *animator =
        [[UIViewPropertyAnimator alloc] initWithDuration:durationForMotion(motion)
                                       timingParameters:timingForMotion(motion)];
    [animator addAnimations:animations];
    return animator;
}

void SGRAnimate(SGRMotion motion, void (^animations)(void), void (^completion)(BOOL finished)) {
    if (!animations) return;
    UIViewPropertyAnimator *animator = SGRPropertyAnimator(motion, animations);
    if (!animator) {
        if (completion) completion(YES);
        return;
    }
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sg_runningAnimators = [NSMutableSet set]; });
    [sg_runningAnimators addObject:animator];
    __weak UIViewPropertyAnimator *weakAnimator = animator;
    [animator addCompletion:^(UIViewAnimatingPosition position) {
        if (completion) completion(position == UIViewAnimatingPositionEnd);
        UIViewPropertyAnimator *finished = weakAnimator;
        if (finished) [sg_runningAnimators removeObject:finished];
    }];
    [animator startAnimation];
}

void SGRAnimateLayout(UIView *host, void (^animations)(void), void (^completion)(BOOL finished)) {
    void (^move)(void) = ^{
        if (animations) animations();
        [host layoutIfNeeded];
    };
    SGRAnimate(SGRMotionLayout, move, completion);
}
