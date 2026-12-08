#import <UIKit/UIGestureRecognizerSubclass.h>
#import "Core/SGCore.h"
#import "Core/SGUIMode.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Kit/SGRGlass.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Player.h"

static const CGFloat kSkipGlyphSize = 32;
static CGFloat playGlyphSize(void) {
    return SGAppearanceModeStored() == SGAppearanceModeAppleMusic ? 50.0 : 44.0;
}
static const NSTimeInterval kTapTrust = 0.6;

static char kPreviousKey, kNextKey, kPlayKey, kGlyphKey, kTakeKey, kRemainingKey, kAddToKey, kShuffleKey, kRepeatKey;
static char kSkipGlassKey, kPlayGlassKey, kShuffleGlassKey, kRepeatGlassKey;
static __weak UIView *sg_playView;
static __weak UIButton *sg_playButton;
static CFTimeInterval sg_tappedUntil;
static BOOL sg_tappedPaused;
static BOOL sg_hasTappedState;
static __weak SGRGlyphView *sg_playGlyph;
static __weak UIView *sg_controlsHost;
static __weak UIView *sg_informationHost;

void SGRPlayerVanish(UIView *view) {
    if (!view) return;
    if (view.alpha != 0) view.alpha = 0;
    view.userInteractionEnabled = NO;
    view.accessibilityElementsHidden = YES;
}

static void logMissing(NSString *what) {
    static NSMutableSet<NSString *> *logged;
    if (!logged) logged = [NSMutableSet set];
    if ([logged containsObject:what]) return;
    [logged addObject:what];
    SGLog(@"redesign player: %@ not found, left as Spotify's", what);
}

static SGRGlyphView *glyphFor(UIView *owner, NSString *symbol, CGFloat size) {
    SGRGlyphView *glyph = objc_getAssociatedObject(owner, &kGlyphKey);
    if (!glyph) {
        glyph = [[SGRGlyphView alloc] initWithSymbol:symbol pointSize:size weight:UIImageSymbolWeightRegular];
        objc_setAssociatedObject(owner, &kGlyphKey, glyph, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    glyph.userInteractionEnabled = NO;
    return glyph;
}

static void keepOnTop(UIView *view, UIView *host) {
    if (!view || !host) return;
    if (view.superview != host) {
        view.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin
                              | UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
        [host addSubview:view];
    } else if (host.subviews.lastObject != view) {
        [host bringSubviewToFront:view];
    }
    view.hidden = NO;
    view.userInteractionEnabled = NO;
    view.center = CGPointMake(CGRectGetMidX(host.bounds), CGRectGetMidY(host.bounds));
}

static BOOL pointOnPlayControl(UIView *reference, CGPoint pointInReference) {
    for (UIView *target in @[sg_playButton ?: (id)NSNull.null, sg_playView ?: (id)NSNull.null]) {
        if (![target isKindOfClass:UIView.class]) continue;
        UIView *view = (UIView *)target;
        if (!view.window || view.hidden || view.alpha < 0.01) continue;
        CGPoint pt = [view convertPoint:pointInReference fromView:reference];
        if (CGRectContainsPoint(CGRectInset(view.bounds, -12, -12), pt)) return YES;
    }
    return NO;
}

// MARK: - Taurus playback feature cards
// These are real layered card surfaces, not a tint applied to Spotify's controls.
// Spotify's original UIControls remain above the surfaces and keep their actions.
@interface SGRPlaybackFeatureCard : UIView
@property(nonatomic,strong) CAGradientLayer *baseGradient;
@property(nonatomic,strong) CAGradientLayer *ambientGlow;
@property(nonatomic,strong) CAShapeLayer *outline;
@property(nonatomic,strong) UIView *orb;
@property(nonatomic,strong) NSString *styleKey;
- (void)refresh;
@end

@implementation SGRPlaybackFeatureCard
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.backgroundColor = UIColor.clearColor;
    self.layer.cornerRadius = 22.0;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
    self.baseGradient = [CAGradientLayer layer];
    self.baseGradient.startPoint = CGPointMake(0, 0);
    self.baseGradient.endPoint = CGPointMake(1, 1);
    [self.layer addSublayer:self.baseGradient];
    self.ambientGlow = [CAGradientLayer layer];
    self.ambientGlow.type = kCAGradientLayerRadial;
    self.ambientGlow.startPoint = CGPointMake(0.5, 0.5);
    self.ambientGlow.endPoint = CGPointMake(1, 1);
    [self.layer addSublayer:self.ambientGlow];
    self.orb = [UIView new];
    self.orb.userInteractionEnabled = NO;
    self.orb.layer.cornerRadius = 48;
    self.orb.layer.shadowRadius = 34;
    self.orb.layer.shadowOffset = CGSizeZero;
    [self addSubview:self.orb];
    self.outline = [CAShapeLayer layer];
    self.outline.fillColor = UIColor.clearColor.CGColor;
    self.outline.lineWidth = 0.85;
    [self.layer addSublayer:self.outline];
    [self refresh];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.baseGradient.frame = self.bounds;
    self.ambientGlow.frame = self.bounds;
    self.orb.frame = CGRectMake(CGRectGetWidth(self.bounds)-88, -42, 112, 112);
    self.orb.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:self.orb.bounds].CGPath;
    self.outline.frame = self.bounds;
    self.outline.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(self.bounds, 0.5, 0.5)
                                                  cornerRadius:22.0].CGPath;
}
- (void)refresh {
    UIColor *accent = SGRAccentColor() ?: SGRPrimary();
    UIColor *deep = [UIColor colorWithRed:0.035 green:0.050 blue:0.052 alpha:1];
    UIColor *surface = [UIColor colorWithRed:0.075 green:0.090 blue:0.092 alpha:1];
    self.baseGradient.colors = @[(id)surface.CGColor, (id)deep.CGColor, (id)[UIColor colorWithRed:0.025 green:0.032 blue:0.038 alpha:1].CGColor];
    self.baseGradient.locations = @[@0, @0.58, @1];
    self.ambientGlow.colors = @[(id)[accent colorWithAlphaComponent:0.22].CGColor, (id)[accent colorWithAlphaComponent:0.0].CGColor];
    self.ambientGlow.locations = @[@0, @1];
    self.orb.backgroundColor = [accent colorWithAlphaComponent:0.12];
    self.orb.layer.shadowColor = accent.CGColor;
    self.outline.strokeColor = [UIColor colorWithWhite:1 alpha:0.105].CGColor;
    if (UIAccessibilityIsReduceMotionEnabled() || !UIView.areAnimationsEnabled) {
        [self.orb.layer removeAnimationForKey:@"taurus.playback.cardPulse"];
        self.orb.alpha = 0.72;
    } else if (![self.orb.layer animationForKey:@"taurus.playback.cardPulse"]) {
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @0.42;
        pulse.toValue = @0.88;
        pulse.duration = 3.6;
        pulse.autoreverses = YES;
        pulse.repeatCount = HUGE_VALF;
        pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.orb.layer addAnimation:pulse forKey:@"taurus.playback.cardPulse"];
    }
}
@end

