#import <UIKit/UIGestureRecognizerSubclass.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Lyrics/SGRKaraokeView.h"
#import "Redesigned/Lyrics/SGRSingControl.h"
#import "Settings/SGPageStyle.h"
#import "Shared/CustomBackgrounds/CustomBackgrounds.h"
#import "Shared/Sing/SGSingController.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/LocalFiles/LocalFiles.h"
#import "Shared/Player/PlayerState.h"
#import "Player.h"

static const CGFloat kThumbSide = 72;
static const CGFloat kThumbGap = 16;
static const CGFloat kTitleGap = 12;
static const CGFloat kTitleFade = 20;
static const CGFloat kThumbTop = 8;
static const CGFloat kLyricsTop = 20;
static const CGFloat kLyricsBottom = 8;

static const CGFloat kLyricsEnterScale = 0.96;
static const NSTimeInterval kLyricsIn = 0.3, kLyricsInDelay = 0.12, kLyricsOut = 0.16;

static const NSTimeInterval kLyricsGrace = 3;
static const CGFloat kLivingHeight = 200;
static const NSTimeInterval kRest = 4;

static char kOverlayKey, kPlateKey, kTitleKey, kArtistKey, kStackKey, kLandscapeBtnKey;
static BOOL sg_open;
static BOOL sg_moving;
static __weak UIView *sg_host;
static __weak UIViewController *sg_info, *sg_duration, *sg_floating;
static __weak UIView *sg_titleElement;
static __weak UIViewController *sg_player;
static BOOL sg_alone;
static BOOL sg_touching;
static BOOL sg_singHolding;
static NSTimer *sg_rest;
static __weak UIGestureRecognizer *sg_wake;

@class SGRPlayerLyricsOverlay;
static void syncSingControl(SGRPlayerLyricsOverlay *overlay);
static void syncLandscapeButton(UIView *host);
static void restartRest(void);
static void replace(void);

@interface SGRLandscapeTrigger : NSObject
@end

@implementation SGRLandscapeTrigger
+ (void)openLandscape {
  if (!SGEnabled(SGRKeyLandscapeLyrics) || !SGRPlayerLyricsAvailable()) return;
  SGRPlayerShowLandscape(YES);
}
@end

static void syncLandscapeButton(UIView *host) {
  if (!host) return;
  UIButton *btn = objc_getAssociatedObject(host, &kLandscapeBtnKey);
  BOOL show = SGEnabled(SGRKeyLandscapeLyrics) && SGRPlayerLyricsAvailable();
  if (!show) {
    btn.hidden = YES;
    return;
  }
  if (!btn) {
    btn = [UIButton buttonWithType:UIButtonTypeSystem];
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold];
    [btn setImage:[UIImage systemImageNamed:@"rectangle.on.rectangle.angled" withConfiguration:cfg] forState:UIControlStateNormal];
    btn.tintColor = UIColor.whiteColor;
    btn.backgroundColor = [UIColor colorWithWhite:0.15 alpha:0.65];
    btn.layer.cornerRadius = 18;
    btn.layer.cornerCurve = kCACornerCurveContinuous;
    btn.clipsToBounds = YES;
    btn.accessibilityLabel = @"Landscape lyrics";
    [btn addTarget:[SGRLandscapeTrigger class] action:@selector(openLandscape) forControlEvents:UIControlEventTouchUpInside];
    objc_setAssociatedObject(host, &kLandscapeBtnKey, btn, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  if (btn.superview != host) {
    [host addSubview:btn];
  }
  [host bringSubviewToFront:btn];
  btn.hidden = NO;
  UIEdgeInsets safe = host.safeAreaInsets;
  CGFloat side = 36;
  CGFloat x = CGRectGetWidth(host.bounds) - safe.right - SGRSideMargin - side - 52;
  CGFloat y = safe.top + 8;
  btn.frame = CGRectMake(x, y, side, side);
}

#pragma mark - the overlay

@interface SGRPlayerLyricsOverlay : UIView
@property (nonatomic, readonly) UIView *thumb;
@property (nonatomic, readonly) UIImageView *cover;
@property (nonatomic, readonly) UIView *stage;
@property (nonatomic, readonly) SGRKaraokeView *lyrics;
@end

@implementation SGRPlayerLyricsOverlay {
  UIView *_thumb, *_stage;
  UIImageView *_cover;
  SGRKaraokeView *_lyrics;
}

- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  _thumb = [[UIView alloc] initWithFrame:CGRectZero];
  [_thumb addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(sgr_thumbTapped)]];
  _thumb.isAccessibilityElement = YES;
  _thumb.accessibilityLabel = @"Show the player";
  _thumb.accessibilityTraits = UIAccessibilityTraitButton;
  _cover = [[UIImageView alloc] initWithFrame:CGRectZero];
  _cover.contentMode = UIViewContentModeScaleAspectFill;
  _cover.clipsToBounds = YES;
  _cover.layer.cornerCurve = kCACornerCurveContinuous;
  _cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_thumb addSubview:_cover];
  _stage = [[UIView alloc] initWithFrame:CGRectZero];
  [self addSubview:_stage];
  [self addSubview:_thumb];
  return self;
}

- (void)sgr_thumbTapped {
  if (SGRPlayerLyricsOpen() && !sg_moving) SGRPlayerToggleLyrics();
}

- (UIView *)thumb { return _thumb; }
- (UIImageView *)cover { return _cover; }
- (UIView *)stage { return _stage; }

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
  UIView *hit = [super hitTest:point withEvent:event];
  if (hit != self) return hit;
  UIView *row = SGRPlayerLyricsOpen() ? sg_info.viewIfLoaded : nil;
  UIView *inRow = row ? [row hitTest:[row convertPoint:point fromView:self] withEvent:event] : nil;
  return inRow == row ? nil : inRow;
}

- (SGRKaraokeView *)lyrics {
  if (!_lyrics) {
    _lyrics = [[SGRKaraokeView alloc] initWithFrame:_stage.bounds];
    _lyrics.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _lyrics.keepsSing = YES;
  }
  if (_lyrics.superview != _stage) [_stage addSubview:_lyrics];
  _lyrics.frame = _stage.bounds;
  return _lyrics;
}

@end

