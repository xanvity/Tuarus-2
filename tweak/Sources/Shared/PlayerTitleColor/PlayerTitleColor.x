#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "PlayerTitleColor.h"

static char kSGTitleGradientKey;
static char kSGTitleMaskKey;
static char kSGTitleOriginalColorKey;
static char kSGTitleEffectModeKey;

static __weak UIViewController *sg_playerInfoUnit;
static __weak UILabel *sg_playerTitleLabel;
static __weak UILabel *sg_nowPlayingBarTitleLabel;
static BOOL sg_settingTitleColor = NO;

static UIColor *sgSelectedTitleColor(void) {
    NSInteger rgb = SGInt(SGKeyPlayerTitleColor, 0xFFFFFF);
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0
                           green:((rgb >> 8) & 255) / 255.0
                            blue:(rgb & 255) / 255.0 alpha:1];
}

static BOOL sgViewIsInside(UIView *view, UIView *container) {
    if (!view || !container) return NO;
    for (UIView *cursor = view; cursor; cursor = cursor.superview) {
        if (cursor == container) return YES;
    }
    return NO;
}

static UILabel *sgFindLabelWithIdentifier(UIView *view, NSString *identifier) {
    if (!view || !identifier.length) return nil;

    if ([view isKindOfClass:UILabel.class] &&
        [((UILabel *)view).accessibilityIdentifier isEqualToString:identifier]) {
        return (UILabel *)view;
    }

    for (UIView *child in view.subviews) {
        UILabel *found = sgFindLabelWithIdentifier(child, identifier);
        if (found) return found;
    }

    return nil;
}

static UILabel *sgFindLabelMatchingText(UIView *view, NSArray<NSString *> *candidates) {
    if (!view || !candidates.count) return nil;

    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        NSString *text = label.text ?: @"";
        NSString *accessibility = label.accessibilityLabel ?: @"";

        for (NSString *candidate in candidates) {
            if (!candidate.length) continue;
            if ([text isEqualToString:candidate] ||
                [accessibility isEqualToString:candidate]) {
                return label;
            }
        }
    }

    for (UIView *child in view.subviews) {
        UILabel *found = sgFindLabelMatchingText(child, candidates);
        if (found) return found;
    }

    return nil;
}

static NSDictionary *sgCurrentTrackEdit(SPTPlayerTrack *track) {
    if (!track) return nil;

    NSDictionary *metadata =
        [track.metadata isKindOfClass:NSDictionary.class]
            ? track.metadata : nil;

    NSString *albumURI =
        [metadata[@"album_uri"] isKindOfClass:NSString.class]
            ? metadata[@"album_uri"] : nil;

    return SGTrackEditFor(SGURIString(track.URI), albumURI);
}

static UILabel *sgFindCurrentTitleLabel(UIView *host) {
    if (!host) return nil;

    // Prefer Spotify's real Now Playing title identifier. This keeps the artist,
    // add button, queue labels and repeated track names elsewhere untouched.
    UILabel *identified =
        sgFindLabelWithIdentifier(host, @"now-playing-title-label");
    if (identified) return identified;

    // Some Spotify builds omit the identifier. In that case, search only inside
    // InformationElementsUnit, never across every UILabel in the application.
    SPTPlayerTrack *track = SGPlayerState().track;
    if (!track) return nil;

    NSDictionary *edit = sgCurrentTrackEdit(track);
    NSString *editedTitle =
        [edit[@"title"] isKindOfClass:NSString.class] ? edit[@"title"] : nil;

    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (track.trackTitle.length) [candidates addObject:track.trackTitle];
    if (editedTitle.length && ![candidates containsObject:editedTitle]) {
        [candidates addObject:editedTitle];
    }

    return sgFindLabelMatchingText(host, candidates);
}

static void sgSetTitleTextColor(UILabel *label, UIColor *color) {
    if (!label || !color) return;

    sg_settingTitleColor = YES;
    label.textColor = color;
    sg_settingTitleColor = NO;
}

