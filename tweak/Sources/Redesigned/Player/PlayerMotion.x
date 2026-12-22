// Player redesign: Animated artwork, the track's Canvas or Apple Music's animated cover behind the player,
// the way the Music app draws it. The clip starts at the top of the visible player, sharp to near its foot,
// where it dissolves into its own last rows drawn on down to the bottom of the field, so it ends in its own
// color rather than on the Fluid field. A blur comes in from the seam (from above the controls for a
// Canvas as tall as the screen) and lies under the controls; behind the lyrics the whole clip is blurred.
// The player's square cover goes while a clip plays, so a track without one keeps its cover over Fluid
// (PlayerField.x keeps the field Fluid for this choice). The player's ⋯ menu switches among every
// background style in Player Settings.
//
// The clip is a subview of the field, not of the background plane: the plane's layout brings the field to
// the front on every pass, and a sibling would end up under it. Each of the field's layout passes attaches
// it (SGRPlayerMotionFieldLaidOut), so a clip that came in before the player first opened, or a field
// Spotify built again, gets it.
//
// The clip holds still when the moving field does (SGRField.m): out of a window, with the app not in front,
// while the player opens or closes, and while the song is paused. Under Reduce Motion and in Low Power Mode
// no clip plays at all: the cover stays over Fluid, as for a track without one, until both are off again.
// While a clip is showing, the Fluid field under it is held still too, and once the clip has faded in it is
// hidden (the field's covered): the field's color is what shows above the clip on the pull that dismisses.
//
// The clip is dimmed by how bright it is (SGRPlayerClipDim): three of its frames are measured as it comes in,
// so a white Canvas is drawn darker than a black one and the white text over it keeps its contrast.
//
// A track that changes while the player cannot be seen (out of a window, or with the app not in front, which a
// locked phone's player is while it stays in its window) takes the last clip away at once, without a fade, so
// the last track's clip does not greet the player as it opens.
//
// The clip and the cover cross over: the clip fades in from its first frame (the poster, under the video
// until the video has decoded one) as the cover fades out, and fades out as the cover comes back. A clip
// that has drawn no frame of its own after kGiveUp seconds on screen is given up, and the cover comes back.
// On a skip the last clip stays a moment (kHandOver), so a clip already in the store (the next track's is
// fetched ahead, SGMotionFollower) crosses over it with no cover between.
//
// Spotify's music video (Switch to video) draws in one of three of its units, each told by its video surface
// as the video comes and goes: while one shows it, the clip goes and the cover comes back, as for Fluid.

#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SGLastTrack.h"
#import "Shared/Player/SpeedPitch.h"
#import "Player.h"

NSNotificationName const SGRPlayerBlurOpacityDidChangeNotification = @"spotifyglass.redesign.player.blurOpacityDidChange";
static NSNotificationName const SGRPlayerMotionPreviewDidChangeNotification = @"spotifyglass.redesign.player.motionPreviewDidChange";
static NSString *const kLyricsBlurByTrackKey = @"spotifyglass.redesign.player.lyricsBlurByTrack";

static BOOL lyricsBlurEnabledForTrack(NSString *track);
static NSString *currentLyricsBlurTrack(void);
static void refreshLyricsBlurForTrack(NSString *track);

// Where the clip starts dissolving into its foot, as a share of its height.
static const CGFloat kFootFrom = 0.9;
// The share of the poster's height, at its bottom, drawn on down as the foot (one pixel row at least).
static const CGFloat kFootRows = 0.01;
// A clip this much taller than wide is a Canvas, drawn to the window's full height.
static const CGFloat kCanvasAspect = 1.5;
// The blur starts at the seam, or this share of the screen down where that is higher, so it is under the
// controls whatever the clip's shape; it is whole kBlurRamp points below its start.
static const CGFloat kBlurByControls = 0.6, kBlurRamp = 96;
// Seconds a clip may be on screen in front without drawing a frame before it is given up.
static const NSTimeInterval kGiveUp = 5;
// Seconds the last track's clip stays on a skip for the next one's to come in over it.
static const NSTimeInterval kHandOver = 0.4;
// The dim's floor and ceiling, and what the lyrics add to it.
static const CGFloat kDimLeast = 0.04, kDimMost = 0.45, kDimLyrics = 0.10;
// The frames measured for the dim besides the poster, in seconds into the clip (one past its end is skipped).
static const double kMeasuredAt[] = {1, 2};