static SGRPlayerLyricsOverlay *overlayIn(UIView *host) {
  SGRPlayerLyricsOverlay *overlay = objc_getAssociatedObject(host, &kOverlayKey);
  if (!overlay) {
    overlay = [[SGRPlayerLyricsOverlay alloc] initWithFrame:host.bounds];
    objc_setAssociatedObject(host, &kOverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
  if (overlay.superview != host) [host addSubview:overlay];
  else if (host.subviews.lastObject != overlay) [host bringSubviewToFront:overlay];
  return overlay;
}

#pragma mark - the measurements

typedef struct {
  BOOL ok;
  CGRect cover;
  CGRect thumb;
  CGRect stage;
  CGFloat lift;
  CGFloat shift;
} SGRLyricsLayout;

static CGRect untransformed(UIView *view, UIView *host) {
  CGRect frame = SGFrameIn(view, host);
  CGAffineTransform t = view.transform;
  return CGRectOffset(frame, -t.tx, -t.ty);
}

static SGRLyricsLayout layoutIn(UIView *host) {
  SGRLyricsLayout l = {0};
  UIView *info = sg_info.viewIfLoaded, *duration = sg_duration.viewIfLoaded, *title = sg_titleElement;
  if (!host || host.bounds.size.height < kLivingHeight || !info || !duration) return l;
  CGRect area = SGRPlayerArtworkAreaIn(host), cover = SGRPlayerCoverFrameIn(host);
  if (CGRectIsNull(area) || CGRectIsNull(cover)) return l;
  CGRect row = untransformed(info, host), bar = untransformed(duration, host);
  CGFloat leading = title ? CGRectGetMinX(untransformed(title, host)) : CGRectGetMinX(area) + SGRSideMargin;
  l.cover = cover;
  l.thumb = CGRectMake(leading, CGRectGetMinY(area) + kThumbTop, kThumbSide, kThumbSide);
  CGFloat top = title ? CGRectGetMidY(l.thumb) - row.size.height / 2 : CGRectGetMaxY(l.thumb) + SGRGrid;
  l.lift = top - CGRectGetMinY(row);
  l.shift = title ? kThumbSide + kThumbGap : 0;
  CGFloat lines = MAX(CGRectGetMaxY(l.thumb), top + row.size.height) + kLyricsTop;
  l.stage = CGRectMake(CGRectGetMinX(area), lines, area.size.width, CGRectGetMinY(bar) - kLyricsBottom - lines);
  l.ok = l.stage.size.height > kLivingHeight / 2 && l.lift < 0;
  return l;
}

#pragma mark - the title row

static CGFloat trailingEdgeIn(UIView *info) {
  UIView *title = sg_titleElement, *row = title.superview;
  if (!title || !row) return CGFLOAT_MAX;
  CGFloat titleLeft = CGRectGetMinX(untransformed(title, info));
  CGFloat limit = CGRectGetMaxX(SGFrameIn(row, info));
  for (UIView *view in row.subviews) {
    if (view == title || view.hidden || view.alpha < 0.01 || view.bounds.size.width < 1) continue;
    CGFloat x = CGRectGetMinX(SGFrameIn(view, info));
    if (x > titleLeft && x < limit) limit = x;
  }
  return limit;
}

static void clipTitle(UIView *element, CGFloat width) {
  CGRect bounds = element.bounds;
  if (!sg_open || width >= bounds.size.width - 0.5 || bounds.size.height < 1) {
    element.layer.mask = nil;
    return;
  }
  CAGradientLayer *mask = [element.layer.mask isKindOfClass:CAGradientLayer.class] ? (CAGradientLayer *)element.layer.mask : nil;
  if (!mask) {
    mask = [CAGradientLayer layer];
    mask.colors = @[(id)UIColor.whiteColor.CGColor, (id)UIColor.whiteColor.CGColor, (id)UIColor.clearColor.CGColor];
    mask.startPoint = CGPointMake(0, 0.5);
    mask.endPoint = CGPointMake(1, 0.5);
    element.layer.mask = mask;
  }
  CGFloat fade = MIN(kTitleFade, width);
  CGRect frame = CGRectMake(0, 0, MAX(0, width), bounds.size.height);
  if (CGRectEqualToRect(frame, mask.frame)) return;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  mask.frame = frame;
  mask.locations = @[@0, @(width > 0 ? (width - fade) / width : 0), @1];
  [CATransaction commit];
}

static void placeTitleRow(SGRLyricsLayout l) {
  UIView *info = sg_info.viewIfLoaded;
  if (!info) return;
  [SGRowIn(info) layoutIfNeeded];
  CGFloat lift = sg_open ? l.lift : 0, shift = sg_open ? l.shift : 0;
  CGAffineTransform rise = CGAffineTransformMakeTranslation(0, round(lift));
  if (!CGAffineTransformEqualToTransform(info.transform, rise)) info.transform = rise;
  UIView *title = sg_titleElement;
  if (!title) return;
  CGAffineTransform slide = CGAffineTransformMakeTranslation(round(shift), 0);
  if (!CGAffineTransformEqualToTransform(title.transform, slide)) title.transform = slide;
  CGFloat room = CGFLOAT_MAX;
  if (sg_open) room = trailingEdgeIn(info) - kTitleGap - (CGRectGetMinX(untransformed(title, info)) + shift);
  clipTitle(title, room);
}

#pragma mark - opening and closing

BOOL SGRPlayerLyricsAvailable(void) {
  NSString *track = SGKaraokePlayingTrack();
  return track != nil && SGKaraokeLinesForTrack(track) != nil;
}

BOOL SGRPlayerLyricsOpen(void) {
  return sg_open;
}

static const CGFloat kLinesFade = 40;
static void clipStageAboveControls(SGRPlayerLyricsOverlay *overlay) {
  UIView *stage = overlay.stage, *bar = sg_duration.viewIfLoaded;
  CGFloat height = overlay.stage.bounds.size.height;
  CGFloat room = height;
  if (bar && bar.alpha > 0.01) {
    room = CGRectGetMinY([bar convertRect:bar.bounds toView:stage]) - kLyricsBottom;
  }
  if (height < 1 || room >= height - 0.5) {
    stage.layer.mask = nil;
    return;
  }
  CAGradientLayer *mask = [stage.layer.mask isKindOfClass:CAGradientLayer.class] ? (CAGradientLayer *)stage.layer.mask : nil;
  if (!mask) {
    mask = [CAGradientLayer layer];
    mask.colors = @[(id)UIColor.whiteColor.CGColor, (id)UIColor.whiteColor.CGColor, (id)UIColor.clearColor.CGColor];
    mask.startPoint = CGPointMake(0.5, 0);
    mask.endPoint = CGPointMake(0.5, 1);
    stage.layer.mask = mask;
  }
  CGFloat fade = MIN(kLinesFade, MAX(0, room));
  CGRect frame = CGRectMake(0, 0, MAX(stage.bounds.size.width, 1), height);
  NSArray<NSNumber *> *locations = @[@0, @(MAX(0, room - fade) / height), @(MIN(1, MAX(0, room) / height))];
  if (CGRectEqualToRect(frame, mask.frame) && [mask.locations isEqualToArray:locations]) return;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  mask.frame = frame;
  mask.locations = locations;
  [CATransaction commit];
}

static void place(SGRPlayerLyricsOverlay *overlay, UIView *host, SGRLyricsLayout l) {
  overlay.frame = CGRectUnion(l.cover, CGRectUnion(l.thumb, l.stage));
  CGRect cover = [overlay convertRect:l.cover fromView:host], stage = [overlay convertRect:l.stage fromView:host];
  overlay.thumb.bounds = (CGRect){CGPointZero, cover.size};
  overlay.thumb.center = CGPointMake(CGRectGetMidX(cover), CGRectGetMidY(cover));
  overlay.cover.frame = overlay.thumb.bounds;
  SGRShadowPlate *plate = SGRShadowPlateIn(overlay.thumb, &kPlateKey);
  plate.bounds = overlay.thumb.bounds;
  plate.center = CGPointMake(CGRectGetMidX(overlay.thumb.bounds), CGRectGetMidY(overlay.thumb.bounds));
  overlay.stage.bounds = (CGRect){CGPointZero, stage.size};
  overlay.stage.center = CGPointMake(CGRectGetMidX(stage), CGRectGetMidY(stage));
  overlay.lyrics.frame = overlay.stage.bounds;
  overlay.lyrics.extrasEnabled = SGEnabled(SGRKeyPlayerTranslateButton);
  syncSingControl(overlay);
  clipStageAboveControls(overlay);
}

static CGAffineTransform thumbTransform(SGRLyricsLayout l) {
  CGFloat scale = l.cover.size.width > 0 ? l.thumb.size.width / l.cover.size.width : 1;
  CGAffineTransform move = CGAffineTransformMakeTranslation(round(CGRectGetMidX(l.thumb) - CGRectGetMidX(l.cover)),
                                                             round(CGRectGetMidY(l.thumb) - CGRectGetMidY(l.cover)));
  return CGAffineTransformConcat(CGAffineTransformMakeScale(scale, scale), move);
}

static CGFloat thumbRadius(SGRLyricsLayout l, BOOL open) {
  if (!open) return SGRRadiusArtwork;
  CGFloat scale = l.cover.size.width > 0 ? l.thumb.size.width / l.cover.size.width : 1;
  return scale > 0 ? SGRRadiusCover / scale : SGRRadiusArtwork;
}

#pragma mark - the lines on their own

static NSHashTable<UIView *> *sg_faded;

static NSArray<UIView *> *controlViews(void) {
  UIView *info = sg_info.viewIfLoaded, *floating = sg_floating.viewIfLoaded;
  NSMutableArray<UIView *> *views = [NSMutableArray array];
  UIView *stack = SGRFindByIdentifier(sg_host, @"npv.bottomStackView", &kStackKey);
  if (stack) {
    for (UIView *view in stack.subviews) {
      if ([info isDescendantOfView:view] || [floating isDescendantOfView:view]) continue;
      if (!view.hidden && view.alpha > 0.01) [views addObject:view];
    }
    return views;
  }
  static NSArray<NSString *> *names;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    names = @[@"DurationElementUnit", @"PlaybackControlsElementsUnit", @"FooterElementsUnit"];
  });
  SGForEachView(sg_host, ^(UIView *view) {
    UIResponder *owner = view.nextResponder;
    if (![owner isKindOfClass:UIViewController.class] || ((UIViewController *)owner).viewIfLoaded != view) return;
    NSString *name = NSStringFromClass(owner.class);
    for (NSString *unit in names) {
      if ([name hasSuffix:unit] && !view.hidden && view.alpha > 0.01) [views addObject:view];
    }
  });
  return views;
}

