#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/AudioEffects/AudioEffects.h"
#import "Shared/Audio/SGAudioPipeline.h"
#import <stdatomic.h>
#import <mach/mach_time.h>
#import <string.h>
#import <math.h>
#import <AVFoundation/AVFoundation.h>
#import "Shared/Haptics/SGMusicAnalyzer.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerEvents.h"
#import "Shared/Player/PlayerState.h"
#import "Shared/Player/SpeedPitch.h"
#import "Player.h"
#import "Shared/Audio/SGRSpectrum.h"

static void SGNOVAStartSetup(void) {}
static BOOL SGNOVAEngineIsModelLoaded(void) { return NO; }
static BOOL SGNOVAEngineIsReady(void) { return NO; }
static NSString *SGNOVAStatus(void) { return @"Unavailable (NOVA removed)"; }
static float SGNOVADownloadProgress(void) { return 0.0f; }

@interface SGNOVAConcertEngine : NSObject
@property (nonatomic, readonly) BOOL generating;
@property (nonatomic, readonly) NSUInteger completedRequests;
@property (nonatomic, readonly) NSUInteger failedRequests;
+ (instancetype)sharedEngine;
- (void)generatePrompt:(NSString *)prompt
             maxTokens:(NSUInteger)maxTokens
            completion:(void (^)(NSString *generated, NSTimeInterval elapsed, NSUInteger requestID))completion;
@end

@implementation SGNOVAConcertEngine
+ (instancetype)sharedEngine {
    static SGNOVAConcertEngine *engine;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ engine = [[self alloc] init]; });
    return engine;
}
- (void)generatePrompt:(NSString *)prompt
             maxTokens:(NSUInteger)maxTokens
            completion:(void (^)(NSString *generated, NSTimeInterval elapsed, NSUInteger requestID))completion {
    if (completion) completion(@"", 0, 0);
}
@end

@interface SGNOVAConcertDirector : NSObject
+ (NSUInteger)cueIndexForTimeline:(NSArray *)timeline position:(double)position duration:(double)duration;
+ (BOOL)shouldRefillTimeline:(NSArray *)timeline cueIndex:(NSUInteger)cueIndex nextBatchStart:(double)nextBatchStart;
@end

@implementation SGNOVAConcertDirector
+ (NSUInteger)cueIndexForTimeline:(NSArray *)timeline position:(double)position duration:(double)duration {
    return NSNotFound;
}
+ (BOOL)shouldRefillTimeline:(NSArray *)timeline cueIndex:(NSUInteger)cueIndex nextBatchStart:(double)nextBatchStart {
    return NO;
}
@end

enum { kBands = SGRSpectrumBands, kPoints = 2 * kBands - 1 };
static const float kRange = 40, kPeakFall = 4, kPeakFloor = -60;
static const float kTilt = 0.6f;
static const double kFrontUp = 0.08, kFrontDown = 0.4, kBackUp = 0.3, kBackDown = 0.9, kStillEase = 3;
static const double kStale = 0.3;
static const CGFloat kFrontHeight = 0.24, kBackHeight = 0.3, kRestHeight = 0.012;
static const float kSettled = 0.02f;
static const float kSpread = 0.25f;
static const NSTimeInterval kTransitionSlack = 0.05;

#define SGKeyVisualizerStyle @"spotifyglass.taurus.visualizer.style"
#define SGNotificationVisualizerStyleDidChange @"com.spotifyglass.taurus.visualizer.styleDidChange"
#define SGKeyLaserStyle @"spotifyglass.taurus.laser.style"
#define SGNotificationLaserStyleDidChange @"com.spotifyglass.taurus.laser.styleDidChange"

static NSString *SGRLaserStyle(void) {
    NSString *style = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyLaserStyle];
    return style.length ? style : @"Tunnel";
}

#define SGRKeyConcertFireworksEnabled @"spotifyglass.taurus.aiConcert.fireworks.enabled"
#define SGRKeyConcertFireworksFrequency @"spotifyglass.taurus.aiConcert.fireworks.frequency"
#define SGRKeyConcertFireworksIntensity @"spotifyglass.taurus.aiConcert.fireworks.intensity"
#define SGRKeyConcertFireworksFinale @"spotifyglass.taurus.aiConcert.fireworks.finale"
#define SGRKeyConcertFireworksAudioEnabled @"spotifyglass.taurus.aiConcert.fireworks.audio"

static BOOL SGRConcertFireworksAudioEnabled(void) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:SGRKeyConcertFireworksAudioEnabled];
    return value ? [value boolValue] : YES;
}

// A short, original, synthesized launch-crack + deep rolling boom. Generated in memory;
// no bundled audio asset or network access is required.
static NSData *SGRConcertFireworkSoundData(void) {
    static NSData *sound;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const uint32_t sampleRate = 24000;
        const uint32_t frameCount = sampleRate * 2;
        const uint32_t dataBytes = frameCount * 2;
        NSMutableData *wav = [NSMutableData dataWithLength:44 + dataBytes];
        uint8_t *header = (uint8_t *)wav.mutableBytes;
        memcpy(header, "RIFF", 4);
        uint32_t riffSize = 36 + dataBytes;
        memcpy(header + 4, &riffSize, 4);
        memcpy(header + 8, "WAVEfmt ", 8);
        uint32_t fmtSize = 16;
        memcpy(header + 16, &fmtSize, 4);
        uint16_t format = 1, channels = 1, blockAlign = 2, bitsPerSample = 16;
        memcpy(header + 20, &format, 2);
        memcpy(header + 22, &channels, 2);
        memcpy(header + 24, &sampleRate, 4);
        uint32_t byteRate = sampleRate * blockAlign;
        memcpy(header + 28, &byteRate, 4);
        memcpy(header + 32, &blockAlign, 2);
        memcpy(header + 34, &bitsPerSample, 2);
        memcpy(header + 36, "data", 4);
        memcpy(header + 40, &dataBytes, 4);
        int16_t *samples = (int16_t *)(header + 44);
        uint32_t randomState = 0xA17F39D5u;
        double lowNoise = 0.0;
        for (uint32_t i = 0; i < frameCount; i++) {
            double t = (double)i / sampleRate;
            randomState = randomState * 1664525u + 1013904223u;
            double noise = ((double)(randomState >> 8) / 8388607.5) - 1.0;
            lowNoise += (noise - lowNoise) * 0.075;
            double crack = exp(-t * 34.0) * noise * 0.9;
            double rumbleEnvelope = exp(-t * 2.45);
            double pitchDrop = 52.0 - 13.0 * (1.0 - exp(-t * 7.0));
            double rumble = sin(2.0 * M_PI * pitchDrop * t) * 0.58
                + sin(2.0 * M_PI * 37.0 * t + 0.35) * 0.30
                + lowNoise * 1.15;
            double tail = exp(-t * 1.7) * lowNoise * 0.22;
            double value = crack + rumble * rumbleEnvelope + tail;
            value = fmax(-0.98, fmin(0.98, value * 0.88));
            samples[i] = (int16_t)lrint(value * 32767.0);
        }
        sound = [wav copy];
    });
    return sound;
}

static BOOL SGRConcertFireworksEnabled(void) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:SGRKeyConcertFireworksEnabled];
    return value ? [value boolValue] : YES;
}
static NSString *SGRConcertFireworksFrequency(void) {
    return [NSUserDefaults.standardUserDefaults stringForKey:SGRKeyConcertFireworksFrequency] ?: @"Balanced";
}
static CGFloat SGRConcertFireworksIntensity(void) {
    NSString *value = [NSUserDefaults.standardUserDefaults stringForKey:SGRKeyConcertFireworksIntensity] ?: @"Powerful";
    if ([value isEqualToString:@"Subtle"]) return 0.65;
    if ([value isEqualToString:@"Maximum"]) return 1.25;
    return 1.0;
}
static NSTimeInterval SGRConcertFireworksCooldown(void) {
    NSString *value = SGRConcertFireworksFrequency();
    if ([value isEqualToString:@"Rare"]) return 15.0;
    if ([value isEqualToString:@"Frequent"]) return 5.5;
    return 9.0;
}

static NSString *SGRPlayerLiveVisualsMode(void) {
    NSString *mode = [NSUserDefaults.standardUserDefaults stringForKey:SGRKeyPlayerLiveVisuals];
    return mode.length ? mode : @"Off";
}

static BOOL SGRPlayerVisualizerBackgroundSelected(void) {
    SGRPlayerBackgroundKind background = SGRPlayerBackground();
    return background == SGRPlayerBackgroundVisualiser
        || (background == SGRPlayerBackgroundAnimated && SGRPlayerAnimatedFallback() == SGRPlayerBackgroundVisualiser);
}

static NSString *SGRVisCurrentStyle(void) {
    NSString *s = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyVisualizerStyle];
    return s.length > 0 ? s : @"Hills";
}

static NSUInteger sg_readers;

static void needReader(BOOL need) {
    if (need) {
        if (sg_readers++ == 0) {
            SGRSpectrumPrepare();
            SGRSpectrumSetEnabled(true);
        }
    } else if (sg_readers && --sg_readers == 0) {
        SGRSpectrumSetEnabled(false);
    }
}

static SGMusicAnalyzer sg_laserAnalyzer;
static atomic_bool sg_laserAnalyzerReady;
static atomic_uint_fast64_t sg_laserBPMBits;
static atomic_uint_fast64_t sg_laserLastKick;
static atomic_uint sg_laserKickIntensityBits;
static atomic_uint_fast64_t sg_laserLastSnare;
static atomic_uint sg_laserSnareIntensityBits;
static atomic_uint sg_laserEnergyBits;
static atomic_uint sg_laserTrackGeneration;
static double sg_laserTicksPerSecond;
static uint64_t sg_laserPreviousKick;
static double sg_laserBeatInterval;

// Generated NOVA strokes are validated for finite coordinates and point counts below.
// Do not reject a complete song plan merely because artistic curves approach or cross.
static NSString *SGConcertRepairPlanJSON(NSString *raw) {
    if (!raw.length) return nil;
    NSRange first = [raw rangeOfString:@"{"];
    if (first.location == NSNotFound) return nil;
    NSString *candidate = [raw substringFromIndex:first.location];
    NSInteger objectDepth = 0, arrayDepth = 0;
    BOOL inString = NO, escaped = NO;
    NSUInteger lastCompleteCueEnd = NSNotFound;
    for (NSUInteger i = 0; i < candidate.length; i++) {
        unichar ch = [candidate characterAtIndex:i];
        if (inString) {
            if (escaped) escaped = NO;
            else if (ch == '\\') escaped = YES;
            else if (ch == '"') inString = NO;
            continue;
        }
        if (ch == '"') { inString = YES; continue; }
        if (ch == '{') objectDepth++;
        else if (ch == '}') {
            objectDepth--;
            if (objectDepth < 0) return nil;
            // A cue is complete when its object closes inside the root cues array.
            if (objectDepth == 1 && arrayDepth == 1) lastCompleteCueEnd = i;
        } else if (ch == '[') arrayDepth++;
        else if (ch == ']') arrayDepth--;
        if (arrayDepth < 0) return nil;
        if (objectDepth == 0 && arrayDepth == 0) return [candidate substringToIndex:i + 1];
    }
    // llama.cpp can stop at its token budget after emitting all cue objects but
    // before the final array/root delimiters. Recover only fully closed cues.
    if (lastCompleteCueEnd != NSNotFound) {
        return [[candidate substringToIndex:lastCompleteCueEnd + 1] stringByAppendingString:@"]}"];
    }
    return nil;
}

static NSArray<NSDictionary *> *SGConcertParsePlan(NSString *raw, double duration) {
    if (!raw.length || duration <= 0) return nil;
    NSString *json = SGConcertRepairPlanJSON(raw);
    if (!json.length) return nil;
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *root = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:nil] : nil;
    NSArray *input = [root isKindOfClass:NSDictionary.class] && [root[@"cues"] isKindOfClass:NSArray.class] ? root[@"cues"] : nil;
    if (input.count == 0) return nil;
    NSMutableArray *cues = [NSMutableArray array];
    for (id item in input) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *cue = item;
        double start = [cue[@"start"] respondsToSelector:@selector(doubleValue)] ? [cue[@"start"] doubleValue] : -1;
        NSString *formation = [cue[@"formation"] isKindOfClass:NSString.class] ? cue[@"formation"] : nil;
        NSDictionary *drawingInput = [cue[@"drawing"] isKindOfClass:NSDictionary.class] ? cue[@"drawing"] : nil;
        NSArray *inputPaths = [drawingInput[@"paths"] isKindOfClass:NSArray.class] ? drawingInput[@"paths"] : nil;
        NSMutableArray *validatedPaths = [NSMutableArray array];
        if (inputPaths.count > 2) inputPaths = [inputPaths subarrayWithRange:NSMakeRange(0, 2)];
        for (id rawPath in inputPaths) {
            if (![rawPath isKindOfClass:NSArray.class] || [rawPath count] < 4) continue;
            NSArray *sourcePoints = [rawPath count] > 96 ? [rawPath subarrayWithRange:NSMakeRange(0, 96)] : rawPath;
            NSMutableArray *points = [NSMutableArray arrayWithCapacity:sourcePoints.count];
            for (id rawPoint in sourcePoints) {
                if (![rawPoint isKindOfClass:NSArray.class] || [rawPoint count] < 2) continue;
                double x = [rawPoint[0] respondsToSelector:@selector(doubleValue)] ? [rawPoint[0] doubleValue] : NAN;
                double y = [rawPoint[1] respondsToSelector:@selector(doubleValue)] ? [rawPoint[1] doubleValue] : NAN;
                if (!isfinite(x) || !isfinite(y)) continue;
                [points addObject:@[@(MIN(1.0, MAX(-1.0, x))), @(MIN(1.0, MAX(-1.0, y)))]];
            }
            if (points.count >= 4) {
                // Normalize both generated strokes to 32 vertices so Core Animation can morph them.
                // Matching path topology lets Core Animation interpolate the actual drawings.
                NSMutableArray *resampled = [NSMutableArray arrayWithCapacity:32];
                for (NSUInteger sample = 0; sample < 32; sample++) {
                    double location = (sample / 31.0) * (points.count - 1);
                    NSUInteger lower = (NSUInteger)floor(location);
                    NSUInteger upper = MIN(lower + 1, points.count - 1);
                    double fraction = location - lower;
                    double x = [points[lower][0] doubleValue] +
                        ([points[upper][0] doubleValue] - [points[lower][0] doubleValue]) * fraction;
                    double y = [points[lower][1] doubleValue] +
                        ([points[upper][1] doubleValue] - [points[lower][1] doubleValue]) * fraction;
                    [resampled addObject:@[@(x), @(y)]];
                }
                [validatedPaths addObject:resampled];
            }
        }
        // Never pad missing strokes with zero-length paths at the artwork center.
        NSDictionary *validatedDrawing = validatedPaths.count > 0 ? @{@"paths": validatedPaths} : nil;
        BOOL hasCustomDrawing = validatedDrawing != nil;
        if (!isfinite(start) || start < 0 || start >= 1 || !hasCustomDrawing) continue;
        formation = @"Custom";
        NSString *section = [cue[@"section"] isKindOfClass:NSString.class] ? cue[@"section"] : @"Verse";
        NSString *movement = [cue[@"movement"] isKindOfClass:NSString.class] ? [cue[@"movement"] lowercaseString] : @"rotate";
        if (![@[@"rotate", @"sweep", @"pulse", @"rock", @"orbit", @"breathe"] containsObject:movement]) movement = @"rotate";
        double speed = [cue[@"speed"] respondsToSelector:@selector(doubleValue)] ? [cue[@"speed"] doubleValue] : 1.0;
        double hue = [cue[@"hue"] respondsToSelector:@selector(doubleValue)] ? [cue[@"hue"] doubleValue] : 0.52;
        if (!isfinite(speed)) speed = 1.0;
        if (!isfinite(hue)) hue = 0.52;
        NSMutableDictionary *cleanCue = [@{@"start": @(start), @"section": [section substringToIndex:MIN(section.length, 24)],
                          @"formation": formation ?: @"Orbit", @"movement": movement,
                          @"speed": @(MIN(2.2, MAX(0.45, speed))), @"hue": @(fmod(fabs(hue), 1.0))} mutableCopy];
        if (validatedDrawing) cleanCue[@"drawing"] = validatedDrawing;
        [cues addObject:cleanCue];
    }
    [cues sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"start"] compare:b[@"start"]];
    }];
    if (cues.count == 0) return nil;
    // Do not require a verse/build/drop/breakdown template: ambient, classical,
    // instrumental, short-form and unusual song structures must keep their own shape.
    NSMutableArray *complete = [NSMutableArray array];
    for (NSDictionary *cue in cues) {
        if (complete.count && [cue[@"start"] doubleValue] - [complete.lastObject[@"start"] doubleValue] < 0.001) continue;
        [complete addObject:cue];
    }
    // Each response is one segment in a rolling show. Do not inject an intro
    // cue at zero into later segments: their timestamps are global track progress.
    return complete.count ? complete : nil;
}


// AI Concert intentionally has no synthetic cue-sheet fallback. While NOVA
// generates a new segment, the renderer retains the last valid AI drawing and
// its independent live beam canopy remains available on a first launch.

static uint64_t SGRLaserDoubleBits(double value) { uint64_t bits; memcpy(&bits, &value, sizeof(bits)); return bits; }
static double SGRLaserDoubleFromBits(uint64_t bits) { double value; memcpy(&value, &bits, sizeof(value)); return value; }

static void SGRLaserEmit(const SGMusicEvent *event, void *context) {
    (void)context;
    uint32_t bits; memcpy(&bits, &event->intensity, sizeof(bits));
    if (event->kind == SGMusicEventLevel) { atomic_store_explicit(&sg_laserEnergyBits, bits, memory_order_relaxed); return; }
    if (event->kind == SGMusicEventSnare) { atomic_store_explicit(&sg_laserLastSnare, event->hostTime, memory_order_relaxed); atomic_store_explicit(&sg_laserSnareIntensityBits, bits, memory_order_relaxed); return; }
    if (event->kind != SGMusicEventKick) return;
    if (sg_laserPreviousKick && event->hostTime > sg_laserPreviousKick) {
        double interval = (double)(event->hostTime - sg_laserPreviousKick) / sg_laserTicksPerSecond;
        if (interval >= 0.25 && interval <= 1.5) {
            sg_laserBeatInterval = sg_laserBeatInterval > 0
                ? sg_laserBeatInterval * 0.72 + interval * 0.28 : interval;
            atomic_store_explicit(&sg_laserBPMBits, SGRLaserDoubleBits(60.0 / sg_laserBeatInterval), memory_order_relaxed);
        }
    }
    sg_laserPreviousKick = event->hostTime;
    atomic_store_explicit(&sg_laserLastKick, event->hostTime, memory_order_relaxed);
    atomic_store_explicit(&sg_laserKickIntensityBits, bits, memory_order_relaxed);
}

static NSDictionary *noActions(void) {
    static NSDictionary *none;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSNull *off = NSNull.null;
        none = @{@"bounds": off, @"position": off, @"frame": off, @"path": off, @"colors": off, @"locations": off, @"transform": off};
    });
    return none;
}

@class SGRVisualiserView, SGRAIConcertStageView;
static SGRVisualiserView *sg_view;
static SGRAIConcertStageView *sg_concertView;
static NSString *sg_lastAttachedConcertDiagnosticReport;
static NSString *sg_lastConcertWindowEvent = @"No window transition recorded";

@interface SGRVisualiserView : UIView <SGPlayerStateObserver>
@property (nonatomic) CGFloat baseline;
@property (nonatomic) CGFloat screenHeight;
@property (nonatomic) CGRect laserArtworkFrame;
@property (nonatomic, readonly) BOOL blurred;
- (void)setBlurred:(BOOL)blurred animated:(BOOL)animated;
- (void)appear:(BOOL)animated;
- (void)disappear:(void (^)(void))done;
- (void)beginConcertPlanForCurrentTrack;
- (void)scheduleConcertPlanRetry;
- (void)requestNextConcertDrawingBatch;
- (void)applyConcertCueAtPosition:(double)position duration:(double)duration;
- (void)updateConcertStatusLabel;
- (void)updateMotion;
- (void)triggerConcertFireworksAtX:(CGFloat)x y:(CGFloat)y strength:(CGFloat)strength;
- (NSString *)diagnosticReport;
- (void)recordConcertStageAttach;
- (void)recordConcertStageDetach;
@end