static CGImageRef blurredFoot(CGImageRef image) {
    if (!image) return NULL;
    CIImage *input = [CIImage imageWithCGImage:image];
    CGRect extent = input.extent;
    CGFloat radius = MAX(12, MIN(extent.size.width, extent.size.height) * 0.06);
    CIImage *output = [[[input imageByClampingToExtent] imageByApplyingGaussianBlurWithSigma:radius] imageByCroppingToRect:extent];
    static CIContext *context;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        context = [CIContext contextWithOptions:@{kCIContextCacheIntermediates: @NO}];
    });
    return [context createCGImage:output fromRect:extent];
}

CGFloat SGRPlayerClipDim(CGFloat luminance, BOOL contrast, BOOL lyrics) {
    CGFloat ratio = contrast ? 4.5 : 3.0, most = 1.05 / ratio - 0.05;
    CGFloat dim = luminance > most ? 1 - pow(most / luminance, 1 / 2.2) : 0;
    dim = MIN(MAX(dim, kDimLeast), kDimMost);
    return lyrics ? dim + kDimLyrics : dim;
}

static void addLuminances(CGImageRef image, NSMutableData *into) {
    if (!image) return;
    enum { kSide = 16 };
    uint8_t pixels[kSide * kSide * 4];
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels, kSide, kSide, 8, kSide * 4, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (!context) return;
    CGContextDrawImage(context, CGRectMake(0, 0, kSide, kSide), image);
    CGContextRelease(context);
    for (int i = 0; i < kSide * kSide; i++) {
        float linear[3];
        for (int c = 0; c < 3; c++) {
            float v = pixels[i * 4 + c] / 255.0f;
            linear[c] = v <= 0.04045f ? v / 12.92f : powf((v + 0.055f) / 1.055f, 2.4f);
        }
        float luminance = 0.2126f * linear[0] + 0.7152f * linear[1] + 0.0722f * linear[2];
        [into appendBytes:&luminance length:sizeof luminance];
    }
}

static CGFloat brightEnd(NSData *luminances) {
    NSUInteger count = luminances.length / sizeof(float);
    if (!count) return 0;
    NSMutableData *sorted = [luminances mutableCopy];
    qsort_b(sorted.mutableBytes, count, sizeof(float), ^int(const void *a, const void *b) {
        float x = *(const float *)a, y = *(const float *)b;
        return x < y ? -1 : x > y ? 1 : 0;
    });
    return ((const float *)sorted.bytes)[(count - 1) * 3 / 4];
}

@interface SGRPlayerMotionView : UIView <SGPlayerStateObserver>
@property (nonatomic) CGFloat screenHeight;
@property (nonatomic, copy) void (^gaveUp)(void);
@property (nonatomic, copy) void (^readyStateChanged)(BOOL ready);
@property (nonatomic, readonly, getter=isDisplayReady) BOOL displayReady;
- (void)playFile:(NSURL *)file poster:(UIImage *)poster;
- (void)appear:(BOOL)animated then:(void (^)(void))done;
- (void)setBlurred:(BOOL)blurred animated:(BOOL)animated;
@end

static void *kSGRClipReadyContext = &kSGRClipReadyContext;

@implementation SGRPlayerMotionView {
    AVQueuePlayer *_player;
    AVPlayerLooper *_looper;
    UIView *_picture;
    CALayer *_still;
    AVPlayerLayer *_clip;
    CAGradientLayer *_clipMask, *_seamMask;
    CALayer *_foot;
    CALayer *_dim;
    NSMutableData *_luminances;
    BOOL _lyricsUp, _seamUp;
    UIVisualEffectView *_seamBlur, *_lyricsBlur;
    CGFloat _aspect;
    BOOL _timing;
    BOOL _observingReady;
    BOOL _notifiedReady;
    UIViewPropertyAnimator *_seamBlurAnimator, *_lyricsBlurAnimator;
}

static UIBlurEffect *blurEffect(void) {
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
}

static CGFloat blurOpacity(NSString *key) {
    return MIN(100, MAX(0, SGInt(key, 100))) / 100.0;
}

