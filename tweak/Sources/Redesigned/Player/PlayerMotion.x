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
    if (!image) return nil;
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    if (!width || !height) return nil;
    NSUInteger rows = MAX((NSUInteger)1, (NSUInteger)ceil(height * kFootRows));
    // A few rows at the bottom, repeated across the foot and blurred so a sharp edge does not show.
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef strip = CGBitmapContextCreate(NULL, width, rows, 8, 0, space,
                                               (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    if (!strip) { CGColorSpaceRelease(space); return nil; }
    CGContextDrawImage(strip, CGRectMake(0, -(CGFloat)(height - rows), width, height), image);
    CGImageRef slice = CGBitmapContextCreateImage(strip);
    CGContextRelease(strip);
    if (!slice) { CGColorSpaceRelease(space); return nil; }

    CIImage *ci = [CIImage imageWithCGImage:slice];
    CGImageRelease(slice);
    CGFloat radius = MAX(8, width * 0.08);
    // Clamp the strip before blurring so transparent pixels at its edges do not pull the blur dark.
    CIImage *clamped = [ci imageByClampingToExtent];
    CIFilter *blur = [CIFilter filterWithName:@"CIGaussianBlur"];
    [blur setValue:clamped forKey:kCIInputImageKey];
    [blur setValue:@(radius) forKey:kCIInputRadiusKey];
    CIImage *blurred = [blur.outputImage imageByCroppingToRect:ci.extent];
    static CIContext *context;
    if (!context) context = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer: @YES}];
    CGImageRef out = [context createCGImage:blurred fromRect:ci.extent];
    CGColorSpaceRelease(space);
    return out;
}

static CGFloat luminanceOf(CGImageRef image) {
    if (!image) return 0.5;
    unsigned char pixel[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return 0.5;
    CGContextDrawImage(ctx, CGRectMake(0, 0, 1, 1), image);
    CGContextRelease(ctx);
    return (0.2126 * pixel[0] + 0.7152 * pixel[1] + 0.0722 * pixel[2]) / 255.0;
}

static CGFloat dimFor(CGFloat luminance, BOOL lyrics) {
    // A linear ramp over a narrow band: dark clips stay near the floor, bright ones hit the ceiling.
    CGFloat t = (luminance - 0.25) / 0.55;
    CGFloat dim = kDimLeast + MAX(0, MIN(1, t)) * (kDimMost - kDimLeast);
    if (lyrics) dim = MIN(kDimMost, dim + kDimLyrics);
    return dim;
}

static void measureFrames(AVAsset *asset, NSUInteger token, void (^done)(CGFloat luminance)) {
    NSArray<NSString *> *keys = @[@"tracks", @"duration"];
    [asset loadValuesAsynchronouslyForKeys:keys completionHandler:^{
        AVKeyValueStatus status = [asset statusOfValueForKey:@"tracks" error:nil];
        if (status != AVKeyValueStatusLoaded) return;
        NSArray<AVAssetTrack *> *tracks = [asset tracksWithMediaType:AVMediaTypeVideo];
        if (!tracks.count) return;
        AVAssetImageGenerator *gen = [AVAssetImageGenerator assetImageGeneratorWithAsset:asset];
        gen.appliesPreferredTrackTransform = YES;
        gen.maximumSize = CGSizeMake(64, 64);
        gen.requestedTimeToleranceBefore = CMTimeMake(1, 2);
        gen.requestedTimeToleranceAfter = CMTimeMake(1, 2);

        NSMutableArray<NSValue *> *times = [NSMutableArray arrayWithCapacity:3];
        [times addObject:[NSValue valueWithCMTime:kCMTimeZero]];
        Float64 seconds = CMTimeGetSeconds(asset.duration);
        for (size_t i = 0; i < sizeof kMeasuredAt / sizeof *kMeasuredAt; i++) {
            if (isfinite(seconds) && seconds > 0 && kMeasuredAt[i] >= seconds) continue;
            [times addObject:[NSValue valueWithCMTime:CMTimeMakeWithSeconds(kMeasuredAt[i], 600)]];
        }

        __block NSUInteger count = 0;
        __block CGFloat sum = 0;
        NSUInteger expected = times.count;
        [gen generateCGImagesAsynchronouslyForTimes:times completionHandler:^(CMTime requested, CGImageRef image,
                                                                           CMTime actual, AVAssetImageGeneratorResult result,
                                                                           NSError *error) {
            (void)requested; (void)actual; (void)error;
            CGFloat luma = result == AVAssetImageGeneratorSucceeded ? luminanceOf(image) : -1;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (luma >= 0) { sum += luma; count++; }\n                if (count == expected && done) done(sum / count);
            });
        }];
    }];
}

#pragma mark - the clip view