@implementation SGRVisualiserView {
    UIView *_content;
    CAGradientLayer *_backFill, *_frontFill;
    CAShapeLayer *_backShape, *_frontShape, *_laserShape;
    CAShapeLayer *_laserGlowShape, *_laserBeamShape, *_laserTransitionShape;
    CAGradientLayer *_laserFadeMask;
    CAEmitterLayer *_fireworksLayer;
    NSArray<CAEmitterCell *> *_fireworkCells;
    AVAudioPlayer *_fireworkAudioPlayer;
    CFTimeInterval _lastFireworkTime;
    NSString *_fireworkFinaleTrackURI;
    BOOL _fireworkFinaleTriggered;
    NSUInteger _fireworkBurstGeneration;
    CALayer *_pulseLayer;
    UIVisualEffectView *_lyricsBlur;
    UILabel *_concertStatusLabel;
    UIViewPropertyAnimator *_lyricsBlurAnimator;
    BOOL _lyricsRequested;
    CADisplayLink *_link;
    BOOL _reading, _idle;
    float _front[kBands], _back[kBands], _peak;
    uint64_t _generation;
    CFTimeInterval _fresh, _last;
    float _pulseEnvelope, _lastBass;
    CGPathRef _laserBasePath;
    CGSize _laserPathSize;
    CGFloat _laserPathStageHeight;
    NSUInteger _palette;
    BOOL _laserShowActive;
    BOOL _laserRenderedCustom;
    NSUInteger _laserRenderedPathCount;
    NSString *_style;
    NSString *_laserBuiltStyle;
    NSString *_laserTrackURI;
    CGFloat _laserRotation;
    CGFloat _laserHue;
    float _laserKickPulse, _laserSnarePulse;
    float _concertEnergy;
    NSString *_concertPattern;
    NSDictionary *_concertDrawing;
    CFTimeInterval _concertPatternChangedAt;
    NSArray<NSDictionary *> *_concertTimeline;
    NSString *_concertTimelineTrackURI;
    NSString *_concertMovement;
    NSString *_concertSectionName;
    CGFloat _concertCueSpeed;
    CGFloat _concertCueHue;
    NSUInteger _concertCueIndex;
    NSUInteger _concertPlanGeneration;
    BOOL _concertPlanPending;
    BOOL _concertPlanRetryScheduled;
    BOOL _concertBatchPending;
    double _concertNextBatchStart;
    NSString *_concertLastGenerationStatus;
    NSString *_concertBeginStatus;
    NSUInteger _concertGenerationAttempts;
    NSUInteger _concertStageAttachCount;
    NSUInteger _concertStageDetachCount;
    NSUInteger _concertLastResponseLength;
    NSUInteger _concertLastParsedCueCount;
    NSUInteger _concertPromptCharacters;
    CFTimeInterval _concertGenerationStartedAt;
    NSTimeInterval _concertLastGenerationDuration;
    NSMutableArray<NSDictionary *> *_concertEnergyProfile;
    NSString *_concertProfileTrackURI;
    double _concertProfileNextSample;
    double _concertProfileLastPersist;
}

static UIBlurEffect *blurEffect(void) {
    return [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
}

static UIViewPropertyAnimator *setBlurIntensity(UIVisualEffectView *view, UIViewPropertyAnimator *animator, CGFloat intensity) {
    intensity = MIN(1, MAX(0, intensity));
    if (animator && animator.state != UIViewAnimatingStateInactive) [animator stopAnimation:YES];
    view.effect = nil;
    if (intensity <= 0) return nil;

    __weak UIVisualEffectView *weakView = view;
    UIViewPropertyAnimator *fractional = [[UIViewPropertyAnimator alloc] initWithDuration:1
                                                                                    curve:UIViewAnimationCurveLinear
                                                                               animations:^{
        weakView.effect = blurEffect();
    }];
    [fractional startAnimation];
    [fractional pauseAnimation];
    fractional.fractionComplete = intensity;
    return fractional;
}

static CAGradientLayer *fill(CAShapeLayer *shape) {
    CAGradientLayer *layer = [CAGradientLayer layer];
    layer.actions = noActions();
    layer.startPoint = CGPointMake(0, 0.5);
    layer.endPoint = CGPointMake(1, 0.5);
    shape.actions = noActions();
    layer.mask = shape;
    return layer;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    _peak = kPeakFloor;
    _style = SGRVisCurrentStyle();
    _concertPattern = @"Orbit";
    _concertMovement = @"rotate";
    _concertCueSpeed = 1.0;
    _concertCueHue = 0.52;
    _concertTimeline = nil;
    _concertEnergyProfile = [NSMutableArray array];
    _concertProfileNextSample = 0;
    _concertProfileLastPersist = 0;
    _content = [[UIView alloc] initWithFrame:frame];
    _backShape = [CAShapeLayer layer];
    _backFill = fill(_backShape);
    _backFill.opacity = 0.55f;
    [_content.layer addSublayer:_backFill];
    _frontShape = [CAShapeLayer layer];
    _frontFill = fill(_frontShape);
    [_content.layer addSublayer:_frontFill];
    // A lightweight Core Animation particle emitter sits behind the main laser artwork.
    // It stays dormant until a planned musical moment requests a burst.
    _fireworksLayer = [CAEmitterLayer layer];
    _fireworksLayer.emitterShape = kCAEmitterLayerPoint;
    _fireworksLayer.emitterMode = kCAEmitterLayerPoints;
    _fireworksLayer.renderMode = kCAEmitterLayerAdditive;
    _fireworksLayer.birthRate = 0;
    _fireworksLayer.emitterSize = CGSizeMake(1, 1);
    _fireworksLayer.actions = noActions();
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(8, 8), NO, 1);
    [[UIColor whiteColor] setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(1, 1, 6, 6)] fill];
    UIImage *sparkImage = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    NSMutableArray<CAEmitterCell *> *sparkCells = [NSMutableArray array];
    for (NSUInteger i = 0; i < 3; i++) {
        CAEmitterCell *spark = [CAEmitterCell emitterCell];
        spark.name = [NSString stringWithFormat:@"taurus.firework.spark.%lu", (unsigned long)i];
        spark.contents = (__bridge id)sparkImage.CGImage;
        spark.birthRate = (CGFloat)(42 + i * 15);
        spark.lifetime = 1.45;
        spark.lifetimeRange = 0.45;
        spark.velocity = 175;
        spark.velocityRange = 105;
        spark.emissionRange = (CGFloat)(M_PI * 2.0);
        spark.scale = 0.035;
        spark.scaleRange = 0.025;
        spark.alphaSpeed = -0.68;
        spark.yAcceleration = 125;
        spark.spinRange = 5.0;
        UIColor *sparkColor = i == 0 ? [UIColor colorWithRed:1 green:0.72 blue:0.32 alpha:1]
            : (i == 1 ? [UIColor colorWithRed:0.38 green:0.78 blue:1 alpha:1]
                      : [UIColor colorWithRed:1 green:0.42 blue:0.68 alpha:1]);
        spark.color = sparkColor.CGColor;
        [sparkCells addObject:spark];
    }
    _fireworkCells = [sparkCells copy];
    _fireworksLayer.emitterCells = _fireworkCells;
    NSError *fireworkAudioError = nil;
    _fireworkAudioPlayer = [[AVAudioPlayer alloc] initWithData:SGRConcertFireworkSoundData() error:&fireworkAudioError];
    if (_fireworkAudioPlayer) {
        _fireworkAudioPlayer.numberOfLoops = 0;
        _fireworkAudioPlayer.volume = 1.0;
        [_fireworkAudioPlayer prepareToPlay];
    } else {
        SGLog(@"AI Concert: could not prepare firework audio: %@", fireworkAudioError);
    }
    [_content.layer addSublayer:_fireworksLayer];

    _pulseLayer = [CALayer layer];
    _pulseLayer.backgroundColor = [UIColor colorWithHue:0.76 saturation:0.72 brightness:1 alpha:1].CGColor;
    _pulseLayer.opacity = 0;
    _pulseLayer.actions = noActions();
    [_content.layer addSublayer:_pulseLayer];
    _laserShape = [CAShapeLayer layer];
    _laserShape.anchorPoint = CGPointMake(0.5, 0.5);
    _laserShape.fillColor = UIColor.clearColor.CGColor;
    _laserShape.strokeColor = UIColor.whiteColor.CGColor;
    _laserShape.lineWidth = 1.25;
    _laserShape.lineCap = kCALineCapRound;
    _laserShape.lineJoin = kCALineJoinRound;
    // Avoid an expensive blurred shadow over the entire multi-segment path.
    // The animated color and bright stroke provide the laser edge without offscreen blur passes.
    _laserShape.shadowOpacity = 0;
    _laserShape.shadowRadius = 0;
    _laserShape.lineWidth = 1.4;
    _laserShape.allowsEdgeAntialiasing = YES;
    _laserShape.actions = noActions();

    // Three coordinated laser passes: a broad glow, the crisp artwork, and live sweeping beams.
    _laserGlowShape = [CAShapeLayer layer];
    _laserGlowShape.fillColor = UIColor.clearColor.CGColor;
    _laserGlowShape.lineCap = kCALineCapRound;
    _laserGlowShape.lineJoin = kCALineJoinRound;
    _laserGlowShape.lineWidth = 8.0;
    _laserGlowShape.opacity = 0.22;
    _laserGlowShape.actions = noActions();
    _laserTransitionShape = [CAShapeLayer layer];
    _laserTransitionShape.fillColor = UIColor.clearColor.CGColor;
    _laserTransitionShape.lineCap = kCALineCapRound;
    _laserTransitionShape.lineJoin = kCALineJoinRound;
    _laserTransitionShape.lineWidth = 1.4;
    _laserTransitionShape.opacity = 0;
    _laserTransitionShape.actions = noActions();
    _laserBeamShape = [CAShapeLayer layer];
    _laserBeamShape.fillColor = UIColor.clearColor.CGColor;
    _laserBeamShape.strokeColor = [UIColor colorWithWhite:1 alpha:0.45].CGColor;
    _laserBeamShape.lineCap = kCALineCapRound;
    _laserBeamShape.lineWidth = 1.0;
    _laserBeamShape.opacity = 0.28;
    _laserBeamShape.actions = noActions();

    // Fade the geometry into the lower stage instead of letting every beam/ring
    // terminate at a hard horizontal edge behind the player controls.
    _laserFadeMask = [CAGradientLayer layer];
    _laserFadeMask.startPoint = CGPointMake(0.5, 0.0);
    _laserFadeMask.endPoint = CGPointMake(0.5, 1.0);
    _laserFadeMask.colors = @[
        (id)[UIColor colorWithWhite:0 alpha:1].CGColor,
        (id)[UIColor colorWithWhite:0 alpha:1].CGColor,
        (id)[UIColor colorWithWhite:0 alpha:0].CGColor
    ];
    _laserFadeMask.locations = @[@0.0, @0.70, @0.94];
    _laserFadeMask.actions = noActions();
    // Apply the fade to the stationary stage container, not the rotating shape,
    // so the fade boundary itself never spins with the laser geometry.
    [_content.layer addSublayer:_laserGlowShape];
    [_content.layer addSublayer:_laserTransitionShape];
    [_content.layer addSublayer:_laserShape];
    [_content.layer addSublayer:_laserBeamShape];
    [self addSubview:_content];
    _lyricsBlur = [[UIVisualEffectView alloc] initWithEffect:nil];
    _lyricsBlur.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [self addSubview:_lyricsBlur];
    _concertStatusLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _concertStatusLabel.font = [UIFont systemFontOfSize:10 weight:UIFontWeightSemibold];
    _concertStatusLabel.textColor = UIColor.whiteColor;
    _concertStatusLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.72];
    _concertStatusLabel.textAlignment = NSTextAlignmentCenter;
    _concertStatusLabel.layer.cornerRadius = 8;
    _concertStatusLabel.layer.masksToBounds = YES;
    _concertStatusLabel.hidden = YES;
    [self addSubview:_concertStatusLabel];
    [self applyColors:@[UIColor.darkGrayColor, UIColor.darkGrayColor, UIColor.darkGrayColor, UIColor.darkGrayColor, UIColor.darkGrayColor]];

    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    for (NSNotificationName name in @[UIApplicationDidBecomeActiveNotification, UIApplicationWillResignActiveNotification,
                                      NSProcessInfoPowerStateDidChangeNotification, NSProcessInfoThermalStateDidChangeNotification,
                                      UIAccessibilityReduceMotionStatusDidChangeNotification]) {
        [center addObserver:self selector:@selector(updateMotionSoon) name:name object:nil];
    }
    [center addObserver:self selector:@selector(artworkChanged) name:SGRNowPlayingArtworkDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(updateBlurOpacity) name:SGRPlayerBlurOpacityDidChangeNotification object:nil];
    [center addObserver:self selector:@selector(styleChanged) name:SGNotificationVisualizerStyleDidChange object:nil];
    [center addObserver:self selector:@selector(liveVisualsChanged) name:SGNotificationLiveVisualsDidChange object:nil];
    [center addObserver:self selector:@selector(laserStyleChanged) name:SGNotificationLaserStyleDidChange object:nil];
    [center addObserver:self selector:@selector(karaokeLyricsDidChange:) name:SGKaraokeLinesDidChangeNotification object:nil];
    [self updateBlurOpacity];
    SGRObservePlayerTransition(self, ^(id owner) { [owner updateMotion]; }, ^(id owner) { [owner updateMotion]; });
    SGAddPlayerStateObserver(self);
    if ([SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) {
        SGNOVAStartSetup();
        [self beginConcertPlanForCurrentTrack];
    }
    [self artworkChanged];
    [self draw];
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_link invalidate];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    if (_laserBasePath) CGPathRelease(_laserBasePath);
}