static UIViewPropertyAnimator *setBlurIntensity(UIVisualEffectView *view, UIViewPropertyAnimator *animator, CGFloat intensity) {
    intensity = MIN(1, MAX(0, intensity));
    if (animator && animator.state != UIViewAnimatingStateInactive) [animator stopAnimation:YES];
    view.effect = nil;
    if (intensity <= 0) return nil;
    __weak UIVisualEffectView *weakView = view;
    UIViewPropertyAnimator *fractional = [[UIViewPropertyAnimator alloc] initWithDuration:1 curve:UIViewAnimationCurveLinear animations:^{
        weakView.effect = blurEffect();
    }];
    [fractional startAnimation];
    [fractional pauseAnimation];
    fractional.fractionComplete = intensity;
    return fractional;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;

    _picture = [[UIView alloc] initWithFrame:frame];
    _picture.clipsToBounds = YES;
    [self addSubview:_picture];

    _foot = [CALayer layer];
    _foot.contentsGravity = kCAGravityResize;
    [_picture.layer addSublayer:_foot];

    _still = [CALayer layer];
    _still.contentsGravity = kCAGravityResizeAspectFill;
    _still.masksToBounds = YES;

    _clip = [AVPlayerLayer layer];
    _clip.videoGravity = AVLayerVideoGravityResizeAspectFill;
    [_still addSublayer:_clip];

    _clipMask = [CAGradientLayer layer];
    _clipMask.colors = @[(id)UIColor.blackColor.CGColor, (id)UIColor.blackColor.CGColor, (id)UIColor.clearColor.CGColor];
    _clipMask.locations = @[@0, @(kFootFrom), @1];
    _still.mask = _clipMask;
    [_picture.layer addSublayer:_still];

    _dim = [CALayer layer];
    _dim.backgroundColor = UIColor.blackColor.CGColor;
    _dim.opacity = 0;
    [_picture.layer addSublayer:_dim];

    _seamBlur = [[UIVisualEffectView alloc] initWithEffect:nil];
    _seamBlur.userInteractionEnabled = NO;
    _seamMask = [CAGradientLayer layer];
    _seamMask.colors = @[(id)UIColor.clearColor.CGColor, (id)UIColor.blackColor.CGColor];
    _seamBlur.layer.mask = _seamMask;
    [self addSubview:_seamBlur];

    _lyricsBlur = [[UIVisualEffectView alloc] initWithEffect:nil];
    _lyricsBlur.userInteractionEnabled = NO;
    _lyricsBlur.alpha = 0;
    [self addSubview:_lyricsBlur];

    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(blurOpacityChanged) name:SGRPlayerBlurOpacityDidChangeNotification object:nil];
    SGAddPlayerStateObserver(self);
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self stopObservingReady];
    [_player pause];
}

- (BOOL)isDisplayReady {
    return _clip.readyForDisplay || (_still.contents != nil && self.window != nil);
}

- (void)startObservingReady {
    if (_observingReady || !_clip) return;
    [_clip addObserver:self forKeyPath:@"readyForDisplay" options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionInitial context:kSGRClipReadyContext];
    _observingReady = YES;
}

- (void)stopObservingReady {
    if (!_observingReady || !_clip) return;
    [_clip removeObserver:self forKeyPath:@"readyForDisplay" context:kSGRClipReadyContext];
    _observingReady = NO;
}

- (void)notifyReadyStateIfNeeded {
    BOOL ready = _clip.readyForDisplay;
    if (ready && !_notifiedReady) {
        _notifiedReady = YES;
        if (self.readyStateChanged) self.readyStateChanged(YES);
    }
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary<NSKeyValueChangeKey,id> *)change context:(void *)context {
    if (context == kSGRClipReadyContext && [keyPath isEqualToString:@"readyForDisplay"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self notifyReadyStateIfNeeded];
        });
        return;
    }
    [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}

- (void)blurOpacityChanged {
    [self syncBlurAnimated:YES];
}

- (void)syncBlurAnimated:(BOOL)animated {
    CGFloat seam = blurOpacity(SGRKeyPlayerCanvasBlurOpacity);
    CGFloat lyrics = blurOpacity(SGRKeyPlayerLyricsBlurOpacity);
    _seamBlurAnimator = setBlurIntensity(_seamBlur, _seamBlurAnimator, seam);
    _lyricsBlurAnimator = setBlurIntensity(_lyricsBlur, _lyricsBlurAnimator, lyrics);
    BOOL showSeam = _seamUp && seam > 0;
    BOOL showLyrics = _lyricsUp && lyrics > 0;
    void (^apply)(void) = ^{
        self->_seamBlur.alpha = showSeam ? 1 : 0;
        self->_lyricsBlur.alpha = showLyrics ? 1 : 0;
    };
    if (animated) [UIView animateWithDuration:SGRCrossfade animations:apply];
    else apply();
    [self refreshDim];
}