static char kSGRPlaybackCardKey;
static void SGRInstallPlaybackCard(UIView *host, NSString *identity, CGFloat inset) {
    if (!host || !host.window || host.bounds.size.width < 100 || host.bounds.size.height < 28) return;
    SGRPlaybackFeatureCard *card = objc_getAssociatedObject(host, &kSGRPlaybackCardKey);
    if (!card) {
        card = [[SGRPlaybackFeatureCard alloc] initWithFrame:CGRectZero];
        card.accessibilityElementsHidden = YES;
        card.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        objc_setAssociatedObject(host, &kSGRPlaybackCardKey, card, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [host insertSubview:card atIndex:0];
    }
    card.frame = CGRectInset(host.bounds, inset, 2.0);
    [card refresh];
    [host sendSubviewToBack:card];
}


#pragma mark - previous and next
static void skipGlyph(UIView *host, NSString *identifier, const void *findKey, NSString *symbol) {
    UIView *button = SGRFindByIdentifier(host, identifier, findKey);
    UIView *content = button.subviews.firstObject;
    if (!content) {
        logMissing(identifier);
        return;
    }
    SGRInstallPlaybackCard(button, @"skip", 0.0);
    CGFloat glassSide = MIN(SGRGlassCircleSize, MIN(content.bounds.size.width, content.bounds.size.height));
    SGRGlassBehind(button, &kSkipGlassKey, glassSide);
    static Class icon;
    if (!icon) icon = NSClassFromString(@"SPTEncoreIconView");
    SGRGlyphView *glyph = glyphFor(button, symbol, kSkipGlyphSize);
    SGForEachView(content, ^(UIView *view) {
        if (view != glyph && [view isKindOfClass:icon]) SGRPlayerVanish(view);
    });
    keepOnTop(glyph, content);
}

#pragma mark - play

static BOOL spinnerShowing(UIButton *button) {
    if (!button) return NO;
    for (UIView *sub in button.subviews) {
        if (!sub.hidden && sub.alpha > 0.01 && [NSStringFromClass(sub.class) containsString:@"SpinnerView"]) return YES;
    }
    return NO;
}

static NSString *symbolFor(BOOL paused) {
    return paused ? @"play.fill" : @"pause.fill";
}

static BOOL resolvedPausedState(SPTPlayerState *state, BOOL honorTapWindow) {
    CFTimeInterval now = CACurrentMediaTime();
    if (honorTapWindow && sg_hasTappedState && now < sg_tappedUntil) {
        if (state && state.isPaused == sg_tappedPaused) {
            sg_tappedUntil = 0;
            sg_hasTappedState = NO;
            return state.isPaused;
        }
        return sg_tappedPaused;
    }
    if (now >= sg_tappedUntil) {
        sg_tappedUntil = 0;
        sg_hasTappedState = NO;
    }
    if (state) return state.isPaused;
    if (sg_hasTappedState) return sg_tappedPaused;
    return NO;
}

static void syncPlayGlyph(BOOL animated, BOOL honorTapWindow) {
    SGRGlyphView *glyph = sg_playGlyph;
    if (!glyph) return;

    SPTPlayerState *state = SGPlayerState();
    CGFloat targetAlpha = spinnerShowing(sg_playButton) ? 0.0 : 1.0;
    glyph.hidden = NO;
    if (fabs(glyph.alpha - targetAlpha) > 0.01) {
        glyph.alpha = targetAlpha;
    }

    BOOL paused = resolvedPausedState(state, honorTapWindow);
    NSString *targetSymbol = symbolFor(paused);
    if (![glyph.symbol isEqualToString:targetSymbol] || !glyph.image) {
        [glyph setSymbol:targetSymbol animated:animated force:YES];
    }
    if (sg_playButton && glyph.superview == sg_playButton && sg_playButton.subviews.lastObject != glyph) {
        [sg_playButton bringSubviewToFront:glyph];
    }
}

static void playTapped(void) {
    SGRGlyphView *glyph = sg_playGlyph;
    SPTPlayerState *state = SGPlayerState();
    BOOL currentPaused;
    if (CACurrentMediaTime() < sg_tappedUntil && sg_hasTappedState) {
        currentPaused = sg_tappedPaused;
    } else if (state) {
        currentPaused = state.isPaused;
    } else if (glyph) {
        currentPaused = [glyph.symbol isEqualToString:@"play.fill"];
    } else {
        currentPaused = NO;
    }

    sg_tappedPaused = !currentPaused;
    sg_hasTappedState = YES;
    sg_tappedUntil = CACurrentMediaTime() + kTapTrust;

    if (glyph) {
        glyph.hidden = NO;
        if (glyph.alpha < 0.01) glyph.alpha = 1.0;
        [glyph setSymbol:symbolFor(sg_tappedPaused) animated:YES force:YES];
        if (sg_playButton && glyph.superview == sg_playButton && sg_playButton.subviews.lastObject != glyph) {
            [sg_playButton bringSubviewToFront:glyph];
        }
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kTapTrust * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (CACurrentMediaTime() >= sg_tappedUntil) {
            sg_tappedUntil = 0;
            sg_hasTappedState = NO;
            syncPlayGlyph(YES, NO);
        }
    });
}