- (void)karaokeLyricsDidChange:(NSNotification *)notification {
    if (![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) return;
    NSString *trackID = SGKaraokePlayingTrack();
    if (!trackID.length || (notification.object && ![notification.object isEqual:trackID])) return;
    NSArray<SGKaraokeLine *> *lines = SGKaraokeLinesForTrack(trackID);
    if (!lines.count) return;
    // A lyric update changes the actual visual brief. Invalidate any in-flight
    // lyric-free plan; the lyrics fingerprint gives the replacement its own cache.
    _concertPlanGeneration++;
    _concertPlanPending = NO;
    _concertBatchPending = NO;
    [self beginConcertPlanForCurrentTrack];
}

- (void)laserStyleChanged {
    _laserBuiltStyle = nil;
    _laserPathSize = CGSizeZero;
    _laserPathStageHeight = 0;
    [self setNeedsLayout];
    [self draw];
}

- (void)liveVisualsChanged {
    _laserBuiltStyle = nil;
    _laserPathSize = CGSizeZero;
    _laserPathStageHeight = 0;
    _concertEnergy = 0;
    _concertPattern = @"Orbit";
    _concertPatternChangedAt = 0;
    _concertTimeline = nil;
    _concertTimelineTrackURI = nil;
    _concertPlanPending = NO;
    _concertBatchPending = NO;
    _concertNextBatchStart = 0.0;
    _concertPlanGeneration++;
    _concertCueIndex = NSNotFound;
    _idle = NO;
    if ([SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) {
        SGNOVAStartSetup();
        [self beginConcertPlanForCurrentTrack];
    }
    [self draw];
    [self updateMotion];
}

- (void)styleChanged {
    NSString *next = SGRVisCurrentStyle();
    if ([_style isEqualToString:next]) return;
    _style = next;
    _idle = NO;
    [self draw];
    [self updateMotion];
}

- (void)updateBlurOpacity {
    CGFloat opacity = MIN(100, MAX(0, SGInt(SGRKeyPlayerVisualiserBlurOpacity, 100))) / 100.0;
    _lyricsBlurAnimator = setBlurIntensity(_lyricsBlur, _lyricsBlurAnimator, _lyricsRequested ? opacity : 0);
}

#pragma mark - color

- (void)applyColors:(NSArray<UIColor *> *)colors {
    if (colors.count < 5) return;
    _frontFill.colors = @[(id)colors[2].CGColor, (id)colors[4].CGColor, (id)colors[3].CGColor];
    _backFill.colors = @[(id)colors[0].CGColor, (id)colors[1].CGColor];
}

- (void)artworkChanged {
    UIImage *image = SGRNowPlayingArtwork(NULL, NULL);
    if (!image) return;
    NSUInteger generation = ++_palette;
    SGRPaletteRequest request = {CGSizeZero, NO, YES, YES, NO};
    __weak SGRVisualiserView *weakSelf = self;
    [SGRPalette paletteForImage:image request:request completion:^(SGRPalette *palette) {
        SGRVisualiserView *view = weakSelf;
        if (!view || !palette.flowColors || generation != view->_palette) return;
        if (!view.window) {
            [view applyColors:palette.flowColors];
            return;
        }
        [CATransaction begin];
        [CATransaction setAnimationDuration:SGRCrossfade];
        [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
        for (CAGradientLayer *layer in @[view->_frontFill, view->_backFill]) {
            CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"colors"];
            fade.fromValue = (layer.presentationLayer ?: layer).colors;
            [layer addAnimation:fade forKey:@"colors"];
        }
        [view applyColors:palette.flowColors];
        [CATransaction commit];
    }];
}

#pragma mark - showing

- (void)setLaserArtworkFrame:(CGRect)laserArtworkFrame {
    if (CGRectEqualToRect(_laserArtworkFrame, laserArtworkFrame)) return;
    _laserArtworkFrame = laserArtworkFrame;
    _laserPathSize = CGSizeZero;
    _laserPathStageHeight = 0;
    _laserBuiltStyle = nil;
    [self setNeedsLayout];
}

- (void)setBaseline:(CGFloat)baseline {
    if (baseline == _baseline) return;
    _baseline = baseline;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect bounds = self.bounds;
    _content.frame = bounds;
    _lyricsBlur.frame = bounds;
    _concertStatusLabel.frame = CGRectMake(12, MAX(12, self.safeAreaInsets.top + 8), 174, 24);
    _fireworksLayer.frame = bounds;
    if (CGPointEqualToPoint(_fireworksLayer.emitterPosition, CGPointZero) && bounds.size.width > 0 && bounds.size.height > 0) {
        _fireworksLayer.emitterPosition = CGPointMake(CGRectGetMidX(bounds), CGRectGetMidY(bounds));
    }
    _backFill.frame = bounds;
    _frontFill.frame = bounds;
    _backShape.frame = bounds;
    _frontShape.frame = bounds;
    _pulseLayer.frame = bounds;
    // Never assign frame to a layer while its transform is continuously animated.
    // Update bounds/position only when the actual layout geometry changes, with
    // implicit actions disabled so rotation keeps its presentation transform.
    CGFloat stageHeight = _screenHeight > 0 ? MIN(_screenHeight, bounds.size.height) : bounds.size.height;
    BOOL hasArtworkFrame = !CGRectIsNull(_laserArtworkFrame) && !CGRectIsEmpty(_laserArtworkFrame);
    CGPoint laserCenter = hasArtworkFrame
        ? CGPointMake(CGRectGetMidX(_laserArtworkFrame), CGRectGetMidY(_laserArtworkFrame))
        : CGPointMake(CGRectGetMidX(bounds), stageHeight * 0.5);
    CGPoint anchor = CGPointMake(MIN(1, MAX(0, laserCenter.x / MAX(1, bounds.size.width))),
                                 MIN(1, MAX(0, laserCenter.y / MAX(1, bounds.size.height))));
    if (!CGSizeEqualToSize(_laserShape.bounds.size, bounds.size) ||
        !CGPointEqualToPoint(_laserShape.position, laserCenter) ||
        !CGPointEqualToPoint(_laserShape.anchorPoint, anchor)) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        _laserShape.bounds = bounds;
        _laserShape.anchorPoint = anchor;
        _laserShape.position = laserCenter;
        _laserFadeMask.frame = bounds;
        [CATransaction commit];
    }
    // Every concert pass uses the same full-stage coordinate space as the
    // primary artwork. Without explicit geometry these added sublayers retain
    // zero-sized bounds, making the live fan beams and glow completely invisible.
    for (CAShapeLayer *laserPass in @[_laserGlowShape, _laserTransitionShape, _laserBeamShape]) {
        if (!CGSizeEqualToSize(laserPass.bounds.size, bounds.size) ||
            !CGPointEqualToPoint(laserPass.position, laserCenter) ||
            !CGPointEqualToPoint(laserPass.anchorPoint, anchor)) {
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            laserPass.bounds = bounds;
            laserPass.anchorPoint = anchor;
            laserPass.position = laserCenter;
            [CATransaction commit];
        }
    }
    // The artwork field grows beyond the visible player by its bleed inset. Keep
    // the fade tied to the visible screen height, not that expanded backing view,
    // so the laser geometry fades out before the timer and transport controls.
    CGFloat stageRatio = bounds.size.height > 0 ? MIN(1.0, MAX(0.0, stageHeight / bounds.size.height)) : 1.0;
    _laserFadeMask.locations = @[@0.0, @(stageRatio * 0.70), @(stageRatio * 0.94)];
    [self rebuildLaserPathIfNeeded];
    [self draw];
}

- (void)appear:(BOOL)animated {
    _content.alpha = 0;
    if (animated) SGRAnimate(SGRMotionFade, ^{ self->_content.alpha = 1; }, nil);
    else _content.alpha = 1;
}

- (void)disappear:(void (^)(void))done {
    SGRAnimate(SGRMotionFade, ^{
        self->_content.alpha = 0;
    }, ^(BOOL finished) { done(); });
}

- (BOOL)blurred {
    return _lyricsRequested;
}

- (void)setBlurred:(BOOL)blurred animated:(BOOL)animated {
    _lyricsRequested = blurred;
    CGFloat opacity = MIN(100, MAX(0, SGInt(SGRKeyPlayerVisualiserBlurOpacity, 100))) / 100.0;
    void (^apply)(void) = ^{
        self->_lyricsBlurAnimator = setBlurIntensity(self->_lyricsBlur, self->_lyricsBlurAnimator, blurred ? opacity : 0);
    };
    if (animated) SGRAnimate(SGRMotionFade, apply, nil);
    else apply();
    [self updateMotion];
}

#pragma mark - moving

- (void)scheduleConcertPlanRetry {
    if (_concertPlanRetryScheduled || ![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) return;
    _concertPlanRetryScheduled = YES;
    __weak SGRVisualiserView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRVisualiserView *view = weakSelf;
        if (!view) return;
        view->_concertPlanRetryScheduled = NO;
        if (![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) return;
        if (!SGNOVAEngineIsModelLoaded()) {
            // Restart setup instead of polling a model that may have failed to load.
            SGNOVAStartSetup();
            view->_concertLastGenerationStatus = [NSString stringWithFormat:@"WAITING_FOR_MODEL: %@", SGNOVAStatus()];
            [view scheduleConcertPlanRetry];
            return;
        }
        [view beginConcertPlanForCurrentTrack];
    });
}

- (void)saveConcertAudioProfile {
    if (!_concertProfileTrackURI.length || !_concertEnergyProfile.count) return;
    NSString *key = [@"spotifyglass.taurus.aiConcert.profile." stringByAppendingString:_concertProfileTrackURI];
    [NSUserDefaults.standardUserDefaults setObject:[_concertEnergyProfile copy] forKey:key];
    if (_concertEnergyProfile.count >= 8) [NSUserDefaults.standardUserDefaults setBool:NO forKey:[@"spotifyglass.taurus.aiConcert.profileUsed." stringByAppendingString:_concertProfileTrackURI]];
}

- (void)beginConcertPlanForCurrentTrack {
    if (![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) { _concertBeginStatus = @"BLOCKED: mode is not AI Concert"; return; }
    SPTPlayerState *state = SGPlayerState();
    if (!state) { _concertBeginStatus = @"BLOCKED: Spotify player state is nil"; return; }
    NSString *uri = SGURIString(state.track.URI);
    if (!uri.length) { _concertBeginStatus = @"BLOCKED: track URI is missing"; return; }
    if (!isfinite(state.duration) || state.duration <= 0) { _concertBeginStatus = @"BLOCKED: track duration is invalid"; return; }
    if (![_concertProfileTrackURI isEqualToString:uri]) {
        [self saveConcertAudioProfile];
        _concertProfileTrackURI = [uri copy];
        _concertEnergyProfile = [NSMutableArray array];
        _concertProfileNextSample = 0;
        _concertProfileLastPersist = 0;
    }
    if (![_concertTimelineTrackURI isEqualToString:uri]) {
        _concertTimelineTrackURI = [uri copy];
        // Keep the previous valid NOVA drawing on screen while the new track's
        // first custom vector segment is generated. No synthetic cue sheet is used.
        _concertTimeline = @[];
        _concertCueIndex = NSNotFound;
        _concertNextBatchStart = 0.0;
        _concertBatchPending = NO;
        _concertPlanPending = NO;
        _concertPlanGeneration++;
        _concertBeginStatus = @"LOCAL_BACKUP_ACTIVE";
        [self applyConcertCueAtPosition:state.isPlaying ? state.position : state.positionAsOfTimestamp
                               duration:state.duration];
    }
    if (_concertTimeline.count && [_concertTimelineTrackURI isEqualToString:uri] &&
        _concertNextBatchStart > 0.0) {
        if (!_concertBatchPending && _concertNextBatchStart < 0.9999)
            [self requestNextConcertDrawingBatch];
        return;
    }
    if (_concertTimeline.count && [_concertTimelineTrackURI isEqualToString:uri] && _concertPlanPending) return;
    NSString *trackID = SGKaraokePlayingTrack();
    if (trackID.length) SGKaraokeRequestLyrics(trackID);
    NSArray<SGKaraokeLine *> *lyricLines = trackID.length ? SGKaraokeLinesForTrack(trackID) : nil;
    NSMutableArray<NSString *> *lyricRows = [NSMutableArray array];
    // Keep optional lyric context compact so local inference spends its token budget
    // on eight original song-specific drawings rather than long text excerpts.
    NSUInteger lyricLimit = MIN((NSUInteger)8, lyricLines.count);
    for (NSUInteger i = 0; i < lyricLimit; i++) {
        // Sample across the whole lyric timeline so later verses and the final
        // chorus are represented instead of feeding NOVA only the opening lines.
        NSUInteger lineIndex = lyricLines.count > lyricLimit && lyricLimit > 1
            ? (i * (lyricLines.count - 1) / (lyricLimit - 1)) : i;
        SGKaraokeLine *line = lyricLines[lineIndex];
        NSString *lineText = [SGKaraokeLineText(line) stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        lineText = [lineText stringByReplacingOccurrencesOfString:@"\r" withString:@" "];
        if (!lineText.length) continue;
        if (lineText.length > 48) lineText = [[lineText substringToIndex:45] stringByAppendingString:@"…"];
        if (line.start >= 0) {
            [lyricRows addObject:[NSString stringWithFormat:@"%.2f-%.2f: %@", line.start / 1000.0, MAX(line.start, line.end) / 1000.0, lineText]];
        } else {
            [lyricRows addObject:[@"untimed: " stringByAppendingString:lineText]];
        }
    }
    NSString *lyricsContext = lyricRows.count ? [lyricRows componentsJoinedByString:@" | "] : @"No lyrics currently available; do not invent words or claim lyric-specific imagery.";
    NSString *lyricsFingerprint = [NSString stringWithFormat:@"%lu", (unsigned long)lyricsContext.hash];
    NSString *cacheKey = [NSString stringWithFormat:@"spotifyglass.taurus.aiConcert.plan.v8.%@.%@", uri, lyricsFingerprint];
    NSString *profileKey = [@"spotifyglass.taurus.aiConcert.profile." stringByAppendingString:uri];
    NSString *profileUsedKey = [@"spotifyglass.taurus.aiConcert.profileUsed." stringByAppendingString:uri];
    NSArray<NSDictionary *> *audioProfile = [NSUserDefaults.standardUserDefaults arrayForKey:profileKey];
    BOOL needsProfilePlan = audioProfile.count >= 8 && ![NSUserDefaults.standardUserDefaults boolForKey:profileUsedKey];
    NSString *cached = [NSUserDefaults.standardUserDefaults stringForKey:cacheKey];
    NSArray *cachedPlan = !needsProfilePlan && cached.length ? SGConcertParsePlan(cached, state.duration) : nil;
    if (cachedPlan.count > 0 && _concertNextBatchStart <= 0.0001) {
        _concertBeginStatus = @"USING_CACHED_PLAN";
        _concertTimeline = cachedPlan;
        double cachedLastStart = [cachedPlan.lastObject[@"start"] doubleValue];
        double cachedInterval = MIN(3.5, MAX(0.5, state.duration / 10.0));
        _concertNextBatchStart = MIN(1.0, MAX(cachedInterval / MAX(1.0, state.duration), cachedLastStart + cachedInterval / MAX(1.0, state.duration)));
        _concertPlanPending = NO;
        [self applyConcertCueAtPosition:state.isPlaying ? state.position : state.positionAsOfTimestamp duration:state.duration];
        [self requestNextConcertDrawingBatch];
        return;
    }
    if (!SGNOVAEngineIsModelLoaded()) {
        _concertBeginStatus = [NSString stringWithFormat:@"WAITING_FOR_MODEL: %@", SGNOVAStatus() ?: @"unknown"];
        _concertPlanPending = NO;
        SGNOVAStartSetup();
        _concertLastGenerationStatus = [NSString stringWithFormat:@"WAITING_FOR_MODEL: %@", SGNOVAStatus()];
        [self scheduleConcertPlanRetry];
        return;
    }
    if (_concertPlanPending) return;
    _concertPlanPending = YES;
    _concertGenerationAttempts++;
    _concertBeginStatus = @"GENERATION_REQUEST_DISPATCHED";
    _concertLastGenerationStatus = @"RUNNING";
    _concertLastResponseLength = 0;
    _concertLastParsedCueCount = 0;
    _concertGenerationStartedAt = CACurrentMediaTime();
    _concertLastGenerationDuration = 0;
    NSUInteger generation = ++_concertPlanGeneration;
    NSString *title = state.track.trackTitle.length ? state.track.trackTitle : @"Unknown track";
    NSString *artist = state.track.artistName.length ? state.track.artistName : @"Unknown artist";
    NSDictionary *metadata = [state.track.metadata isKindOfClass:NSDictionary.class] ? state.track.metadata : @{};
    NSString *album = [metadata[@"album_title"] isKindOfClass:NSString.class] ? metadata[@"album_title"] : @"Unknown album";
    double bpm = SGRLaserDoubleFromBits(atomic_load_explicit(&sg_laserBPMBits, memory_order_relaxed));
    if (bpm < 40 || bpm > 240) bpm = 120;
    double duration = state.duration;
    NSMutableArray<NSString *> *profileRows = [NSMutableArray array];
    // Audio profiles can contain one sample per second. Preserve the whole-song
    // contour in 12 points without allowing the profile to crowd out the drawings.
    NSUInteger profileLimit = MIN((NSUInteger)12, audioProfile.count);
    for (NSUInteger sampleIndex = 0; sampleIndex < profileLimit; sampleIndex++) {
        NSUInteger sourceIndex = profileLimit > 1
            ? sampleIndex * (audioProfile.count - 1) / (profileLimit - 1) : 0;
        NSDictionary *sample = audioProfile[sourceIndex];
        [profileRows addObject:[NSString stringWithFormat:@"%.0f:%.2f/%.2f/%.2f",
            [sample[@"time"] doubleValue], [sample[@"energy"] doubleValue],
            [sample[@"kick"] doubleValue], [sample[@"snare"] doubleValue]]];
    }
    NSString *profileText = profileRows.count ? [profileRows componentsJoinedByString:@","] : @"none";
    const double concertCueInterval = MIN(3.5, MAX(0.5, duration / 10.0));
    NSMutableArray<NSString *> *initialStartValues = [NSMutableArray arrayWithCapacity:4];
    for (NSUInteger cueIndex = 0; cueIndex < 4; cueIndex++) {
        [initialStartValues addObject:[NSString stringWithFormat:@"%.4f", MIN(0.999, cueIndex * concertCueInterval / MAX(1.0, duration))]];
    }
    NSString *initialStarts = [initialStartValues componentsJoinedByString:@","];
    NSString *prompt = [NSString stringWithFormat:
        @"Return ONLY compact minified JSON: {\"cues\":[...]}. Track=%@; artist=%@; album=%@; duration=%.0fs; BPM=%.0f; whole-track audio samples=%@; timed lyric samples=%@. This is the opening segment of a continuous rolling AI concert. Generate 4 DISTINCT original laser drawings, one for each successive ~%.1f seconds of playback, at these normalized global track positions: %@. NOVA must keep generating later segments until the track ends; there is no fixed total drawing count. Every cue: start,section,movement,speed,hue,drawing:{paths:[A,B]}. Each of the TWO paths has exactly 4 normalized [x,y] points (-1..1, 2 decimals). Make two expressive smooth open curves; crossing and overlapping is allowed when artistically useful. Every drawing must be genuinely different, not a rotated/recolored copy. Read the lyric samples for emotional tone, narrative shifts, repeated refrains/choruses and emphatic phrases; use their timestamps to anticipate and accent those moments in the visual arc. Let lyric meaning guide the motif and palette while the measured energy/kick/snare contour controls intensity and movement. Treat lyrics as optional context: if absent or untimed, use audio and track structure alone; never invent lyrics or display lyric text in the artwork, and never let lyric interpretation override the beat. movement=rotate|sweep|pulse|rock|orbit|breathe; speed=0.45..1.5; hue=0..1. No prose or markdown.", title, artist, album, duration, bpm, profileText, lyricsContext, concertCueInterval, initialStarts];
    _concertPromptCharacters = prompt.length;
    __weak SGRVisualiserView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRVisualiserView *view = weakSelf;
        if (view && generation == view->_concertPlanGeneration && view->_concertPlanPending) {
            view->_concertLastGenerationStatus = @"SLOW_INFERENCE: NOVA exceeded 60s";
            [view updateConcertStatusLabel];
        }
    });
    [[SGNOVAConcertEngine sharedEngine] generatePrompt:prompt maxTokens:768 completion:
     ^(NSString *generated, NSTimeInterval elapsed, NSUInteger requestID) {
        SGRVisualiserView *view = weakSelf;
        if (!view || generation != view->_concertPlanGeneration ||
            ![view->_concertTimelineTrackURI isEqualToString:uri] ||
            ![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) return;
        view->_concertPlanPending = NO;
        NSArray *plan = SGConcertParsePlan(generated, duration);
        view->_concertLastGenerationDuration = elapsed;
        view->_concertBeginStatus = [NSString stringWithFormat:@"GENERATION_RETURNED: %@", generated.length ? @"response received" : @"empty response"];
        view->_concertLastResponseLength = generated.length;
        view->_concertLastParsedCueCount = plan.count;
        if (plan.count > 0) {
            view->_concertLastGenerationStatus = @"ACCEPTED";
            view->_concertTimeline = plan;
            double latestOpeningStart = [plan.lastObject[@"start"] doubleValue];
            view->_concertNextBatchStart = MIN(1.0, MAX(concertCueInterval / MAX(1.0, duration), latestOpeningStart + concertCueInterval / MAX(1.0, duration)));
            [NSUserDefaults.standardUserDefaults setObject:generated forKey:cacheKey];
            if (audioProfile.count >= 8) [NSUserDefaults.standardUserDefaults setBool:YES forKey:profileUsedKey];
            SGLog(@"AI Concert: NOVA generated opening segment (%lu cues); rolling generation continues for %@", (unsigned long)plan.count, title);
        } else {
            view->_concertLastGenerationStatus = generated.length ? @"REJECTED_OR_TRUNCATED" : @"NO_RESPONSE";
            view->_concertTimeline = @[];
            view->_concertBeginStatus = @"LOCAL_BACKUP_ACTIVE_AFTER_NOVA_FAILURE";
            SGLog(@"AI Concert: opening segment unavailable for %@ (response=%lu chars, parsed=%lu cues); retry scheduled", title, (unsigned long)generated.length, (unsigned long)plan.count);
            [view scheduleConcertPlanRetry];
        }
        view->_concertCueIndex = NSNotFound;
        SPTPlayerState *current = SGPlayerState();
        [view applyConcertCueAtPosition:current.isPlaying ? current.position : current.positionAsOfTimestamp
                               duration:current.duration];
        [view updateConcertStatusLabel];
        [view draw];
    }];
}

- (void)requestNextConcertDrawingBatch {
    if (![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"] ||
        _concertPlanPending || _concertBatchPending || _concertNextBatchStart >= 0.9999 ||
        !_concertTimelineTrackURI.length || !SGNOVAEngineIsModelLoaded()) return;

    SPTPlayerState *state = SGPlayerState();
    NSString *uri = state ? SGURIString(state.track.URI) : nil;
    if (!state || ![uri isEqualToString:_concertTimelineTrackURI] ||
        !isfinite(state.duration) || state.duration <= 0) return;

    const double batchStart = MAX(0.0, _concertNextBatchStart);
    const double trackDuration = state.duration;
    // Each drawing is scheduled for roughly 3.5 seconds of playback. Batch
    // size is an implementation detail; total cues scale with track duration.
    const double cueInterval = MIN(3.5, MAX(0.5, trackDuration / 10.0));
    const double batchEnd = MIN(0.999, batchStart + 3.0 * cueInterval / MAX(1.0, trackDuration));
    if (batchEnd <= batchStart) return;

    _concertBatchPending = YES;
    NSUInteger generation = ++_concertPlanGeneration;
    NSString *title = state.track.trackTitle.length ? state.track.trackTitle : @"Unknown track";
    NSString *artist = state.track.artistName.length ? state.track.artistName : @"Unknown artist";
    NSDictionary *metadata = [state.track.metadata isKindOfClass:NSDictionary.class] ? state.track.metadata : @{};
    NSString *album = [metadata[@"album_title"] isKindOfClass:NSString.class] ? metadata[@"album_title"] : @"Unknown album";
    double bpm = SGRLaserDoubleFromBits(atomic_load_explicit(&sg_laserBPMBits, memory_order_relaxed));
    if (bpm < 40 || bpm > 240) bpm = 120;
    NSMutableArray<NSString *> *liveAudioRows = [NSMutableArray array];
    NSUInteger liveAudioCount = MIN((NSUInteger)8, _concertEnergyProfile.count);
    for (NSUInteger i = 0; i < liveAudioCount; i++) {
        NSUInteger sourceIndex = liveAudioCount > 1 ? i * (_concertEnergyProfile.count - 1) / (liveAudioCount - 1) : 0;
        NSDictionary *sample = _concertEnergyProfile[sourceIndex];
        [liveAudioRows addObject:[NSString stringWithFormat:@"%.0f:%.2f/%.2f/%.2f",
            [sample[@"time"] doubleValue], [sample[@"energy"] doubleValue],
            [sample[@"kick"] doubleValue], [sample[@"snare"] doubleValue]]];
    }
    NSString *liveAudioContext = liveAudioRows.count ? [liveAudioRows componentsJoinedByString:@","] : @"live audio contour accumulating";
    NSMutableArray<NSString *> *rollingLyricRows = [NSMutableArray array];
    NSString *playingTrackID = SGKaraokePlayingTrack();
    NSArray<SGKaraokeLine *> *playingLyrics = playingTrackID.length ? SGKaraokeLinesForTrack(playingTrackID) : nil;
    double segmentStartSeconds = batchStart * trackDuration;
    double segmentEndSeconds = batchEnd * trackDuration;
    for (SGKaraokeLine *line in playingLyrics) {
        double lineStart = line.start >= 0 ? line.start / 1000.0 : -1;
        if (lineStart < segmentStartSeconds || lineStart > segmentEndSeconds) continue;
        NSString *lineText = [SGKaraokeLineText(line) stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
        if (!lineText.length) continue;
        if (lineText.length > 54) lineText = [[lineText substringToIndex:51] stringByAppendingString:@"…"];
        [rollingLyricRows addObject:[NSString stringWithFormat:@"%.1f:%@", lineStart, lineText]];
        if (rollingLyricRows.count >= 5) break;
    }
    NSString *rollingLyricsContext = rollingLyricRows.count
        ? [rollingLyricRows componentsJoinedByString:@" | "] : @"no timed lyrics in this segment; do not invent lyrics";
    NSString *prompt = [NSString stringWithFormat:
        @"Return ONLY compact minified JSON: {\"cues\":[...]}. You are continuing a live, continuous AI concert. Track=%@; artist=%@; album=%@; duration=%.0fs; BPM=%.0f; recent audio energy/kick/snare contour=%@; timed lyrics for this segment=%@. Generate 4 completely NEW and visually distinct laser drawings for normalized track progress %.4f through %.4f ONLY, representing successive playback moments roughly %.1f seconds apart. Set their four start values evenly across that interval, including both endpoints. These timestamps are GLOBAL normalized track positions, not local segment positions. Every cue: start,section,movement,speed,hue,drawing:{paths:[A,B]}. Each path has exactly 4 normalized [x,y] points (-1..1). Create expressive flowing open curves; crossing and overlap are allowed when artistically useful. Never repeat or recolor an earlier motif. Interpret this segment's lyric meaning and emotional change, notice repeated refrain/chorus phrases when the supplied lines support them, and use the lyric timestamps to shape anticipation and accents. Let audio energy/kick/snare control physical intensity; lyrics guide visual theme, not beat timing. If no timed lyrics are supplied, continue from audio contour and track structure without inventing lyrics. Never print lyric text in the drawing. movement=rotate|sweep|pulse|rock|orbit|breathe; speed=0.45..1.5; hue=0..1. No prose or markdown.",
        title, artist, album, state.duration, bpm, liveAudioContext, rollingLyricsContext, batchStart, batchEnd, cueInterval];

    _concertLastGenerationStatus = @"RUNNING · CONTINUOUS DRAWING BATCH";
    _concertGenerationAttempts++;
    _concertGenerationStartedAt = CACurrentMediaTime();
    _concertLastResponseLength = 0;
    __weak SGRVisualiserView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRVisualiserView *view = weakSelf;
        if (view && generation == view->_concertPlanGeneration && view->_concertBatchPending) {
            view->_concertLastGenerationStatus = @"SLOW_INFERENCE: rolling NOVA batch exceeded 60s";
            [view updateConcertStatusLabel];
        }
    });
    [[SGNOVAConcertEngine sharedEngine] generatePrompt:prompt maxTokens:768 completion:
     ^(NSString *generated, NSTimeInterval elapsed, NSUInteger requestID) {
        SGRVisualiserView *view = weakSelf;
        if (!view || generation != view->_concertPlanGeneration ||
            ![view->_concertTimelineTrackURI isEqualToString:uri] ||
            ![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) return;

        view->_concertBatchPending = NO;
        view->_concertLastGenerationDuration = elapsed;
        view->_concertLastResponseLength = generated.length;
        NSArray *batch = SGConcertParsePlan(generated, trackDuration);
        view->_concertLastParsedCueCount = batch.count;
        NSMutableArray *merged = [view->_concertTimeline mutableCopy] ?: [NSMutableArray array];
        NSUInteger appended = 0;
        double latestAppendedStart = batchStart;
        for (NSDictionary *cue in batch) {
            double start = [cue[@"start"] doubleValue];
            if (start + 0.0001 < batchStart || start > batchEnd + 0.0001) continue;
            BOOL duplicate = NO;
            for (NSDictionary *existing in merged) {
                if (fabs([existing[@"start"] doubleValue] - start) < 0.001) { duplicate = YES; break; }
            }
            if (!duplicate) { [merged addObject:cue]; appended++; latestAppendedStart = MAX(latestAppendedStart, start); }
        }
        if (appended > 0) {
            [merged sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                return [a[@"start"] compare:b[@"start"]];
            }];
            view->_concertTimeline = merged;
            view->_concertNextBatchStart = latestAppendedStart + 0.0001 >= 0.998 ? 1.0 : MIN(1.0, MAX(batchStart + cueInterval / MAX(1.0, trackDuration), latestAppendedStart + cueInterval / MAX(1.0, trackDuration)));
            view->_concertLastParsedCueCount = view->_concertTimeline.count;
            view->_concertLastGenerationStatus = @"ACCEPTED · CONTINUOUS";
            view->_concertCueIndex = NSNotFound;
            SPTPlayerState *current = SGPlayerState();
            [view applyConcertCueAtPosition:current.isPlaying ? current.position : current.positionAsOfTimestamp
                                   duration:current.duration];
            [view updateConcertStatusLabel];
            [view draw];
            SGLog(@"AI Concert: appended %lu fresh NOVA drawings; progress %.0f%% through %.0f%%",
                  (unsigned long)appended, batchStart * 100.0, batchEnd * 100.0);
            // Refill is demand-driven by the concert director when playback
            // approaches the end of the queued drawings; do not burn CPU by
            // generating the entire remainder of a track in one burst.
        } else {
            view->_concertLastGenerationStatus = generated.length
                ? @"BATCH_REJECTED · RETRYING" : @"BATCH_NO_RESPONSE · RETRYING";
            [view updateConcertStatusLabel];
            __weak SGRVisualiserView *retryView = view;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                SGRVisualiserView *strongRetryView = retryView;
                if (!strongRetryView ||
                    ![strongRetryView->_concertTimelineTrackURI isEqualToString:uri]) return;
                if (!SGNOVAEngineIsModelLoaded()) {
                    SGNOVAStartSetup();
                    strongRetryView->_concertLastGenerationStatus = @"WAITING_FOR_MODEL: retrying setup";
                    [strongRetryView scheduleConcertPlanRetry];
                } else {
                    [strongRetryView requestNextConcertDrawingBatch];
                }
            });
        }
    }];
}