static void fadeControls(BOOL faded) {
  if (!sg_faded) sg_faded = [NSHashTable weakObjectsHashTable];
  if (faded) {
    for (UIView *view in controlViews()) {
      view.alpha = 0;
      [sg_faded addObject:view];
    }
  } else {
    for (UIView *view in sg_faded) view.alpha = 1;
    [sg_faded removeAllObjects];
  }
}

BOOL SGRLyricsFadedView(UIView *view) {
  return view && sg_faded && [sg_faded containsObject:view];
}

static CGRect aloneStage(UIView *host, SGRLyricsLayout l) {
  CGRect safe = UIEdgeInsetsInsetRect(host.bounds, host.safeAreaInsets);
  return CGRectMake(CGRectGetMinX(l.stage), CGRectGetMinY(l.stage), l.stage.size.width,
                    CGRectGetMaxY(safe) - kLyricsBottom - CGRectGetMinY(l.stage));
}

static void letLinesSeek(SGRPlayerLyricsOverlay *overlay, BOOL seek) {
  void (^apply)(void) = ^{
    if (seek == sg_alone) return;
    for (UIGestureRecognizer *recognizer in overlay.lyrics.gestureRecognizers) {
      if ([recognizer isKindOfClass:UITapGestureRecognizer.class]) recognizer.enabled = seek;
    }
  };
  if (seek) dispatch_async(dispatch_get_main_queue(), apply);
  else apply();
}

static void setAlone(BOOL alone, BOOL animated);

static BOOL coveredBySheet(void) {
  UIViewController *top = SGTopController();
  UIView *host = sg_host;
  if (!top.viewIfLoaded || !host || [host isDescendantOfView:top.viewIfLoaded]) return NO;
  static NSUInteger logged;
  if (logged++ < 3) SGLog(@"redesign player: %@ over the player keeps the controls up", NSStringFromClass(top.class));
  return YES;
}