static void playGlyph(UIView *host) {
    UIView *play = SGRFindByIdentifier(host, @"SPTNowPlayingPlayButton", &kPlayKey);
    if (!play) {
        logMissing(@"SPTNowPlayingPlayButton");
        return;
    }

    UIButton *button = nil;
    for (UIView *sub in play.subviews) {
        if ([sub isKindOfClass:UIButton.class]) {
            button = (UIButton *)sub;
            break;
        }
    }
    if (!button) {
        logMissing(@"the play button's UIButton");
        return;
    }

    UIImageView *disc = nil;
    for (UIView *sub in button.subviews) {
        if ([sub isKindOfClass:UIImageView.class] && CGSizeEqualToSize(sub.bounds.size, button.bounds.size)) {
            disc = (UIImageView *)sub;
            break;
        }
    }
    if (!disc) {
        logMissing(@"the play button's disc");
        return;
    }
    SGRSuppress(disc);

    SGRInstallPlaybackCard(button, @"play-pause", 0.0);
    CGFloat glassSide = MIN(56.0, MIN(button.bounds.size.width, button.bounds.size.height));
    SGRGlassBehind(button, &kPlayGlassKey, glassSide);

    for (UIView *sub in play.subviews) {
        if (object_getClass(sub) != UIView.class) continue;
        for (UIView *image in sub.subviews) {
            if ([image isKindOfClass:UIImageView.class]) SGRSuppress(image);
        }
    }

    SPTPlayerState *state = SGPlayerState();
    SGRGlyphView *glyph = glyphFor(play, symbolFor(resolvedPausedState(state, YES)), playGlyphSize());
    keepOnTop(glyph, button);
    sg_playView = play;
    sg_playButton = button;
    sg_playGlyph = glyph;

    syncPlayGlyph(NO, YES);
}

static BOOL appleMusicControlSelected(UIView *view) {
    return [view isKindOfClass:UIControl.class] && ((UIControl *)view).selected;
}