- (void)triggerConcertFireworksAtX:(CGFloat)x y:(CGFloat)y strength:(CGFloat)strength {
    if (![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"] ||
        !SGRConcertFireworksEnabled() || SGRReduceMotion() || !_fireworksLayer || !_fireworkCells.count) return;
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _lastFireworkTime < SGRConcertFireworksCooldown()) return;
    _lastFireworkTime = now;
    CGFloat intensity = SGRConcertFireworksIntensity() * MIN(1.0, MAX(0.35, strength));
    CGRect stage = self.bounds;
    if (CGRectIsEmpty(stage)) return;
    _fireworksLayer.emitterPosition = CGPointMake(MIN(CGRectGetMaxX(stage) - 8, MAX(CGRectGetMinX(stage) + 8, x)),
                                                   MIN(CGRectGetMaxY(stage) - 8, MAX(CGRectGetMinY(stage) + 8, y)));
    _fireworksLayer.birthRate = intensity;
    if (SGRConcertFireworksAudioEnabled() && _fireworkAudioPlayer) {
        _fireworkAudioPlayer.volume = MIN(1.0, MAX(0.35, intensity));
        _fireworkAudioPlayer.currentTime = 0;
        [_fireworkAudioPlayer play];
    }
    NSUInteger generation = ++_fireworkBurstGeneration;
    __weak SGRVisualiserView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.14 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGRVisualiserView *view = weakSelf;
        if (!view || view->_fireworkBurstGeneration != generation) return;
        view->_fireworksLayer.birthRate = 0;
    });
}

- (void)triggerConcertFireworkAtRandomStagePosition:(CGFloat)strength {
    CGRect art = _laserArtworkFrame;
    CGFloat centerX = !CGRectIsNull(art) && !CGRectIsEmpty(art) ? CGRectGetMidX(art) : CGRectGetMidX(self.bounds);
    CGFloat centerY = !CGRectIsNull(art) && !CGRectIsEmpty(art) ? CGRectGetMidY(art) : CGRectGetHeight(self.bounds) * 0.42;
    CGFloat spread = MAX(24, MIN(CGRectGetWidth(self.bounds) * 0.34, 150));
    CGFloat side = (arc4random_uniform(3) == 0) ? -1.0 : 1.0;
    CGFloat x = centerX + side * spread * (0.55 + (arc4random_uniform(45) / 100.0));
    CGFloat y = centerY - MIN(110, CGRectGetHeight(self.bounds) * 0.20) * (0.25 + arc4random_uniform(70) / 100.0);
    [self triggerConcertFireworksAtX:x y:y strength:strength];
}

- (void)updateConcertStatusLabel {
    if (!_concertStatusLabel) return;
    BOOL concertMode = [SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"];
    _concertStatusLabel.hidden = !concertMode;
    if (!concertMode) return;

    NSDictionary *cue = (_concertCueIndex < _concertTimeline.count) ? _concertTimeline[_concertCueIndex] : nil;
    NSDictionary *drawing = [cue[@"drawing"] isKindOfClass:NSDictionary.class] ? cue[@"drawing"] : nil;
    NSArray *paths = [drawing[@"paths"] isKindOfClass:NSArray.class] ? drawing[@"paths"] : nil;
    BOOL currentCueHasAIArtwork = [_concertPattern isEqualToString:@"Custom"] && paths.count > 0;
    BOOL acceptedPlan = [_concertLastGenerationStatus containsString:@"ACCEPTED"] ||
                        [_concertBeginStatus isEqualToString:@"USING_CACHED_PLAN"];
    NSString *status = nil;
    if (currentCueHasAIArtwork && acceptedPlan) {
        status = @"NOVA · AI ART ACTIVE";
        _concertStatusLabel.textColor = [UIColor colorWithRed:0.50 green:1.0 blue:0.68 alpha:1];
    } else if ([_concertLastGenerationStatus containsString:@"SLOW_INFERENCE"]) {
        status = @"NOVA · SLOW INFERENCE";
        _concertStatusLabel.textColor = [UIColor colorWithRed:1.0 green:0.55 blue:0.35 alpha:1];
    } else if ([_concertLastGenerationStatus containsString:@"RETRYING"] ||
               [_concertLastGenerationStatus containsString:@"REJECTED"] ||
               [_concertLastGenerationStatus containsString:@"NO_RESPONSE"]) {
        status = @"NOVA · RETRYING";
        _concertStatusLabel.textColor = [UIColor colorWithRed:1.0 green:0.68 blue:0.36 alpha:1];
    } else if (_concertPlanPending || _concertBatchPending ||
               [_concertLastGenerationStatus containsString:@"RUNNING"] ||
               [_concertLastGenerationStatus containsString:@"WAITING_FOR_MODEL"]) {
        status = @"NOVA · GENERATING";
        _concertStatusLabel.textColor = [UIColor colorWithRed:1.0 green:0.82 blue:0.38 alpha:1];
    } else {
        status = @"BACKUP · LOCAL LASERS";
        _concertStatusLabel.textColor = [UIColor colorWithRed:0.72 green:0.78 blue:0.86 alpha:1];
    }
    _concertStatusLabel.text = status;
}

- (void)applyConcertCueAtPosition:(double)position duration:(double)duration {
    if (!_concertTimeline.count || duration <= 0 || !isfinite(position)) return;
    NSUInteger index = [SGNOVAConcertDirector cueIndexForTimeline:_concertTimeline
                                                         position:position
                                                         duration:duration];
    if (index == NSNotFound) return;
    if ([SGNOVAConcertDirector shouldRefillTimeline:_concertTimeline
                                           cueIndex:index
                                     nextBatchStart:_concertNextBatchStart]) {
        [self requestNextConcertDrawingBatch];
    }
    if (index == _concertCueIndex) return;
    _concertCueIndex = index;
    NSDictionary *cue = _concertTimeline[index];
    NSString *nextSection = [cue[@"section"] isKindOfClass:NSString.class] ? [cue[@"section"] lowercaseString] : @"";
    BOOL majorMoment = [nextSection containsString:@"drop"] || [nextSection containsString:@"chorus"] ||
        [nextSection containsString:@"climax"] || [nextSection containsString:@"finale"];
    if (majorMoment) [self triggerConcertFireworkAtRandomStagePosition:0.85 + _concertEnergy * 0.15];
    NSString *formation = cue[@"formation"];
    NSDictionary *drawing = [cue[@"drawing"] isKindOfClass:NSDictionary.class] ? cue[@"drawing"] : nil;
    BOOL drawingChanged = ![_concertDrawing isEqual:drawing];
    if (formation.length && (![_concertPattern isEqualToString:formation] || drawingChanged)) {
        _concertPattern = formation;
        _concertDrawing = drawing;
        _laserBuiltStyle = nil;
        _concertPatternChangedAt = CACurrentMediaTime();
        [self rebuildLaserPathIfNeeded];
    }
    _concertSectionName = cue[@"section"];
    _concertMovement = cue[@"movement"] ?: @"rotate";
    _concertCueSpeed = MIN(2.2, MAX(0.45, [cue[@"speed"] doubleValue]));
    _concertCueHue = MIN(1.0, MAX(0.0, [cue[@"hue"] doubleValue]));
    [self updateConcertStatusLabel];
    SGLog(@"AI Concert cue %lu/%lu · %@ · %@",
          (unsigned long)(index + 1), (unsigned long)_concertTimeline.count,
          _concertSectionName ?: @"Section", _concertPattern ?: @"Formation");
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    NSString *trackURI = SGURIString(state.track.URI);
    if (![_laserTrackURI isEqualToString:trackURI]) {
        _laserTrackURI = [trackURI copy];
        _concertPattern = @"Custom";
        // Keep the last valid NOVA illustration visible while the next track's
        // song-specific artwork is generated; never clear the stage between tracks.
        _concertPatternChangedAt = CACurrentMediaTime();
        [self saveConcertAudioProfile];
        _concertProfileTrackURI = [trackURI copy];
        _concertEnergyProfile = [NSMutableArray array];
        _concertProfileNextSample = 0;
        _concertProfileLastPersist = 0;
        _concertTimeline = nil;
        _concertTimelineTrackURI = nil;
        _concertCueIndex = NSNotFound;
        _fireworkFinaleTriggered = NO;
        _fireworkFinaleTrackURI = [trackURI copy];
        _concertPlanPending = NO;
        _concertBatchPending = NO;
        _concertNextBatchStart = 0.0;
        _concertPlanGeneration++;
        _laserBuiltStyle = nil;
        atomic_fetch_add_explicit(&sg_laserTrackGeneration, 1, memory_order_relaxed);
        if ([SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) {
            _concertTimeline = nil;
            _concertPattern = @"Custom";
            [self rebuildLaserPathIfNeeded];
            [self beginConcertPlanForCurrentTrack];
        }
    }
    BOOL blurred = SGRPlayerLyricsOpen() && SGRPlayerMotionLyricsBlurEnabled();
    if (blurred != _lyricsRequested) [self setBlurred:blurred animated:NO];
    if ([SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"] && !_concertTimelineTrackURI) [self beginConcertPlanForCurrentTrack];
    [self updateMotion];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self updateMotion];
}

- (void)updateMotionSoon {
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateMotion]; });
}

- (BOOL)settled {
    for (int band = 0; band < kBands; band++) if (_front[band] > kSettled || _back[band] > kSettled) return NO;
    return YES;
}

- (BOOL)nebulaDrifting {
    return [[_style ?: @"Hills" lowercaseString] isEqualToString:@"nebula"];
}

- (void)updateMotion {
    [self updateConcertStatusLabel];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateMotion) object:nil];
    BOOL front = UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    NSProcessInfoThermalState thermal = NSProcessInfo.processInfo.thermalState;
    BOOL thermallyRestricted = thermal >= NSProcessInfoThermalStateSerious;
    BOOL may = self.window && front && !NSProcessInfo.processInfo.lowPowerModeEnabled && !thermallyRestricted;
    NSTimeInterval wait = SGPlayerTransitionEnds() - CACurrentMediaTime();
    BOOL transitioning = SGRPlayerIsTransitioning();
    if (may && (wait > 0 || transitioning)) {
        may = NO;
        // A transition flag can outlive its end timestamp. Previously we only
        // scheduled a retry when the timestamp was still in the future; if the
        // flag remained set with wait <= 0, the display link could stay stopped
        // until an unrelated player-state event happened (for example pause).
        // Always schedule a short retry while the player reports transitioning.
        NSTimeInterval retryDelay = wait > 0 ? wait + kTransitionSlack : 0.12;
        [self performSelector:@selector(updateMotion) withObject:nil afterDelay:retryDelay inModes:@[NSRunLoopCommonModes]];
    }
    SPTPlayerState *playerState = SGPlayerState();
    BOOL playing = playerState && playerState.isPlaying;
    BOOL nebulaActive = may && [self nebulaDrifting];
    [self setMoving:may && (playing || !self.settled || nebulaActive)];
    [self setReading:may && playing];
}

- (void)setReading:(BOOL)reading {
    if (reading == _reading) return;
    _reading = reading;
    needReader(reading);
}

- (void)setMoving:(BOOL)moving {
    if (moving) {
        if (!_link) {
            _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
            [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
            _last = 0;
        }
        NSString *mode = SGRPlayerLiveVisualsMode();
        BOOL laserShow = [mode isEqualToString:@"Laser Show"] || [mode isEqualToString:@"AI Concert"];
        // Ask for the display's highest native refresh rate. On 60 Hz iPhones this
        // resolves to 60; ProMotion devices can run at 120. Keep Laser Show out of
        // the idle/Reduce Motion throttles so its movement never intentionally slows.
        if (laserShow) {
            // Keep the full concert rate on a cool device; cap it when iOS reports thermal pressure.
            float concertFPS = (NSProcessInfo.processInfo.thermalState == NSProcessInfoThermalStateFair) ? 30.0f : 60.0f;
            _link.preferredFrameRateRange = CAFrameRateRangeMake(concertFPS, concertFPS, concertFPS);
        } else {
            float preferred = _idle ? 4 : (SGRReduceMotion() ? 15 : 60);
            _link.preferredFrameRateRange = CAFrameRateRangeMake(preferred, preferred, preferred);
        }
    } else if (_link) {
        [_link invalidate];
        _link = nil;
    }
}

static float ease(float value, float target, double dt, double up, double down) {
    double tau = target > value ? up : down;
    return value + (target - value) * (float)(1 - exp(-dt / tau));
}

- (void)tick:(CADisplayLink *)link {
    CFTimeInterval now = link.timestamp;
    double dt = _last ? MIN(now - _last, 0.1) : link.duration;
    _last = now;
    float levels[kBands];
    uint64_t generation = SGRSpectrumRead(levels);
    if (generation != _generation) {
        _generation = generation;
        _fresh = now;
    }
    BOOL silent = !_reading || now - _fresh > kStale;
    float loudest = kPeakFloor;
    for (int band = 0; band < kBands; band++) {
        levels[band] += kTilt * band;
        loudest = fmaxf(loudest, levels[band]);
    }
    if (!silent) _peak = fmaxf(fmaxf(loudest, _peak - kPeakFall * (float)dt), kPeakFloor);
    BOOL still = SGRReduceMotion();
    float targets[kBands];
    for (int band = 0; band < kBands; band++) targets[band] = silent ? 0 : fminf(1, fmaxf(0, (levels[band] - (_peak - kRange)) / kRange));
    for (int pass = 0; pass < 2; pass++) {
        float before = targets[0];
        for (int band = 0; band < kBands; band++) {
            float here = targets[band], next = targets[MIN(band + 1, kBands - 1)];
            targets[band] = kSpread * before + (1 - 2 * kSpread) * here + kSpread * next;
            before = here;
        }
    }
    for (int band = 0; band < kBands; band++) {
        float target = targets[band];
        _front[band] = ease(_front[band], target, dt, still ? kStillEase : kFrontUp, still ? kStillEase : kFrontDown);
        _back[band] = ease(_back[band], target, dt, still ? kStillEase : kBackUp, still ? kStillEase : kBackDown);
    }
    float bass = (_front[0] + _front[1] + _front[2]) / 3.0f;
    float onset = MAX(0.0f, bass - _lastBass);
    _lastBass = bass;
    _pulseEnvelope = MAX(_pulseEnvelope * expf(-(float)dt / 0.19f), MIN(1.0f, bass * 0.42f + onset * 1.8f));
    if (_laserShowActive) {
        NSString *liveMode = SGRPlayerLiveVisualsMode();
        BOOL aiConcert = [liveMode isEqualToString:@"AI Concert"];
        double bpm = SGRLaserDoubleFromBits(atomic_load_explicit(&sg_laserBPMBits, memory_order_relaxed));
        if (bpm < 40 || bpm > 240) bpm = 120;
        double speed = MIN(2.0, MAX(0.55, bpm / 120.0));
        uint32_t energyBits = atomic_load_explicit(&sg_laserEnergyBits, memory_order_relaxed);
        float rawEnergy = 0; memcpy(&rawEnergy, &energyBits, sizeof(rawEnergy));
        float energyTarget = MIN(1.0f, MAX(0.0f, rawEnergy / 0.35f));
        _concertEnergy += (energyTarget - _concertEnergy) * (float)(1.0 - exp(-dt / (energyTarget > _concertEnergy ? 0.42 : 1.35)));
        uint64_t lastKick = atomic_load_explicit(&sg_laserLastKick, memory_order_relaxed);
        uint64_t nowTicks = mach_absolute_time();
        double age = (lastKick && nowTicks >= lastKick) ? (double)(nowTicks - lastKick) / sg_laserTicksPerSecond : 10.0;
        uint32_t intensityBits = atomic_load_explicit(&sg_laserKickIntensityBits, memory_order_relaxed);
        float intensity = 0; memcpy(&intensity, &intensityBits, sizeof(intensity));
        _laserKickPulse = intensity * expf((float)-age / 0.20f);
        uint64_t lastSnare = atomic_load_explicit(&sg_laserLastSnare, memory_order_relaxed);
        double snareAge = (lastSnare && nowTicks >= lastSnare) ? (double)(nowTicks - lastSnare) / sg_laserTicksPerSecond : 10.0;
        uint32_t snareBits = atomic_load_explicit(&sg_laserSnareIntensityBits, memory_order_relaxed);
        float snareIntensity = 0; memcpy(&snareIntensity, &snareBits, sizeof(snareIntensity));
        float snarePulse = snareIntensity * expf((float)-snareAge / 0.16f);
        _laserSnarePulse = snarePulse;
        if (aiConcert && intensity > 0.92f && energyTarget > 0.68f) {
            [self triggerConcertFireworkAtRandomStagePosition:0.62 + energyTarget * 0.38];
        }
        SPTPlayerState *fireworkState = aiConcert ? SGPlayerState() : nil;
        double fireworkPosition = fireworkState ? (fireworkState.isPaused ? fireworkState.positionAsOfTimestamp : fireworkState.position) : 0;
        NSString *currentFireworkTrack = fireworkState ? SGURIString(fireworkState.track.URI) : nil;
        BOOL finaleEnabled = [([NSUserDefaults.standardUserDefaults objectForKey:SGRKeyConcertFireworksFinale] ?: @YES) boolValue];
        if (aiConcert && SGRConcertFireworksEnabled() && finaleEnabled &&
            fireworkState && fireworkState.duration > 0 && fireworkPosition / fireworkState.duration >= 0.90 &&
            !_fireworkFinaleTriggered && [_fireworkFinaleTrackURI isEqualToString:currentFireworkTrack]) {
            _fireworkFinaleTriggered = YES;
            _lastFireworkTime = 0;
            [self triggerConcertFireworksAtX:CGRectGetMidX(self.bounds) y:CGRectGetHeight(self.bounds) * 0.30 strength:1.0];
        }
        CGFloat choreographySpeed = 1.0;
        if (aiConcert) {
            SPTPlayerState *state = SGPlayerState();
            double position = state ? (state.isPlaying ? state.position : state.positionAsOfTimestamp) : 0;
            [self applyConcertCueAtPosition:position duration:state.duration];
            if (state && state.duration > 0 && isfinite(position) && position >= _concertProfileNextSample) {
                [_concertEnergyProfile addObject:@{@"time": @(position), @"energy": @(_concertEnergy),
                    @"kick": @(_laserKickPulse), @"snare": @(snarePulse)}];
                if (_concertEnergyProfile.count > 120) [_concertEnergyProfile removeObjectAtIndex:0];
                _concertProfileNextSample = position + 5.0;
                if (position - _concertProfileLastPersist >= 30.0) {
                    [self saveConcertAudioProfile];
                    _concertProfileLastPersist = position;
                }
            }
            choreographySpeed = _concertCueSpeed;
        }
        _laserRotation += (CGFloat)(dt * (M_PI * 2.0 / 8.0) * speed * choreographySpeed);
        if (aiConcert) {
            CGFloat deltaHue = _concertCueHue - _laserHue;
            if (deltaHue > 0.5) deltaHue -= 1.0;
            if (deltaHue < -0.5) deltaHue += 1.0;
            _laserHue = fmod(_laserHue + deltaHue * MIN(1.0, dt * 1.8) + dt * 0.012 * speed, 1.0);
        } else {
            _laserHue = fmod(_laserHue + dt * 0.045 * speed, 1.0);
        }
    }
    [self draw];
    BOOL idle = silent && self.settled && ![self nebulaDrifting];
    if (idle && !_idle) {
        memset(_front, 0, sizeof _front);
        memset(_back, 0, sizeof _back);
        [self draw];
    }
    if (idle != _idle) {
        _idle = idle;
        [self updateMotion];
    }
}

#pragma mark - drawing

static CGPathRef hillPath(const CGPoint *points, int count, CGFloat foot) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, points[0].x, foot);
    CGPathAddLineToPoint(path, NULL, points[0].x, points[0].y);
    for (int i = 0; i < count - 1; i++) {
        CGPoint before = points[MAX(i - 1, 0)], from = points[i], to = points[i + 1], after = points[MIN(i + 2, count - 1)];
        CGPathAddCurveToPoint(path, NULL, from.x + (to.x - before.x) / 6, from.y + (to.y - before.y) / 6,
                              to.x - (after.x - from.x) / 6, to.y - (after.y - from.y) / 6, to.x, to.y);
    }
    CGPathAddLineToPoint(path, NULL, points[count - 1].x, foot);
    CGPathCloseSubpath(path);
    return path;
}