static BOOL mayCount(void) {
  SPTPlayerState *state = SGPlayerState();
  UIView *host = sg_host;
  return SGEnabled(SGRKeyLyricsAutoHide) && sg_open && !sg_alone && !sg_touching && !sg_singHolding &&
         host.window && state && !state.isPaused && !UIAccessibilityIsVoiceOverRunning() &&
         UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}

static BOOL mayRest(void) {
  return mayCount() && !coveredBySheet() && SGSingCurrentState() != SGSingPreparing;
}

static void restartRest(void) {
  [sg_rest invalidate];
  sg_rest = nil;
  if (!mayCount()) return;
  sg_rest = [NSTimer scheduledTimerWithTimeInterval:kRest repeats:NO block:^(NSTimer *timer) {
    sg_rest = nil;
    if (mayRest()) setAlone(YES, YES);
    if (!sg_alone) restartRest();
  }];
}

static void singHolding(BOOL holding) {
  if (holding == sg_singHolding) return;
  sg_singHolding = holding;
  if (holding) {
    [sg_rest invalidate];
    sg_rest = nil;
  } else if (!sg_alone) {
    restartRest();
  }
}

static void syncSingControl(SGRPlayerLyricsOverlay *overlay) {
  if (!overlay) return;
  if (!SGEnabled(SGRKeyPlayerKaraokeButton)) {
    SGRSingControlRemoveForPage(overlay.stage);
    return;
  }
  __weak SGRPlayerLyricsOverlay *weakOverlay = overlay;
  SGRSingControlForPage(overlay.stage, overlay.lyrics.frame, sg_alone, ^(BOOL holding) {
    if (weakOverlay) singHolding(holding);
  });
}

@interface SGRPlayerTouchWatcher : UIGestureRecognizer <UIGestureRecognizerDelegate>
@end

@implementation SGRPlayerTouchWatcher

- (instancetype)init {
  if (!(self = [super initWithTarget:nil action:nil])) return nil;
  self.delegate = self;
  self.cancelsTouchesInView = NO;
  self.delaysTouchesBegan = NO;
  self.delaysTouchesEnded = NO;
  return self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
  return YES;
}

- (BOOL)canBePreventedByGestureRecognizer:(UIGestureRecognizer *)other {
  return NO;
}

- (BOOL)canPreventGestureRecognizer:(UIGestureRecognizer *)other {
  return NO;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  sg_touching = YES;
  [sg_rest invalidate];
  sg_rest = nil;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [self lifted:event];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [self lifted:event];
}

- (void)lifted:(UIEvent *)event {
  for (UITouch *touch in [event touchesForGestureRecognizer:self]) {
    if (touch.phase != UITouchPhaseEnded && touch.phase != UITouchPhaseCancelled) return;
  }
  self.state = UIGestureRecognizerStateFailed;
}

- (void)reset {
  [super reset];
  if (!sg_touching) return;
  sg_touching = NO;
  if (!sg_alone) restartRest();
}

@end

@interface SGRPlayerWake : UITapGestureRecognizer <UIGestureRecognizerDelegate>
@end

@implementation SGRPlayerWake

