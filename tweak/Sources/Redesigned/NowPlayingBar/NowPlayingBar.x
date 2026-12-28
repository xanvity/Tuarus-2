#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Redesigned/Kit/SGRRepaint.h"
#import "Redesigned/Kit/SGRAccent.h"
#import "Redesigned/Kit/SGRTokens.h"
#import "Redesigned/Kit/SGRBridges.h"
#import "Redesigned/Kit/SGRRestyle.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Shared/Player/NowPlayingExtras.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/PlayerTitleColor/PlayerTitleColor.h"
#import "NowPlayingBar.h"
#import <objc/message.h>
#import <objc/runtime.h>

@interface NSObject (SGRTrackTitleFallback)
@property (nonatomic, readonly) NSString *trackTitle;
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) id URI;
@property (nonatomic, readonly) NSDictionary *metadata;
@property (nonatomic, readonly) double positionAsOfTimestamp;
@property (nonatomic, readonly) double position;
@property (nonatomic, readonly) double duration;
@property (nonatomic, readonly) BOOL isPaused;
@end

static const CGFloat kCardRadius = 24;
static char kGlassKey, kProgressViewKey, kProgressAlphaKey, kProgressHiddenKey, kArtworkLayoutKey;

static __weak UIVisualEffectView *sg_cardGlass;
static __weak UIView *sg_cardArtwork;
static __weak UIView *sg_cardContent;
static __weak UIView *sg_progressLine;
static __weak UIView *sg_miniProgressView;
static __weak UIViewController *sg_container;
static BOOL sg_docked;
static CGRect sg_dockRow;
static __weak UIView *sg_dockHost;
static NSTimer *sg_progressTimer;
static UIImage *sg_lastMiniCover;
static NSString *sg_lastMiniCoverURI;

static id sg_safePlayerState(void) {
    if (![NSThread isMainThread]) return nil;
    id state = SGPlayerState();
    if (!state || state == NSNull.null) return nil;
    return state;
}

static id sg_safeTrack(id state) {
    if (!state || ![state respondsToSelector:@selector(track)]) return nil;
    id track = [state track];
    if (!track || track == NSNull.null) return nil;
    return track;
}

static NSString *sg_safeTrackURI(id track) {
    if (!track || ![track respondsToSelector:@selector(URI)]) return nil;
    id rawURI = [track URI];
    if (!rawURI || rawURI == NSNull.null) return nil;
    return SGURIString(rawURI);
}

static NSDictionary *sg_safeMetadata(id track) {
    if (!track || ![track respondsToSelector:@selector(metadata)]) return nil;
    id meta = [track metadata];
    return [meta isKindOfClass:NSDictionary.class] ? (NSDictionary *)meta : nil;
}

static double sg_doubleSelector(id obj, SEL sel) {
    if (!obj || ![obj respondsToSelector:sel]) return 0;
    NSMethodSignature *sig = [obj methodSignatureForSelector:sel];
    if (!sig || sig.numberOfArguments != 2) return 0;
    const char *retType = sig.methodReturnType;
    if (!retType) return 0;
    NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
    [inv setSelector:sel];
    [inv setTarget:obj];
    [inv invoke];
    if (strcmp(retType, @encode(double)) == 0) {
        double val = 0;
        [inv getReturnValue:&val];
        return val;
    }
    if (strcmp(retType, @encode(float)) == 0) {
        float val = 0;
        [inv getReturnValue:&val];
        return (double)val;
    }
    if (strcmp(retType, @encode(NSInteger)) == 0) {
        NSInteger val = 0;
        [inv getReturnValue:&val];
        return (double)val;
    }
    if (strcmp(retType, @encode(NSUInteger)) == 0) {
        NSUInteger val = 0;
        [inv getReturnValue:&val];
        return (double)val;
    }
    return 0;
}

static BOOL progressBarEnabled(void) {
    id raw = [NSUserDefaults.standardUserDefaults objectForKey:SGRKeyNowPlayingProgressEnabled];
    return raw ? [raw boolValue] : YES;
}

static void sgr_hideStrayPlayingSongInView(UIView *root) {
    if (!root) return;
    SGForEachView(root, ^(UIView *sub) {
        if (![sub isKindOfClass:UILabel.class]) return;
        UILabel *label = (UILabel *)sub;
        if (![label.text isEqualToString:@"Playing Song"]) return;
        label.text = @"";
        label.attributedText = nil;
        label.hidden = YES;
        label.alpha = 0;
        label.accessibilityElementsHidden = YES;
        UIView *container = label.superview;
        for (NSInteger depth = 0; depth < 2 && container && container != root; depth++) {
            BOOL isCompactPill = container.bounds.size.height > 0 && container.bounds.size.height <= 48 &&
                                   container.bounds.size.width > 0 && container.bounds.size.width < root.bounds.size.width * 0.65;
            if (isCompactPill) {
                container.hidden = YES;
                container.alpha = 0;
                container.userInteractionEnabled = NO;
                container.accessibilityElementsHidden = YES;
            }
            container = container.superview;
        }
    });
}

CGRect SGRNowPlayingCardFrameIn(UIView *host, CGFloat *radius) {
    UIVisualEffectView *glass = sg_cardGlass;
    if (!glass || !glass.superview || !glass.window || !host || !host.window) return CGRectNull;
    if (radius) *radius = MIN(kCardRadius, glass.bounds.size.height / 2);
    return [host convertRect:glass.bounds fromView:glass];
}

CGRect SGRNowPlayingArtworkFrameIn(UIView *host) {
    UIView *artwork = sg_cardArtwork;
    if (!artwork || !artwork.superview || !artwork.window || !host || !host.window) return CGRectNull;
    return [host convertRect:artwork.bounds fromView:artwork];
}