static void appleMusicFavoriteStar(UIView *host) {
    if (SGAppearanceModeStored() != SGAppearanceModeAppleMusic || !host) return;
    UIView *button = SGRFindByIdentifier(host, @"Components.UI.AddToButton", &kAddToKey);
    if (!button) {
        logMissing(@"Components.UI.AddToButton");
        return;
    }

    static Class icon, lottie;
    if (!icon) icon = NSClassFromString(@"SPTEncoreIconView");
    if (!lottie) lottie = NSClassFromString(@"Lottie.LottieAnimationView");
    SGForEachView(button, ^(UIView *view) {
        if (view == button || [view isKindOfClass:SGRGlyphView.class]) return;
        BOOL nativeGlyph = [view isKindOfClass:UIImageView.class] || (icon && [view isKindOfClass:icon]);
        BOOL nativeAnimation = (lottie && [view isKindOfClass:lottie]) || [NSStringFromClass(view.class) containsString:@"LottieAnimationView"];
        if (nativeGlyph || nativeAnimation) {
            view.alpha = 0;
            view.hidden = YES;
            view.userInteractionEnabled = NO;
            view.accessibilityElementsHidden = YES;
        }
    });

    // Preserve Spotify's Add to Library tap target; show saved state as a filled star.
    BOOL added = appleMusicControlSelected(button);
    SGRReadAddTo(button, &added);
    SGRGlyphView *star = glyphFor(button, added ? @"star.fill" : @"star", 25.0);
    [star setSymbol:added ? @"star.fill" : @"star" animated:NO force:NO];
    star.tintColor = SGRPrimary();
    // Draw in the information unit rather than inside Spotify's tiny button content view;
    // this prevents the star from being clipped by the nested icon container.
    star.bounds = CGRectMake(0, 0, 32, 32);
    star.contentMode = UIViewContentModeScaleAspectFit;
    star.clipsToBounds = NO;
    if (star.superview != host) [host addSubview:star];
    star.center = [button convertPoint:CGPointMake(CGRectGetMidX(button.bounds), CGRectGetMidY(button.bounds)) toView:host];
    star.hidden = NO;
    star.alpha = 1;
    star.userInteractionEnabled = NO;
    if (host.subviews.lastObject != star) [host bringSubviewToFront:star];
}

static BOOL hasInteractiveToggleDescendant(UIView *view) {
    if ([view isKindOfClass:UIControl.class] || view.gestureRecognizers.count > 0) return YES;
    for (UIView *child in view.subviews) {
        if (hasInteractiveToggleDescendant(child)) return YES;
    }
    return NO;
}

static void suppressToggleVisuals(UIView *root, SGRGlyphView *glyph) {
    for (UIView *child in root.subviews.copy) {
        if (child == glyph || [child isKindOfClass:SGRGlyphView.class]) continue;

        // Preserve Spotify's real tap targets and gesture-bearing wrappers.
        // Hide every other visual subtree, including custom-drawn Swift views
        // that are not UIImageView, EncoreIconView, or Lottie instances.
        if ([child isKindOfClass:UIControl.class] || child.gestureRecognizers.count > 0 ||
            hasInteractiveToggleDescendant(child)) {
            suppressToggleVisuals(child, glyph);
        } else {
            SGRSuppress(child);
        }
    }
}

static void glassTransportControl(UIView *host, NSString *identifier, const void *findKey,
                                   const void *glassKey, CGFloat maximumSide) {
    UIView *control = SGRFindByIdentifier(host, identifier, findKey);
    if (!control) return;
    // Keep the control's glyph out of the glass backdrop so it stays sharp.
    SGRGlassBehind(control, glassKey, maximumSide);
}

static void appleMusicArrangeControls(UIView *host);

static NSInteger appleMusicRepeatMode(SPTPlayerState *state) {
    SPTPlayerOptions *options = state.options;
    if (!options) return 0;
    return options.repeatingTrack ? 2 : (options.repeatingContext ? 1 : 0);
}

static BOOL appleMusicShuffleActive(SPTPlayerState *state) {
    return state.options && state.options.shufflingContext;
}

static UIColor *appleMusicToggleTint(BOOL active) {
    return active ? (SGRAccentColor() ?: SGRPrimary()) : SGRSecondary();
}

static void refreshAppleMusicToggleState(UIView *host) {
    if (SGAppearanceModeStored() != SGAppearanceModeAppleMusic || !host) return;
    SPTPlayerState *state = SGPlayerState();
    UIView *shuffle = SGRFindByIdentifier(host, @"Components.UI.ShuffleButton", &kShuffleKey);
    UIView *repeat = SGRFindByIdentifier(host, @"Nowplaying-RepeatButton", &kRepeatKey);
    SGRGlyphView *shuffleGlyph = shuffle ? objc_getAssociatedObject(shuffle, &kGlyphKey) : nil;
    SGRGlyphView *repeatGlyph = repeat ? objc_getAssociatedObject(repeat, &kGlyphKey) : nil;
    if (shuffleGlyph) shuffleGlyph.tintColor = appleMusicToggleTint(appleMusicShuffleActive(state));
    if (repeatGlyph) repeatGlyph.tintColor = appleMusicToggleTint(appleMusicRepeatMode(state) != 0);
}