- (instancetype)init {
  if (!(self = [super initWithTarget:nil action:nil])) return nil;
  [self addTarget:self action:@selector(sgr_woke)];
  self.delegate = self;
  self.cancelsTouchesInView = NO;
  self.delaysTouchesEnded = NO;
  self.enabled = NO;
  return self;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
  return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldReceiveTouch:(UITouch *)touch {
  for (UIView *v = touch.view; v; v = v.superview) {
    if ([v isKindOfClass:NSClassFromString(@"SGRSingControl")]) return NO;
  }
  return YES;
}

- (void)sgr_woke {
  setAlone(NO, YES);
  restartRest();
}

@end

static void setAlone(BOOL alone, BOOL animated) {
  UIView *host = sg_host;
  if (alone == sg_alone || !host || (alone && !sg_open)) return;
  SGRLyricsLayout l = layoutIn(host);
  if (alone && !l.ok) return;
  sg_alone = alone;
  if (alone) {
    [sg_rest invalidate];
    sg_rest = nil;
    if (l.ok) l.stage = aloneStage(host, l);
  }
  SGRPlayerLyricsOverlay *overlay = objc_getAssociatedObject(host, &kOverlayKey);
  void (^move)(void) = ^{
    if (!overlay.superview || !l.ok) return;
    place(overlay, host, l);
    overlay.thumb.transform = thumbTransform(l);
    [overlay.lyrics layoutIfNeeded];
  };
  void (^fade)(void) = ^{
    if (overlay.superview) overlay.lyrics.extrasHidden = alone;
    fadeControls(alone);
    if (overlay.superview) clipStageAboveControls(overlay);
  };
  sg_wake.enabled = alone;
  if (overlay) letLinesSeek(overlay, !alone);
  if (animated) {
    if (l.ok) SGRAnimateLayout(host, move, nil);
    else move();
    SGRAnimate(alone ? SGRMotionFade : SGRMotionRespond, fade, nil);
  } else {
    move();
    fade();
  }
  SGLog(@"redesign player: the lines %@", alone ? @"on their own" : @"with the controls");
}

static void setOpen(BOOL open, BOOL animated) {
  UIView *host = sg_host;
  if (open == sg_open) return;
  if (!host) {
    SGLog(@"redesign player: the lyrics were asked for before the player laid out");
    return;
  }
  SGRLyricsLayout l = layoutIn(host);
  if (open && !l.ok) {
    SGLog(@"redesign player: the lyrics have nowhere to go (stage %.0fx%.0f, lift %.0f)",
          l.stage.size.width, l.stage.size.height, l.lift);
    return;
  }
  UIImage *picture = SGRNowPlayingArtwork(NULL, NULL);
  if (open && !picture) {
    SGLog(@"redesign player: no artwork read yet, the lyrics stay down");
    return;
  }
  if (!open) {
    setAlone(NO, NO);
    // Restore Spotify's full-size artwork immediately; never leave the transition thumbnail
    // visible as a shrunken duplicate while the lyrics overlay is closing.
    SGRPlayerCoverList().alpha = 1;
  }
  sg_open = open;
  SGRPlayerLyricsChanged();
  SGRPlayerLyricsOverlay *overlay = overlayIn(host);
  if (open && l.ok) place(overlay, host, l);
  CGAffineTransform away = l.ok ? thumbTransform(l) : CGAffineTransformIdentity;
  BOOL fades = SGRPlayerMotionShowing();
  if (open) {
    overlay.thumb.transform = !fades ? CGAffineTransformIdentity : away;
    overlay.thumb.alpha = fades ? 0 : 1;
    overlay.cover.layer.cornerRadius = thumbRadius(l, fades);
    overlay.cover.image = picture;
  }
  CGAffineTransform entering = SGRReduceMotion() ? CGAffineTransformIdentity : CGAffineTransformMakeScale(kLyricsEnterScale, kLyricsEnterScale);
  if (open) {
    overlay.stage.alpha = 0;
    overlay.stage.transform = entering;
    overlay.lyrics.browsingBegan = ^{
      if (!UIAccessibilityIsVoiceOverRunning() && !coveredBySheet()) setAlone(YES, YES);
    };
    SGRPlayerCoverList().alpha = 0;
  }
  void (^move)(void) = ^{
    if (l.ok) {
      overlay.thumb.transform = open || fades ? away : CGAffineTransformIdentity;
      overlay.cover.layer.cornerRadius = thumbRadius(l, open || fades);
    } else if (!open) {
      overlay.thumb.transform = CGAffineTransformIdentity;
      overlay.cover.layer.cornerRadius = SGRRadiusArtwork;
    }
    placeTitleRow(l);
  };
  void (^fade)(void) = ^{
    overlay.thumb.alpha = open ? (fades ? 0 : 1) : 0;
    sg_floating.viewIfLoaded.alpha = open ? 0 : 1;
  };
  void (^show)(void) = ^{
    overlay.stage.alpha = open ? 1 : 0;
    overlay.stage.transform = open ? CGAffineTransformIdentity : entering;
  };
  void (^settled)(BOOL) = ^(BOOL finished) {
    sg_moving = NO;
    if (sg_open) return;
    SGRSingControlRemoveForPage(overlay.stage);
    SGRPlayerCoverList().alpha = 1;
    [overlay removeFromSuperview];
  };
  if (!animated) {
    move();
    fade();
    show();
    settled(YES);
  } else {
    sg_moving = YES;
    __block NSInteger running = 2;
    void (^done)(BOOL) = ^(BOOL finished) {
      if (--running == 0) settled(finished);
    };
    SGRAnimateLayout(host, move, done);
    SGRAnimate(SGRMotionFade, fade, done);
    [UIView animateWithDuration:open ? kLyricsIn : kLyricsOut delay:open ? kLyricsInDelay : 0
                        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:show completion:nil];
  }
  if (open) restartRest();
  else {
    [sg_rest invalidate];
    sg_rest = nil;
    SGRPlayerShowLandscape(NO);
  }
  SGLog(@"redesign player: lyrics %@, thumbnail %.0fx%.0f at %.0f,%.0f, title row up %.0f and right %.0f, lines %.0fx%.0f",
        open ? @"up" : @"away", l.thumb.size.width, l.thumb.size.height, l.thumb.origin.x, l.thumb.origin.y,
        -l.lift, l.shift, l.stage.size.width, l.stage.size.height);
}

void SGRPlayerToggleLyrics(void) {
  if (!sg_open && !SGRPlayerLyricsAvailable()) return;
  setOpen(!sg_open, YES);
}

static NSString *SGRNormalizeTrackLabelText(NSString *raw) {
  if (![raw isKindOfClass:NSString.class]) return @"";
  NSString *trimmed = [[raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
  NSRange explicitRange = [trimmed rangeOfString:@", contains explicit content"];
  if (explicitRange.location != NSNotFound) {
    trimmed = [[trimmed substringToIndex:explicitRange.location]
               stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
  }
  return trimmed;
}

static BOOL SGRLabelMatchesCandidate(UILabel *label, NSString *candidate) {
  NSString *target = SGRNormalizeTrackLabelText(candidate);
  if (!target.length) return NO;

  NSString *textNorm = SGRNormalizeTrackLabelText(label.text);
  NSString *accNorm = SGRNormalizeTrackLabelText(label.accessibilityLabel);
  if ([textNorm isEqualToString:target] || [accNorm isEqualToString:target]) return YES;

  for (NSString *part in [accNorm componentsSeparatedByString:@","]) {
    NSString *clean = [part stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (clean.length && [clean isEqualToString:target]) return YES;
  }
  return NO;
}

static BOOL SGRIsExcludedTrackLabel(UILabel *label) {
  NSString *ident = label.accessibilityIdentifier ?: @"";
  if ([ident containsString:@"time-take"] ||
      [ident containsString:@"time-remaning"] ||
      [ident containsString:@"ExplicitIcon"] ||
      [ident containsString:@"19andOverIcon"]) {
    return YES;
  }
  NSString *text = label.text ?: @"";
  if ([text isEqualToString:@"Includes promotional content"] ||
      [text isEqualToString:@"Playing recommended tracks"] ||
      [text isEqualToString:@"Mixing"] ||
      [text isEqualToString:@"Live"] ||
      [text isEqualToString:@"Skip ahead"]) {
    return YES;
  }
  return NO;
}

static void SGRCollectTrackLabels(UIView *view, NSMutableArray<UILabel *> *labels) {
  if (!view || view.hidden || view.alpha <= 0.01) return;
  if ([NSStringFromClass(view.class) containsString:@"CoverArtCellImpl"]) {
    CGRect frame = view.frame;
    if (CGRectGetMaxX(frame) < 0 || CGRectGetMinX(frame) >= 390.0) return;
  }
  if ([view isKindOfClass:UILabel.class]) {
    UILabel *label = (UILabel *)view;
    if (!SGRIsExcludedTrackLabel(label) && (label.text.length || label.accessibilityLabel.length)) {
      [labels addObject:label];
    }
  }
  for (UIView *child in view.subviews) {
    SGRCollectTrackLabels(child, labels);
  }
}

static UILabel *SGRLabelMatchingTrackText(UIView *view, NSArray<NSString *> *candidates, UILabel *excluding) {
  if (!view || !candidates.count) return nil;
  NSMutableArray<UILabel *> *labels = [NSMutableArray array];
  SGRCollectTrackLabels(view, labels);

  for (NSString *candidate in candidates) {
    if (!candidate.length) continue;
    for (UILabel *label in labels) {
      if (label == excluding) continue;
      if (SGRLabelMatchesCandidate(label, candidate)) return label;
    }
  }
  return nil;
}

static void SGRAppendTrackLabelDiagnostics(UIView *view, NSMutableString *output, NSUInteger depth) {
  if (!view || depth > 12) return;
  if ([view isKindOfClass:UILabel.class]) {
    UILabel *label = (UILabel *)view;
    [output appendFormat:@"\nlabel %@ id=%@ text=%@ accessibility=%@ frame=%@",
      NSStringFromClass(label.class),
      label.accessibilityIdentifier.length ? label.accessibilityIdentifier : @"(none)",
      label.text ?: @"(nil)",
      label.accessibilityLabel ?: @"(nil)",
      NSStringFromCGRect(label.frame)];
  } else if (depth < 4) {
    [output appendFormat:@"\nview %@ frame=%@", NSStringFromClass(view.class), NSStringFromCGRect(view.frame)];
  }
  for (UIView *child in view.subviews) SGRAppendTrackLabelDiagnostics(child, output, depth + 1);
}

static void refreshPlayerInfoLabels(void) {
  UIView *host = sg_host;
  if (!host) host = sg_info.viewIfLoaded;
  if (!host) return;
  SPTPlayerTrack *track = SGPlayerState().track;
  if (!track) return;
  NSDictionary *metadata = [track.metadata isKindOfClass:NSDictionary.class] ? track.metadata : nil;
  NSString *albumURI = [metadata[@"album_uri"] isKindOfClass:NSString.class] ? metadata[@"album_uri"] : nil;
  NSDictionary *edit = SGTrackEditFor(SGURIString(track.URI), albumURI);
  NSString *titleText = [edit[@"title"] isKindOfClass:NSString.class] && ((NSString *)edit[@"title"]).length
      ? edit[@"title"] : track.trackTitle;
  NSString *artistText = [edit[@"artist"] isKindOfClass:NSString.class] && ((NSString *)edit[@"artist"]).length
      ? edit[@"artist"] : track.artistName;

  static NSString *lastTrackURI;
  NSString *currentURI = SGURIString(track.URI) ?: @"";
  BOOL trackChanged = ![currentURI isEqualToString:lastTrackURI ?: @""];
  if (trackChanged) {
    lastTrackURI = [currentURI copy];
    objc_setAssociatedObject(host, &kTitleKey, nil, OBJC_ASSOCIATION_ASSIGN);
    objc_setAssociatedObject(host, &kArtistKey, nil, OBJC_ASSOCIATION_ASSIGN);
  }

  UILabel *title = (UILabel *)SGRFindByIdentifier(host, @"now-playing-title-label", &kTitleKey);
  UILabel *artist = (UILabel *)SGRFindByIdentifier(host, @"now-playing-subtitle-label", &kArtistKey);

  // Redesigned Spotify may expose TrackInfoInput instead of legacy label identifiers.
  if (![title isKindOfClass:UILabel.class]) {
    title = SGRLabelMatchingTrackText(host, @[track.trackTitle ?: @"", titleText ?: @""], nil);
  }
  if (![artist isKindOfClass:UILabel.class]) {
    artist = SGRLabelMatchingTrackText(host, @[track.artistName ?: @"", artistText ?: @""], title);
  }

  static NSString *lastDiagnostic;
  static CFAbsoluteTime lastDiagnosticTime = 0;
  NSMutableString *diagnostic = [NSMutableString stringWithFormat:
    @"REDESIGNED PLAYER INFO DIAGNOSTIC\ntrack=%@\noriginal title=%@\noriginal artist=%@\nedited title=%@\nedited artist=%@\nhost=%@\nmatched title=%@ (%@)\nmatched artist=%@ (%@)",
    currentURI.length ? currentURI : @"(no URI)",
    track.trackTitle ?: @"(nil)",
    track.artistName ?: @"(nil)",
    titleText ?: @"(nil)",
    artistText ?: @"(nil)",
    NSStringFromClass(host.class),
    title ? NSStringFromClass(title.class) : @"(not found)",
    title.text ?: @"(nil)",
    artist ? NSStringFromClass(artist.class) : @"(not found)",
    artist.text ?: @"(nil)"];
  SGRAppendTrackLabelDiagnostics(host, diagnostic, 0);
  CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
  if (![diagnostic isEqualToString:lastDiagnostic] && (now - lastDiagnosticTime) >= 10.0) {
    lastDiagnostic = [diagnostic copy];
    lastDiagnosticTime = now;
    SGLogLong(@"REDESIGNED_PLAYER_INFO", diagnostic);
  }

  if ([title isKindOfClass:UILabel.class] && titleText.length && ![title.text isEqualToString:titleText]) title.text = titleText;
  if ([artist isKindOfClass:UILabel.class] && artistText.length && ![artist.text isEqualToString:artistText]) artist.text = artistText;
}

#if 0 // duplicate definitions of the two functions above
static void SGRAppendTrackLabelDiagnostics(UIView *view, NSMutableString *output, NSUInteger depth) {
  if (!view || depth > 12) return;
  if ([view isKindOfClass:UILabel.class]) {
    UILabel *label = (UILabel *)view;
    [output appendFormat:@"\\nlabel %@ id=%@ text=%@ accessibility=%@ frame=%@",
      NSStringFromClass(label.class),
      label.accessibilityIdentifier.length ? label.accessibilityIdentifier : @"(none)",
      label.text ?: @"(nil)",
      label.accessibilityLabel ?: @"(nil)",
      NSStringFromCGRect(label.frame)];
  } else if (depth < 4) {
    [output appendFormat:@"\\nview %@ frame=%@", NSStringFromClass(view.class), NSStringFromCGRect(view.frame)];
  }
  for (UIView *child in view.subviews) SGRAppendTrackLabelDiagnostics(child, output, depth + 1);
}

static void refreshPlayerInfoLabels(void) {
  UIView *host = sg_host;
  if (!host) host = sg_info.viewIfLoaded;
  if (!host) return;
  SPTPlayerTrack *track = SGPlayerState().track;
  if (!track) return;
  NSDictionary *metadata = [track.metadata isKindOfClass:NSDictionary.class] ? track.metadata : nil;
  NSString *albumURI = [metadata[@"album_uri"] isKindOfClass:NSString.class] ? metadata[@"album_uri"] : nil;
  NSDictionary *edit = SGTrackEditFor(SGURIString(track.URI), albumURI);
  NSString *titleText = [edit[@"title"] isKindOfClass:NSString.class] && ((NSString *)edit[@"title"]).length
      ? edit[@"title"] : track.trackTitle;
  NSString *artistText = [edit[@"artist"] isKindOfClass:NSString.class] && ((NSString *)edit[@"artist"]).length
      ? edit[@"artist"] : track.artistName;
  UILabel *title = (UILabel *)SGRFindByIdentifier(host, @"now-playing-title-label", &kTitleKey);
  UILabel *artist = (UILabel *)SGRFindByIdentifier(host, @"now-playing-subtitle-label", &kArtistKey);

  // Redesigned Spotify may expose TrackInfoInput instead of legacy label identifiers.
  if (![title isKindOfClass:UILabel.class]) {
    title = SGRLabelMatchingTrackText(host, @[track.trackTitle ?: @"", titleText ?: @""], nil);
  }
  if (![artist isKindOfClass:UILabel.class]) {
    artist = SGRLabelMatchingTrackText(host, @[track.artistName ?: @"", artistText ?: @""], title);
  }

  static NSString *lastDiagnostic;
  NSMutableString *diagnostic = [NSMutableString stringWithFormat:
    @"REDESIGNED PLAYER INFO DIAGNOSTIC\\ntrack=%@\\noriginal title=%@\\noriginal artist=%@\\nedited title=%@\\nedited artist=%@\\nhost=%@\\nmatched title=%@ (%@)\\nmatched artist=%@ (%@)",
    SGURIString(track.URI) ?: @"(no URI)",
    track.trackTitle ?: @"(nil)",
    track.artistName ?: @"(nil)",
    titleText ?: @"(nil)",
    artistText ?: @"(nil)",
    NSStringFromClass(host.class),
    title ? NSStringFromClass(title.class) : @"(not found)",
    title.text ?: @"(nil)",
    artist ? NSStringFromClass(artist.class) : @"(not found)",
    artist.text ?: @"(nil)"];
  SGRAppendTrackLabelDiagnostics(host, diagnostic, 0);
  if (![diagnostic isEqualToString:lastDiagnostic]) {
    lastDiagnostic = [diagnostic copy];
    SGLogLong(@"REDESIGNED_PLAYER_INFO", diagnostic);
  }

  if ([title isKindOfClass:UILabel.class] && titleText.length && ![title.text isEqualToString:titleText]) title.text = titleText;
  if ([artist isKindOfClass:UILabel.class] && artistText.length && ![artist.text isEqualToString:artistText]) artist.text = artistText;
}
#endif

%hook UILabel

- (void)setText:(NSString *)text {
  NSString *identifier = self.accessibilityIdentifier;
  if ([identifier isEqualToString:@"now-playing-title-label"] ||
      [identifier isEqualToString:@"now-playing-subtitle-label"]) {
    SPTPlayerTrack *track = SGPlayerState().track;
    NSDictionary *metadata = [track.metadata isKindOfClass:NSDictionary.class] ? track.metadata : nil;
    NSString *albumURI = [metadata[@"album_uri"] isKindOfClass:NSString.class] ? metadata[@"album_uri"] : nil;
    NSDictionary *edit = track ? SGTrackEditFor(SGURIString(track.URI), albumURI) : nil;
    NSString *custom = [identifier isEqualToString:@"now-playing-title-label"] ? edit[@"title"] : edit[@"artist"];
    if ([custom isKindOfClass:NSString.class] && custom.length) text = custom;
    else if ([identifier isEqualToString:@"now-playing-title-label"] && track.trackTitle.length) text = track.trackTitle;
    else if ([identifier isEqualToString:@"now-playing-subtitle-label"] && track.artistName.length) text = track.artistName;
  }
  %orig(text);
}

%end

static void replace(void) {
  UIView *host = sg_host;
  refreshPlayerInfoLabels();
  if (!host || sg_moving) return;
  syncLandscapeButton(host);
  static NSUInteger lookedAgain;
  SGRLyricsLayout l = layoutIn(host);
  if (sg_open && !l.ok) {
    static BOOL logged;
    if (!logged) {
      logged = YES;
      SGLog(@"redesign player: the lyrics could not be measured again (stage %.0fx%.0f, lift %.0f)",
            l.stage.size.width, l.stage.size.height, l.lift);
    }
    if (lookedAgain++ < 20) {
      __weak UIView *weakHost = host;
      dispatch_async(dispatch_get_main_queue(), ^{
        [weakHost setNeedsLayout];
      });
    }
    SGRPlayerLyricsOverlay *overlay = objc_getAssociatedObject(host, &kOverlayKey);
    if (overlay.superview) clipStageAboveControls(overlay);
    return;
  }
  lookedAgain = 0;
  placeTitleRow(l);
  sg_floating.viewIfLoaded.alpha = sg_open ? 0 : 1;
  if (!sg_open) return;
  SGRPlayerLyricsOverlay *overlay = objc_getAssociatedObject(host, &kOverlayKey);
  if (!overlay.superview) return;
  if (overlay.superview == host && host.subviews.lastObject != overlay) [host bringSubviewToFront:overlay];
  if (sg_alone) {
    l.stage = aloneStage(host, l);
    fadeControls(YES);
  }
  place(overlay, host, l);
  overlay.thumb.transform = thumbTransform(l);
  overlay.cover.layer.cornerRadius = thumbRadius(l, YES);
  overlay.lyrics.frame = overlay.stage.bounds;
  SGRPlayerCoverList().alpha = 0;
}

#pragma mark - the units

%hook _TtC19NowPlaying_ViewImpl24NowPlayingViewController

- (void)viewDidLayoutSubviews {
  %orig;
  UIView *host = ((UIViewController *)self).viewIfLoaded;
  if (!host || host.bounds.size.height < kLivingHeight) return;
  SGCustomBackgroundApplyToView(host);
  sg_player = (UIViewController *)self;
  if (sg_host != host) {
    sg_host = host;
    [host addGestureRecognizer:[SGRPlayerTouchWatcher new]];
    SGRPlayerWake *wake = [SGRPlayerWake new];
    [host addGestureRecognizer:wake];
    sg_wake = wake;
    SGLog(@"redesign player: the lyrics have the player's view %.0fx%.0f", host.bounds.size.width, host.bounds.size.height);
  }
  replace();
}

- (void)viewWillDisappear:(BOOL)animated {
  if (sg_open) setOpen(NO, NO);
  %orig;
}

%end

%hook _TtC20NowPlaying_ModesImpl23InformationElementsUnit

- (void)viewDidLayoutSubviews {
  %orig;
  UIViewController *unit = (UIViewController *)self;
  sg_info = unit;
  UIView *host = unit.viewIfLoaded;
  UIView *label = SGRFindByIdentifier(host, @"now-playing-title-label", &kTitleKey);
  UIView *element = nil;
  for (UIView *v = label; v && v != host; v = v.superview) {
    if ([v.superview isKindOfClass:UIStackView.class]) {
      element = v;
      break;
    }
  }
  if (element && sg_titleElement != element) {
    sg_titleElement = element;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
      SGLog(@"redesign player: the title rides on %@ %@", NSStringFromClass(element.class), NSStringFromCGRect(element.frame));
    });
  }
  replace();
}

%end

%hook _TtC20NowPlaying_ModesImpl19DurationElementUnit

- (void)viewDidLayoutSubviews {
  %orig;
  sg_duration = (UIViewController *)self;
  replace();
}

%end

%hook _TtC20NowPlaying_ModesImpl20FloatingElementsUnit

- (void)viewDidLayoutSubviews {
  %orig;
  sg_floating = (UIViewController *)self;
  replace();
}

%end

#pragma mark - the track changing under them

@interface SGRPlayerLyricsWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGRPlayerLyricsWatcher {
  NSString *_track;
  BOOL _graceOver;
}

- (instancetype)init {
  if (!(self = [super init])) return nil;
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(editsChanged:) name:SGLocalFileEditsDidChangeNotification object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(linesKept:) name:SGKaraokeLinesDidChangeNotification object:nil];
  return self;
}

- (void)editsChanged:(NSNotification *)note {
  SPTPlayerState *state = SGPlayerState();
  NSString *track = SGURIString(state.track.URI);
  id album = state.track.metadata[@"album_uri"];
  NSString *albumURI = [album isKindOfClass:NSString.class] ? album : nil;
  NSString *editedTrack = [note.object isKindOfClass:NSString.class] ? note.object : nil;
  NSString *editedAlbum = [note.userInfo[@"albumURI"] isKindOfClass:NSString.class] ? note.userInfo[@"albumURI"] : nil;
  if (![editedTrack isEqualToString:track] && ![editedAlbum isEqualToString:albumURI]) return;
  SGRPlayerLyricsChanged();
}

- (void)linesKept:(NSNotification *)note {
  if (SGRPlayerLyricsAvailable()) {
    SGRPlayerLyricsChanged();
    return;
  }
  if ([note.object isEqual:SGKaraokePlayingTrack()]) [self closeIfNone];
}

- (void)closeIfNone {
  if (!_graceOver || !sg_open || SGRPlayerLyricsAvailable() || SGKaraokeLooking(SGKaraokePlayingTrack())) return;
  NSString *playingTrack = SGURIString(SGPlayerState().track.URI);
  if (!playingTrack || ![playingTrack isEqualToString:_track]) return;
  SGLog(@"redesign player: no lyrics for the track that came on, the cover is back");
  setOpen(NO, YES);
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
  refreshPlayerInfoLabels();
  dispatch_async(dispatch_get_main_queue(), ^{
    refreshPlayerInfoLabels();
    if (sg_host) syncLandscapeButton(sg_host);
  });
  if (state.isPaused) {
    setAlone(NO, YES);
    [sg_rest invalidate];
    sg_rest = nil;
  } else if (!sg_rest && !sg_alone) {
    restartRest();
  }
  NSString *track = SGURIString(state.track.URI);
  if (!track || [track isEqualToString:_track]) return;
  _track = track;
  _graceOver = NO;
  SGRPlayerLyricsChanged();
  for (NSNumber *wait in @[@0.25, @1]) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      if ([self->_track isEqualToString:track]) SGRPlayerLyricsChanged();
    });
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kLyricsGrace * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (![self->_track isEqualToString:track]) return;
    self->_graceOver = YES;
    [self closeIfNone];
  });
}