static UIView *detectColoredCard(UIView *bar) {
    if (!bar) return nil;
    __block UIView *best = nil;
    __block CGFloat bestArea = 0;
    SGForEachView(bar, ^(UIView *v) {
        if ([v isKindOfClass:UIVisualEffectView.class] || SGKeepsColor(v) || !SGLooksLikeCard(v, v.layer.backgroundColor)) return;
        CGFloat area = v.bounds.size.width * v.bounds.size.height;
        if (area > bestArea) {
            bestArea = area;
            best = v;
        }
    });
    return best;
}

static CGRect contentBounds(UIView *bar, UIView *target) {
    if (!bar || !target) return CGRectNull;
    __block CGRect box = CGRectNull;
    SGForEachView(bar, ^(UIView *v) {
        if (v.hidden || v.alpha == 0) return;
        CGFloat width = v.bounds.size.width;
        BOOL content = ([v isKindOfClass:UIImageView.class] && width >= 20 && width <= 120) ||
                       [v isKindOfClass:UILabel.class] ||
                       ([v isKindOfClass:UIControl.class] && width <= 100);
        if (content) box = CGRectUnion(box, SGFrameIn(v, target));
    });
    return CGRectIsNull(box) ? box : CGRectInset(box, -10, -8);
}

static void roundView(UIView *view, CGFloat radius) {
    if (!view) return;
    view.layer.cornerRadius = radius;
    view.layer.cornerCurve = kCACornerCurveContinuous;
}

static CGFloat progressThickness(void) {
    if (!progressBarEnabled()) return 0;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    return [defaults objectForKey:SGRKeyNowPlayingProgressThickness] ? MIN(5, MAX(0, [defaults doubleForKey:SGRKeyNowPlayingProgressThickness])) : 2;
}

@interface SGRMiniProgressView : UIView
- (void)setProgress:(CGFloat)progress thickness:(CGFloat)thickness;
@end

@implementation SGRMiniProgressView {
    UIView *_track;
    UIView *_fill;
    CGFloat _progress;
    CGFloat _thickness;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.isAccessibilityElement = NO;
    self.clipsToBounds = YES;
    self.layer.masksToBounds = YES;
    _track = [UIView new];
    _track.backgroundColor = [UIColor colorWithWhite:1 alpha:0.24];
    _fill = [UIView new];
    _fill.backgroundColor = SGAppearanceModeStored() == SGAppearanceModeAppleMusic ? (SGRAccentColor() ?: [UIColor colorWithRed:0.98 green:0.14 blue:0.24 alpha:1]) : UIColor.whiteColor;
    [self addSubview:_track];
    [self addSubview:_fill];
    return self;
}

- (void)setProgress:(CGFloat)progress thickness:(CGFloat)thickness {
    _progress = MIN(1, MAX(0, progress));
    _thickness = MIN(5, MAX(0, thickness));
    BOOL visible = progressBarEnabled() && _thickness > 0;
    self.hidden = !visible;
    _track.hidden = !visible;
    _fill.hidden = !visible || _progress <= 0.001;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // Align the progress bar edge-to-edge across the card so it doesn't float short of the corners.
    CGFloat horizontalInset = 0;
    CGFloat width = MAX(0, self.bounds.size.width);
    CGFloat fillY = self.bounds.size.height - MAX(_thickness, 1.0);
    _track.frame = CGRectMake(horizontalInset, fillY, width, _thickness);
    _fill.frame = CGRectMake(horizontalInset, fillY, width * _progress, _thickness);
    _track.layer.cornerRadius = 0;
    _fill.layer.cornerRadius = 0;
}
@end

static BOOL isProgressLine(UIView *view, UIView *card) {
    if (!view || !card || view == card || !view.superview || !view.window || !card.window) return NO;

    // Never mistake Taurus's own progress track/fill for Spotify's original line.
    UIView *custom = objc_getAssociatedObject(card, &kProgressViewKey);
    if (custom && (view == custom || SGIsInside(view, custom))) return NO;

    CGSize size = view.bounds.size;
    if (size.height <= 0 || size.height > 10 || size.width < MAX(200, card.bounds.size.width * 0.7)) return NO;
    CGRect frame = [view convertRect:view.bounds toView:card];
    return CGRectGetMaxY(frame) >= card.bounds.size.height - 14;
}

static void restoreOriginalProgressLine(UIView *line) {
    if (!line) return;
    NSNumber *originalAlpha = objc_getAssociatedObject(line, &kProgressAlphaKey);
    NSNumber *originalHidden = objc_getAssociatedObject(line, &kProgressHiddenKey);
    if (originalHidden) line.hidden = originalHidden.boolValue;
    if (originalAlpha) line.alpha = originalAlpha.doubleValue;
}

static void updateMiniProgress(void) {
    if (![NSThread isMainThread]) return;
    UIView *line = sg_progressLine;
    UIView *custom = sg_miniProgressView;
    if (!custom || !custom.window) return;

    BOOL enabled = progressBarEnabled();
    BOOL transitioning = SGPlayerTransitionEnds() > 0;
    CGFloat thick = progressThickness();
    BOOL showCustom = enabled && !transitioning && thick > 0;

    // The higher line is Spotify's native progress view. Hide it completely while
    // Taurus's lower, inset line is active; restore its exact prior state for morphs
    // and whenever the custom progress option is disabled.
    if (line && line.window) {
        NSNumber *originalAlpha = objc_getAssociatedObject(line, &kProgressAlphaKey);
        NSNumber *originalHidden = objc_getAssociatedObject(line, &kProgressHiddenKey);
        if (originalHidden) line.hidden = showCustom ? YES : originalHidden.boolValue;
        if (originalAlpha) line.alpha = showCustom ? 0 : originalAlpha.doubleValue;
    }

    custom.hidden = !showCustom;
    if (!showCustom) return;

    id state = sg_safePlayerState();
    if (!state) {
        [(SGRMiniProgressView *)custom setProgress:0 thickness:thick];
        return;
    }
    BOOL isPaused = [state respondsToSelector:@selector(isPaused)] ? [state isPaused] : YES;
    double pos = isPaused ? sg_doubleSelector(state, @selector(positionAsOfTimestamp)) : sg_doubleSelector(state, @selector(position));
    double dur = sg_doubleSelector(state, @selector(duration));
    CGFloat progress = (dur > 0 && isfinite(pos) && isfinite(dur)) ? (CGFloat)(pos / dur) : 0;
    [(SGRMiniProgressView *)custom setProgress:progress thickness:thick];
}