static void shapeHills(CAShapeLayer *layer, const float *bands, CGFloat width, CGFloat baseline, CGFloat foot, CGFloat tallest, CGFloat rest) {
    CGPoint points[kPoints];
    for (int i = 0; i < kPoints; i++) {
        float value = bands[abs(i - (kBands - 1))];
        CGFloat height = rest + (tallest - rest) * powf(value, 1.2f);
        points[i] = CGPointMake(width * i / (kPoints - 1), baseline - height);
    }
    CGPathRef path = hillPath(points, kPoints, foot);
    layer.path = path;
    CGPathRelease(path);
}

static void shapeBars(CAShapeLayer *layer, const float *bands, CGFloat width, CGFloat baseline, CGFloat foot, CGFloat tallest, CGFloat rest) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGFloat slot = width / kPoints;
    CGFloat barW = MIN(slot * 0.78, MAX(1.5, slot * 0.58));
    CGFloat pad = MAX(0, (slot - barW) * 0.5);
    CGFloat radius = MIN(barW * 0.5, 4.0);
    for (int i = 0; i < kPoints; i++) {
        float value = bands[abs(i - (kBands - 1))];
        CGFloat h = rest + (tallest - rest) * powf(value, 1.15f);
        CGFloat x = i * slot + pad;
        CGFloat y = baseline - h;
        CGFloat rectH = MAX(rest, foot - y);
        UIBezierPath *bar = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, barW, rectH)
                                                byRoundingCorners:UIRectCornerTopLeft | UIRectCornerTopRight
                                                      cornerRadii:CGSizeMake(radius, radius)];
        CGPathAddPath(path, NULL, bar.CGPath);
    }
    layer.path = path;
    CGPathRelease(path);
}

static void shapeHalo(CAShapeLayer *layer, const float *bands, CGFloat width, CGFloat centerY, CGFloat maxRadius, CGFloat baseRadius, BOOL outer) {
    CGPoint outside[kPoints], inside[kPoints];
    CGPoint center = CGPointMake(width * 0.5, centerY);
    CGFloat ringWidth = outer ? MAX(7.0, baseRadius * 0.18) : MAX(5.0, baseRadius * 0.14);
    for (int i = 0; i < kPoints; i++) {
        int band = abs(i - (kBands - 1));
        CGFloat value = MIN(1.0, MAX(0.0, bands[band]));
        CGFloat radius = baseRadius + (maxRadius - baseRadius) * powf(value, 0.85f);
        CGFloat angle = (CGFloat)(2.0 * M_PI * i / kPoints) - (CGFloat)M_PI_2;
        CGFloat outerRadius = radius + ringWidth * 0.5;
        CGFloat innerRadius = MAX(1.0, radius - ringWidth * 0.5);
        outside[i] = CGPointMake(center.x + cosf(angle) * outerRadius, center.y + sinf(angle) * outerRadius);
        inside[i] = CGPointMake(center.x + cosf(angle) * innerRadius, center.y + sinf(angle) * innerRadius);
    }
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, outside[0].x, outside[0].y);
    for (int i = 1; i < kPoints; i++) CGPathAddLineToPoint(path, NULL, outside[i].x, outside[i].y);
    CGPathCloseSubpath(path);
    CGPathMoveToPoint(path, NULL, inside[kPoints - 1].x, inside[kPoints - 1].y);
    for (int i = kPoints - 2; i >= 0; i--) CGPathAddLineToPoint(path, NULL, inside[i].x, inside[i].y);
    CGPathCloseSubpath(path);
    layer.fillRule = kCAFillRuleEvenOdd;
    layer.path = path;
    CGPathRelease(path);
}

static void shapeOrbit(CAShapeLayer *layer, const float *bands, CGFloat width, CGFloat centerY,
                       CGFloat innerRadius, CGFloat tallest, CGFloat rest) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGFloat centerX = width * 0.5;
    CGFloat slot = (CGFloat)(2.0 * M_PI / kPoints);
    CGFloat barWidth = MIN(7.0, MAX(2.0, width * 0.014));
    for (int i = 0; i < kPoints; i++) {
        int band = abs(i - (kBands - 1));
        CGFloat value = MIN(1.0, MAX(0.0, bands[band]));
        CGFloat height = rest + (tallest - rest) * powf(value, 0.9f);
        CGRect rect = CGRectMake(centerX - barWidth * 0.5, centerY - innerRadius - height,
                                 barWidth, height);
        UIBezierPath *bar = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:barWidth * 0.5];
        CGFloat angle = -((CGFloat)M_PI_2) + slot * i;
        CGAffineTransform transform = CGAffineTransformMakeTranslation(centerX, centerY);
        transform = CGAffineTransformRotate(transform, angle);
        transform = CGAffineTransformTranslate(transform, -centerX, -centerY);
        CGPathAddPath(path, &transform, bar.CGPath);
    }
    layer.fillRule = kCAFillRuleNonZero;
    layer.path = path;
    CGPathRelease(path);
}
static void shapeNebula(CAShapeLayer *layer, const float *bands, CGFloat width, CGFloat baseline, CGFloat foot, CGFloat tallest, CGFloat rest, BOOL back) {
    CGPoint points[kPoints];
    CFTimeInterval t = CACurrentMediaTime() * (back ? 0.45 : 0.85);
    for (int i = 0; i < kPoints; i++) {
        int idx = abs(i - (kBands - 1));
        float value = bands[idx];
        CGFloat wave = sin(t + i * 0.35 + (back ? 1.2 : 0.0)) * 0.18 + cos(t * 0.7 - i * 0.22) * 0.12;
        CGFloat norm = MIN(1.0, MAX(0.0, powf(value, 1.1f) + wave * (0.25 + value * 0.75)));
        CGFloat height = rest + (tallest - rest) * norm;
        points[i] = CGPointMake(width * i / (kPoints - 1), baseline - height);
    }
    CGPathRef path = hillPath(points, kPoints, foot);
    layer.path = path;
    CGPathRelease(path);
}