- (void)refreshDim {
    if (!_luminances) return;
    CGFloat luminance = brightEnd(_luminances);
    BOOL contrast = UIAccessibilityDarkerSystemColorsEnabled();
    CGFloat target = SGRPlayerClipDim(luminance, contrast, _lyricsUp);
    [CATransaction begin];
    [CATransaction setAnimationDuration:SGRCrossfade];
    _dim.opacity = (float)target;
    [CATransaction commit];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    _picture.frame = bounds;
    _lyricsBlur.frame = bounds;
    _dim.frame = bounds;

    BOOL tall = _aspect >= kCanvasAspect;
    CGFloat clipHeight = tall ? bounds.size.height : bounds.size.width / MAX(_aspect, 0.5);
    _still.frame = CGRectMake(0, 0, bounds.size.width, clipHeight);
    _clip.frame = _still.bounds;
    _clipMask.frame = _still.bounds;

    CGFloat footTop = CGRectGetMaxY(_still.frame) - 1;
    _foot.frame = CGRectMake(0, footTop, bounds.size.width, MAX(0, bounds.size.height - footTop));

    CGFloat screen = _screenHeight > 0 ? _screenHeight : bounds.size.height;
    CGFloat seamTop = tall ? MAX(clipHeight, screen * kBlurByControls) : clipHeight;
    _seamUp = seamTop < bounds.size.height - 1;
    _seamBlur.frame = CGRectMake(0, seamTop, bounds.size.width, MAX(0, bounds.size.height - seamTop));
    _seamMask.frame = _seamBlur.bounds;
    CGFloat ramp = MIN(kBlurRamp, MAX(1, _seamBlur.bounds.size.height)) / MAX((CGFloat)1, _seamBlur.bounds.size.height);
    _seamMask.locations = @[@0, @(ramp)];
    [self syncBlurAnimated:NO];
}

- (void)playFile:(NSURL *)file poster:(UIImage *)poster {
    [self stopObservingReady];
    _notifiedReady = NO;
    CGSize size = poster.size;
    _aspect = size.height > 0 ? size.width / size.height : 1;
    _luminances = [NSMutableData data];
    if (poster.CGImage) {
        addLuminances(poster.CGImage, _luminances);
        CGFloat rowHeight = MAX(1, CGImageGetHeight(poster.CGImage) * kFootRows);
        CGRect strip = CGRectMake(0, CGImageGetHeight(poster.CGImage) - rowHeight, CGImageGetWidth(poster.CGImage), rowHeight);
        CGImageRef edge = CGImageCreateWithImageInRect(poster.CGImage, strip);
        CGImageRef foot = blurredFoot(edge);
        if (edge) CGImageRelease(edge);
        if (foot) {
            _foot.contents = (__bridge id)foot;
            CGImageRelease(foot);
        }
    }
    _still.contents = (__bridge id)poster.CGImage;

    AVAsset *asset = [AVAsset assetWithURL:file];
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
    AVQueuePlayer *player = [AVQueuePlayer queuePlayerWithItems:@[item]];
    player.muted = YES;
    player.preventsDisplaySleepDuringVideoPlayback = NO;
    _player = player;
    _looper = [AVPlayerLooper playerLooperWithPlayer:player templateItem:item];
    _clip.player = player;
    [self startObservingReady];

    [self measureAsset:asset];
    [self syncPace];
    [self armGiveUp];
}

- (void)measureAsset:(AVAsset *)asset {
    __weak typeof(self) weakSelf = self;
    [asset loadValuesAsynchronouslyForKeys:@[@"tracks"] completionHandler:^{
        AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
        generator.appliesPreferredTrackTransform = YES;
        generator.maximumSize = CGSizeMake(64, 64);
        NSMutableArray<NSValue *> *times = [NSMutableArray array];
        for (size_t i = 0; i < sizeof kMeasuredAt / sizeof *kMeasuredAt; i++) {
            [times addObject:[NSValue valueWithCMTime:CMTimeMakeWithSeconds(kMeasuredAt[i], 600)]];
        }
        [generator generateCGImagesAsynchronouslyForTimes:times completionHandler:^(CMTime requested, CGImageRef image, CMTime actual, AVAssetImageGeneratorResult result, NSError *error) {
            if (result != AVAssetImageGeneratorSucceeded || !image) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(self) strongSelf = weakSelf;
                if (!strongSelf || !strongSelf->_luminances) return;
                addLuminances(image, strongSelf->_luminances);
                [strongSelf refreshDim];
            });
        }];
    }];
}

- (void)armGiveUp {
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kGiveUp * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf->_timing) return;
        if (strongSelf->_clip.readyForDisplay) return;
        if (strongSelf.gaveUp) strongSelf.gaveUp();
    });
}