static void scheduleAppleMusicControlLayout(UIView *host) {
    if (!host) return;
    __weak UIView *weakHost = host;
    for (NSNumber *delay in @[@0.0, @0.12, @0.35, @0.7]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *current = weakHost;
            if (!current || !current.window || SGAppearanceModeStored() != SGAppearanceModeAppleMusic) return;
            [current layoutIfNeeded];
            [SGRowIn(current) layoutIfNeeded];
            appleMusicArrangeControls(current);
            refreshAppleMusicToggleState(current);
            skipGlyph(current, @"SPTNowPlayingPreviousTrackButton", &kPreviousKey, @"backward.fill");
            skipGlyph(current, @"SPTNowPlayingNextTrackButton", &kNextKey, @"forward.fill");
            playGlyph(current);
        });
    }
}

static char kToggleLayoutKey;

static void appleMusicToggleGlyph(UIView *host, NSString *identifier, const void *key, NSString *symbol) {
    if (SGAppearanceModeStored() != SGAppearanceModeAppleMusic || !host) return;
    UIView *button = SGRFindByIdentifier(host, identifier, key);
    if (!button) return;

    SGRInstallPlaybackCard(button, @"toggle", 0.0);
    SGRGlyphView *glyph = glyphFor(button, symbol, 20.0);
    objc_setAssociatedObject(button, &kToggleLayoutKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    suppressToggleVisuals(button, glyph);

    // Shuffle and repeat are Spotify Encore UIButtons. Their artwork can be a
    // Swift view, so re-suppress it after the actual button finishes each layout.
    if (![button isKindOfClass:UIButton.class]) {
        SGLog(@"apple music controls: %@ is not a UIButton; artwork will be refreshed by player layout", identifier);
    }

    // Keep Spotify's original control and its tap target intact.
    refreshAppleMusicToggleState(host);
    keepOnTop(glyph, button);
}

%hook UIButton
- (void)layoutSubviews {
    %orig;
    if (![objc_getAssociatedObject(self, &kToggleLayoutKey) boolValue]) return;
    SGRGlyphView *glyph = objc_getAssociatedObject(self, &kGlyphKey);
    suppressToggleVisuals((UIView *)self, glyph);
}
%end

static UIView *appleMusicArrangedView(UIView *view, UIView *host) {
    for (UIView *v = view; v && v != host; v = v.superview) {
        if ([v.superview isKindOfClass:UIStackView.class]) return v;
    }
    return nil;
}

static CGFloat appleMusicUntransformedX(UIView *arranged, UIView *view, UIView *host) {
    CGPoint local = [view convertPoint:CGPointMake(CGRectGetMidX(view.bounds), CGRectGetMidY(view.bounds)) toView:arranged];
    CGPoint inRow = CGPointMake(arranged.center.x + local.x - CGRectGetMidX(arranged.bounds), arranged.center.y);
    return [arranged.superview convertPoint:inRow toView:host].x;
}

static void appleMusicArrangeControl(UIView *host, NSString *identifier, const void *key, CGFloat fraction) {
    if (SGAppearanceModeStored() != SGAppearanceModeAppleMusic || !host.bounds.size.width) return;
    UIView *button = SGRFindByIdentifier(host, identifier, key);
    UIView *arranged = appleMusicArrangedView(button, host);
    if (!button || !arranged || !arranged.superview) return;
    CGFloat from = appleMusicUntransformedX(arranged, button, host);
    CGFloat target = round(host.bounds.size.width * fraction);
    CGAffineTransform transform = CGAffineTransformMakeTranslation(target - from, 0);
    if (!CGAffineTransformEqualToTransform(arranged.transform, transform)) arranged.transform = transform;
}

static void appleMusicArrangeControls(UIView *host) {
    if (SGAppearanceModeStored() != SGAppearanceModeAppleMusic) return;
    // Five evenly spaced controls: shuffle, previous, play, next, repeat.
    appleMusicArrangeControl(host, @"Components.UI.ShuffleButton", &kShuffleKey, 0.10);
    appleMusicArrangeControl(host, @"SPTNowPlayingPreviousTrackButton", &kPreviousKey, 0.30);
    appleMusicArrangeControl(host, @"SPTNowPlayingPlayButton", &kPlayKey, 0.50);
    appleMusicArrangeControl(host, @"SPTNowPlayingNextTrackButton", &kNextKey, 0.70);
    appleMusicArrangeControl(host, @"Nowplaying-RepeatButton", &kRepeatKey, 0.90);
}

%hook UIControl
- (void)sendAction:(SEL)action to:(id)target forEvent:(UIEvent *)event {
    %orig;
    NSString *identifier = self.accessibilityIdentifier;
    BOOL favorite = [identifier isEqualToString:@"Components.UI.AddToButton"];
    BOOL toggle = [identifier isEqualToString:@"Components.UI.ShuffleButton"] ||
                  [identifier isEqualToString:@"Nowplaying-RepeatButton"];
    if (!favorite && !toggle) return;

    __weak UIView *weakInfo = sg_informationHost;
    __weak UIView *weakControls = sg_controlsHost;
    for (NSNumber *delay in @[@0.08, @0.25, @0.6, @1.0]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (favorite) {
                UIView *host = weakInfo;
                if (host.window) appleMusicFavoriteStar(host);
            }
            if (toggle) {
                UIView *host = weakControls;
                if (host.window) refreshAppleMusicToggleState(host);
            }
        });
    }
}
%end