static void ensureMiniProgress(UIView *card) {
    if (!card || !card.window) return;
    __block UIView *line = nil;
    SGForEachView(card, ^(UIView *view) {
        if (!line && isProgressLine(view, card)) line = view;
    });
    if (sg_progressLine && sg_progressLine != line) {
        restoreOriginalProgressLine(sg_progressLine);
    }
    sg_progressLine = line;
    if (line && !objc_getAssociatedObject(line, &kProgressAlphaKey)) {
        objc_setAssociatedObject(line, &kProgressAlphaKey, @(line.alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(line, &kProgressHiddenKey, @(line.hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    SGRMiniProgressView *progress = objc_getAssociatedObject(card, &kProgressViewKey);
    if (!progress) {
        progress = [[SGRMiniProgressView alloc] initWithFrame:CGRectZero];
        objc_setAssociatedObject(card, &kProgressViewKey, progress, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (progress.superview != card) [card addSubview:progress];
    [card bringSubviewToFront:progress];
    progress.frame = card.bounds;
    progress.clipsToBounds = YES;
    progress.layer.masksToBounds = YES;
    progress.layer.cornerRadius = MIN(kCardRadius, card.bounds.size.height / 2);
    progress.layer.cornerCurve = kCACornerCurveContinuous;
    sg_miniProgressView = progress;
    updateMiniProgress();
    if (!sg_progressTimer) {
        sg_progressTimer = [NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
            updateMiniProgress();
        }];
        [NSRunLoop.mainRunLoop addTimer:sg_progressTimer forMode:NSRunLoopCommonModes];
    }
}

static UIImage *customCardCover(void) {
    id state = sg_safePlayerState();
    id track = sg_safeTrack(state);
    NSString *uri = sg_safeTrackURI(track);
    if (!uri.length) return nil;
    NSDictionary *metadata = sg_safeMetadata(track);
    NSString *albumURI = [metadata[@"album_uri"] isKindOfClass:NSString.class] ? metadata[@"album_uri"] : nil;
    NSString *path = SGTrackArtworkCoverPath(SGTrackEditFor(uri, albumURI));
    return path.length ? [UIImage imageWithContentsOfFile:path] : nil;
}

static BOOL sg_isDeviceOrConnectText(NSString *text) {
    if (!text.length) return NO;
    return [text isEqualToString:@"HD 450BT"] || [text containsString:@"HD 450BT"] ||
           [text hasPrefix:@"Bluetooth"] || [text hasPrefix:@"\U0001F3A7"] ||
           [text containsString:@"Connect"] || [text containsString:@"Listening on"] ||
           [text containsString:@"Playing from"];
}

static BOOL sg_isConnectOrDeviceLabel(UILabel *label, UIView *card) {
    if (!label || !card) return NO;
    if (sg_isDeviceOrConnectText(label.text ?: @"")) return YES;
    for (UIView *v = label; v && v != card; v = v.superview) {
        NSString *cls = NSStringFromClass(v.class);
        if ([cls containsString:@"Connect"] || [cls containsString:@"Device"]) {
            return YES;
        }
    }
    return NO;
}

static __attribute__((unused)) void sg_setLabelTextClean(UILabel *label, NSString *value) {
    if (!label || !value.length) return;
    if (![label.text isEqualToString:value] || label.attributedText != nil) {
        label.attributedText = nil;
        label.text = value;
    }
}


static NSString *sg_resolvedTrackTitle(id track) {
    if (!track || track == NSNull.null) return @"";
    NSDictionary *metadata = sg_safeMetadata(track);
    NSString *albumURI = [metadata[@"album_uri"] isKindOfClass:NSString.class] ? metadata[@"album_uri"] : nil;
    NSString *uriStr = sg_safeTrackURI(track);
    NSDictionary *edit = uriStr.length ? SGTrackEditFor(uriStr, albumURI) : nil;
    NSString *edited = [edit[@"title"] isKindOfClass:NSString.class] ? edit[@"title"] : nil;
    if (edited.length) return edited;

    if ([track respondsToSelector:@selector(trackTitle)]) {
        id t = [track trackTitle];
        if ([t isKindOfClass:NSString.class] && [(NSString *)t length]) return (NSString *)t;
    }
    NSString *metaTitle = [metadata[@"title"] isKindOfClass:NSString.class] ? metadata[@"title"] : nil;
    if (metaTitle.length) return metaTitle;

    NSString *artistName = [metadata[@"artist_name"] isKindOfClass:NSString.class] ? metadata[@"artist_name"] : nil;
    if ([track respondsToSelector:@selector(name)]) {
        id n = [track name];
        if ([n isKindOfClass:NSString.class] && [(NSString *)n length]) {
            NSString *nameStr = (NSString *)n;
            if (!artistName.length || ![nameStr isEqualToString:artistName]) return nameStr;
        }
    }
    return @"";
}

static NSString *sg_resolvedTrackArtist(id track) {
    NSDictionary *metadata = sg_safeMetadata(track);
    NSString *artist = [metadata[@"artist_name"] isKindOfClass:NSString.class] ? metadata[@"artist_name"] : nil;
    if (artist.length) return artist;

    id names = metadata[@"artist_names"];
    if ([names isKindOfClass:NSArray.class]) {
        NSMutableArray<NSString *> *valid = [NSMutableArray array];
        for (id name in (NSArray *)names) if ([name isKindOfClass:NSString.class] && [name length]) [valid addObject:name];
        if (valid.count) return [valid componentsJoinedByString:@", "];
    }

    id artists = metadata[@"artists"];
    if ([artists isKindOfClass:NSArray.class]) {
        NSMutableArray<NSString *> *valid = [NSMutableArray array];
        for (id item in (NSArray *)artists) {
            NSString *name = [item isKindOfClass:NSDictionary.class] && [item[@"name"] isKindOfClass:NSString.class] ? item[@"name"] : nil;
            if (name.length) [valid addObject:name];
        }
        if (valid.count) return [valid componentsJoinedByString:@", "];
    }
    return @"";
}

static __attribute__((unused)) NSString *sg_resolvedTrackDisplayTitle(id track) {
    NSString *title = sg_resolvedTrackTitle(track);
    NSString *artist = sg_resolvedTrackArtist(track);
    if (!title.length) return artist;
    if (!artist.length) return title;
    return [NSString stringWithFormat:@"%@ • %@", title, artist];
}

static __attribute__((unused)) UILabel *sg_findTitleLabel(UIView *card, NSString *titleText) {
    if (!card) return nil;
    __block UILabel *identified = nil;
    NSMutableArray<UILabel *> *candidates = [NSMutableArray array];

    SGForEachView(card, ^(UIView *v) {
        if (![v isKindOfClass:UILabel.class] || !v.window) return;
        UILabel *lbl = (UILabel *)v;
        if ([lbl.accessibilityIdentifier isEqualToString:@"now-playing-title-label"]) {
            identified = lbl;
            return;
        }
        if (sg_isConnectOrDeviceLabel(lbl, card)) return;
        [candidates addObject:lbl];
    });

    if (identified) return identified;

    if (titleText.length) {
        for (UILabel *lbl in candidates) {
            if ([lbl.text isEqualToString:titleText]) {
                return lbl;
            }
        }
    }

    UILabel *largestFontLabel = nil;
    CGFloat maxPointSize = 0.0;
    for (UILabel *lbl in candidates) {
        if (lbl.hidden || lbl.alpha <= 0.01) continue;
        CGFloat pt = lbl.font.pointSize;
        if (pt > maxPointSize) {
            maxPointSize = pt;
            largestFontLabel = lbl;
        }
    }
    return largestFontLabel;
}

static void restyleCardContent(UIView *card) {
    if (!card || !card.window || !SGIsInside(card, sgr_nowPlayingRoot)) return;
    sg_cardContent = card;
    // The native card is only used as a geometry/artwork source. Taurus draws
    // the visible title in SGRMiniPlayer in both expanded and docked states.
    UIImage *customCover = customCardCover();
    if (customCover) {
        SGForEachView(card, ^(UIView *v) {
        if (![v isKindOfClass:UIImageView.class]) return;
        UIImage *image = ((UIImageView *)v).image;
        CGSize size = v.bounds.size;
        BOOL squareArtwork = image && !image.isSymbolImage &&
                             size.width >= 20 && size.width <= 120 &&
                             fabs(size.width - size.height) < 1;
        if (!squareArtwork) return;
        CGFloat radius = SGFlag(SGRKeyNowPlayingRoundedArtwork, NO) ? MIN(9, size.width * 0.22) : size.width / 2;
        UIView *outer = v;
        for (UIView *u = v; u && u != card && fabs(u.bounds.size.width - size.width) < 1 &&
             fabs(u.bounds.size.height - size.height) < 1; u = u.superview) {
            roundView(u, radius);
            u.clipsToBounds = YES;
            outer = u;
        }
        sg_cardArtwork = outer;
        if (!objc_getAssociatedObject(outer, &kArtworkLayoutKey)) {
            objc_setAssociatedObject(outer, &kArtworkLayoutKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            __weak UIView *weakArtwork = outer;
            SGRObserveLayout(outer, ^(UIView *laidOut) {
                UIView *artwork = weakArtwork ?: laidOut;
                CGSize current = artwork.bounds.size;
                CGFloat side = MIN(current.width, current.height);
                if (side < 20 || fabs(current.width - current.height) >= 1) return;
                CGFloat currentRadius = SGFlag(SGRKeyNowPlayingRoundedArtwork, NO) ? MIN(9, side * 0.22) : side / 2;
                roundView(artwork, currentRadius);
                artwork.clipsToBounds = YES;
            });
        }
    });
    }
    ensureMiniProgress(card);
}

#pragma mark - docked beside the tab bar's buttons

static const CGFloat kPillHeight = 48, kPillInset = 4, kPillGap = 10, kToggleWidth = 44;

@interface SGRMiniPlayer : UIVisualEffectView
@property (nonatomic, readonly) UIImageView *cover;
@property (nonatomic, readonly) UILabel *title;
@property (nonatomic, readonly) UIView *titleClip;
@property (nonatomic, readonly) UILabel *artist;
@property (nonatomic, readonly) UIButton *toggle;
@property (nonatomic, readonly) UIButton *open;
@property (nonatomic) BOOL paused;

- (void)showTitle:(NSString *)title artist:(NSString *)artist cover:(UIImage *)cover paused:(BOOL)paused;
- (void)resumeMarquee;
@end

static void openPlayer(void);
static void togglePlayback(void);

@implementation SGRMiniPlayer {
    NSString *_marqueeKey;
    NSString *_trackTitle;
    NSString *_trackArtist;
}

- (instancetype)init {
    UIVisualEffect *effect = SGGlassEffect();
    if ([effect respondsToSelector:@selector(setInteractive:)]) ((void (*)(id, SEL, BOOL))objc_msgSend)(effect, @selector(setInteractive:), YES);
    if (!(self = [super initWithEffect:effect])) return nil;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    SGShapeGlass(self, kPillHeight / 2, YES);
    self.clipsToBounds = YES;
    _open = [UIButton buttonWithType:UIButtonTypeCustom];
    [_open addTarget:self action:@selector(opened) forControlEvents:UIControlEventTouchUpInside];
    _open.accessibilityTraits = UIAccessibilityTraitButton;
    [self.contentView addSubview:_open];
    _cover = [UIImageView new];
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.clipsToBounds = YES;
    _cover.backgroundColor = UIColor.clearColor;
    _cover.userInteractionEnabled = NO;
    [self.contentView addSubview:_cover];
    _titleClip = [UIView new];
    _titleClip.clipsToBounds = YES;
    _titleClip.userInteractionEnabled = NO;
    [self.contentView addSubview:_titleClip];
    _title = [UILabel new];
    _title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _title.textColor = SGRPrimary();
    _title.lineBreakMode = NSLineBreakByTruncatingTail;
    _title.numberOfLines = 1;
    _title.userInteractionEnabled = NO;
    [_titleClip addSubview:_title];
    // Register the mini-player title with the shared title-effects engine.
    // This keeps animated styles alive when the pill docks, expands, or refreshes its text.
    SGSetNowPlayingBarTitleHost(self.contentView);
    SGTrackNowPlayingBarTitleLabel(_title);
    _artist = [UILabel new];
    _artist.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
    _artist.textColor = [UIColor colorWithWhite:1 alpha:0.82];
    _artist.lineBreakMode = NSLineBreakByTruncatingTail;
    _artist.numberOfLines = 1;
    _artist.hidden = YES;
    _artist.userInteractionEnabled = NO;
    [self.contentView addSubview:_artist];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(resumeMarquee) name:UIApplicationDidBecomeActiveNotification object:nil];
    _toggle = [UIButton buttonWithType:UIButtonTypeCustom];
    _toggle.tintColor = SGRPrimary();
    [_toggle addTarget:self action:@selector(toggled) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:_toggle];
    [self setPaused:YES];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    BOOL expanded = bounds.size.height > 56;
    CGFloat side = expanded ? MIN(52, MAX(0, bounds.size.height - 20)) : bounds.size.height - 2 * kPillInset;
    _open.frame = bounds;
    BOOL appleMusic = SGAppearanceModeStored() == SGAppearanceModeAppleMusic;
    BOOL rounded = SGFlag(SGRKeyNowPlayingRoundedArtwork, NO) || appleMusic;
    // Keep artwork aligned symmetrically on the left edge of the pill/card.
    CGFloat coverX = expanded ? 12 : MAX(kPillInset, (bounds.size.height - side) / 2);
    CGFloat coverY = (bounds.size.height - side) / 2;
    _cover.frame = CGRectMake(coverX, coverY, side, side);
    _cover.layer.cornerRadius = rounded ? (appleMusic ? 7.0 : MIN(9, side * 0.22)) : side / 2;
    _cover.layer.cornerCurve = kCACornerCurveContinuous;
    CGFloat toggleWidth = MIN(expanded ? 48 : kToggleWidth, bounds.size.width / 3);
    _toggle.frame = CGRectMake(bounds.size.width - toggleWidth - (expanded ? 8 : 6), 0, toggleWidth, bounds.size.height);
    CGFloat left = CGRectGetMaxX(_cover.frame) + (expanded ? 12 : kPillGap);
    CGFloat textWidth = MAX(0, CGRectGetMinX(_toggle.frame) - (expanded ? 12 : kPillGap) - left);
    // Keep the title on the visual centerline in the pill. In the expanded
    // card, center the title/artist pair as one block rather than pinning it high.
    CGFloat titleHeight = 22;
    CGFloat titleY = expanded ? (bounds.size.height - 41) / 2 : (bounds.size.height - titleHeight) / 2;
    _titleClip.frame = CGRectMake(left, titleY, textWidth, titleHeight);
    _artist.hidden = !expanded;
    _artist.frame = expanded ? CGRectMake(left, titleY + 23, textWidth, 18) : CGRectZero;
    NSString *displayTitle = _trackTitle ?: @"";
    if (!expanded) {
        NSString *title = _trackTitle ?: @"";
        NSString *artist = _trackArtist ?: @"";
        displayTitle = title.length && artist.length ? [NSString stringWithFormat:@"%@ • %@", title, artist] : (title.length ? title : artist);
    }
    if (![_title.text isEqualToString:displayTitle]) _title.text = displayTitle;
    if (![_artist.text isEqualToString:_trackArtist ?: @""]) _artist.text = _trackArtist ?: @"";
    CGFloat radius = expanded ? MIN(20, bounds.size.height / 2) : bounds.size.height / 2;
    SGShapeGlass(self, radius, !expanded);
    roundView(self, radius);
    [self layoutTitle];
    SGTrackNowPlayingBarTitleLabel(_title);
    if (sg_miniProgressView) sg_miniProgressView.frame = self.bounds;
}

static const CGFloat kMarqueeSpeed = 32, kMarqueePause = 1.4, kMarqueeFade = 18;

- (void)layoutTitle {
    CGFloat clip = _titleClip.bounds.size.width, height = _titleClip.bounds.size.height;
    CGFloat text = ceil([(_title.text ?: @"") sizeWithAttributes:@{NSFontAttributeName: _title.font}].width);
    BOOL overflows = text > clip + 0.5 && clip > 0;
    BOOL moves = overflows && !UIAccessibilityIsReduceMotionEnabled();
    CGRect frame = CGRectMake(0, 0, moves ? text : clip, height);
    NSString *key = [NSString stringWithFormat:@"%@|%.1f|%d", _title.text ?: @"", clip, moves];
    if (!CGRectEqualToRect(_title.frame, frame)) _title.frame = frame;
    BOOL running = [_title.layer animationForKey:@"marquee"] != nil;
    if ([key isEqualToString:_marqueeKey] && running == moves) return;
    _marqueeKey = key;
    [_title.layer removeAnimationForKey:@"marquee"];
    if (moves && clip > kMarqueeFade) {
        CAGradientLayer *mask = [CAGradientLayer layer];
        mask.frame = _titleClip.bounds;
        mask.startPoint = CGPointMake(0, 0.5);
        mask.endPoint = CGPointMake(1, 0.5);
        mask.colors = @[(id)UIColor.blackColor.CGColor, (id)UIColor.blackColor.CGColor, (id)UIColor.clearColor.CGColor];
        mask.locations = @[@0, @(MAX(0.5, 1 - kMarqueeFade / clip)), @1];
        _titleClip.layer.mask = mask;
    } else {
        _titleClip.layer.mask = nil;
    }
    if (!moves) return;
    CGFloat travel = text - clip + kMarqueeFade / 2;
    CGFloat run = travel / kMarqueeSpeed, total = 2 * kMarqueePause + 2 * run;
    CAKeyframeAnimation *slide = [CAKeyframeAnimation animationWithKeyPath:@"transform.translation.x"];
    slide.values = @[@0, @0, @(-travel), @(-travel), @0];
    slide.keyTimes = @[@0, @(kMarqueePause / total), @((kMarqueePause + run) / total), @((2 * kMarqueePause + run) / total), @1];
    slide.timingFunctions = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionLinear],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
    ];
    slide.duration = total;
    slide.repeatCount = HUGE_VALF;
    slide.removedOnCompletion = NO;
    [_title.layer addAnimation:slide forKey:@"marquee"];
}

- (void)resumeMarquee {
    _marqueeKey = nil;
    [self setNeedsLayout];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)setPaused:(BOOL)paused {
    _paused = paused;
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightSemibold];
    UIImage *glyph = [UIImage systemImageNamed:paused ? @"play.fill" : @"pause.fill" withConfiguration:config];
    if (_toggle.currentImage != glyph) [_toggle setImage:glyph forState:UIControlStateNormal];
    _toggle.accessibilityLabel = paused ? @"Play" : @"Pause";
}

- (void)showTitle:(NSString *)title artist:(NSString *)artist cover:(UIImage *)cover paused:(BOOL)paused {
    _trackTitle = [title copy] ?: @"";
    _trackArtist = [artist copy] ?: @"";
    _open.accessibilityLabel = _trackTitle.length ? _trackTitle : _trackArtist;
    [self setNeedsLayout];
    if (_cover.image != cover) _cover.image = cover;
    if (_paused != paused) {
        [UIView transitionWithView:_toggle duration:SGRReduceMotion() ? 0 : 0.15 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
            [self setPaused:paused];
        } completion:nil];
    }
}

- (void)opened { openPlayer(); }
- (void)toggled { togglePlayback(); }
@end

static SGRMiniPlayer *sg_mini;
static UIView *sg_miniTouchHost;
static void refreshMini(void);

static SGRMiniPlayer *miniPlayer(void) {
    if (!sg_mini) {
        sg_mini = [SGRMiniPlayer new];
        sg_mini.alpha = 0;
        sg_mini.userInteractionEnabled = NO;
    }
    return sg_mini;
}

static UIImage *cardCover(void) {
    if (!sg_cardArtwork || !sg_cardArtwork.window) return nil;
    __block UIImage *image = nil;
    SGForEachView(sg_cardArtwork, ^(UIView *v) {
        if (!image && [v isKindOfClass:UIImageView.class]) image = ((UIImageView *)v).image;
    });
    return image;
}

static UIImage *currentCover(void) {
    id state = sg_safePlayerState();
    id track = sg_safeTrack(state);
    NSString *uri = sg_safeTrackURI(track);
    UIImage *custom = customCardCover();
    if (custom) {
        sg_lastMiniCover = custom;
        sg_lastMiniCoverURI = [uri copy];
        return custom;
    }
    NSString *artworkTrack = nil;
    UIImage *artwork = SGRNowPlayingArtwork(&artworkTrack, NULL);
    if (artwork && uri.length && [artworkTrack isEqualToString:uri]) {
        sg_lastMiniCover = artwork;
        sg_lastMiniCoverURI = [uri copy];
        return artwork;
    }
    UIImage *visible = cardCover();
    if (visible) {
        sg_lastMiniCover = visible;
        sg_lastMiniCoverURI = [uri copy];
        return visible;
    }
    // Spotify temporarily detaches/clears the artwork view during the bar's collapse animation.
    // Keep the last real cover for this same track rather than flashing an empty grey tile.
    return uri.length && [uri isEqualToString:sg_lastMiniCoverURI] ? sg_lastMiniCover : nil;
}

static BOOL hasTrack(void) {
    id state = sg_safePlayerState();
    id track = sg_safeTrack(state);
    return sg_resolvedTrackTitle(track).length > 0;
}

void SGRNowPlayingBarRefresh(void) {
    if (![NSThread isMainThread]) return;
    if (sg_cardContent && sg_cardContent.window && SGIsInside(sg_cardContent, sgr_nowPlayingRoot)) restyleCardContent(sg_cardContent);
    if (sg_miniProgressView && sg_mini && sg_miniProgressView.superview != sg_mini.contentView) [sg_mini.contentView addSubview:sg_miniProgressView];
    updateMiniProgress();
    [sg_mini setNeedsLayout];
    [sg_mini layoutIfNeeded];
    refreshMini();
}

BOOL SGRNowPlayingAvailable(void) {
    return hasTrack();
}

static void refreshMini(void) {
    if (![NSThread isMainThread]) return;
    SGRMiniPlayer *mini = sg_mini;
    if (!mini) return;
    id state = sg_safePlayerState();
    id track = sg_safeTrack(state);
    BOOL isPaused = (state && [state respondsToSelector:@selector(isPaused)]) ? [state isPaused] : YES;
    [mini showTitle:sg_resolvedTrackTitle(track) artist:sg_resolvedTrackArtist(track) cover:currentCover() paused:isPaused];
}

static void togglePlayback(void) {
    id player = SGKaraokePlayer();
    if (!player || player == NSNull.null) return;
    id state = sg_safePlayerState();
    BOOL isPaused = (state && [state respondsToSelector:@selector(isPaused)]) ? [state isPaused] : YES;
    if (isPaused) {
        if ([player respondsToSelector:@selector(resume:)]) [player resume:nil];
    } else {
        if ([player respondsToSelector:@selector(pause:)]) [player pause:nil];
    }
}

static BOOL sg_fireOpenInTree(UIView *root, UIView *stop) {
    if (!root || !root.window) return NO;
    if (SGRFireTapRecognizers(root)) return YES;
    for (UIView *sub in root.subviews) {
        if (sub.hidden || sub.alpha <= 0.01) continue;
        if (sg_fireOpenInTree(sub, stop)) return YES;
    }
    if ([root isKindOfClass:UIControl.class]) {
        UIControl *control = (UIControl *)root;
        if (control.enabled && control.allTargets.count > 0) {
            [control sendActionsForControlEvents:UIControlEventTouchUpInside];
            return YES;
        }
    }
    return NO;
}

static void openPlayer(void) {
    UIViewController *containerVC = sg_container;
    UIView *stop = containerVC.viewIfLoaded;
    SGRMiniPlayer *mini = sg_mini;
    CGFloat previousAlpha = stop ? stop.alpha : 1;
    BOOL previousInteraction = stop ? stop.userInteractionEnabled : YES;
    BOOL previousHidden = stop ? stop.hidden : NO;

    // While Taurus draws the card, Spotify's original bar is hidden and has
    // interaction disabled. Bring it back for the native tap action so Spotify
    // can perform its own player-opening transition.
    if (stop && mini && mini.alpha > 0.01) {
        stop.hidden = NO;
        stop.alpha = 1;
        stop.userInteractionEnabled = YES;
        [stop setNeedsLayout];
        [stop layoutIfNeeded];
    }

    UIView *card = sgr_nowPlayingCard ?: sg_cardArtwork;
    BOOL fired = card ? SGRFireTapRecognizersInTree(card) : NO;

    // Spotify may attach its open-player recognizer to the card's wrapper rather
    // than the painted card itself. Check each ancestor directly, up to the bar.
    for (UIView *v = card.superview; !fired && v; v = v.superview) {
        if (!v.window) break;
        if (SGRFireTapRecognizers(v)) fired = YES;
        if (v == stop) break;
    }

    // Fallback when the tab bar is expanded: search the NowPlayingBar container
    // subtree for any remaining open-player recognizer or control.
    if (!fired && stop) {
        fired = sg_fireOpenInTree(stop, stop);
    }

    if (!fired) {
        if (stop) {
            stop.hidden = previousHidden;
            stop.alpha = previousAlpha;
            stop.userInteractionEnabled = previousInteraction;
        }
        if (mini) {
            mini.alpha = 1;
            mini.userInteractionEnabled = YES;
        }
        SGLog(@"now playing pill: no native tap recognizer found to open the player");
    }
}

@interface SGRMiniPlayerWatcher : NSObject <SGPlayerStateObserver>
@end

static NSUInteger sg_miniRefreshGeneration, sg_miniTrackGeneration;
static NSString *sg_miniTrackURI;

@implementation SGRMiniPlayerWatcher

- (void)playerStateDidChange:(SPTPlayerState *)state {
    NSUInteger refreshGeneration = ++sg_miniRefreshGeneration;
    id track = sg_safeTrack(state);
    NSString *trackURI = sg_safeTrackURI(track) ?: @"";
    BOOL trackChanged = ![trackURI isEqualToString:(sg_miniTrackURI ?: @"")];
    if (trackChanged) {
        sg_miniTrackURI = [trackURI copy];
        sg_miniTrackGeneration++;
    }
    NSUInteger generation = sg_miniTrackGeneration;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (refreshGeneration != sg_miniRefreshGeneration) return;
        if (!hasTrack() && SGRTabBarMinimized()) SGRSetTabBarMinimized(NO, YES);
        refreshMini();
    });
    if (!trackChanged) return;
    for (NSNumber *delay in @[@0.3, @1, @2.5]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (generation == sg_miniTrackGeneration) refreshMini();
        });
    }
}
@end