@end

static SGRPlayerLyricsWatcher *sg_watcher;

%ctor {
  if (!SGRedesignedUI()) return;
  %init;
  [NSNotificationCenter.defaultCenter addObserverForName:@"SGShortcutToggleLyrics" object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
    if (SGRPlayerLyricsAvailable()) SGRPlayerToggleLyrics();
  }];
  sg_watcher = [SGRPlayerLyricsWatcher new];
  SGAddPlayerStateObserver(sg_watcher);
  [NSNotificationCenter.defaultCenter addObserverForName:SGLocalFileEditsDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
    refreshPlayerInfoLabels();
    dispatch_async(dispatch_get_main_queue(), ^{
      refreshPlayerInfoLabels();
    });
  }];
  [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
    setAlone(NO, NO);
    [sg_rest invalidate];
    sg_rest = nil;
  }];
  [NSNotificationCenter.defaultCenter addObserverForName:SGSingDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
    if (!sg_open || !sg_host) return;
    syncSingControl(objc_getAssociatedObject(sg_host, &kOverlayKey));
  }];
  [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
    restartRest();
    SGRPlayerLyricsChanged();
    for (NSNumber *wait in @[@1, @3]) {
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRPlayerLyricsChanged();
      });
    }
  }];
  [NSNotificationCenter.defaultCenter addObserverForName:UIAccessibilityVoiceOverStatusDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
    setAlone(NO, YES);
    restartRest();
  }];
  [NSNotificationCenter.defaultCenter addObserverForName:SGRNowPlayingArtworkDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
    if (!sg_open) return;
    SGRPlayerLyricsOverlay *overlay = objc_getAssociatedObject(sg_host, &kOverlayKey);
    overlay.cover.image = SGRNowPlayingArtwork(NULL, NULL);
  }];
  SGRequireClasses(@[
    @"_TtC19NowPlaying_ViewImpl24NowPlayingViewController",
    @"_TtC20NowPlaying_ModesImpl23InformationElementsUnit",
    @"_TtC20NowPlaying_ModesImpl19DurationElementUnit",
    @"_TtC20NowPlaying_ModesImpl20FloatingElementsUnit",
  ]);
}