%hook _TtC20NowPlaying_ModesImpl23InformationElementsUnit
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *host = ((UIViewController *)self).viewIfLoaded;
    if (!host) return;
    sg_informationHost = host;
    [SGRowIn(host) layoutIfNeeded];
    appleMusicFavoriteStar(host);

    // Spotify can finish laying out the nested information row after this controller's
    // layout callback, especially while replacing track metadata after a skip. Re-anchor
    // the overlay star on the next main-queue pass so it follows the Add to Library button.
    __weak UIView *weakHost = host;
    for (NSNumber *delay in @[@0.0, @0.12, @0.35]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *currentHost = weakHost;
            if (!currentHost.window || SGAppearanceModeStored() != SGAppearanceModeAppleMusic) return;
            [currentHost layoutIfNeeded];
            [SGRowIn(currentHost) layoutIfNeeded];
            appleMusicFavoriteStar(currentHost);
        });
    }
}
%end


%hook _TtC20NowPlaying_ModesImpl28PlaybackControlsElementsUnit
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *host = ((UIViewController *)self).viewIfLoaded;
    if (!host) return;
    [SGRowIn(host) layoutIfNeeded];
    sg_controlsHost = host;
    skipGlyph(host, @"SPTNowPlayingPreviousTrackButton", &kPreviousKey, @"backward.fill");
    skipGlyph(host, @"SPTNowPlayingNextTrackButton", &kNextKey, @"forward.fill");
    appleMusicToggleGlyph(host, @"Components.UI.ShuffleButton", &kShuffleKey, @"shuffle");
    appleMusicToggleGlyph(host, @"Nowplaying-RepeatButton", &kRepeatKey, @"repeat");
    glassTransportControl(host, @"Components.UI.ShuffleButton", &kShuffleKey, &kShuffleGlassKey, 40);
    glassTransportControl(host, @"Nowplaying-RepeatButton", &kRepeatKey, &kRepeatGlassKey, 40);
    playGlyph(host);
    appleMusicArrangeControls(host);
    refreshAppleMusicToggleState(host);
    scheduleAppleMusicControlLayout(host);
}
%end

#pragma mark - tap to seek

static const CGFloat kSeekReach = 12, kSeekSlop = 10, kThumbSlop = 6;
static const NSTimeInterval kSeekLongest = 0.5;
static const NSInteger kSeekNear = 1500;
static const NSTimeInterval kSeekHold = 2, kSeekCheck = 1;

static char kSliderKey, kSeekTapKey, kTakeTimeKey;
static __weak UISlider *sg_seekSlider;
static NSInteger sg_seekTarget;
static CFTimeInterval sg_seekHeldUntil;
static NSString *sg_lastTrackedURI;

static void resetSeekHoldOnTrackChange(SPTPlayerState *state) {
    id uriObj = state.track.URI;
    NSString *uri = [uriObj isKindOfClass:NSString.class] ? uriObj : ([uriObj isKindOfClass:NSURL.class] ? ((NSURL *)uriObj).absoluteString : @"");
    if (uri.length && ![uri isEqualToString:sg_lastTrackedURI ?: @""]) {
        sg_lastTrackedURI = uri;
        sg_seekHeldUntil = 0;
        sg_seekTarget = 0;
    }
}

@interface SGRPlayerControlsWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGRPlayerControlsWatcher

- (void)playerStateDidChange:(SPTPlayerState *)state {
    resetSeekHoldOnTrackChange(state);
    if (!sg_playGlyph) [sg_controlsHost setNeedsLayout];
    if (state && sg_hasTappedState && state.isPaused == sg_tappedPaused) {
        sg_tappedUntil = 0;
        sg_hasTappedState = NO;
    }
    syncPlayGlyph(YES, YES);
    UIView *host = sg_controlsHost;
    if (host) {
        refreshAppleMusicToggleState(host);
        scheduleAppleMusicControlLayout(host);
    }
}

@end

static SGRPlayerControlsWatcher *sg_controlsWatcher;

#pragma mark - times
static UILabel *monospaced(UIView *host, NSString *identifier, const void *findKey) {
    UILabel *label = (UILabel *)SGRFindByIdentifier(host, identifier, findKey);
    if (![label isKindOfClass:UILabel.class]) {
        logMissing(identifier);
        return nil;
    }
    SGRMonospacedDigits(label);
    return label;
}

%hook _TtC28EncoreConsumerMobile_BaseKit14PlayButtonView
- (void)uiButtonTapped {
    %orig;
    if ((UIView *)self != sg_playView && ![(UIView *)self isDescendantOfView:sg_playView]) return;
    playTapped();
}
%end