static SGRMiniPlayerWatcher *sg_miniWatcher;
static id sg_artworkObserver;

// Keep the touch host in the nearest ancestor that can contain the expanded card.
// Choosing the highest ancestor promotes the floating pill above unrelated screens
// (including the full player) because that ancestor can outlive the tab-bar page.
static UIView *miniTouchRoot(UIView *host, CGRect target, CGRect *targetInRoot) {
    // The mini-player must live in the NowPlayingBar container, not in an
    // intermediate tab-bar/layout view that can be detached during scrolling.
    // This container is stable across the dock/undock transition and remains
    // underneath the full player, so the pill cannot float over that screen.
    UIView *root = sg_container.viewIfLoaded;
    if (!root || !root.window || !SGIsInside(host, root)) root = host;
    CGRect converted = [host convertRect:target toView:root];
    if (targetInRoot) *targetInRoot = converted;
    return root;
}

static void applyDock(BOOL animated) {
    if (![NSThread isMainThread]) return;
    UIView *view = sg_container.viewIfLoaded;
    UIView *host = sg_dockHost;
    UIVisualEffectView *glass = sg_cardGlass;
    if (!view || !view.window || !host || !host.window || !glass || glass.superview != view) return;
    BOOL docked = sg_docked && hasTrack();
    BOOL useTaurusPlayer = hasTrack();
    SGRMiniPlayer *mini = miniPlayer();
    refreshMini();

    CGRect card = [host convertRect:glass.bounds fromView:glass];
    CGRect row = [host convertRect:sg_dockRow fromView:nil];
    CGRect pill = CGRectMake(row.origin.x, CGRectGetMidY(row) - kPillHeight / 2, row.size.width, kPillHeight);
    CGRect target = docked ? pill : card;
    CGRect targetInRoot = CGRectZero;
    UIView *touchRoot = miniTouchRoot(host, target, &targetInRoot);

    if (!sg_miniTouchHost) {
        sg_miniTouchHost = [UIView new];
        sg_miniTouchHost.backgroundColor = UIColor.clearColor;
        sg_miniTouchHost.opaque = NO;
        sg_miniTouchHost.clipsToBounds = NO;
    }
    if (sg_miniTouchHost.superview != touchRoot) {
        UIView *oldRoot = sg_miniTouchHost.superview;
        CGRect startingFrame = oldRoot
            ? [oldRoot convertRect:sg_miniTouchHost.frame toView:touchRoot]
            : targetInRoot;
        [sg_miniTouchHost removeFromSuperview];
        [touchRoot addSubview:sg_miniTouchHost];
        sg_miniTouchHost.frame = startingFrame;
    }
    if (mini.superview != sg_miniTouchHost) [sg_miniTouchHost addSubview:mini];
    if (touchRoot.subviews.lastObject != sg_miniTouchHost) [touchRoot bringSubviewToFront:sg_miniTouchHost];

    CGFloat pillAlpha = useTaurusPlayer ? 1 : 0, cardAlpha = useTaurusPlayer ? 0 : 1;
    BOOL settled = CGRectEqualToRect(sg_miniTouchHost.frame, targetInRoot)
        && CGRectEqualToRect(mini.frame, sg_miniTouchHost.bounds)
        && mini.alpha == pillAlpha && view.alpha == cardAlpha;
    mini.userInteractionEnabled = useTaurusPlayer;
    sg_miniTouchHost.userInteractionEnabled = useTaurusPlayer;
    view.userInteractionEnabled = useTaurusPlayer ? YES : NO;
    if (sg_miniProgressView && sg_miniProgressView.superview != mini.contentView) [mini.contentView addSubview:sg_miniProgressView];
    if (settled) return;

    if (mini.alpha < 0.01 && docked) [mini resumeMarquee];

    void (^apply)(void) = ^{
        sg_miniTouchHost.frame = targetInRoot;
        mini.frame = sg_miniTouchHost.bounds;
        [mini layoutIfNeeded];
        mini.alpha = pillAlpha;
        view.alpha = cardAlpha;
    };
    if (!animated) {
        [UIView performWithoutAnimation:apply];
        return;
    }
    [UIView animateWithDuration:0.5 delay:0 usingSpringWithDamping:1 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:apply completion:nil];
}