- (void)rebuildLaserPathIfNeeded {
    CGSize size = self.bounds.size;
    NSString *style = [SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"] ? (_concertPattern ?: @"Orbit") : SGRLaserStyle();
    CGFloat stageHeight = MIN(size.height, _screenHeight > 0 ? _screenHeight : size.height);
    if (size.width <= 0 || size.height <= 0 ||
        (CGSizeEqualToSize(size, _laserPathSize) && fabs(stageHeight - _laserPathStageHeight) < 0.5 && [_laserBuiltStyle isEqualToString:style])) return;
    if (_laserBasePath) CGPathRelease(_laserBasePath);
    CGPathRef previousPath = _laserShape.path;
    NSArray *requestedDrawingPaths = [style isEqualToString:@"Custom"] && [_concertDrawing[@"paths"] isKindOfClass:NSArray.class]
        ? _concertDrawing[@"paths"] : nil;
    NSUInteger requestedPathCount = requestedDrawingPaths.count;
    // CA path interpolation requires identical subpath topology. Crossfade
    // instead of attempting a morph when NOVA returns a different stroke count.
    BOOL canMorph = previousPath && [style isEqualToString:@"Custom"] && _laserRenderedCustom &&
        _laserRenderedPathCount == requestedPathCount;
    if (previousPath && !canMorph) {
        _laserTransitionShape.path = previousPath;
        _laserTransitionShape.strokeColor = _laserShape.strokeColor;
        _laserTransitionShape.lineWidth = _laserShape.lineWidth;
        _laserTransitionShape.opacity = 0.62;
        CABasicAnimation *fadeOld = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fadeOld.fromValue = @0.62; fadeOld.toValue = @0.0; fadeOld.duration = 0.52;
        fadeOld.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_laserTransitionShape addAnimation:fadeOld forKey:@"sg.laser.artwork.crossfade"];
    } else {
        _laserTransitionShape.opacity = 0;
    }
    _laserPathSize = size;
    _laserPathStageHeight = stageHeight;
    CGFloat w = size.width;
    BOOL hasArtworkFrame = !CGRectIsNull(_laserArtworkFrame) && !CGRectIsEmpty(_laserArtworkFrame);
    CGFloat cx = hasArtworkFrame ? CGRectGetMidX(_laserArtworkFrame) : w * 0.5;
    CGFloat cy = hasArtworkFrame ? CGRectGetMidY(_laserArtworkFrame) : stageHeight * 0.5;
    CGFloat radius = hasArtworkFrame
        ? MIN(MIN(_laserArtworkFrame.size.width, _laserArtworkFrame.size.height) * 0.58, MIN(w * 0.46, stageHeight * 0.46))
        : MIN(w * 0.43, stageHeight * 0.42);
    CGMutablePathRef path = CGPathCreateMutable();
    // AI Concert renders bounded original vector artwork generated independently for each cue.
    if ([style isEqualToString:@"Custom"] && [_concertDrawing[@"paths"] isKindOfClass:NSArray.class]) {
        for (NSArray *stroke in _concertDrawing[@"paths"]) {
            if (![stroke isKindOfClass:NSArray.class] || stroke.count < 4) continue;
            NSMutableArray<NSValue *> *vertices = [NSMutableArray arrayWithCapacity:stroke.count];
            for (NSArray *point in stroke) {
                if (![point isKindOfClass:NSArray.class] || point.count < 2) continue;
                CGFloat x = cx + [point[0] doubleValue] * radius;
                CGFloat y = cy + [point[1] doubleValue] * radius;
                [vertices addObject:[NSValue valueWithCGPoint:CGPointMake(x, y)]];
            }
            if (vertices.count < 4) continue;
            CGPoint first = vertices.firstObject.CGPointValue;
            CGPathMoveToPoint(path, NULL, first.x, first.y);
            // Catmull-Rom to cubic-Bezier conversion keeps NOVA's generated
            // contours fluid while preserving identical command topology for
            // reliable path morphing between every song cue.
            for (NSUInteger pointIndex = 0; pointIndex + 1 < vertices.count; pointIndex++) {
                CGPoint p0 = vertices[pointIndex > 0 ? pointIndex - 1 : pointIndex].CGPointValue;
                CGPoint p1 = vertices[pointIndex].CGPointValue;
                CGPoint p2 = vertices[pointIndex + 1].CGPointValue;
                CGPoint p3 = vertices[MIN(pointIndex + 2, vertices.count - 1)].CGPointValue;
                CGPoint control1 = CGPointMake(p1.x + (p2.x - p0.x) / 6.0,
                                                p1.y + (p2.y - p0.y) / 6.0);
                CGPoint control2 = CGPointMake(p2.x - (p3.x - p1.x) / 6.0,
                                                p2.y - (p3.y - p1.y) / 6.0);
                CGPathAddCurveToPoint(path, NULL, control1.x, control1.y,
                                      control2.x, control2.y, p2.x, p2.y);
            }
        }
    } else if ([style isEqualToString:@"Custom"]) {
        // NOVA has not supplied the first drawing yet. Keep the primary artwork
        // layer valid with a temporary live-stage fan instead of assigning an
        // empty CGPath (whose bounding box is {{inf, inf}, {0, 0}}).
        for (int beam = 0; beam < 18; beam++) {
            CGFloat angle = (CGFloat)(-M_PI * 0.94 + (M_PI * 0.88 * beam / 17.0));
            CGFloat inner = radius * (0.06 + (beam % 3) * 0.012);
            CGFloat outer = radius * (0.78 + (beam % 4) * 0.055);
            CGPoint start = CGPointMake(cx + cos(angle) * inner, cy + sin(angle) * inner);
            CGPoint end = CGPointMake(cx + cos(angle) * outer, cy + sin(angle) * outer);
            CGPoint control = CGPointMake(cx + cos(angle + 0.10) * radius * 0.48,
                                          cy + sin(angle + 0.10) * radius * 0.48);
            CGPathMoveToPoint(path, NULL, start.x, start.y);
            CGPathAddQuadCurveToPoint(path, NULL, control.x, control.y, end.x, end.y);
        }
        for (int ring = 1; ring <= 3; ring++) {
            CGFloat r = radius * (0.22 + ring * 0.19);
            CGPathAddArc(path, NULL, cx, cy, r, (CGFloat)(-M_PI * 0.88), (CGFloat)(M_PI * 0.88), NO);
        }
    } else if ([style isEqualToString:@"Prism"]) {
        for (int ring = 1; ring <= 5; ring++) {
            CGFloat r = radius * ring / 5.0;
            CGPoint points[6];
            for (int i = 0; i < 6; i++) {
                CGFloat angle = (CGFloat)(-M_PI_2 + i * M_PI / 3.0);
                points[i] = CGPointMake(cx + cos(angle) * r, cy + sin(angle) * r);
            }
            CGPathMoveToPoint(path, NULL, points[0].x, points[0].y);
            for (int i = 1; i < 6; i++) CGPathAddLineToPoint(path, NULL, points[i].x, points[i].y);
            CGPathCloseSubpath(path);
        }
        for (int i = 0; i < 6; i++) {
            CGFloat angle = (CGFloat)(i * M_PI / 3.0);
            CGPathMoveToPoint(path, NULL, cx, cy);
            CGPathAddLineToPoint(path, NULL, cx + cos(angle) * radius, cy + sin(angle) * radius);
        }
    } else if ([style isEqualToString:@"Fan"]) {
        for (int i = 0; i < 13; i++) {
            CGFloat angle = (CGFloat)(-M_PI * 0.86 + i * (M_PI * 0.72 / 12.0));
            CGFloat ex = cx + cos(angle) * radius, ey = cy + sin(angle) * radius;
            CGPathMoveToPoint(path, NULL, cx, cy);
            CGPathAddQuadCurveToPoint(path, NULL,
                cx + cos(angle) * radius * 0.68 - sin(angle) * radius * 0.12,
                cy + sin(angle) * radius * 0.68 + cos(angle) * radius * 0.12, ex, ey);
        }
        for (int ring = 1; ring <= 4; ring++) {
            CGFloat r = radius * ring / 4.0;
            CGPathAddArc(path, NULL, cx, cy, r, (CGFloat)(-M_PI * 0.86), (CGFloat)(-M_PI * 0.14), NO);
        }
    } else if ([style isEqualToString:@"Orbit"]) {
        for (int ring = 1; ring <= 4; ring++) {
            CGFloat r = radius * ring / 4.0;
            CGPathAddEllipseInRect(path, NULL, CGRectMake(cx - r, cy - r * 0.72, r * 2, r * 1.44));
        }
        for (int i = 0; i < 8; i++) {
            CGFloat angle = (CGFloat)(i * M_PI / 4.0);
            CGFloat inner = radius * 0.28;
            CGPathMoveToPoint(path, NULL, cx + cos(angle) * inner, cy + sin(angle) * inner);
            CGPathAddLineToPoint(path, NULL, cx + cos(angle) * radius, cy + sin(angle) * radius);
        }
    } else if ([style isEqualToString:@"Tunnel"]) {
        for (int ring = 1; ring <= 6; ring++) {
            CGFloat r = radius * ring / 6.0;
            CGRect rect = CGRectMake(cx - r, cy - r * 0.82, r * 2, r * 1.64);
            CGPathAddRoundedRect(path, NULL, rect, r * 0.12, r * 0.12);
        }
        for (int beam = 0; beam < 12; beam++) {
            CGFloat angle = (CGFloat)(2.0 * M_PI * beam / 12.0);
            CGPathMoveToPoint(path, NULL, cx, cy);
            CGPathAddLineToPoint(path, NULL, cx + cos(angle) * radius, cy + sin(angle) * radius);
        }
    } else if ([style isEqualToString:@"Starburst"] || [style isEqualToString:@"Sunburst"]) {
        int rays = [style isEqualToString:@"Sunburst"] ? 28 : 16;
        for (int i = 0; i < rays; i++) {
            CGFloat angle = (CGFloat)(2 * M_PI * i / rays);
            CGFloat inner = radius * ([style isEqualToString:@"Sunburst"] ? 0.16 : (i % 2 ? 0.34 : 0.12));
            CGFloat outer = radius * (i % 2 ? 0.78 : 1.0);
            CGPathMoveToPoint(path, NULL, cx + cos(angle) * inner, cy + sin(angle) * inner);
            CGPathAddLineToPoint(path, NULL, cx + cos(angle) * outer, cy + sin(angle) * outer);
        }
        for (int ring = 1; ring <= 3; ring++) CGPathAddEllipseInRect(path, NULL, CGRectMake(cx-radius*ring/4, cy-radius*ring/4, radius*ring/2, radius*ring/2));
    } else if ([style isEqualToString:@"Double Fan"]) {
        for (int side = 0; side < 2; side++) {
            CGFloat ox = cx + (side ? 1 : -1) * radius * 0.42;
            for (int i = 0; i < 11; i++) {
                CGFloat targetX = cx + (i - 5) * radius * 0.16;
                CGFloat targetY = cy - radius * (0.2 + 0.7 * ((i % 3) / 2.0));
                CGPathMoveToPoint(path, NULL, ox, cy + radius * 0.48);
                CGPathAddQuadCurveToPoint(path, NULL, cx + (side ? -1 : 1) * radius * 0.2, cy - radius * 0.1, targetX, targetY);
            }
        }
        for (int i = 1; i <= 4; i++) CGPathAddArc(path, NULL, cx, cy, radius * i / 5.0, (CGFloat)M_PI, (CGFloat)(2*M_PI), NO);
    } else if ([style isEqualToString:@"Crisscross"]) {
        for (int i = -6; i <= 6; i++) {
            CGFloat offset = i * radius * 0.13;
            CGPathMoveToPoint(path, NULL, cx-radius*0.92, cy-radius*0.72+offset);
            CGPathAddLineToPoint(path, NULL, cx+radius*0.92, cy+radius*0.72-offset);
            CGPathMoveToPoint(path, NULL, cx-radius*0.92, cy+radius*0.72-offset);
            CGPathAddLineToPoint(path, NULL, cx+radius*0.92, cy-radius*0.72+offset);
        }
        for (int i = 0; i < 5; i++) {
            CGFloat x = cx-radius*0.8+i*radius*0.4;
            CGPathMoveToPoint(path, NULL, x, cy-radius*0.82);
            CGPathAddLineToPoint(path, NULL, cx, cy+radius*0.82);
        }
    } else if ([style isEqualToString:@"Crown"] || [style isEqualToString:@"Cathedral"]) {
        for (int i = 0; i < 7; i++) {
            CGFloat x = cx - radius * 0.78 + i * radius * 0.26;
            CGFloat h = radius * (0.48 + 0.42 * (i % 2 == 0));
            CGPathMoveToPoint(path, NULL, x - radius * 0.13, cy + radius * 0.45);
            CGPathAddLineToPoint(path, NULL, x, cy - h);
            CGPathAddLineToPoint(path, NULL, x + radius * 0.13, cy + radius * 0.45);
            if ([style isEqualToString:@"Cathedral"]) CGPathAddQuadCurveToPoint(path, NULL, x, cy + radius * 0.05, x - radius * 0.13, cy + radius * 0.45);
        }
        for (int i = 1; i <= 3; i++) CGPathAddArc(path, NULL, cx, cy + radius * 0.42, radius * i / 4.0, (CGFloat)M_PI, (CGFloat)(2*M_PI), NO);
    } else if ([style isEqualToString:@"Diamond Grid"]) {
        for (int ring = 1; ring <= 5; ring++) {
            CGFloat r = radius * ring / 5.0;
            CGPathMoveToPoint(path, NULL, cx, cy-r);
            CGPathAddLineToPoint(path, NULL, cx+r, cy);
            CGPathAddLineToPoint(path, NULL, cx, cy+r);
            CGPathAddLineToPoint(path, NULL, cx-r, cy);
            CGPathCloseSubpath(path);
        }
        for (int i = -3; i <= 3; i++) {
            CGFloat x = cx + i * radius * 0.22;
            CGPathMoveToPoint(path, NULL, x, cy + radius * 0.72);
            CGPathAddLineToPoint(path, NULL, cx, cy - radius * 0.82);
        }
    } else if ([style isEqualToString:@"Pyramid"]) {
        for (int tier = 0; tier < 7; tier++) {
            CGFloat y = cy + radius * 0.78 - tier * radius * 0.23;
            CGFloat half = radius * (0.82 - tier * 0.105);
            CGPathMoveToPoint(path, NULL, cx-half, y);
            CGPathAddLineToPoint(path, NULL, cx+half, y);
            CGPathMoveToPoint(path, NULL, cx-half, y);
            CGPathAddLineToPoint(path, NULL, cx, cy-radius*0.82);
            CGPathMoveToPoint(path, NULL, cx+half, y);
            CGPathAddLineToPoint(path, NULL, cx, cy-radius*0.82);
        }
    } else if ([style isEqualToString:@"X Cross"]) {
        for (int i = -4; i <= 4; i++) {
            CGFloat offset = i * radius * 0.17;
            CGPathMoveToPoint(path, NULL, cx-radius*0.82, cy-radius*0.72+offset);
            CGPathAddLineToPoint(path, NULL, cx+radius*0.82, cy+radius*0.72+offset);
            CGPathMoveToPoint(path, NULL, cx-radius*0.82, cy+radius*0.72+offset);
            CGPathAddLineToPoint(path, NULL, cx+radius*0.82, cy-radius*0.72+offset);
        }
    } else if ([style isEqualToString:@"Wave"]) {
        for (int row = 0; row < 8; row++) {
            CGFloat y = cy - radius * 0.72 + row * radius * 0.205;
            CGPathMoveToPoint(path, NULL, cx-radius, y);
            for (int step = 1; step <= 48; step++) {
                CGFloat x = cx-radius + 2*radius*step/48.0;
                CGFloat wave = sin(step * 0.18 + row * 0.72) * radius * 0.055
                    + cos(step * 0.09 - row * 0.4) * radius * 0.025;
                CGPathAddLineToPoint(path, NULL, x, y + wave);
            }
        }
    } else if ([style isEqualToString:@"Sweep"]) {
        for (int i = 0; i < 9; i++) {
            CGFloat angle = (CGFloat)(-M_PI * 0.82 + i * M_PI * 0.205);
            CGPathMoveToPoint(path, NULL, cx-radius*0.88, cy+radius*0.72);
            CGPathAddCurveToPoint(path, NULL, cx-radius*0.3, cy-radius*1.1,
                                  cx+cos(angle)*radius*0.9, cy+sin(angle)*radius*0.9,
                                  cx+cos(angle)*radius, cy+sin(angle)*radius);
        }
        for (int i = 1; i <= 4; i++) {
            CGFloat r = radius * i / 4.0;
            CGPathAddArc(path, NULL, cx, cy, r, (CGFloat)(-M_PI*0.8), (CGFloat)(-M_PI*0.2), NO);
        }
    } else if ([style isEqualToString:@"Infinity"]) {
        for (int i = 0; i < 3; i++) {
            CGFloat scale = 0.55 + i * 0.2;
            CGPathMoveToPoint(path, NULL, cx-radius*scale, cy);
            CGPathAddCurveToPoint(path, NULL, cx-radius*scale, cy-radius*scale, cx+radius*scale, cy-radius*scale, cx+radius*scale, cy);
            CGPathAddCurveToPoint(path, NULL, cx+radius*scale, cy+radius*scale, cx-radius*scale, cy+radius*scale, cx-radius*scale, cy);
        }
    } else if ([style isEqualToString:@"Portal"] || [style isEqualToString:@"Vortex"]) {
        if ([style isEqualToString:@"Portal"]) {
            for (int ring = 1; ring <= 7; ring++) {
                CGFloat r = radius * ring / 7.0;
                for (int i = 0; i < 8; i++) {
                    CGFloat angle = (CGFloat)(-M_PI_2 + i * M_PI / 4.0);
                    CGPoint point = CGPointMake(cx + cos(angle)*r, cy + sin(angle)*r);
                    if (!i) CGPathMoveToPoint(path, NULL, point.x, point.y); else CGPathAddLineToPoint(path, NULL, point.x, point.y);
                }
                CGPathCloseSubpath(path);
            }
        } else {
            CGPathMoveToPoint(path, NULL, cx, cy);
            for (int i = 1; i <= 150; i++) {
                CGFloat t = i / 150.0, angle = t * M_PI * 7.0;
                CGFloat r = radius * t;
                CGPathAddLineToPoint(path, NULL, cx + cos(angle)*r, cy + sin(angle)*r);
            }
        }
    } else if ([style isEqualToString:@"Comet"] || [style isEqualToString:@"Beam Curtain"]) {
        if ([style isEqualToString:@"Comet"]) {
            for (int i = 0; i < 9; i++) {
                CGFloat angle = (CGFloat)(i * M_PI * 2 / 9.0);
                CGPathMoveToPoint(path, NULL, cx, cy);
                CGPathAddQuadCurveToPoint(path, NULL, cx+cos(angle+0.4)*radius*0.45, cy+sin(angle+0.4)*radius*0.45,
                                          cx+cos(angle)*radius, cy+sin(angle)*radius);
            }
            for (int ring = 1; ring <= 4; ring++) CGPathAddEllipseInRect(path, NULL, CGRectMake(cx-radius*ring/5, cy-radius*ring/5, radius*ring*2/5, radius*ring*2/5));
        } else {
            for (int i = -8; i <= 8; i++) {
                CGFloat x = cx + i * radius * 0.105;
                CGPathMoveToPoint(path, NULL, x, cy-radius*0.9);
                CGPathAddLineToPoint(path, NULL, x, cy+radius*0.9);
                if (i % 2 == 0) { CGPathMoveToPoint(path, NULL, x, cy-radius*0.9); CGPathAddLineToPoint(path, NULL, cx, cy+radius*0.9); }
            }
        }
    } else if ([style isEqualToString:@"Heart"] || [style isEqualToString:@"Double Heart"]) {
        int hearts = [style isEqualToString:@"Double Heart"] ? 2 : 1;
        for (int h = 0; h < hearts; h++) {
            CGFloat scale = hearts == 1 ? 1.0 : (h == 0 ? 0.68 : 0.38);
            CGFloat ox = cx + (hearts == 1 ? 0 : (h == 0 ? 0 : radius * 0.04));
            CGFloat oy = cy + (hearts == 1 ? 0 : (h == 0 ? 0 : radius * 0.05));
            CGFloat r = radius * scale;
            CGPathMoveToPoint(path, NULL, ox, oy + r * 0.72);
            CGPathAddCurveToPoint(path, NULL, ox-r*1.18, oy-r*0.02, ox-r*0.72, oy-r*0.98, ox, oy-r*0.38);
            CGPathAddCurveToPoint(path, NULL, ox+r*0.72, oy-r*0.98, ox+r*1.18, oy-r*0.02, ox, oy+r*0.72);
        }
    } else if ([style isEqualToString:@"Five Point Star"] || [style isEqualToString:@"Shooting Star"]) {
        CGFloat starRadius = radius * ([style isEqualToString:@"Shooting Star"] ? 0.48 : 0.88);
        CGPoint pts[10];
        for (int i = 0; i < 10; i++) {
            CGFloat a = (CGFloat)(-M_PI_2 + i * M_PI / 5.0);
            CGFloat r = starRadius * (i % 2 ? 0.43 : 1.0);
            pts[i] = CGPointMake(cx + cos(a)*r, cy + sin(a)*r);
        }
        CGPathMoveToPoint(path, NULL, pts[0].x, pts[0].y);
        for (int i = 1; i < 10; i++) CGPathAddLineToPoint(path, NULL, pts[i].x, pts[i].y);
        CGPathCloseSubpath(path);
        if ([style isEqualToString:@"Shooting Star"]) {
            CGPathMoveToPoint(path, NULL, cx-starRadius*0.35, cy+starRadius*0.42);
            CGPathAddLineToPoint(path, NULL, cx-radius*1.05, cy+radius*0.92);
            CGPathMoveToPoint(path, NULL, cx-starRadius*0.08, cy+starRadius*0.55);
            CGPathAddLineToPoint(path, NULL, cx-radius*0.72, cy+radius*1.02);
        }
    } else if ([style isEqualToString:@"Lightning"]) {
        CGPoint p[] = {
            CGPointMake(cx+radius*0.18, cy-radius*0.98),
            CGPointMake(cx-radius*0.48, cy+radius*0.06),
            CGPointMake(cx-radius*0.04, cy+radius*0.06),
            CGPointMake(cx-radius*0.30, cy+radius*0.98),
            CGPointMake(cx+radius*0.56, cy-radius*0.20),
            CGPointMake(cx+radius*0.12, cy-radius*0.20)
        };
        CGPathMoveToPoint(path, NULL, p[0].x, p[0].y);
        for (int i = 1; i < 6; i++) CGPathAddLineToPoint(path, NULL, p[i].x, p[i].y);
        CGPathCloseSubpath(path);
        for (int i = 0; i < 3; i++) {
            CGFloat x = cx + (i-1)*radius*0.42;
            CGPathMoveToPoint(path, NULL, x-radius*0.08, cy-radius*0.92);
            CGPathAddLineToPoint(path, NULL, x+radius*0.08, cy-radius*0.55);
        }
    } else if ([style isEqualToString:@"Butterfly"]) {
        for (int side = -1; side <= 1; side += 2) {
            CGPathMoveToPoint(path, NULL, cx, cy);
            CGPathAddCurveToPoint(path, NULL, cx+side*radius*0.18, cy-radius*0.98,
                                  cx+side*radius*1.02, cy-radius*0.88, cx+side*radius*0.78, cy-radius*0.18);
            CGPathAddCurveToPoint(path, NULL, cx+side*radius*0.62, cy+radius*0.22,
                                  cx+side*radius*0.98, cy+radius*0.62, cx+side*radius*0.48, cy+radius*0.58);
            CGPathAddCurveToPoint(path, NULL, cx+side*radius*0.20, cy+radius*0.48, cx+side*radius*0.12, cy+radius*0.18, cx, cy);
        }
        CGPathMoveToPoint(path, NULL, cx, cy-radius*0.55);
        CGPathAddLineToPoint(path, NULL, cx, cy+radius*0.72);
        CGPathMoveToPoint(path, NULL, cx, cy-radius*0.50);
        CGPathAddQuadCurveToPoint(path, NULL, cx-radius*0.30, cy-radius*0.95, cx-radius*0.48, cy-radius*0.72);
        CGPathMoveToPoint(path, NULL, cx, cy-radius*0.50);
        CGPathAddQuadCurveToPoint(path, NULL, cx+radius*0.30, cy-radius*0.95, cx+radius*0.48, cy-radius*0.72);
    } else if ([style isEqualToString:@"Rose"]) {
        for (int petal = 0; petal < 8; petal++) {
            CGFloat a = (CGFloat)(petal * M_PI / 4.0);
            CGFloat px = cx + cos(a)*radius*0.34, py = cy + sin(a)*radius*0.34;
            CGPathMoveToPoint(path, NULL, cx, cy);
            CGPathAddCurveToPoint(path, NULL, px-cos(a+0.8)*radius*0.44, py-sin(a+0.8)*radius*0.44,
                                  px+cos(a+0.8)*radius*0.44, py+sin(a+0.8)*radius*0.44,
                                  cx, cy);
        }
        for (int ring = 1; ring <= 3; ring++) CGPathAddEllipseInRect(path, NULL, CGRectMake(cx-radius*ring*0.16, cy-radius*ring*0.16, radius*ring*0.32, radius*ring*0.32));
    } else if ([style isEqualToString:@"Helix"]) {
        for (int strand = 0; strand < 2; strand++) {
            CGPathMoveToPoint(path, NULL, cx, cy-radius*0.92);
            for (int step = 1; step <= 64; step++) {
                CGFloat t = step/64.0;
                CGFloat x = cx + sin(t*M_PI*4 + strand*M_PI)*radius*0.62;
                CGFloat y = cy-radius*0.92+t*radius*1.84;
                CGPathAddLineToPoint(path, NULL, x, y);
            }
        }
        for (int rung = 0; rung <= 12; rung++) {
            CGFloat t = rung/12.0, y = cy-radius*0.92+t*radius*1.84;
            CGFloat x1 = cx + sin(t*M_PI*4)*radius*0.62;
            CGFloat x2 = cx - sin(t*M_PI*4)*radius*0.62;
            CGPathMoveToPoint(path, NULL, x1, y);
            CGPathAddLineToPoint(path, NULL, x2, y);
        }
    } else if ([style isEqualToString:@"Music Note"]) {
        CGPathMoveToPoint(path, NULL, cx+radius*0.32, cy-radius*0.72);
        CGPathAddLineToPoint(path, NULL, cx+radius*0.32, cy+radius*0.38);
        CGPathAddCurveToPoint(path, NULL, cx+radius*0.30, cy+radius*0.78, cx-radius*0.12, cy+radius*0.82, cx-radius*0.38, cy+radius*0.62);
        CGPathAddCurveToPoint(path, NULL, cx-radius*0.68, cy+radius*0.38, cx-radius*0.30, cy+radius*0.18, cx-radius*0.02, cy+radius*0.32);
        CGPathAddCurveToPoint(path, NULL, cx+radius*0.10, cy+radius*0.38, cx+radius*0.22, cy+radius*0.40, cx+radius*0.32, cy+radius*0.38);
        CGPathMoveToPoint(path, NULL, cx+radius*0.32, cy-radius*0.72);
        CGPathAddLineToPoint(path, NULL, cx+radius*0.92, cy-radius*0.88);
        CGPathAddLineToPoint(path, NULL, cx+radius*0.92, cy-radius*0.64);
        CGPathAddLineToPoint(path, NULL, cx+radius*0.32, cy-radius*0.48);
    } else if ([style isEqualToString:@"Spiral Galaxy"]) {
        for (int arm = 0; arm < 3; arm++) {
            CGPathMoveToPoint(path, NULL, cx, cy);
            for (int step = 1; step <= 96; step++) {
                CGFloat t = step/96.0;
                CGFloat angle = t*M_PI*3.8 + arm*(2.0*M_PI/3.0);
                CGFloat r = radius*(0.08+0.88*t);
                CGPathAddLineToPoint(path, NULL, cx+cos(angle)*r, cy+sin(angle)*r*0.78);
            }
        }
        for (int ring = 1; ring <= 3; ring++) CGPathAddEllipseInRect(path, NULL, CGRectMake(cx-radius*ring*0.10, cy-radius*ring*0.10, radius*ring*0.20, radius*ring*0.20));
    }
    _laserBasePath = CGPathCreateCopy(path);
    _laserBuiltStyle = [style copy];
    _laserRenderedCustom = [style isEqualToString:@"Custom"];
    _laserRenderedPathCount = requestedPathCount;
    CGPathRelease(path);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _laserShape.path = _laserBasePath;
    _laserGlowShape.path = _laserBasePath;
    // NOVA artwork must keep evolving between song-section changes. The model
    // supplies original vector strokes; Core Animation continuously
    // morphs that exact topology through a deterministic family of 3D-stage
    // deformations. This avoids freezing on one generated outline between cues.
    [_laserShape removeAnimationForKey:@"sg.nova.continuous.morph"];
    [_laserGlowShape removeAnimationForKey:@"sg.nova.continuous.morph"];
    if ([style isEqualToString:@"Custom"] && _laserBasePath) {
        NSMutableArray *morphPaths = [NSMutableArray arrayWithObject:(__bridge id)_laserBasePath];
        const CGFloat phases[] = {0.0, 0.5 * M_PI, M_PI, 1.5 * M_PI, 2.0 * M_PI};
        for (NSUInteger phaseIndex = 1; phaseIndex < 5; phaseIndex++) {
            CGFloat phase = phases[phaseIndex];
            CGFloat scaleX = 1.0 + 0.10 * sin(phase);
            CGFloat scaleY = 1.0 + 0.13 * cos(phase);
            CGFloat shear = 0.12 * sin(phase + 0.7);
            CGFloat rotation = 0.16 * sin(phase * 0.5);
            CGAffineTransform transform = CGAffineTransformMakeTranslation(-cx, -cy);
            transform = CGAffineTransformConcat(transform, CGAffineTransformMakeScale(scaleX, scaleY));
            transform = CGAffineTransformConcat(transform, CGAffineTransformMake(1, 0, shear, 1, 0, 0));
            transform = CGAffineTransformConcat(transform, CGAffineTransformMakeRotation(rotation));
            transform = CGAffineTransformConcat(transform, CGAffineTransformMakeTranslation(cx, cy));
            CGPathRef variant = CGPathCreateCopyByTransformingPath(_laserBasePath, &transform);
            if (variant) {
                [morphPaths addObject:(__bridge id)variant];
                CGPathRelease(variant);
            }
        }
        if (morphPaths.count >= 4) {
            CAKeyframeAnimation *livingArtwork = [CAKeyframeAnimation animationWithKeyPath:@"path"];
            livingArtwork.values = morphPaths;
            livingArtwork.keyTimes = @[@0.0, @0.25, @0.5, @0.75, @1.0];
            livingArtwork.calculationMode = kCAAnimationCubic;
            livingArtwork.duration = 18.0 / MAX(0.55, _concertCueSpeed);
            livingArtwork.repeatCount = HUGE_VALF;
            livingArtwork.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            livingArtwork.removedOnCompletion = NO;
            [_laserShape addAnimation:livingArtwork forKey:@"sg.nova.continuous.morph"];
            [_laserGlowShape addAnimation:[livingArtwork copy] forKey:@"sg.nova.continuous.morph"];
        }
    }
    if (canMorph) {
        CABasicAnimation *morph = [CABasicAnimation animationWithKeyPath:@"path"];
        morph.fromValue = (__bridge id)previousPath;
        morph.toValue = (__bridge id)_laserBasePath;
        morph.duration = 0.72;
        morph.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_laserShape addAnimation:morph forKey:@"sg.laser.artwork.morph"];
        [_laserGlowShape addAnimation:[morph copy] forKey:@"sg.laser.glow.morph"];
    } else {
        _laserShape.opacity = 0;
        CABasicAnimation *fadeNew = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fadeNew.fromValue = @0.0; fadeNew.toValue = @0.88; fadeNew.duration = 0.52;
        fadeNew.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_laserShape addAnimation:fadeNew forKey:@"sg.laser.artwork.fadein"];
    }
    [CATransaction commit];
}

