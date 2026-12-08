#import <QuartzCore/QuartzCore.h>
#import <CoreText/CoreText.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Settings/SGPageStyle.h"
#import "PlayerTitleColor.h"

static char kSGTitleGradientKey;
static char kSGTitleMaskKey;
static char kSGTitleOriginalColorKey;

static __weak UIViewController *sg_playerInfoUnit;
static __weak UILabel *sg_playerTitleLabel;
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

static NSArray *sgRainbowColors(void) {
    return @[
        (id)[UIColor colorWithRed:1 green:0.12 blue:0.35 alpha:1].CGColor,
        (id)[UIColor colorWithRed:1 green:0.68 blue:0.12 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.25 green:0.95 blue:0.48 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.18 green:0.62 blue:1 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.72 green:0.28 blue:1 alpha:1].CGColor,
        (id)[UIColor colorWithRed:1 green:0.12 blue:0.35 alpha:1].CGColor
    ];
}

static void sgUpdateRainbow(UILabel *label) {
    if (!label || label.bounds.size.width < 1 || label.bounds.size.height < 1) return;

    CAGradientLayer *gradient =
        objc_getAssociatedObject(label, &kSGTitleGradientKey);
    CATextLayer *mask =
        objc_getAssociatedObject(label, &kSGTitleMaskKey);

    if (!gradient) {
        gradient = [CAGradientLayer layer];
        gradient.colors = sgRainbowColors();
        gradient.startPoint = CGPointMake(0, 0.5);
        gradient.endPoint = CGPointMake(1, 0.5);
        [label.layer addSublayer:gradient];

        objc_setAssociatedObject(label, &kSGTitleGradientKey, gradient,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);

        CABasicAnimation *animation =
            [CABasicAnimation animationWithKeyPath:@"colors"];
        animation.fromValue = gradient.colors;
        animation.toValue = @[
            (id)[UIColor colorWithRed:0.18 green:0.62 blue:1 alpha:1].CGColor,
            (id)[UIColor colorWithRed:0.72 green:0.28 blue:1 alpha:1].CGColor,
            (id)[UIColor colorWithRed:1 green:0.12 blue:0.35 alpha:1].CGColor,
            (id)[UIColor colorWithRed:1 green:0.68 blue:0.12 alpha:1].CGColor,
            (id)[UIColor colorWithRed:0.25 green:0.95 blue:0.48 alpha:1].CGColor,
            (id)[UIColor colorWithRed:0.18 green:0.62 blue:1 alpha:1].CGColor
        ];
        animation.duration = 3.5;
        animation.autoreverses = YES;
        animation.repeatCount = HUGE_VALF;
        [gradient addAnimation:animation forKey:@"taurus.title.rainbow"];
    }

    if (!mask) {
        mask = [CATextLayer layer];
        gradient.mask = mask;
        objc_setAssociatedObject(label, &kSGTitleMaskKey, mask,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    gradient.frame = label.bounds;
    mask.frame = gradient.bounds;
    mask.contentsScale = UIScreen.mainScreen.scale;
    mask.string = label.text ?: @"";
    mask.fontSize = label.font.pointSize;
    mask.foregroundColor = UIColor.whiteColor.CGColor;
    mask.alignmentMode =
        label.textAlignment == NSTextAlignmentCenter ? kCAAlignmentCenter :
        (label.textAlignment == NSTextAlignmentRight ? kCAAlignmentRight :
                                                       kCAAlignmentLeft);
    mask.wrapped = label.numberOfLines != 1;
    mask.truncationMode =
        label.lineBreakMode == NSLineBreakByTruncatingHead ? kCATruncationStart :
        (label.lineBreakMode == NSLineBreakByTruncatingMiddle ? kCATruncationMiddle :
                                                               kCATruncationEnd);

    CTFontRef font = CTFontCreateWithName(
        (__bridge CFStringRef)(label.font.fontName ?: @"HelveticaNeue"),
        label.font.pointSize, NULL);
    if (font) {
        mask.font = font;
        CFRelease(font);
    }

    [CATransaction commit];
}

static void sgApplyTitleStyle(UILabel *label) {
    if (!label || label != sg_playerTitleLabel) return;

    if (!objc_getAssociatedObject(label, &kSGTitleOriginalColorKey)) {
        objc_setAssociatedObject(label, &kSGTitleOriginalColorKey,
                                 label.textColor ?: UIColor.whiteColor,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    NSInteger mode = SGInt(SGKeyPlayerTitleColorMode, 0);
    if (mode == 1) {
        sgUpdateRainbow(label);
        sgSetTitleTextColor(label, UIColor.clearColor);
    } else {
        sgRemoveRainbow(label);
        sgSetTitleTextColor(label, mode == 2 ? SGGreen() : sgSelectedTitleColor());
    }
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

%hook UILabel

- (void)layoutSubviews {
    %orig;
    if (self == sg_playerTitleLabel) {
        sgApplyTitleStyle(self);
    }
}

- (void)setText:(NSString *)text {
    %orig;

    UIView *host = sg_playerInfoUnit.viewIfLoaded;
    if (self == sg_playerTitleLabel || sgViewIsInside(self, host)) {
        sgRefreshPlayerTitleColor();
    }
}

- (void)setAttributedText:(NSAttributedString *)attributedText {
    %orig;

    UIView *host = sg_playerInfoUnit.viewIfLoaded;
    if (self == sg_playerTitleLabel || sgViewIsInside(self, host)) {
        sgRefreshPlayerTitleColor();
    }
}

- (void)setTextColor:(UIColor *)color {
    if (sg_settingTitleColor || self != sg_playerTitleLabel) {
        %orig(color);
        return;
    }

    // Remember Spotify's latest native color so a reused label can be restored
    // without being left transparent or tinted after it stops being the title.
    if (color) {
        objc_setAssociatedObject(self, &kSGTitleOriginalColorKey, color,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }

    NSInteger mode = SGInt(SGKeyPlayerTitleColorMode, 0);
    UIColor *forced = mode == 1 ? UIColor.clearColor
                    : mode == 2 ? SGGreen()
                                : sgSelectedTitleColor();
    %orig(forced);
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