- (void)appear:(BOOL)animated then:(void (^)(void))done {
    self.hidden = NO;
    self.alpha = animated ? 0 : 1;
    void (^finish)(void) = ^{ if (done) done(); };
    if (!animated) return finish();
    [UIView animateWithDuration:SGRCrossfade animations:^{ self.alpha = 1; } completion:^(BOOL _) { finish(); }];
}

- (void)disappear:(void (^)(void))done {
    _timing = YES;
    [self stopObservingReady];
    [_player pause];
    [UIView animateWithDuration:SGRCrossfade animations:^{ self.alpha = 0; } completion:^(BOOL _) {
        [self->_looper disableLooping];
        [self->_player replaceCurrentItemWithPlayerItem:nil];
        if (done) done();
    }];
}

- (void)setBlurred:(BOOL)blurred animated:(BOOL)animated {
    _lyricsUp = blurred;
    [self syncBlurAnimated:animated];
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    [self syncPace];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self syncPace];
    if (self.window) [self notifyReadyStateIfNeeded];
}

- (void)syncPace {
    SPTPlayerState *state = SGPlayerState();
    BOOL playing = state != nil && !state.isPaused;
    BOOL visible = self.window && UIApplication.sharedApplication.applicationState == UIApplicationStateActive && !SGRPlayerVisualiserShowing();
    if (playing && visible) [_player play];
    else [_player pause];
}

@end

static SGRPlayerMotionView *sg_motion;
static NSString *sg_track;
static NSString *sg_shown;
static NSUInteger sg_begun;
static NSURL *sg_motionFile;
static UIImage *sg_motionPoster;
static BOOL sg_covering;
static BOOL sg_motionReady;
static __weak CALayer *sg_maskedCovers, *sg_coverMask;

static void notifyMotionPreviewChanged(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGRPlayerMotionPreviewDidChangeNotification object:nil];
}

static void layOut(void) {
    SGRArtworkField *field = SGRPlayerField();
    if (!sg_motion || !field) return;
    if (sg_motion.superview != field) [field addSubview:sg_motion];
    sg_motion.hidden = NO;
    CGSize size = field.bounds.size;
    CGFloat screen = field.window.bounds.size.height ?: size.height;
    CGRect frame = CGRectMake(0, 0, size.width, MAX(size.height, screen) + field.bleed.bottom);
    if (!CGRectEqualToRect(sg_motion.frame, frame)) sg_motion.frame = frame;
    sg_motion.screenHeight = screen;
    if (sg_motion.alpha <= 0.001 && !sg_covering) sg_motion.alpha = 1;
    field.covered = sg_covering;
}

static void cover(BOOL covering) {
    sg_covering = covering;
    SGRPlayerField().covered = covering;
}

static void holdField(void) {
    SGRPlayerHoldField();
}

static void fadeCoverMask(CALayer *covers, CALayer *mask, float opacity, BOOL animated, void (^done)(void)) {
    id list = covers.delegate;
    animated = animated && [list isKindOfClass:UIView.class] && ((UIView *)list).window;
    CGRect bounds = covers.bounds;
    float from = (mask.presentationLayer ?: mask).opacity;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    mask.frame = CGRectInset(bounds, -3 * bounds.size.width, -bounds.size.height);
    mask.opacity = opacity;
    if (animated) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @(from);
        fade.toValue = @(opacity);
        fade.duration = SGRCrossfade;
        fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [CATransaction setCompletionBlock:done];
        [mask addAnimation:fade forKey:@"opacity"];
    } else {
        [mask removeAnimationForKey:@"opacity"];
    }
    [CATransaction commit];
    if (!animated && done) done();
}

static void setCoverShown(BOOL shown, BOOL animated) {
    CALayer *covers = shown ? sg_maskedCovers : SGRPlayerCoverList().layer;
    if (!covers) return;
    CALayer *mask = covers.mask;
    BOOL ours = mask && mask == sg_coverMask;
    if (shown) {
        sg_maskedCovers = nil;
        if (!ours) return;
        fadeCoverMask(covers, mask, 1, animated, ^{
            if (covers.mask == mask && sg_maskedCovers != covers) covers.mask = nil;
        });
        return;
    }
    if (covers == sg_maskedCovers || (mask && !ours)) return;
    if (!mask) {
        mask = [CALayer layer];
        mask.backgroundColor = UIColor.blackColor.CGColor;
        covers.mask = mask;
        sg_coverMask = mask;
    }
    sg_maskedCovers = covers;
    fadeCoverMask(covers, mask, 0, animated, nil);
}

static BOOL motionVisiblyCovering(void) {
    return sg_motion != nil && sg_motion.window != nil && (sg_motionReady || sg_motion.isDisplayReady);
}