@interface SGRPlayerMotionView : UIView
@property (nonatomic) CGFloat screenHeight;
@property (nonatomic, readonly) BOOL isDisplayReady;
@property (nonatomic, copy) void (^gaveUp)(void);
@property (nonatomic, copy) void (^readyStateChanged)(BOOL ready);
@property (nonatomic, copy) void (^firstFrameDrawn)(void);
- (void)playFile:(NSURL *)file poster:(UIImage *)poster;
- (void)setBlurred:(BOOL)blurred animated:(BOOL)animated;
- (void)appear:(BOOL)animated then:(void (^)(void))done;
- (void)disappear:(void (^)(void))done;
@end

@implementation SGRPlayerMotionView {
    UIImageView *_poster;
    AVPlayer *_player;
    AVPlayerLayer *_video;
    id _readyObserver, _endedObserver;
    NSUInteger _token;
    UIView *_foot;
    CAGradientLayer *_footMask;
    UIView *_dim;
    UIVisualEffectView *_blur;
    CAGradientLayer *_blurMask;
    BOOL _blurred;
    BOOL _tall;
    BOOL _appeared;
    BOOL _timedOut;
    BOOL _readyNotified;
    BOOL _firstFrameNotified;
    CGFloat _luminance;
    BOOL _hasLuminance;
}

static void setLayerOpacity(CALayer *layer, float opacity, BOOL animated) {
    if (!layer) return;
    float from = (layer.presentationLayer ?: layer).opacity;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.opacity = opacity;
    if (animated) {
        CABasicAnimation *a = [CABasicAnimation animationWithKeyPath:@"opacity"];
        a.fromValue = @(from);
        a.toValue = @(opacity);
        a.duration = SGRCrossfade;
        a.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [layer addAnimation:a forKey:@"opacity"];
    } else {
        [layer removeAnimationForKey:@"opacity"];
    }
    [CATransaction commit];
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.userInteractionEnabled = NO;
    self.clipsToBounds = YES;
    self.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
    self.layer.cornerCurve = kCACornerCurveContinuous;

    _poster = [UIImageView new];
    _poster.contentMode = UIViewContentModeScaleAspectFill;
    [self addSubview:_poster];

    _video = [AVPlayerLayer new];
    _video.videoGravity = AVLayerVideoGravityResizeAspectFill;
    _video.opacity = 0;
    [self.layer addSublayer:_video];

    _foot = [UIView new];
    _foot.userInteractionEnabled = NO;
    _footMask = [CAGradientLayer layer];
    _footMask.colors = @[(id)UIColor.clearColor.CGColor, (id)UIColor.whiteColor.CGColor];
    _footMask.locations = @[@0, @1];
    _foot.layer.mask = _footMask;
    [self addSubview:_foot];

    _dim = [UIView new];
    _dim.userInteractionEnabled = NO;
    _dim.backgroundColor = UIColor.blackColor;
    _dim.alpha = kDimLeast;
    [self addSubview:_dim];

    _blur = [[UIVisualEffectView alloc] initWithEffect:nil];
    _blur.userInteractionEnabled = NO;
    _blurMask = [CAGradientLayer layer];
    _blurMask.colors = @[(id)UIColor.clearColor.CGColor, (id)UIColor.whiteColor.CGColor];
    _blur.layer.mask = _blurMask;
    [self addSubview:_blur];

    self.alpha = 0;
    return self;
}

- (void)dealloc {
    [self stopPlayer];
}

- (void)stopPlayer {
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    if (_readyObserver) { [nc removeObserver:_readyObserver]; _readyObserver = nil; }
    if (_endedObserver) { [nc removeObserver:_endedObserver]; _endedObserver = nil; }
    [_player pause];
    _video.player = nil;
    _player = nil;
}

- (BOOL)isDisplayReady {
    return _video.readyForDisplay;
}

- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                       change:(NSDictionary *)change context:(void *)context {
    if (object == _video && [keyPath isEqualToString:@"readyForDisplay"] && _video.readyForDisplay) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self revealVideo];
        });
    }
}

- (void)revealVideo {
    if (!_video.readyForDisplay || _video.opacity > 0.99) return;
    setLayerOpacity(_video, 1, self.window != nil);
    if (!_readyNotified) {
        _readyNotified = YES;
        if (self.readyStateChanged) self.readyStateChanged(YES);
    }
    if (!_firstFrameNotified) {
        _firstFrameNotified = YES;
        if (self.firstFrameDrawn) self.firstFrameDrawn();
    }
}