- (void)setLaserShowActive:(BOOL)active {
    [_laserShape removeAnimationForKey:@"sg.laser.rotation"];
    [_laserShape removeAnimationForKey:@"sg.laser.color"];
    [_laserShape removeAnimationForKey:@"sg.laser.artwork.fadein"];
    [_laserShape removeAnimationForKey:@"sg.laser.artwork.morph"];
    [_laserGlowShape removeAnimationForKey:@"sg.laser.glow.morph"];
    [_laserTransitionShape removeAnimationForKey:@"sg.laser.artwork.crossfade"];
    if (active) {
        _laserRotation = 0;
        _laserHue = 0;
        _laserShape.strokeColor = [UIColor colorWithHue:0.52 saturation:0.96 brightness:1 alpha:1].CGColor;
    } else {
        _laserShape.transform = CATransform3DIdentity;
    }
}

- (void)draw {
    CGRect bounds = self.bounds;
    if (bounds.size.width <= 0) return;
    CGFloat baseline = _baseline > 0 ? _baseline : bounds.size.height;
    CGFloat screen = _screenHeight > 0 ? _screenHeight : bounds.size.height;
    CGFloat foot = MAX(baseline, bounds.size.height), rest = round(screen * kRestHeight);
    NSString *style = _style ?: @"Hills";
    BOOL visualizerBackground = SGRPlayerVisualizerBackgroundSelected();
    NSString *liveMode = SGRPlayerLiveVisualsMode();
    BOOL flashing = [liveMode isEqualToString:@"Flashing Lights"] || [liveMode isEqualToString:@"Flashing Screen"];
    BOOL aiConcert = [liveMode isEqualToString:@"AI Concert"];
    BOOL laserShow = [liveMode isEqualToString:@"Laser Show"] || aiConcert;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    // Laser Show is a dedicated black-stage renderer. Do not rebuild the regular
    // visualizer's waveform paths while the laser overlay is active.
    if (visualizerBackground && !laserShow) {
        if ([style isEqualToString:@"Bars"]) {
            _backFill.opacity = 0.45f;
            shapeBars(_backShape, _back, bounds.size.width, baseline, foot, screen * kBackHeight, rest * 1.5);
            shapeBars(_frontShape, _front, bounds.size.width, baseline, foot, screen * kFrontHeight, rest);
        } else if ([style isEqualToString:@"Halo"]) {
            _backFill.opacity = 0.50f;
            CGFloat centerY = baseline - screen * 0.18;
            CGFloat maxR = MIN(bounds.size.width, screen) * 0.28;
            CGFloat baseR = MIN(bounds.size.width, screen) * 0.07;
            shapeHalo(_backShape, _back, bounds.size.width, centerY, maxR * 1.15, baseR * 1.2, YES);
            shapeHalo(_frontShape, _front, bounds.size.width, centerY, maxR * 0.85, baseR * 0.85, NO);
        } else if ([style isEqualToString:@"Orbit"]) {
            _backFill.opacity = 0.42f;
            CGFloat centerY = baseline - screen * 0.22;
            shapeOrbit(_backShape, _back, bounds.size.width, centerY, screen * 0.055, screen * 0.13, rest * 1.5);
            shapeOrbit(_frontShape, _front, bounds.size.width, centerY, screen * 0.105, screen * 0.18, rest);
        } else if ([style isEqualToString:@"Nebula"]) {
            _backFill.opacity = 0.65f;
            shapeNebula(_backShape, _back, bounds.size.width, baseline, foot, screen * (kBackHeight * 1.15), rest * 2.0, YES);
            shapeNebula(_frontShape, _front, bounds.size.width, baseline, foot, screen * (kFrontHeight * 1.15), rest * 1.4, NO);
        } else {
            _backFill.opacity = 0.55f;
            _backShape.fillRule = kCAFillRuleNonZero;
            _frontShape.fillRule = kCAFillRuleNonZero;
            shapeHills(_backShape, _back, bounds.size.width, baseline, foot, screen * kBackHeight, rest * 1.5);
            shapeHills(_frontShape, _front, bounds.size.width, baseline, foot, screen * kFrontHeight, rest);
        }
    } else {
        if (_backFill.opacity != 0) _backFill.opacity = 0;
        if (_frontFill.opacity != 0) _frontFill.opacity = 0;
        if (_backShape.path) _backShape.path = nil;
        if (_frontShape.path) _frontShape.path = nil;
    }

    // Live Visuals are a separate transparent overlay; they never replace the selected background.
    if (flashing) {
        float cap = SGRReduceMotion() ? 0.14f : 0.52f;
        _pulseLayer.opacity = MIN(cap, _pulseEnvelope * cap);
        CGFloat hue = fmod(CACurrentMediaTime() * 0.045, 1.0);
        _pulseLayer.backgroundColor = [UIColor colorWithHue:hue saturation:0.72 brightness:1 alpha:1].CGColor;
    } else if (_pulseLayer.opacity != 0) {
        _pulseLayer.opacity = 0;
    }

    if (laserShow != _laserShowActive) {
        _laserShowActive = laserShow;
        [self setLaserShowActive:laserShow];
    }
    CALayer *stageMask = laserShow ? _laserFadeMask : nil;
    if (_content.layer.mask != stageMask) _content.layer.mask = stageMask;
    if (laserShow) {
        // A paused player can legitimately stop the CADisplayLink when the spectrum
        // has settled. Build a first static beam canopy here as well, otherwise a
        // newly opened AI Concert stage has no beam path until the first audio tick.
        // The live tick replaces this with the continuously moving choreography.
        if (aiConcert && (!_laserBeamShape.path || CGPathIsEmpty(_laserBeamShape.path))) {
            CGRect art = _laserArtworkFrame;
            CGFloat fanX = !CGRectIsNull(art) && !CGRectIsEmpty(art) ? CGRectGetMidX(art) : bounds.size.width * 0.5;
            CGFloat fanY = !CGRectIsNull(art) && !CGRectIsEmpty(art) ? CGRectGetMidY(art) : screen * 0.5;
            CGFloat fanRadius = MIN(bounds.size.width * 0.72, screen * 0.72);
            CGMutablePathRef initialFan = CGPathCreateMutable();
            for (int beam = 0; beam < 12; beam++) {
                CGFloat angle = (CGFloat)(-M_PI * 0.92 + (M_PI * 0.84 * beam / 11.0));
                CGPoint start = CGPointMake(fanX + cos(angle) * fanRadius * 0.08, fanY + sin(angle) * fanRadius * 0.08);
                CGPoint end = CGPointMake(fanX + cos(angle) * fanRadius, fanY + sin(angle) * fanRadius);
                CGPathMoveToPoint(initialFan, NULL, start.x, start.y);
                CGPathAddLineToPoint(initialFan, NULL, end.x, end.y);
            }
            _laserBeamShape.path = initialFan;
            CGPathRelease(initialFan);
        }
        CGFloat energy = MIN(1.0, MAX(0.0, (_front[0] + _front[1] + _front[2] + _front[3]) * 0.25));
        CGFloat kick = MIN(1.0, MAX(0.0, _laserKickPulse));
        CGFloat breath = aiConcert && [_concertMovement isEqualToString:@"breathe"] ? 0.055 * sin(_laserRotation * 0.45) : 0;
        CGFloat scale = 1.0 + kick * (aiConcert ? 0.18 : 0.13) + energy * 0.035 + breath;
        NSString *animation = aiConcert ? (_concertPattern ?: @"Orbit") : SGRLaserStyle();
        CGFloat angle = _laserRotation;
        if (aiConcert) {
            if ([_concertMovement isEqualToString:@"sweep"]) angle = sin(_laserRotation * 0.62) * 1.05;
            else if ([_concertMovement isEqualToString:@"rock"]) angle = sin(_laserRotation * 0.38) * 0.48;
            else if ([_concertMovement isEqualToString:@"breathe"]) angle = sin(_laserRotation * 0.18) * 0.12;
            else if ([_concertMovement isEqualToString:@"orbit"]) angle *= -1.35;
            else if ([_concertMovement isEqualToString:@"pulse"]) angle *= 0.22;
        } else {
            if ([animation isEqualToString:@"Prism"]) angle *= 0.72;
            else if ([animation isEqualToString:@"Fan"]) angle = sin(_laserRotation * 0.48) * 0.72;
            else if ([animation isEqualToString:@"Orbit"]) angle *= -1.35;
        }
        CATransform3D transform = CATransform3DMakeScale(scale, scale, 1);
        transform = CATransform3DRotate(transform, angle, 0, 0, 1);
        if (aiConcert) {
            CATransform3D perspective = CATransform3DIdentity;
            perspective.m34 = -1.0 / 900.0;
            perspective = CATransform3DRotate(perspective, sin(_laserRotation * 0.16) * 0.075, 1, 0, 0);
            transform = CATransform3DConcat(perspective, transform);
        }
        _laserShape.transform = transform;
        _laserGlowShape.transform = transform;
        _laserTransitionShape.transform = transform;
        _laserBeamShape.transform = transform;
        UIColor *laserColor = [UIColor colorWithHue:_laserHue saturation:0.96 brightness:1 alpha:1];
        _laserShape.strokeColor = laserColor.CGColor;
        _laserShape.lineWidth = 1.8 + kick * (aiConcert ? 2.0 : 1.5);
        _laserGlowShape.strokeColor = laserColor.CGColor;
        _laserGlowShape.lineWidth = 7.0 + kick * 3.5;
        _laserGlowShape.opacity = aiConcert ? (0.18 + energy * 0.10 + kick * 0.12) : 0.12;
        _laserTransitionShape.strokeColor = laserColor.CGColor;
        _laserTransitionShape.lineWidth = 1.5 + kick;
        // Independent moving fan beams create the layered, aerial laser-sweep look.
        CGRect art = _laserArtworkFrame;
        CGFloat fanX = !CGRectIsNull(art) && !CGRectIsEmpty(art) ? CGRectGetMidX(art) : bounds.size.width * 0.5;
        CGFloat fanY = !CGRectIsNull(art) && !CGRectIsEmpty(art) ? CGRectGetMidY(art) : screen * 0.5;
        CGFloat fanRadius = MIN(bounds.size.width * 0.72, screen * 0.72);
        CGMutablePathRef fanPath = CGPathCreateMutable();
        for (int beam = 0; beam < 12; beam++) {
            CGFloat baseAngle = (CGFloat)(-M_PI * 0.92 + (M_PI * 0.84 * beam / 11.0));
            CGFloat wave = sin(_laserRotation * (0.72 + beam * 0.013) + beam * 0.58) * (0.10 + energy * 0.16);
            CGFloat a = baseAngle + wave;
            CGPoint start = CGPointMake(fanX + cos(a) * fanRadius * 0.08, fanY + sin(a) * fanRadius * 0.08);
            CGPoint end = CGPointMake(fanX + cos(a) * fanRadius, fanY + sin(a) * fanRadius);
            CGPathMoveToPoint(fanPath, NULL, start.x, start.y);
            CGPathAddQuadCurveToPoint(fanPath, NULL, fanX + cos(a + wave * 0.7) * fanRadius * 0.62,
                                      fanY + sin(a + wave * 0.7) * fanRadius * 0.62, end.x, end.y);
        }
        _laserBeamShape.path = fanPath;
        CGPathRelease(fanPath);
        _laserBeamShape.strokeColor = [UIColor colorWithHue:fmod(_laserHue + 0.08, 1.0) saturation:0.72 brightness:1 alpha:1].CGColor;
        _laserBeamShape.lineWidth = aiConcert ? (1.45 + _laserSnarePulse * 1.35 + kick * 0.45) : (0.8 + _laserSnarePulse * 1.1);
        // Keep a clearly visible live laser canopy on screen while NOVA is generating
        // or retrying custom drawings. The fan is audio-reactive illumination, not a
        // substitute preset illustration; accepted AI artwork is layered over it.
        _laserBeamShape.opacity = aiConcert ? (0.58 + energy * 0.14 + _laserSnarePulse * 0.16) : 0.12;
        CGFloat transitionFade = aiConcert && _concertPatternChangedAt > 0
            ? MIN(1.0, MAX(0.0, (CACurrentMediaTime() - _concertPatternChangedAt) / 0.28)) : 1.0;
        _laserShape.opacity = (0.72f + energy * 0.18f + kick * 0.10f) * transitionFade;
        _laserGlowShape.opacity = aiConcert ? (0.18 + energy * 0.10 + kick * 0.12) : 0.12;
    } else {
        _fireworksLayer.birthRate = 0;
        _laserShape.opacity = 0;
        _laserGlowShape.opacity = 0;
        _laserBeamShape.opacity = 0;
        _laserTransitionShape.opacity = 0;
    }
    [CATransaction commit];
}


- (void)recordConcertStageAttach {
    _concertStageAttachCount++;
}

- (void)recordConcertStageDetach {
    _concertStageDetachCount++;
}

- (void)willMoveToWindow:(UIWindow *)newWindow {
    // Capture the live hierarchy before UIKit detaches the stage from its window.
    // The Settings diagnostics action may run only after this transition has finished.
    if (!newWindow && self.window && [self isKindOfClass:NSClassFromString(@"SGRAIConcertStageView")]) {
        NSString *snapshot = [self diagnosticReport];
        NSArray *stack = NSThread.callStackSymbols;
        sg_lastConcertWindowEvent = [NSString stringWithFormat:@"DETACH requested %@ parent=%@ stack=%@", NSDate.date, NSStringFromClass(self.superview.class), [[stack subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)8, stack.count))] componentsJoinedByString:@" <- "]];
        if (snapshot.length) {
            sg_lastAttachedConcertDiagnosticReport = [NSString stringWithFormat:@"%@\nSNAPSHOT: captured immediately before AI Concert stage left its UIWindow", snapshot];
        }
        SGLog(@"AI Concert stage leaving window: %@", sg_lastConcertWindowEvent);
    } else if (newWindow && !self.window && [self isKindOfClass:NSClassFromString(@"SGRAIConcertStageView")]) {
        sg_lastConcertWindowEvent = [NSString stringWithFormat:@"ATTACH %@ parent=%@", NSDate.date, NSStringFromClass(self.superview.class)];
        SGLog(@"AI Concert stage attached: %@", sg_lastConcertWindowEvent);
    }
    [super willMoveToWindow:newWindow];
}