static BOOL coverShouldBeShown(void) {
    SGRPlayerBackgroundKind background = SGRPlayerBackground();
    // Animated mode replaces the center cover only once a clip is attached and visibly ready.
    // Its fallback is a backdrop style, not a reason to hide the track's artwork.
    return background != SGRPlayerBackgroundFill
        && !(background == SGRPlayerBackgroundAnimated && motionVisiblyCovering());
}

static void updateCoverVisibility(BOOL animated) {
    setCoverShown(coverShouldBeShown(), animated);
}

void SGRPlayerMotionFieldLaidOut(void) {
    layOut();
    updateCoverVisibility(NO);
}

void SGRPlayerMotionCoverLaidOut(void) {
    updateCoverVisibility(NO);
}

BOOL SGRPlayerMotionShowing(void) {
    return sg_motion != nil;
}

static UIView *previewOf(NSURL *file, UIImage *poster) {
    static SGRPlayerMotionView *view;
    static NSURL *shownFile;
    if (view && [file isEqual:shownFile]) {
        [view appear:NO then:^{}];
        return view;
    }
    [view removeFromSuperview];
    view = [[SGRPlayerMotionView alloc] initWithFrame:CGRectZero];
    [view playFile:file poster:poster];
    [view appear:NO then:^{}];
    shownFile = file;
    return view;
}

static NSString *sg_previewTrack;
static NSURL *sg_previewFile;
static UIImage *sg_previewPoster;
static void (^sg_previewArrived)(void);

UIView *SGRPlayerMotionPreview(void (^arrived)(void)) {
    if (sg_motionFile && sg_motionPoster) {
        return previewOf(sg_motionFile, sg_motionPoster);
    }
    SGShownTrack *shown = SGShownTrackNow();
    NSString *track = shown.uri;
    if (!track) return nil;
    BOOL asked = [track isEqualToString:sg_previewTrack];
    if (asked && sg_previewFile && sg_previewPoster) {
        return previewOf(sg_previewFile, sg_previewPoster);
    }
    if (!arrived) return nil;
    sg_previewArrived = [arrived copy];
    if (asked) return nil;
    sg_previewTrack = track;
    sg_previewFile = nil;
    sg_previewPoster = nil;
    SGLog(@"redesign player: motion preview looks up the clip of %@%@%@", track, shown.current ? @"" : @", the last played", @"");
    SGMotionClipFor(track, shown.canvasURL, shown.artist, shown.album, SGMotionTall, SGMotionPixels(), ^(NSURL *file, NSString *source) {
        if (![track isEqualToString:sg_previewTrack]) return;
        if (!file) {
            sg_previewTrack = nil;
            sg_previewArrived = nil;
            return;
        }
        SGMotionPoster(file, ^(UIImage *poster) {
            if (![track isEqualToString:sg_previewTrack]) return;
            void (^done)(void) = sg_previewArrived;
            sg_previewArrived = nil;
            if (!poster || poster.size.width <= 0) {
                sg_previewTrack = nil;
                return;
            }
            sg_previewFile = file;
            sg_previewPoster = poster;
            SGLog(@"redesign player: motion preview clip from %@, %@", source, file.lastPathComponent);
            notifyMotionPreviewChanged();
            if (done) done();
        });
    });
    return nil;
}

static SGMotionFollower *sg_follower;
static NSHashTable *sg_videos;
static BOOL videoShowing(void) { return sg_videos.allObjects.count > 0; }
static BOOL motionAllowed(void) { return !SGRReduceMotion() && !NSProcessInfo.processInfo.lowPowerModeEnabled; }

static BOOL lyricsBlurEnabledForTrack(NSString *track) {
    if (!track.length) return YES;
    NSNumber *enabled = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kLyricsBlurByTrackKey][track];
    return !enabled || enabled.boolValue;
}

static NSString *currentLyricsBlurTrack(void) {
    return sg_track.length ? sg_track : (SGURIString(SGPlayerState().track.URI) ?: nil);
}

static void refreshLyricsBlurForTrack(NSString *track) {
    if (!track.length) return;
    BOOL blurred = SGRPlayerLyricsOpen() && lyricsBlurEnabledForTrack(track);
    [sg_motion setBlurred:blurred animated:NO];
    SGRArtworkField *field = SGRPlayerField();
    [field setLyricsBlurred:blurred animated:NO];
    SGRPlayerVisualiserUpdate();
}

BOOL SGRPlayerMotionLyricsBlurEnabled(void) {
    return lyricsBlurEnabledForTrack(currentLyricsBlurTrack());
}