- (void)playFile:(NSURL *)file poster:(UIImage *)poster {
    [self stopPlayer];
    _timedOut = NO;
    _readyNotified = NO;
    _firstFrameNotified = NO;
    _hasLuminance = NO;
    _poster.image = poster;
    _video.opacity = 0;
    _luminance = luminanceOf(poster.CGImage);
    _hasLuminance = YES;

    CGSize size = poster.size;
    _tall = size.height > 0 && size.width > 0 && size.height / size.width >= kCanvasAspect;
    CGImageRef footImage = blurredFoot(poster.CGImage);
    if (footImage) {
        _foot.layer.contents = (__bridge id)footImage;
        CGImageRelease(footImage);
    }

    NSUInteger token = ++_token;
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:file options:nil];
    AVPlayerItem *item = [AVPlayerItem playerItemWithAsset:asset];
    AVPlayer *player = [AVPlayer playerWithPlayerItem:item];
    player.muted = YES;
    player.actionAtItemEnd = AVPlayerActionAtItemEndNone;
    _player = player;
    _video.player = player;

    __weak typeof(self) weakSelf = self;
    _endedObserver = [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification
                                                                   object:item
                                                                    queue:[NSOperationQueue mainQueue]
                                                               usingBlock:^(NSNotification *note) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self->_token != token) return;
        [self->_player seekToTime:kCMTimeZero];
        [self->_player play];
    }];

    [_video addObserver:self forKeyPath:@"readyForDisplay" options:NSKeyValueObservingOptionNew context:nil];
    [player play];
    [self applyDimAnimated:NO];

    measureFrames(asset, token, ^(CGFloat luminance) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self->_token != token) return;
        self->_luminance = luminance;
        self->_hasLuminance = YES;
        [self applyDimAnimated:YES];
    });

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kGiveUp * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) self = weakSelf;
        if (!self || self->_token != token || self->_video.readyForDisplay || self->_timedOut) return;
        self->_timedOut = YES;
        if (self.gaveUp) self.gaveUp();
    });
}

- (void)applyDimAnimated:(BOOL)animated {
    CGFloat luma = _hasLuminance ? _luminance : 0.5;
    CGFloat dim = dimFor(luma, _blurred);
    if (!animated) {
        _dim.alpha = dim;
        return;
    }
    [UIView animateWithDuration:SGRCrossfade delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self->_dim.alpha = dim;
    } completion:nil];
}

- (void)setBlurred:(BOOL)blurred animated:(BOOL)animated {
    _blurred = blurred;
    UIVisualEffect *effect = blurred ? [UIBlurEffect effectWithStyle:UIBlurEffectStyleDark] : nil;
    if (!animated) {
        _blur.effect = effect;
        [self applyDimAnimated:NO];
        return;
    }
    [UIView animateWithDuration:SGRCrossfade delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self->_blur.effect = effect;
        [self applyDimAnimated:YES];
    } completion:nil];
}

- (void)appear:(BOOL)animated then:(void (^)(void))done {
    _appeared = YES;
    if (!animated || !self.window) {
        self.alpha = 1;
        if (done) done();
        return;
    }
    [UIView animateWithDuration:SGRCrossfade delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.alpha = 1;
    } completion:^(BOOL finished) {
        if (done) done();
    }];
}

- (void)disappear:(void (^)(void))done {
    _appeared = NO;
    [self stopPlayer];
    if (!self.window) {
        self.alpha = 0;
        if (done) done();
        return;
    }
    [UIView animateWithDuration:SGRCrossfade delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.alpha = 0;
    } completion:^(BOOL finished) {
        if (done) done();
    }];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    if (CGRectIsEmpty(bounds)) return;
    CGFloat clipHeight = _tall ? MAX(bounds.size.height, self.screenHeight) : MIN(bounds.size.height, bounds.size.width * kCanvasAspect);
    CGRect clipRect = CGRectMake(0, 0, bounds.size.width, clipHeight);
    _poster.frame = clipRect;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _video.frame = clipRect;
    [CATransaction commit];

    CGFloat footY = CGRectGetMaxY(clipRect);
    CGFloat footHeight = MAX(0, bounds.size.height - footY);
    _foot.frame = CGRectMake(0, footY, bounds.size.width, footHeight);
    _footMask.frame = _foot.bounds;

    _dim.frame = bounds;
    _blur.frame = bounds;
    CGFloat blurStart = _blurred ? 0 : MAX(bounds.size.height * kBlurByControls, footY - kBlurRamp);
    CGFloat blurEnd = MIN(bounds.size.height, blurStart + kBlurRamp);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _blurMask.frame = _blur.bounds;
    if (bounds.size.height > 0) {
        _blurMask.locations = @[@(blurStart / bounds.size.height), @(blurEnd / bounds.size.height)];
    }
    [CATransaction commit];
}

@end

static void syncPlaying(BOOL playing) {
    // Keep playback synced with player state.
    (void)playing;
}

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
    // Keep the cover visible when no animated clip is covering the player,
    // even if Animated mode is currently falling back to Fill.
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
        };
        motion.firstFrameDrawn = ^{
            SGRPlayerMotionView *target = weakMotion;
            if (!target || sg_motion != target) return;
            SGLog(@"redesign player: animated artwork %@ covering field", file.lastPathComponent);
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