- (NSString *)diagnosticReport {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:@"TAURUS 2 — AI CONCERT VISUAL DIAGNOSTICS"];
    [lines addObject:[NSString stringWithFormat:@"Captured: %@", NSDate.date]];
    [lines addObject:[NSString stringWithFormat:@"Mode: %@ | App state: %ld | Low Power: %@ | Reduce Motion: %@",
        SGRPlayerLiveVisualsMode(), (long)UIApplication.sharedApplication.applicationState,
        NSProcessInfo.processInfo.lowPowerModeEnabled ? @"YES" : @"NO",
        UIAccessibilityIsReduceMotionEnabled() ? @"YES" : @"NO"]];
    [lines addObject:[NSString stringWithFormat:@"Stage object: %@ | Standard visualizer: %@ | Player field: %@",
        self ? @"PRESENT" : @"MISSING", sg_view ? @"PRESENT" : @"MISSING",
        SGRPlayerField() ? @"PRESENT" : @"MISSING"]];
    [lines addObject:[NSString stringWithFormat:@"Player state paused=%@ playing=%@ | %@ | Motion artwork showing: %@",
        SGPlayerState().isPaused ? @"YES" : @"NO",
        SGPlayerState().isPlaying ? @"YES" : @"NO",
        SGPlayerStateSourceDiagnostics(), SGRPlayerMotionShowing() ? @"YES" : @"NO"]];

    SGRArtworkField *field = SGRPlayerField();
    if (field) {
        [lines addObject:[NSString stringWithFormat:@"FIELD frame=%@ bounds=%@ hidden=%@ alpha=%.3f clips=%@ masksToBounds=%@ artworkSuppressed=%@ window=%@",
            NSStringFromCGRect(field.frame), NSStringFromCGRect(field.bounds), field.hidden ? @"YES" : @"NO",
            field.alpha, field.clipsToBounds ? @"YES" : @"NO", field.layer.masksToBounds ? @"YES" : @"NO",
            field.artworkSuppressed ? @"YES" : @"NO", field.window ? @"YES" : @"NO"]];
        UIView *ancestor = field.superview;
        NSUInteger depth = 0;
        while (ancestor && depth < 8) {
            [lines addObject:[NSString stringWithFormat:@"FIELD PARENT[%lu] %@ frame=%@ bounds=%@ hidden=%@ alpha=%.3f clips=%@ masks=%@ layerOpacity=%.3f",
                (unsigned long)depth, NSStringFromClass(ancestor.class), NSStringFromCGRect(ancestor.frame),
                NSStringFromCGRect(ancestor.bounds), ancestor.hidden ? @"YES" : @"NO", ancestor.alpha,
                ancestor.clipsToBounds ? @"YES" : @"NO", ancestor.layer.masksToBounds ? @"YES" : @"NO",
                ancestor.layer.opacity]];
            UIView *parent = ancestor.superview;
            if (parent) {
                NSUInteger index = [parent.subviews indexOfObjectIdenticalTo:ancestor];
                [lines addObject:[NSString stringWithFormat:@"  sibling order: %lu/%lu (last is frontmost)", (unsigned long)index, (unsigned long)parent.subviews.count]];
                NSMutableArray<NSString *> *above = [NSMutableArray array];
                for (NSUInteger siblingIndex = index + 1; siblingIndex < parent.subviews.count; siblingIndex++) {
                    UIView *sibling = parent.subviews[siblingIndex];
                    [above addObject:[NSString stringWithFormat:@"%@ hidden=%@ alpha=%.2f frame=%@ bg=%@", NSStringFromClass(sibling.class), sibling.hidden ? @"Y" : @"N", sibling.alpha, NSStringFromCGRect(sibling.frame), sibling.backgroundColor.description ?: @"nil"]];
                }
                if (above.count) [lines addObject:[NSString stringWithFormat:@"  FRONT SIBLINGS: %@", [above componentsJoinedByString:@" | "]]];
            }
            ancestor = parent;
            depth++;
        }
        NSMutableArray<NSString *> *siblings = [NSMutableArray array];
        for (UIView *sibling in field.subviews) {
            [siblings addObject:[NSString stringWithFormat:@"%@{hidden=%@ alpha=%.2f frame=%@}",
                NSStringFromClass(sibling.class), sibling.hidden ? @"Y" : @"N", sibling.alpha,
                NSStringFromCGRect(sibling.frame)]];
        }
        [lines addObject:[NSString stringWithFormat:@"FIELD subviews (back-to-front): %@", siblings.count ? [siblings componentsJoinedByString:@" | "] : @"NONE"]];
    } else {
        [lines addObject:@"FIELD: MISSING — background view controller has not published its field"];
    }

    [lines addObject:[NSString stringWithFormat:@"STAGE attached=%@ window=%@ frame=%@ bounds=%@ hidden=%@ alpha=%.3f clips=%@ masks=%@ layerOpacity=%.3f",
        self.superview ? @"YES" : @"NO", self.window ? @"YES" : @"NO", NSStringFromCGRect(self.frame),
        NSStringFromCGRect(self.bounds), self.hidden ? @"YES" : @"NO", self.alpha,
        self.clipsToBounds ? @"YES" : @"NO", self.layer.masksToBounds ? @"YES" : @"NO",
        self.layer.opacity]];

    [lines addObject:[NSString stringWithFormat:@"CONTENT frame=%@ bounds=%@ hidden=%@ alpha=%.3f layerOpacity=%.3f mask=%@",
        NSStringFromCGRect(_content.frame), NSStringFromCGRect(_content.bounds),
        _content.hidden ? @"YES" : @"NO", _content.alpha, _content.layer.opacity,
        _content.layer.mask ? NSStringFromClass(_content.layer.mask.class) : @"NONE"]];
    [lines addObject:[NSString stringWithFormat:@"LASERS active=%@ path=%@ pathBounds=%@ opacity laser/glow/beam/transition=%.3f/%.3f/%.3f/%.3f maskFrame=%@ maskBounds=%@ maskOpacity=%.3f",
        _laserShowActive ? @"YES" : @"NO", _laserShape.path ? @"PRESENT" : @"MISSING",
        _laserShape.path ? NSStringFromCGRect(CGPathGetBoundingBox(_laserShape.path)) : @"(null)",
        _laserShape.opacity, _laserGlowShape.opacity, _laserBeamShape.opacity, _laserTransitionShape.opacity,
        NSStringFromCGRect(_laserFadeMask.frame), NSStringFromCGRect(_laserFadeMask.bounds), _laserFadeMask.opacity]];
    NSArray *currentPaths = [_concertDrawing[@"paths"] isKindOfClass:NSArray.class] ? _concertDrawing[@"paths"] : nil;
    [lines addObject:[NSString stringWithFormat:@"NOVA plan cues=%lu cueIndex=%@ pending=%@ batchPending=%@ nextBatch=%.1f%% retryScheduled=%@ trackMatch=%@ drawingStrokes=%lu beamPath=%@ beamBounds=%@",
        (unsigned long)_concertTimeline.count,
        _concertCueIndex == NSNotFound ? @"NONE" : [NSString stringWithFormat:@"%lu", (unsigned long)_concertCueIndex],
        _concertPlanPending ? @"YES" : @"NO", _concertBatchPending ? @"YES" : @"NO",
        _concertNextBatchStart * 100.0, _concertPlanRetryScheduled ? @"YES" : @"NO",
        [_concertTimelineTrackURI isEqualToString:SGURIString(SGPlayerState().track.URI)] ? @"YES" : @"NO",
        (unsigned long)currentPaths.count,
        _laserBeamShape.path ? @"PRESENT" : @"MISSING",
        _laserBeamShape.path ? NSStringFromCGRect(CGPathGetBoundingBox(_laserBeamShape.path)) : @"(null)"]];
    SGNOVAConcertEngine *concertEngine = [SGNOVAConcertEngine sharedEngine];
    [lines addObject:[NSString stringWithFormat:@"NOVA model loaded=%@ engineReady=%@ workerGenerating=%@ workerCompleted=%lu workerFailed=%lu status=%@ progress=%.2f",
        SGNOVAEngineIsModelLoaded() ? @"YES" : @"NO",
        SGNOVAEngineIsReady() ? @"YES" : @"NO",
        concertEngine.generating ? @"YES" : @"NO",
        (unsigned long)concertEngine.completedRequests,
        (unsigned long)concertEngine.failedRequests,
        SGNOVAStatus() ?: @"Unknown", SGNOVADownloadProgress()]];
    NSTimeInterval generationElapsed = _concertPlanPending && _concertGenerationStartedAt > 0
        ? CACurrentMediaTime() - _concertGenerationStartedAt : _concertLastGenerationDuration;
    [lines addObject:[NSString stringWithFormat:@"NOVA generation status=%@ responseChars=%lu parsedCues=%lu attempts=%lu promptChars=%lu elapsed=%.1fs begin=%@",
        _concertLastGenerationStatus ?: @"NOT_RUN",
        (unsigned long)_concertLastResponseLength, (unsigned long)_concertLastParsedCueCount,
        (unsigned long)_concertGenerationAttempts, (unsigned long)_concertPromptCharacters,
        generationElapsed, _concertBeginStatus ?: @"BEGIN_NOT_REACHED"]];
    [lines addObject:[NSString stringWithFormat:@"STAGE lifecycle attachCount=%lu detachCount=%lu lastEvent=%@",
        (unsigned long)_concertStageAttachCount, (unsigned long)_concertStageDetachCount, sg_lastConcertWindowEvent ?: @"none"]];
    [lines addObject:[NSString stringWithFormat:@"FIREWORKS layer=%@ frame=%@ hidden=%@ opacity=%.3f birthRate=%.3f position=%@ emitterSize=%@ cells=%lu audioReady=%@ audioPlaying=%@",
        _fireworksLayer ? @"PRESENT" : @"MISSING", NSStringFromCGRect(_fireworksLayer.frame),
        _fireworksLayer.hidden ? @"YES" : @"NO", _fireworksLayer.opacity, _fireworksLayer.birthRate,
        NSStringFromCGPoint(_fireworksLayer.emitterPosition), NSStringFromCGSize(_fireworksLayer.emitterSize), (unsigned long)_fireworkCells.count,
        _fireworkAudioPlayer ? @"YES" : @"NO", _fireworkAudioPlayer.isPlaying ? @"YES" : @"NO"]];
    [lines addObject:[NSString stringWithFormat:@"CONTENT layer geometry: position=%@ anchor=%@ bounds=%@ masksToBounds=%@",
        NSStringFromCGPoint(_content.layer.position), NSStringFromCGPoint(_content.layer.anchorPoint),
        NSStringFromCGRect(_content.layer.bounds), _content.layer.masksToBounds ? @"YES" : @"NO"]];
    return [lines componentsJoinedByString:@"\n"];
}

@end

#pragma mark - in the player

@interface SGRAIConcertStageView : SGRVisualiserView
- (void)recoverFromWindowDetachWithAttempt:(NSUInteger)attempt;
@end
@implementation SGRAIConcertStageView
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window || ![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) return;
    [self recordConcertStageAttach];
    [self setNeedsLayout];
    [self layoutIfNeeded];
    // Spotify can detach and later reattach the artwork field. Re-enter NOVA's
    // plan path on attachment instead of waiting for another track-state event.
    [self beginConcertPlanForCurrentTrack];
    SGLog(@"AI Concert stage didMoveToWindow: revalidated layout and NOVA plan");
}
- (void)recoverFromWindowDetachWithAttempt:(NSUInteger)attempt {
    if (self.window || ![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) return;
    SGRArtworkField *field = SGRPlayerField();
    if (field && field.window) {
        if (self.superview != field) [field addSubview:self];
        else if (field.subviews.lastObject != self) [field bringSubviewToFront:self];
        CGSize size = field.bounds.size;
        CGFloat screen = field.window.bounds.size.height ?: size.height;
        self.frame = CGRectMake(0, 0, size.width, MAX(size.height, screen) + field.bleed.bottom);
        self.baseline = screen;
        self.screenHeight = screen;
        [self setNeedsLayout];
        [self layoutIfNeeded];
        [self beginConcertPlanForCurrentTrack];
        SGLog(@"AI Concert stage lifecycle recovery: reattached retained stage after attempt %lu",
              (unsigned long)(attempt + 1));
        return;
    }
    // Spotify may remove the old field before publishing its replacement. A
    // single 300ms retry can land inside that gap and permanently lose the stage.
    if (attempt >= 24) {
        SGLog(@"AI Concert stage lifecycle recovery: no live artwork field after 25 attempts");
        return;
    }
    __weak SGRAIConcertStageView *weakStage = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakStage recoverFromWindowDetachWithAttempt:attempt + 1];
    });
}

- (void)willMoveToWindow:(UIWindow *)newWindow {
    BOOL leavingLiveWindow = !newWindow && self.window != nil;
    if (leavingLiveWindow) [self recordConcertStageDetach];
    [super willMoveToWindow:newWindow];
    if (leavingLiveWindow) {
        __weak SGRAIConcertStageView *weakStage = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.30 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [weakStage recoverFromWindowDetachWithAttempt:0];
        });
    }
}
- (void)removeFromSuperview {
    NSArray *stack = NSThread.callStackSymbols;
    SGLog(@"AI Concert stage removeFromSuperview parent=%@ stack=%@", NSStringFromClass(self.superview.class),
          [[stack subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)8, stack.count))] componentsJoinedByString:@" <- "]);
    [super removeFromSuperview];
}
@end

// Standard visualizer and AI Concert own separate view instances and lifecycles.

BOOL SGRPlayerVisualiserShowing(void) {
    return SGRPlayerVisualizerBackgroundSelected() || ![SGRPlayerLiveVisualsMode() isEqualToString:@"Off"];
}

UIView *SGRPlayerVisualiserPreview(void) {
    static SGRVisualiserView *view;
    if (!view) view = [[SGRVisualiserView alloc] initWithFrame:CGRectZero];
    return view;
}

static void layOut(SGRVisualiserView *view, SGRArtworkField *field) {
    if (view.superview != field) [field addSubview:view];
    else if (field.subviews.lastObject != view) [field bringSubviewToFront:view];
    CGSize size = field.bounds.size;
    CGFloat screen = field.window.bounds.size.height ?: size.height;
    CGRect frame = CGRectMake(0, 0, size.width, MAX(size.height, screen) + field.bleed.bottom);
    if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
    view.baseline = screen;
    view.screenHeight = screen;
    CGRect artworkFrame = SGRPlayerCoverFrameIn(field);
    view.laserArtworkFrame = (!CGRectIsNull(artworkFrame) && !CGRectIsEmpty(artworkFrame))
        ? artworkFrame : CGRectNull;
}

void SGRPlayerVisualiserUpdate(void) {
    SGRArtworkField *field = SGRPlayerField();
    NSString *mode = SGRPlayerLiveVisualsMode();
    BOOL aiConcert = [mode isEqualToString:@"AI Concert"];
    BOOL liveVisuals = ![mode isEqualToString:@"Off"];

    // Spotify can temporarily detach/recreate its background plane while the
    // expanded player finishes opening. Do not destroy the live renderer just
    // because the weak field reference is momentarily nil: retain the stage and
    // reparent it when PlayerField lays out the replacement plane.
    if (!field) {
        SGRPlayerSetLiveVisualsCoverHidden(liveVisuals);
        return;
    }

    BOOL wanted = (SGRPlayerVisualizerBackgroundSelected() && !SGRPlayerMotionShowing()) || liveVisuals;
    SGRPlayerSetLiveVisualsCoverHidden(liveVisuals);
    field.artworkSuppressed = liveVisuals;

    // Tear down the renderer belonging to the mode that is no longer active.
    if (aiConcert) {
        SGRVisualiserView *old = sg_view;
        sg_view = nil;
        if (old) { if (old.window) [old disappear:^{ [old removeFromSuperview]; }]; else [old removeFromSuperview]; }
    } else {
        SGRAIConcertStageView *old = sg_concertView;
        sg_concertView = nil;
        if (old) { if (old.window) [old disappear:^{ [old removeFromSuperview]; }]; else [old removeFromSuperview]; }
    }

    SGRVisualiserView *activeView = aiConcert ? (SGRVisualiserView *)sg_concertView : sg_view;
    if (!wanted) {
        if (activeView) {
            if (aiConcert) sg_concertView = nil; else sg_view = nil;
            if (activeView.window) [activeView disappear:^{ [activeView removeFromSuperview]; }];
            else [activeView removeFromSuperview];
        }
        return;
    }
    BOOL made = activeView == nil;
    if (made) {
        if (aiConcert) {
            sg_lastAttachedConcertDiagnosticReport = nil;
            sg_concertView = [[SGRAIConcertStageView alloc] initWithFrame:CGRectZero];
        } else sg_view = [[SGRVisualiserView alloc] initWithFrame:CGRectZero];
        activeView = aiConcert ? (SGRVisualiserView *)sg_concertView : sg_view;
    }
    field.artworkSuppressed = liveVisuals;
    layOut(activeView, field);
    [activeView setNeedsLayout];
    [activeView layoutIfNeeded];
    if (made) {
        BOOL blurred = SGRPlayerLyricsOpen() && SGRPlayerMotionLyricsBlurEnabled();
        [activeView setBlurred:blurred animated:NO];
        [activeView appear:field.window != nil];
        SGLog(@"redesign player: %@ stage overlay on field (frame=%@)",
              aiConcert ? @"AI Concert" : @"visualizer", NSStringFromCGRect(activeView.frame));
    } else {
        [activeView draw];
        BOOL blurred = SGRPlayerLyricsOpen() && SGRPlayerMotionLyricsBlurEnabled();
        if (blurred != activeView.blurred) [activeView setBlurred:blurred animated:activeView.window != nil];
    }
    [activeView updateMotion];
    if (made && aiConcert) {
        __weak SGRAIConcertStageView *weakView = sg_concertView;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.75 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            SGRAIConcertStageView *view = weakView;
            if (!view || !view.window || ![SGRPlayerLiveVisualsMode() isEqualToString:@"AI Concert"]) return;
            CGRect stage = view.bounds;
            [view triggerConcertFireworksAtX:CGRectGetMidX(stage)
                                           y:CGRectGetHeight(stage) * 0.32
                                    strength:1.0];
        });
    }
}

NSString *SGRPlayerVisualiserDiagnostics(void) {
    SGRVisualiserView *view = sg_concertView;
    // Prefer the last attached snapshot when Settings is opened after Spotify
    // has already removed the player background from its window.
    if (sg_lastAttachedConcertDiagnosticReport && (!view || !view.window)) {
        return [NSString stringWithFormat:@"%@\nREPORT: returning cached pre-detachment snapshot", sg_lastAttachedConcertDiagnosticReport];
    }
    if (!view) {
        return [NSString stringWithFormat:@"TAURUS 2 — AI CONCERT VISUAL DIAGNOSTICS\nCaptured: %@\nMode: %@\nAI Concert stage: MISSING\nStandard visualizer: %@\nPlayer field: %@\nThe stage was not allocated at the moment this report was captured.",
            NSDate.date, SGRPlayerLiveVisualsMode(), sg_view ? @"PRESENT" : @"MISSING",
            SGRPlayerField() ? @"PRESENT" : @"MISSING"];
    }
    return [view diagnosticReport];
}

#pragma mark - audio output

static AudioStreamBasicDescription sg_visualizerOutputFormat;
static atomic_bool sg_visualizerOutputFormatValid;

static void SGRVisualizerPrepareOutput(AudioUnit output) {
    AudioStreamBasicDescription format = {0};
    UInt32 size = sizeof(format);
    bool valid = AudioUnitGetProperty(output, kAudioUnitProperty_StreamFormat,
        kAudioUnitScope_Input, 0, &format, &size) == noErr &&
        format.mFormatID == kAudioFormatLinearPCM &&
        (format.mFormatFlags & kAudioFormatFlagIsFloat) &&
        format.mBitsPerChannel == 32 &&
        format.mChannelsPerFrame >= 1 && format.mChannelsPerFrame <= 2 &&
        format.mSampleRate > 0;
    if (valid) {
        sg_visualizerOutputFormat = format;
        SGMusicAnalyzerReset(&sg_laserAnalyzer, format.mSampleRate, sg_laserTicksPerSecond);
        sg_laserPreviousKick = 0;
        sg_laserBeatInterval = 0;
        atomic_store(&sg_laserBPMBits, SGRLaserDoubleBits(120.0));
        atomic_store(&sg_laserLastKick, 0);
        atomic_store(&sg_laserKickIntensityBits, 0);
        atomic_store(&sg_laserLastSnare, 0);
        atomic_store(&sg_laserSnareIntensityBits, 0);
        atomic_store(&sg_laserEnergyBits, 0);
        atomic_store_explicit(&sg_laserAnalyzerReady, true, memory_order_release);
        atomic_store_explicit(&sg_visualizerOutputFormatValid, true, memory_order_release);
        SGRSpectrumPrepare();
    } else {
        atomic_store_explicit(&sg_visualizerOutputFormatValid, false, memory_order_release);
    }
}

static OSStatus SGRVisualizerRenderedOutput(void *context, AudioUnitRenderActionFlags *flags,
    const AudioTimeStamp *time, UInt32 bus, UInt32 frames, AudioBufferList *data) {
    if (!flags || !data || !frames || bus != 0 ||
        !(*flags & kAudioUnitRenderAction_PostRender) ||
        (*flags & kAudioUnitRenderAction_PostRenderError) ||
        !atomic_load_explicit(&sg_visualizerOutputFormatValid, memory_order_acquire)) return noErr;
    SGRSpectrumFeedAudioBufferList(data, frames, &sg_visualizerOutputFormat);
    if (atomic_load_explicit(&sg_laserAnalyzerReady, memory_order_acquire)) {
        static unsigned analyzedTrackGeneration;
        unsigned trackGeneration = atomic_load_explicit(&sg_laserTrackGeneration, memory_order_relaxed);
        if (trackGeneration != analyzedTrackGeneration) {
            SGMusicAnalyzerReset(&sg_laserAnalyzer, sg_visualizerOutputFormat.mSampleRate, sg_laserTicksPerSecond);
            analyzedTrackGeneration = trackGeneration;
            sg_laserPreviousKick = 0;
            sg_laserBeatInterval = 0;
            atomic_store_explicit(&sg_laserBPMBits, SGRLaserDoubleBits(120.0), memory_order_relaxed);
            atomic_store_explicit(&sg_laserLastKick, 0, memory_order_relaxed);
            atomic_store_explicit(&sg_laserLastSnare, 0, memory_order_relaxed);
            atomic_store_explicit(&sg_laserEnergyBits, 0, memory_order_relaxed);
        }
        const AudioStreamBasicDescription *format = &sg_visualizerOutputFormat;
        BOOL split = (format->mFormatFlags & kAudioFormatFlagIsNonInterleaved) != 0;
        UInt32 channels = format->mChannelsPerFrame;
        BOOL validBuffers = split ? data->mNumberBuffers >= channels : data->mNumberBuffers == 1;
        for (UInt32 b = 0; validBuffers && b < (split ? channels : 1); b++) {
            UInt32 expectedBytes = frames * sizeof(float) * (split ? 1 : channels);
            validBuffers = data->mBuffers[b].mData && data->mBuffers[b].mDataByteSize >= expectedBytes;
        }
        if (!validBuffers) return noErr;
        const float *left = data->mBuffers[0].mData;
        const float *right = split && channels > 1 ? data->mBuffers[1].mData : left;
        UInt32 stride = split ? 1 : channels;
        UInt32 rightOffset = !split && channels > 1 ? 1 : 0;
        static float mono[4096];
        uint64_t hostTime = (time && (time->mFlags & kAudioTimeStampHostTimeValid)) ? time->mHostTime : mach_absolute_time();
        for (UInt32 done = 0; done < frames;) {
            UInt32 count = MIN(frames - done, (UInt32)4096);
            for (UInt32 i = 0; i < count; i++) {
                UInt32 at = (done + i) * stride;
                mono[i] = 0.5f * (left[at] + right[at + rightOffset]);
            }
            uint64_t chunkTime = hostTime + (uint64_t)((double)done / format->mSampleRate * sg_laserTicksPerSecond);
            SGMusicAnalyzerProcess(&sg_laserAnalyzer, mono, count, chunkTime, SGRLaserEmit, NULL);
            done += count;
        }
    }
    return noErr;
}

__attribute__((constructor))
static void SGRInstallVisualizerAudio(void) {
    mach_timebase_info_data_t timebase = {0};
    mach_timebase_info(&timebase);
    sg_laserTicksPerSecond = timebase.numer ? 1e9 * (double)timebase.denom / (double)timebase.numer : 1e9;
    static const SGAudioProcessor processor = {
        SGRVisualizerPrepareOutput,
        SGRVisualizerRenderedOutput
    };
    SGAudioPipelineRegister(SGAudioStageVisualizer, &processor);
}