void SGRPlayerMotionSetLyricsBlurEnabled(BOOL enabled) {
    NSString *track = currentLyricsBlurTrack();
    if (!track.length) {
        SGLog(@"redesign player: cannot save lyrics blur without a track URI");
        return;
    }
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *preferences = [[defaults dictionaryForKey:kLyricsBlurByTrackKey] mutableCopy] ?: [NSMutableDictionary dictionary];
    if (enabled) [preferences removeObjectForKey:track];
    else preferences[track] = @NO;
    [defaults setObject:preferences forKey:kLyricsBlurByTrackKey];
    SGRPlayerMotionLyricsChanged();
}

static BOOL seen(UIView *view) {
    return view.window && UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}

static void clear(BOOL animated) {
    SGRPlayerMotionView *old = sg_motion;
    sg_motion = nil;
    sg_shown = nil;
    sg_motionFile = nil;
    sg_motionPoster = nil;
    sg_motionReady = NO;
    cover(NO);
    holdField();
    animated = animated && seen(old);
    updateCoverVisibility(animated);
    SGRPlayerVisualiserUpdate();
    if (animated) [old disappear:^{ [old removeFromSuperview]; }];
    else [old removeFromSuperview];
    notifyMotionPreviewChanged();
}

static void show(NSString *track, NSURL *file) {
    if (!file || ![track isEqualToString:sg_track]) return;
    NSUInteger begun = sg_begun;
    SGMotionPoster(file, ^(UIImage *poster) {
        if (!poster || poster.size.width <= 0 || begun != sg_begun) return;
        clear(YES);
        sg_motion = [[SGRPlayerMotionView alloc] initWithFrame:CGRectZero];
        sg_shown = track;
        sg_motionReady = NO;
        SGRPlayerMotionView *motion = sg_motion;
        __weak SGRPlayerMotionView *weakMotion = motion;
        motion.gaveUp = ^{
            SGRPlayerMotionView *target = weakMotion;
            if (!target || sg_motion != target) return;
            SGLog(@"redesign player: animated artwork %@ drew nothing in %.0f s, given up", file.lastPathComponent, kGiveUp);
            clear(YES);
        };
        motion.readyStateChanged = ^(BOOL ready) {
            SGRPlayerMotionView *target = weakMotion;
            if (!target || sg_motion != target || !ready) return;
            sg_motionReady = YES;
            BOOL animated = seen(target);
            [target appear:animated then:^{
                if (sg_motion == target) {
                    cover(YES);
                    updateCoverVisibility(animated);
                }
            }];
            updateCoverVisibility(animated);
            SGLog(@"redesign player: animated artwork %@ readyForDisplay, covering field", file.lastPathComponent);
        };
        [sg_motion playFile:file poster:poster];
        sg_motionFile = file;
        sg_motionPoster = poster;
        // Attach animated artwork first, then re-assert the live-visual stage as the top field subview.
        // Otherwise this late-added video view can cover AI Concert and leave only its independent firework audio audible.
        layOut();
        holdField();
        SGRPlayerVisualiserUpdate();
        BOOL blurLyrics = SGRPlayerLyricsOpen() && lyricsBlurEnabledForTrack(track);
        [sg_motion setBlurred:blurLyrics animated:NO];
        BOOL animated = seen(sg_motion);
        motion.alpha = animated ? 0 : 1;
        if (motion.isDisplayReady) {
            sg_motionReady = YES;
            [motion appear:animated then:^{ if (sg_motion == motion) cover(YES); }];
            setCoverShown(NO, animated);
        } else {
            cover(NO);
            updateCoverVisibility(animated);
        }
        notifyMotionPreviewChanged();
        SGLog(@"redesign player: animated artwork %@, %.0fx%.0f (ready=%d)", file.lastPathComponent, poster.size.width, poster.size.height, sg_motionReady);
    });
}

void SGRPlayerMotionLyricsChanged(void) {
    NSString *track = currentLyricsBlurTrack();
    BOOL blurred = SGRPlayerLyricsOpen() && lyricsBlurEnabledForTrack(track);
    [sg_motion setBlurred:blurred animated:NO];
    SGRArtworkField *field = SGRPlayerField();
    [field setLyricsBlurred:blurred animated:NO];
    SGRPlayerVisualiserUpdate();
}

static void videoSurface(id unit, BOOL attached) {
    dispatch_async(dispatch_get_main_queue(), ^{
        BOOL was = videoShowing();
        if (attached) [sg_videos addObject:unit];
        else [sg_videos removeObject:unit];
        if (videoShowing() == was) return;
        SGLog(@"redesign player: Spotify's video %@", was ? @"gone, the clip looked up again" : @"showing, the clip away");
        [sg_follower restart];
    });
}