static CGFloat thumbCentre(UISlider *slider, float value) {
    CGRect bounds = slider.bounds;
    return CGRectGetMidX([slider thumbRectForBounds:bounds trackRect:[slider trackRectForBounds:bounds] value:value]);
}

CGFloat SGRSeekShareAt(UISlider *slider, CGPoint point) {
    CGFloat start = thumbCentre(slider, slider.minimumValue), end = thumbCentre(slider, slider.maximumValue);
    if (end - start < 1) return NAN;
    return MIN(1, MAX(0, (point.x - start) / (end - start)));
}

BOOL SGRSeekTapLands(UIView *unit, UISlider *slider, CGPoint point) {
    if (!slider.window || !slider.enabled || ![slider isDescendantOfView:unit] || !CGRectContainsPoint(unit.bounds, point)) return NO;
    if (pointOnPlayControl(unit, point)) return NO;
    CGRect bar = [unit convertRect:slider.bounds fromView:slider];
    if (point.x < CGRectGetMinX(bar) - kSeekReach || point.x > CGRectGetMaxX(bar) + kSeekReach) return NO;
    CGRect bounds = slider.bounds;
    CGRect thumb = [slider thumbRectForBounds:bounds trackRect:[slider trackRectForBounds:bounds] value:slider.value];
    if (CGRectContainsPoint(CGRectInset([unit convertRect:thumb fromView:slider], -kThumbSlop, -kThumbSlop), point)) return NO;
    for (UIView *time in @[SGRFindByIdentifier(unit, @"now-playing-time-take-label", &kTakeTimeKey) ?: NSNull.null,
                           SGRFindByIdentifier(unit, @"now-playing-time-remaning-label", &kRemainingKey) ?: NSNull.null]) {
        if ([time isKindOfClass:UIView.class] && !time.hidden && CGRectContainsPoint([unit convertRect:time.bounds fromView:time], point)) return NO;
    }
    return YES;
}

static BOOL seekHeld(void) {
    if (!sg_seekHeldUntil) return NO;
    NSInteger at = SGKaraokePositionMs();
    if (CACurrentMediaTime() < sg_seekHeldUntil && (at < 0 || labs(at - sg_seekTarget) >= kSeekNear)) return YES;
    sg_seekHeldUntil = 0;
    return NO;
}

static BOOL listensToSlider(UISlider *slider) {
    __block BOOL listens = NO;
    [slider enumerateEventHandlers:^(UIAction *action, id target, SEL selector, UIControlEvents events, BOOL *stop) {
        if (events & (UIControlEventTouchUpInside | UIControlEventValueChanged)) listens = *stop = YES;
    }];
    return listens;
}

static void seekTo(UISlider *slider, CGFloat share) {
    SPTPlayerState *state = SGPlayerState();
    if (!state || state.duration <= 0 || isnan(share)) return;
    NSInteger ms = (NSInteger)(share * state.duration * 1000);
    // Guard against seeking to or past the end of the track where players auto-advance/skip.
    NSInteger durationMs = (NSInteger)(state.duration * 1000);
    if (ms >= durationMs - 500) return;
    SGPlayFeedback(SGFeedbackSkip);
    BOOL played = listensToSlider(slider);
    if (!played) {
        SGKaraokeSeek(ms);
        return;
    }
    [slider setValue:slider.minimumValue + share * (slider.maximumValue - slider.minimumValue) animated:NO];
    sg_seekSlider = slider;
    sg_seekTarget = ms;
    sg_seekHeldUntil = CACurrentMediaTime() + kSeekHold;
    [slider sendActionsForControlEvents:UIControlEventTouchDown];
    [slider sendActionsForControlEvents:UIControlEventValueChanged];
    [slider sendActionsForControlEvents:UIControlEventTouchUpInside];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kSeekCheck * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        NSInteger at = SGKaraokePositionMs();
        if (sg_seekTarget != ms || at < 0 || labs(at - ms) < kSeekNear) return;
        sg_seekHeldUntil = 0;
        SGKaraokeSeek(ms);
    });
}

@interface SGRSeekTap : UIGestureRecognizer
@property (nonatomic, weak) UISlider *slider;
@end

@implementation SGRSeekTap {
    CGPoint _start;
    CFTimeInterval _began;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UIView *unit = self.view;
    UITouch *touch = touches.anyObject;
    CGPoint point = [touch locationInView:unit];
    if (touches.count > 1 || [event touchesForGestureRecognizer:self].count > 1 || !SGRSeekTapLands(unit, self.slider, point)) {
        self.state = UIGestureRecognizerStateFailed;
        return;
    }
    _start = point;
    _began = CACurrentMediaTime();
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    CGPoint point = [touches.anyObject locationInView:self.view];
    if (hypot(point.x - _start.x, point.y - _start.y) > kSeekSlop) self.state = UIGestureRecognizerStateFailed;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    BOOL tap = CACurrentMediaTime() - _began <= kSeekLongest;
    self.state = tap ? UIGestureRecognizerStateEnded : UIGestureRecognizerStateFailed;
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    self.state = UIGestureRecognizerStateFailed;
}