static void sgRemoveRainbow(UILabel *label) {
    if (!label) return;

    CAGradientLayer *gradient =
        objc_getAssociatedObject(label, &kSGTitleGradientKey);
    if (gradient) {
        gradient.mask = nil;
        [gradient removeFromSuperlayer];
    }

    objc_setAssociatedObject(label, &kSGTitleGradientKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(label, &kSGTitleMaskKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(label, &kSGTitleEffectModeKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void sgResetTitleLabel(UILabel *label) {
    if (!label) return;

    sgRemoveRainbow(label);

    UIColor *original =
        objc_getAssociatedObject(label, &kSGTitleOriginalColorKey);
    if (original) sgSetTitleTextColor(label, original);

    objc_setAssociatedObject(label, &kSGTitleOriginalColorKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static NSArray<UIColor *> *sgEffectPalette(NSInteger mode) {
    switch (mode) {
        case 2: return @[[UIColor colorWithRed:.95 green:.12 blue:1 alpha:1], [UIColor colorWithRed:.20 green:.55 blue:1 alpha:1], [UIColor colorWithRed:.05 green:.95 blue:.85 alpha:1], [UIColor colorWithRed:.95 green:.12 blue:1 alpha:1]];
        case 3: return @[[UIColor colorWithRed:.02 green:.25 blue:.75 alpha:1], [UIColor colorWithRed:0 green:.78 blue:.95 alpha:1], [UIColor colorWithRed:.20 green:.95 blue:.72 alpha:1], [UIColor colorWithRed:.02 green:.25 blue:.75 alpha:1]];
        case 4: return @[[UIColor colorWithRed:.98 green:.22 blue:.16 alpha:1], [UIColor colorWithRed:1 green:.52 blue:.12 alpha:1], [UIColor colorWithRed:.88 green:.16 blue:.48 alpha:1], [UIColor colorWithRed:.98 green:.22 blue:.16 alpha:1]];
        case 5: return @[[UIColor colorWithRed:.08 green:.35 blue:.55 alpha:1], [UIColor colorWithRed:.25 green:.95 blue:.68 alpha:1], [UIColor colorWithRed:.48 green:.35 blue:.95 alpha:1], [UIColor colorWithRed:.08 green:.35 blue:.55 alpha:1]];
        case 6: return @[[UIColor colorWithRed:.55 green:.02 blue:.02 alpha:1], [UIColor colorWithRed:1 green:.18 blue:.02 alpha:1], [UIColor colorWithRed:1 green:.72 blue:.05 alpha:1], [UIColor colorWithRed:.55 green:.02 blue:.02 alpha:1]];
        case 7: return @[[UIColor colorWithRed:.18 green:.55 blue:.95 alpha:1], [UIColor colorWithRed:.65 green:.92 blue:1 alpha:1], [UIColor colorWithRed:.92 green:.98 blue:1 alpha:1], [UIColor colorWithRed:.18 green:.55 blue:.95 alpha:1]];
        case 8: return @[[UIColor colorWithRed:1 green:.28 blue:.62 alpha:1], [UIColor colorWithRed:.72 green:.30 blue:1 alpha:1], [UIColor colorWithRed:.25 green:.70 blue:1 alpha:1], [UIColor colorWithRed:1 green:.28 blue:.62 alpha:1]];
        case 9: return @[[UIColor colorWithRed:.52 green:.27 blue:.04 alpha:1], [UIColor colorWithRed:1 green:.72 blue:.18 alpha:1], [UIColor colorWithRed:1 green:.94 blue:.62 alpha:1], [UIColor colorWithRed:.52 green:.27 blue:.04 alpha:1]];
        case 10: return @[[UIColor colorWithRed:.02 green:.28 blue:.12 alpha:1], [UIColor colorWithRed:.12 green:.85 blue:.35 alpha:1], [UIColor colorWithRed:.72 green:1 blue:.35 alpha:1], [UIColor colorWithRed:.02 green:.28 blue:.12 alpha:1]];
        case 11: return @[[UIColor colorWithRed:0 green:.95 blue:1 alpha:1], [UIColor colorWithRed:.95 green:0 blue:.75 alpha:1], [UIColor colorWithRed:.68 green:.95 blue:.05 alpha:1], [UIColor colorWithRed:0 green:.95 blue:1 alpha:1]];
        case 1:
        default: return @[[UIColor colorWithRed:1 green:.12 blue:.35 alpha:1], [UIColor colorWithRed:1 green:.68 blue:.12 alpha:1], [UIColor colorWithRed:.25 green:.95 blue:.48 alpha:1], [UIColor colorWithRed:.18 green:.62 blue:1 alpha:1], [UIColor colorWithRed:.72 green:.28 blue:1 alpha:1], [UIColor colorWithRed:1 green:.12 blue:.35 alpha:1]];
    }
}
static NSArray *sgCGColors(NSArray<UIColor *> *palette) {
    NSMutableArray *colors = [NSMutableArray arrayWithCapacity:palette.count];
    for (UIColor *color in palette) [colors addObject:(id)color.CGColor];
    return colors;
}
static NSArray *sgShiftedColors(NSArray<UIColor *> *palette, NSUInteger offset) {
    NSMutableArray *shifted = [NSMutableArray arrayWithCapacity:palette.count];
    for (NSUInteger i = 0; i < palette.count; i++) {
        UIColor *color = palette[(i + offset) % palette.count];
        [shifted addObject:(id)color.CGColor];
    }
    return shifted;
}
static void sgUpdateRainbow(UILabel *label) {
    if (!label || label.bounds.size.width < 1 || label.bounds.size.height < 1) return;
    NSInteger mode = SGInt(SGKeyPlayerTitleColorMode, 0);
    CAGradientLayer *gradient = objc_getAssociatedObject(label, &kSGTitleGradientKey);
    CATextLayer *mask = objc_getAssociatedObject(label, &kSGTitleMaskKey);
    NSNumber *oldMode = objc_getAssociatedObject(label, &kSGTitleEffectModeKey);
    if (!gradient) {
        gradient = [CAGradientLayer layer];
        gradient.startPoint = CGPointMake(0, .5);
        gradient.endPoint = CGPointMake(1, .5);
        [label.layer addSublayer:gradient];
        objc_setAssociatedObject(label, &kSGTitleGradientKey, gradient, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!oldMode || oldMode.integerValue != mode) {
        [gradient removeAnimationForKey:@"taurus.title.spectrum"];
        NSArray<UIColor *> *palette = sgEffectPalette(mode);
        gradient.colors = sgCGColors(palette);
        NSArray *base = sgCGColors(palette);
        NSArray *shiftOne = sgShiftedColors(palette, 1);
        NSArray *shiftTwo = sgShiftedColors(palette, 2 % palette.count);
        CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:@"colors"];
        animation.values = @[base, shiftOne, shiftTwo, base];
        animation.keyTimes = @[@0.0, @0.3333, @0.6667, @1.0];
        animation.timingFunctions = @[
            [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear],
            [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear],
            [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear]
        ];
        animation.duration = mode == 1 ? 7.0 : 5.5;
        animation.repeatCount = HUGE_VALF;
        animation.calculationMode = kCAAnimationLinear;
        animation.removedOnCompletion = NO;
        animation.fillMode = kCAFillModeBoth;
        [gradient addAnimation:animation forKey:@"taurus.title.spectrum"];
        objc_setAssociatedObject(label, &kSGTitleEffectModeKey, @(mode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!mask) {
        mask = [CATextLayer layer];
        gradient.mask = mask;
        objc_setAssociatedObject(label, &kSGTitleMaskKey, mask, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    gradient.frame = label.bounds;
    mask.frame = gradient.bounds;
    mask.contentsScale = UIScreen.mainScreen.scale;
    mask.string = label.text ?: @"";
    mask.fontSize = label.font.pointSize;
    mask.foregroundColor = UIColor.whiteColor.CGColor;
    mask.alignmentMode = label.textAlignment == NSTextAlignmentCenter ? kCAAlignmentCenter : (label.textAlignment == NSTextAlignmentRight ? kCAAlignmentRight : kCAAlignmentLeft);
    mask.wrapped = label.numberOfLines != 1;
    mask.truncationMode = label.lineBreakMode == NSLineBreakByTruncatingHead ? kCATruncationStart : (label.lineBreakMode == NSLineBreakByTruncatingMiddle ? kCATruncationMiddle : kCATruncationEnd);
    CTFontRef font = CTFontCreateWithName((__bridge CFStringRef)(label.font.fontName ?: @"HelveticaNeue"), label.font.pointSize, NULL);
    if (font) { mask.font = font; CFRelease(font); }
    [CATransaction commit];
}

static void sgApplyTitleStyle(UILabel *label) {
    if (!label) return;

    if (!objc_getAssociatedObject(label, &kSGTitleOriginalColorKey)) {
        objc_setAssociatedObject(label, &kSGTitleOriginalColorKey,
                                 label.textColor ?: UIColor.whiteColor,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    if (SGInt(SGKeyPlayerTitleColorMode, 0) > 0) {
        sgUpdateRainbow(label);
        sgSetTitleTextColor(label, UIColor.clearColor);
    } else {
        sgRemoveRainbow(label);
        sgSetTitleTextColor(label, sgSelectedTitleColor());
    }
}

void SGApplyPlayerTitleColorToLabel(UILabel *label) {
    if (label) sgApplyTitleStyle(label);
}

void SGTrackNowPlayingBarTitleLabel(UILabel *label) {
    if (!label) return;
    if (sg_nowPlayingBarTitleLabel != label) {
        sgResetTitleLabel(sg_nowPlayingBarTitleLabel);
        sg_nowPlayingBarTitleLabel = label;
    }
    sgApplyTitleStyle(label);
}

static void sgRefreshPlayerTitleColor(void) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            sgRefreshPlayerTitleColor();
        });
        return;
    }

    UIView *host = sg_playerInfoUnit.viewIfLoaded;
    UILabel *found = sgFindCurrentTitleLabel(host);

    if (sg_playerTitleLabel != found) {
        sgResetTitleLabel(sg_playerTitleLabel);
        sg_playerTitleLabel = found;
    }

    if (found) {
        sgApplyTitleStyle(found);
    }
}

static BOOL sgIsNativeNowPlayingTitleLabel(UILabel *label) {
    return label && [label.accessibilityIdentifier isEqualToString:@"now-playing-title-label"];
}

%hook UILabel

- (void)didMoveToWindow {
    %orig;
    // Spotify can recreate the native mini-player title during the upward
    // collapse/expand transition. Register it as soon as it enters a window.
    if (self.window && sgIsNativeNowPlayingTitleLabel((UILabel *)self)) {
        SGTrackNowPlayingBarTitleLabel((UILabel *)self);
    }
}

- (void)setAccessibilityIdentifier:(NSString *)identifier {
    %orig;
    if (self.window && [identifier isEqualToString:@"now-playing-title-label"]) {
        SGTrackNowPlayingBarTitleLabel((UILabel *)self);
    }
}

- (void)layoutSubviews {
    %orig;
    if (self == sg_playerTitleLabel || self == sg_nowPlayingBarTitleLabel) {
        sgApplyTitleStyle(self);
    }
}

- (void)setText:(NSString *)text {
    %orig;

    UIView *host = sg_playerInfoUnit.viewIfLoaded;
    if (sgIsNativeNowPlayingTitleLabel((UILabel *)self)) {
        SGTrackNowPlayingBarTitleLabel((UILabel *)self);
    } else if (self == sg_nowPlayingBarTitleLabel) {
        sgApplyTitleStyle((UILabel *)self);
    } else if (self == sg_playerTitleLabel || sgViewIsInside(self, host)) {
        sgRefreshPlayerTitleColor();
    }
}

- (void)setAttributedText:(NSAttributedString *)attributedText {
    %orig;

    UIView *host = sg_playerInfoUnit.viewIfLoaded;
    if (sgIsNativeNowPlayingTitleLabel((UILabel *)self)) {
        SGTrackNowPlayingBarTitleLabel((UILabel *)self);
    } else if (self == sg_nowPlayingBarTitleLabel) {
        sgApplyTitleStyle((UILabel *)self);
    } else if (self == sg_playerTitleLabel || sgViewIsInside(self, host)) {
        sgRefreshPlayerTitleColor();
    }
}

- (void)setTextColor:(UIColor *)color {
    if (sg_settingTitleColor) {
        %orig(color);
        return;
    }

    // Spotify can reconfigure the title label during the upward collapse/expand
    // pass before InformationElementsUnit receives its next layout callback. Do
    // not rely only on the previously cached weak label: resolve the live title
    // inside Spotify's title host before allowing its native white to overwrite
    // the Taurus effect.
    BOOL isCurrentTitle = (self == sg_playerTitleLabel || self == sg_nowPlayingBarTitleLabel ||
                           sgIsNativeNowPlayingTitleLabel((UILabel *)self));
    if (sgIsNativeNowPlayingTitleLabel((UILabel *)self)) sg_nowPlayingBarTitleLabel = (UILabel *)self;
    UIView *host = sg_playerInfoUnit.viewIfLoaded;
    if (!isCurrentTitle && host && sgViewIsInside(self, host)) {
        UILabel *current = sgFindCurrentTitleLabel(host);
        isCurrentTitle = (current == (UILabel *)self);
        if (isCurrentTitle) sg_playerTitleLabel = (UILabel *)self;
    }

    if (!isCurrentTitle) {
        %orig(color);
        return;
    }

    // Keep Spotify's latest native color for safe restoration if the label is reused.
    if (color) {
        objc_setAssociatedObject(self, &kSGTitleOriginalColorKey, color,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    UIColor *forced = SGInt(SGKeyPlayerTitleColorMode, 0) > 0
        ? UIColor.clearColor : sgSelectedTitleColor();
    %orig(forced);

    // Rebuild/resize the gradient mask immediately after Spotify changes the
    // native label color, rather than waiting for a later downward-scroll layout.
    sgApplyTitleStyle((UILabel *)self);
}

%end

%hook _TtC20NowPlaying_ModesImpl23InformationElementsUnit

- (void)viewDidLayoutSubviews {
    %orig;
    sg_playerInfoUnit = (UIViewController *)self;
    sgRefreshPlayerTitleColor();
}

%end

@interface SGPlayerTitleColorWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGPlayerTitleColorWatcher

- (void)playerStateDidChange:(SPTPlayerState *)state {
    (void)state;
    dispatch_async(dispatch_get_main_queue(), ^{
        sgRefreshPlayerTitleColor();
    });
}

@end

static SGPlayerTitleColorWatcher *sg_titleColorWatcher;

%ctor {
    %init;

    sg_titleColorWatcher = [SGPlayerTitleColorWatcher new];
    SGAddPlayerStateObserver(sg_titleColorWatcher);

    [NSNotificationCenter.defaultCenter
        addObserverForName:SGPlayerTitleColorDidChangeNotification
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
        (void)note;
        sgRefreshPlayerTitleColor();
    }];

    [NSNotificationCenter.defaultCenter
        addObserverForName:SGLocalFileEditsDidChangeNotification
                    object:nil
                     queue:NSOperationQueue.mainQueue
                usingBlock:^(NSNotification *note) {
        (void)note;
        sgRefreshPlayerTitleColor();
    }];

    SGRequireClasses(@[
        @"_TtC20NowPlaying_ModesImpl23InformationElementsUnit"
    ]);
}