void SGRDockNowPlayingCard(BOOL docked, CGRect row, UIView *host, BOOL animated) {
    sg_docked = docked;
    if (docked) sg_dockRow = row;
    if (host) sg_dockHost = host;
    applyDock(animated && !UIAccessibilityIsReduceMotionEnabled());
}

static void styleNowPlayingBar(UIViewController *container) {
    if (![NSThread isMainThread] || !container || !container.isViewLoaded || !container.view.window) return;
    UIViewController *barVC = container.childViewControllers.firstObject;
    UIView *bar = barVC.viewIfLoaded ?: container.view;
    if (!bar) return;
    sgr_nowPlayingRoot = bar;
    sg_container = container;
    UIView *card = sgr_nowPlayingCard;
    if (!card || !card.window || !SGIsInside(card, bar)) card = sgr_nowPlayingCard = detectColoredCard(bar);
    container.view.layer.backgroundColor = NULL;
    SGStripBackgrounds(bar);
    sgr_hideStrayPlayingSongInView(container.view);
    CGRect frame = card ? SGFrameIn(card, container.view) : contentBounds(bar, container.view);
    if (CGRectIsNull(frame)) return;
    frame.size.height = MIN(frame.size.height, 80);
    if (frame.size.height < 30 || frame.size.width < 100) return;
    CGFloat radius = SGAppearanceModeStored() == SGAppearanceModeAppleMusic ? MIN(18, frame.size.height / 2) : MIN(kCardRadius, frame.size.height / 2);
    if (card) {
        roundView(card, radius);
    }
    restyleCardContent(card ?: bar);
    UIVisualEffectView *glass = SGGlassFor(container.view, &kGlassKey);
    if (!glass) return;
    if (glass.overrideUserInterfaceStyle != UIUserInterfaceStyleUnspecified) glass.overrideUserInterfaceStyle = UIUserInterfaceStyleUnspecified;
    sg_cardGlass = glass;
    glass.frame = frame;
    SGShapeGlass(glass, radius, NO);
    applyDock(NO);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SGLog(@"now playing card %@ at %@ (bar %@, container %@)", card.class, NSStringFromCGRect(frame), NSStringFromCGRect(bar.frame), NSStringFromCGRect(container.view.bounds));
    });
}