- (void)sgr_seek {
    UISlider *slider = self.slider;
    if (slider) seekTo(slider, SGRSeekShareAt(slider, [self.view convertPoint:_start toView:slider]));
}
@end

static void watchSlider(UIView *host) {
    UISlider *slider = (UISlider *)SGRFindByIdentifier(host, @"SPTNowPlayingSliderV2", &kSliderKey);
    if (![slider isKindOfClass:UISlider.class]) return;
    SGRSeekTap *tap = objc_getAssociatedObject(host, &kSeekTapKey);
    if (!tap) {
        tap = [[SGRSeekTap alloc] initWithTarget:nil action:nil];
        tap.cancelsTouchesInView = NO;
        [tap addTarget:tap action:@selector(sgr_seek)];
        [host addGestureRecognizer:tap];
        objc_setAssociatedObject(host, &kSeekTapKey, tap, OBJC_ASSOCIATION_ASSIGN);
    }
    tap.slider = slider;
    slider.minimumTrackTintColor = SGAppearanceModeStored() == SGAppearanceModeAppleMusic ? [UIColor colorWithRed:0.98 green:0.14 blue:0.24 alpha:1] : UIColor.whiteColor;
    slider.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.24];
    slider.thumbTintColor = UIColor.clearColor;
}

static const CGFloat kSeekTrackRest = 7, kSeekTrackHeld = 18;

%hook _TtCO17NowPlaying_ECMKit11ProgressBar6Slider
- (BOOL)isTracking {
    return ((UISlider *)self == sg_seekSlider && seekHeld()) || %orig;
}
- (CGRect)trackRectForBounds:(CGRect)bounds {
    CGRect track = %orig;
    UISlider *slider = (UISlider *)self;
    CGFloat height = SGAppearanceModeStored() == SGAppearanceModeAppleMusic ? 4 : (slider.isTracking ? kSeekTrackHeld : kSeekTrackRest), midY = CGRectGetMidY(track);
    return CGRectMake(track.origin.x, midY - height / 2, track.size.width, height);
}
- (void)didMoveToWindow {
    %orig;
    UISlider *slider = (UISlider *)self;
    slider.minimumTrackTintColor = SGAppearanceModeStored() == SGAppearanceModeAppleMusic ? [UIColor colorWithRed:0.98 green:0.14 blue:0.24 alpha:1] : UIColor.whiteColor;
    slider.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.24];
    slider.thumbTintColor = slider.isTracking ? UIColor.whiteColor : UIColor.clearColor;
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    BOOL began = %orig;
    if (began) {
        UISlider *slider = (UISlider *)self;
        slider.minimumTrackTintColor = SGAppearanceModeStored() == SGAppearanceModeAppleMusic ? [UIColor colorWithRed:0.98 green:0.14 blue:0.24 alpha:1] : UIColor.whiteColor;
        slider.maximumTrackTintColor = [UIColor colorWithWhite:1 alpha:0.24];
        slider.thumbTintColor = UIColor.whiteColor;
        [slider setNeedsLayout];
    }
    return began;
}
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
    %orig;
    UISlider *slider = (UISlider *)self;
    slider.thumbTintColor = UIColor.clearColor;
    [slider setNeedsLayout];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
    %orig;
    UISlider *slider = (UISlider *)self;
    slider.thumbTintColor = UIColor.clearColor;
    [slider setNeedsLayout];
}
%end

%hook _TtC20NowPlaying_ModesImpl19DurationElementUnit
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *host = ((UIViewController *)self).viewIfLoaded;
    if (!host) return;
    watchSlider(host);
    UILabel *taken = monospaced(host, @"now-playing-time-take-label-internal", &kTakeKey);
    monospaced(host, @"now-playing-time-remaning-label-internal", &kRemainingKey);
    if (!taken) return;
}
%end

%hook UIView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hitView = %orig;
    if (hitView) {
        NSString *className = NSStringFromClass([hitView class]);
        // Only known decorative player overlays should pass touches through.
        // Animation views and snackbars may contain or present interactive UI.
        if ([className containsString:@"SGRArtworkField"] ||
            [className containsString:@"NPVGradientView"]) {
            return nil;
        }
    }
    return hitView;
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    sg_controlsWatcher = [SGRPlayerControlsWatcher new];
    SGAddPlayerStateObserver(sg_controlsWatcher);
    SGRequireClasses(@[
        @"_TtC20NowPlaying_ModesImpl28PlaybackControlsElementsUnit",
        @"_TtC20NowPlaying_ModesImpl23InformationElementsUnit",
        @"_TtC20NowPlaying_ModesImpl19DurationElementUnit",
        @"_TtC28EncoreConsumerMobile_BaseKit14PlayButtonView",
        @"SPTEncoreIconView",
        @"_TtCO17NowPlaying_ECMKit11ProgressBar6Slider",
    ]);
}