static BOOL beginTrack(NSString *track) {
    sg_track = track;
    sg_begun++;
    if (![track isEqualToString:sg_previewTrack]) {
        sg_previewTrack = nil;
        sg_previewFile = nil;
        sg_previewPoster = nil;
        sg_previewArrived = nil;
    }
    BOOL blurLyrics = SGRPlayerLyricsOpen() && lyricsBlurEnabledForTrack(track);
    [sg_motion setBlurred:blurLyrics animated:NO];
    [SGRPlayerField() setLyricsBlurred:blurLyrics animated:NO];
    SGRPlayerVisualiserUpdate();
    refreshLyricsBlurForTrack(track);

    BOOL wanted = SGRPlayerBackground() == SGRPlayerBackgroundAnimated && !videoShowing() && motionAllowed();
    if (wanted && [track isEqualToString:sg_shown]) return YES;
    if (!wanted || !seen(sg_motion)) {
        clear(YES);
        return wanted;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kHandOver * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([track isEqualToString:sg_track] && sg_motion && ![track isEqualToString:sg_shown]) clear(YES);
    });
    return YES;
}

#pragma mark - the ⋯ menu's background style

static void restartAnimatedArtwork(void) {
    if (!sg_follower) return;
    sg_previewTrack = nil;
    sg_previewFile = nil;
    sg_previewPoster = nil;
    sg_previewArrived = nil;
    clear(YES);
    [sg_follower restart];
}

void SGRPlayerMenuSetBackground(SGRPlayerBackgroundKind kind) {
    if (kind < SGRPlayerBackgroundStill || kind > SGRPlayerBackgroundFill) {
        SGLog(@"redesign player: ignored invalid background style %ld", (long)kind);
        return;
    }
    SGRPlayerBackgroundKind current = SGRPlayerBackground();
    if (kind == current) return;
    SGSetInt(SGRKeyPlayerBackground, kind);
    SGRArtworkField *field = SGRPlayerField();
    SGRPlayerApplyBackgroundToField(field, kind);
    [field refreshStyleAnimated:YES];
    if (current == SGRPlayerBackgroundAnimated || kind == SGRPlayerBackgroundAnimated) restartAnimatedArtwork();
    SGRPlayerVisualiserUpdate();
    SGRPlayerHoldField();
    updateCoverVisibility(YES);
    notifyMotionPreviewChanged();
    SGLog(@"redesign player: background switched to %@ from the menu", SGRPlayerBackgroundNames()[(NSUInteger)kind]);
}

%group SGRVideoSurfaces

%hook _TtC28NowPlaying_ContentLayersImpl24HorizontalVideoViewModel
- (void)videoSurfaceDidAttachVideo:(id)surface { %orig; videoSurface(self, YES); }
- (void)videoSurfaceDidDetachVideo:(id)surface { %orig; videoSurface(self, NO); }
%end

%hook _TtC28NowPlaying_ContentLayersImpl31VerticalVideoCellImplementation
- (void)videoSurfaceDidAttachVideo:(id)surface { %orig; videoSurface(self, YES); }
- (void)videoSurfaceDidDetachVideo:(id)surface { %orig; videoSurface(self, NO); }
%end

%hook _TtC22NowPlaying_ElementsKit14VideoElementUI
- (void)videoSurfaceDidAttachVideo:(id)surface { %orig; videoSurface(self, YES); }
- (void)videoSurfaceDidDetachVideo:(id)surface { %orig; videoSurface(self, NO); }
%end

%end

%ctor {
    if (!SGRedesignedUI()) return;
    sg_videos = [NSHashTable weakObjectsHashTable];
    __block BOOL allowed = motionAllowed();
    for (NSNotificationName name in @[NSProcessInfoPowerStateDidChangeNotification, UIAccessibilityReduceMotionStatusDidChangeNotification]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil usingBlock:^(NSNotification *note) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (motionAllowed() == allowed) return;
                allowed = !allowed;
                SGLog(@"redesign player: animated artwork %@", allowed ? @"allowed again, the clip looked up" : @"held off by Reduce Motion or Low Power Mode, Fluid shows");
                [sg_follower restart];
            });
        }];
    }
    sg_follower = [[SGMotionFollower alloc] initWithBegin:^BOOL(NSString *uri, SPTPlayerState *state) {
        return beginTrack(uri);
    } found:^(NSString *uri, NSURL *file) {
        if (file) show(uri, file);
        else clear(YES);
    }];
    %init(SGRVideoSurfaces);
}