%hook _TtC18NowPlaying_BarImpl36NowPlayingBarContainerViewController
- (void)viewDidLayoutSubviews {
    %orig;
    styleNowPlayingBar((UIViewController *)self);
}
%end

%hook _TtC18NowPlaying_BarImpl27NowPlayingBarViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIViewController *parent = ((UIViewController *)self).parentViewController;
    if (parent && [NSStringFromClass(parent.class) containsString:@"NowPlayingBarContainer"]) styleNowPlayingBar(parent);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    [NSNotificationCenter.defaultCenter addObserverForName:SGPlayerTitleColorDidChangeNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:^(NSNotification *note) {
        (void)note;
        SGRNowPlayingBarRefresh();
    }];
    %init;
    [NSNotificationCenter.defaultCenter addObserverForName:SGPlayerTransitionNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        updateMiniProgress();
    }];
    sg_miniWatcher = [SGRMiniPlayerWatcher new];
    SGAddPlayerStateObserver(sg_miniWatcher);
    [NSNotificationCenter.defaultCenter addObserverForName:SGLocalFileEditsDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        refreshMini();
        dispatch_async(dispatch_get_main_queue(), ^{
            refreshMini();
        });
    }];
    sg_artworkObserver = [NSNotificationCenter.defaultCenter addObserverForName:SGRNowPlayingArtworkDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
        id state = sg_safePlayerState();
        id track = sg_safeTrack(state);
        NSString *trackURI = sg_safeTrackURI(track);
        if (trackURI.length && [note.userInfo[@"trackURI"] isEqualToString:trackURI]) refreshMini();
    }];
    SGRequireClasses(@[
        @"_TtC18NowPlaying_BarImpl36NowPlayingBarContainerViewController",
        @"_TtC18NowPlaying_BarImpl27NowPlayingBarViewController",
    ]);
}