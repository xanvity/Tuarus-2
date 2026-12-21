#import <SceneKit/SceneKit.h>
#import <UIKit/UIKit.h>
#import <math.h>
#import <stdatomic.h>
#import "Core/SGCore.h"
#import "Shared/Audio/SGRSpectrum.h"
#import "PlayerEffects.h"

static CGFloat SGPEClamp(CGFloat value, CGFloat low, CGFloat high) {
    return MIN(high, MAX(low, value));
}

static UIColor *SGPEColor(NSString *environment, CGFloat alpha) {
    if ([environment isEqualToString:@"Wormhole"]) return [UIColor colorWithRed:0.12 green:0.72 blue:1.0 alpha:alpha];
    if ([environment isEqualToString:@"Supernova"]) return [UIColor colorWithRed:1.0 green:0.27 blue:0.12 alpha:alpha];
    if ([environment isEqualToString:@"Cosmic Arena"]) return [UIColor colorWithRed:0.62 green:0.28 blue:1.0 alpha:alpha];
    return [UIColor colorWithRed:0.20 green:0.42 blue:1.0 alpha:alpha];
}

static SCNMaterial *SGPEEmissiveMaterial(UIColor *color) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = color;
    material.emission.contents = color;
    material.specular.contents = UIColor.whiteColor;
    material.writesToDepthBuffer = NO;
    return material;
}

@interface SGPlayerEffectsStage : SCNView <SCNSceneRendererDelegate>
- (void)refreshPreferences;
- (void)refreshRenderingState;
- (void)setRenderingActive:(BOOL)active;
- (void)stepAtTime:(CFTimeInterval)time;
@end

@implementation SGPlayerEffectsStage {
    SCNNode *_cameraNode;
    SCNNode *_worldNode;
    SCNNode *_coreNode;
    NSMutableArray<SCNNode *> *_stars;
    NSMutableArray<SCNNode *> *_environmentRings;
    NSMutableArray<SCNNode *> *_impactRings;
    CFTimeInterval _lastTime;
    atomic_bool _renderingActive;
    atomic_bool _resetRenderClock;
    CGFloat _bassEnvelope;
    CGFloat _previousBass;
    CGFloat _impact;
    CGFloat _impactAge;
    CGFloat _phase;
    BOOL _spectrumHeld;
    BOOL _cameraEnabled;
    BOOL _particlesEnabled;
    BOOL _impactsEnabled;
    BOOL _lightingEnabled;
    CGFloat _intensity;
    NSString *_environment;
    NSString *_quality;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame options:nil])) return nil;
    self.backgroundColor = UIColor.clearColor;
    self.opaque = NO;
    self.layer.backgroundColor = UIColor.clearColor.CGColor;
    self.layer.zPosition = 250.0;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.autoenablesDefaultLighting = NO;
    self.allowsCameraControl = NO;
    self.rendersContinuously = NO;
    self.delegate = self;
    self.antialiasingMode = SCNAntialiasingModeNone;
    self.preferredFramesPerSecond = 30;
    self.scene = [SCNScene scene];
    self.scene.background.contents = UIColor.clearColor;
    self.scene.lightingEnvironment.contents = UIColor.blackColor;
    [self refreshPreferences];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshPreferences) name:SGPlayerEffectsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshPreferences) name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshPreferences) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshRenderingState) name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshRenderingState) name:UIApplicationWillResignActiveNotification object:nil];
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self setRenderingActive:NO];
}

// The player background controller can create the field before Spotify attaches it
// to the live window. In that case the first render-state check correctly stays
// inactive, but no app-active notification follows when the player is later shown.
// Re-evaluate as soon as SceneKit's view enters the visible hierarchy.
- (void)didMoveToWindow {
    [super didMoveToWindow];
    [self refreshRenderingState];
    if (self.window && !self.hidden) [self setNeedsDisplay];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    [self refreshRenderingState];
}

- (void)refreshPreferences {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray<NSString *> *environments = @[@"Deep Space", @"Wormhole", @"Supernova", @"Cosmic Arena"];
    NSArray<NSString *> *qualities = @[@"Performance", @"Balanced", @"Ultra"];
    NSInteger environmentIndex = SGInt(SGPlayerEffectsEnvironmentKey, 0);
    NSInteger qualityIndex = SGInt(SGPlayerEffectsQualityKey, 1);
    NSString *environment = (environmentIndex >= 0 && environmentIndex < (NSInteger)environments.count) ? environments[(NSUInteger)environmentIndex] : environments[0];
    NSString *quality = (qualityIndex >= 0 && qualityIndex < (NSInteger)qualities.count) ? qualities[(NSUInteger)qualityIndex] : qualities[1];
    BOOL changed = ![_environment isEqualToString:environment] || ![_quality isEqualToString:quality] || !self.scene;
    _environment = environment;
    _quality = quality;
    _intensity = SGPEClamp([defaults objectForKey:SGPlayerEffectsIntensityKey] ? [defaults doubleForKey:SGPlayerEffectsIntensityKey] : 1.0, 0.25, 2.0);
    _cameraEnabled = [defaults objectForKey:SGPlayerEffectsCameraKey] ? [defaults boolForKey:SGPlayerEffectsCameraKey] : YES;
    _particlesEnabled = [defaults objectForKey:SGPlayerEffectsParticlesKey] ? [defaults boolForKey:SGPlayerEffectsParticlesKey] : YES;
    _impactsEnabled = [defaults objectForKey:SGPlayerEffectsImpactsKey] ? [defaults boolForKey:SGPlayerEffectsImpactsKey] : YES;
    _lightingEnabled = [defaults objectForKey:SGPlayerEffectsLightingKey] ? [defaults boolForKey:SGPlayerEffectsLightingKey] : YES;
    if (changed) [self rebuildScene];
    [self refreshRenderingState];
}

- (void)rebuildScene {
    SCNScene *scene = [SCNScene scene];
    scene.background.contents = UIColor.clearColor;
    scene.lightingEnvironment.contents = SGPEColor(_environment, 0.12);
    _worldNode = [SCNNode node];
    [scene.rootNode addChildNode:_worldNode];

    SCNCamera *camera = [SCNCamera camera];
    camera.fieldOfView = 58.0;
    camera.zNear = 0.05;
    camera.zFar = 120.0;
    BOOL performance = [_quality isEqualToString:@"Performance"];
    BOOL ultra = [_quality isEqualToString:@"Ultra"];
    camera.wantsHDR = !performance;
    camera.bloomIntensity = performance ? 0.0 : (ultra ? 0.85 : 0.48);
    camera.bloomThreshold = 0.72;
    camera.bloomBlurRadius = performance ? 0.0 : (ultra ? 10.0 : 6.0);
    _cameraNode = [SCNNode node];
    _cameraNode.camera = camera;
    _cameraNode.position = SCNVector3Make(0, 0, 9.5);
    [_worldNode addChildNode:_cameraNode];

    _stars = [NSMutableArray array];
    NSUInteger starCount = performance ? 28 : (ultra ? 160 : 88);
    uint32_t seed = 0x51A7C0DEu;
    for (NSUInteger i = 0; i < starCount; i++) {
        seed = seed * 1664525u + 1013904223u;
        CGFloat x = ((CGFloat)(seed >> 8) / 8388607.5 - 1.0) * 10.0;
        seed = seed * 1664525u + 1013904223u;
        CGFloat y = ((CGFloat)(seed >> 8) / 8388607.5 - 1.0) * 17.0;
        seed = seed * 1664525u + 1013904223u;
        CGFloat z = -((CGFloat)(seed >> 8) / 16777215.0) * 34.0;
        CGFloat radius = 0.012 + (CGFloat)(i % 5) * 0.006;
        SCNSphere *sphere = [SCNSphere sphereWithRadius:radius];
        sphere.segmentCount = 6;
        sphere.firstMaterial = SGPEEmissiveMaterial([UIColor colorWithWhite:1 alpha:0.68 + (i % 5) * 0.06]);
        SCNNode *star = [SCNNode nodeWithGeometry:sphere];
        star.position = SCNVector3Make(x, y, z);
        [_worldNode addChildNode:star];
        [_stars addObject:star];
    }

    UIColor *accent = SGPEColor(_environment, 0.78);
    _environmentRings = [NSMutableArray array];
    NSUInteger ringCount = [_environment isEqualToString:@"Wormhole"] ? (performance ? 10 : (ultra ? 22 : 16)) : (performance ? 4 : (ultra ? 8 : 6));
    for (NSUInteger i = 0; i < ringCount; i++) {
        CGFloat radius = [_environment isEqualToString:@"Wormhole"] ? 1.1 + (i % 4) * 0.15 : 1.6 + i * 0.48;
        SCNTorus *torus = [SCNTorus torusWithRingRadius:radius pipeRadius:0.012 + (i % 3) * 0.004];
        torus.ringSegmentCount = performance ? 24 : (ultra ? 48 : 36);
        torus.pipeSegmentCount = performance ? 3 : 5;
        torus.firstMaterial = SGPEEmissiveMaterial([accent colorWithAlphaComponent:0.30 + (i % 4) * 0.1]);
        SCNNode *ring = [SCNNode nodeWithGeometry:torus];
        ring.position = SCNVector3Make(0, 0, [_environment isEqualToString:@"Wormhole"] ? -((CGFloat)i * 1.10) : -2.8 - i * 2.6);
        if ([_environment isEqualToString:@"Cosmic Arena"]) ring.eulerAngles = SCNVector3Make(0.85 + i * 0.09, 0.18, i * 0.24);
        else if ([_environment isEqualToString:@"Supernova"]) ring.eulerAngles = SCNVector3Make(0.28 + i * 0.04, 0.0, i * 0.22);
        [_worldNode addChildNode:ring];
        [_environmentRings addObject:ring];
    }

    CGFloat coreRadius = [_environment isEqualToString:@"Supernova"] ? 1.35 : 0.92;
    SCNSphere *core = [SCNSphere sphereWithRadius:coreRadius];
    core.segmentCount = 24;
    core.firstMaterial = SGPEEmissiveMaterial([accent colorWithAlphaComponent:0.55]);
    _coreNode = [SCNNode nodeWithGeometry:core];
    _coreNode.position = SCNVector3Make(0, 0, -3.2);
    if ([_environment isEqualToString:@"Deep Space"]) _coreNode.opacity = 0.42;
    [_worldNode addChildNode:_coreNode];

    _impactRings = [NSMutableArray array];
    for (NSUInteger i = 0; i < 3; i++) {
        SCNTorus *torus = [SCNTorus torusWithRingRadius:1.0 pipeRadius:0.025];
        torus.ringSegmentCount = performance ? 24 : (ultra ? 64 : 40);
        torus.firstMaterial = SGPEEmissiveMaterial([accent colorWithAlphaComponent:0.85 - i * 0.18]);
        SCNNode *shockwave = [SCNNode nodeWithGeometry:torus];
        shockwave.position = SCNVector3Make(0, 0, -2.5 - i * 0.08);
        shockwave.scale = SCNVector3Make(0.01, 0.01, 0.01);
        shockwave.opacity = 0;
        [_worldNode addChildNode:shockwave];
        [_impactRings addObject:shockwave];
    }

    self.scene = scene;
    self.preferredFramesPerSecond = ultra ? 45 : 30;
    [self setNeedsDisplay];
}

- (void)refreshRenderingState {
    if (![NSThread isMainThread]) {
        __weak SGPlayerEffectsStage *weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf refreshRenderingState]; });
        return;
    }
    // Accessibility and Low Power Mode may limit animation, but must never make the
    // effects stage disappear. Keep SceneKit alive whenever the player is actually visible.
    BOOL active = self.window && !self.hidden &&
        UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
    BOOL reducedMotion = UIAccessibilityIsReduceMotionEnabled();
    self.preferredFramesPerSecond = NSProcessInfo.processInfo.lowPowerModeEnabled ? 15 :
        ([_quality isEqualToString:@"Ultra"] ? 45 : 30);
    [self setRenderingActive:active];
    if (active && reducedMotion) {
        // Render the scene once in its resting pose; do not animate or consume audio data.
        self.rendersContinuously = NO;
        [self setNeedsDisplay];
        if (_spectrumHeld) {
            SGRSpectrumRelease();
            _spectrumHeld = NO;
        }
    }
}

- (void)setRenderingActive:(BOOL)active {
    if (atomic_load_explicit(&_renderingActive, memory_order_acquire) == active) return;
    atomic_store_explicit(&_renderingActive, active, memory_order_release);
    if (active) {
        if (!_spectrumHeld) {
            SGRSpectrumPrepare();
            SGRSpectrumAcquire();
            _spectrumHeld = YES;
        }
        atomic_store_explicit(&_resetRenderClock, true, memory_order_release);
        self.rendersContinuously = YES;
    } else {
        self.rendersContinuously = NO;
        if (_spectrumHeld) {
            SGRSpectrumRelease();
            _spectrumHeld = NO;
        }
    }
}

- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time {
    if (!atomic_load_explicit(&_renderingActive, memory_order_acquire) ||
        UIAccessibilityIsReduceMotionEnabled()) return;
    [self stepAtTime:time];
}

- (void)stepAtTime:(CFTimeInterval)time {
    BOOL resetClock = atomic_exchange_explicit(&_resetRenderClock, false, memory_order_acq_rel);
    CFTimeInterval dt = (!resetClock && _lastTime > 0) ? SGPEClamp(time - _lastTime, 0.001, 0.05) : 1.0 / 30.0;
    _lastTime = time;
    float bands[SGRSpectrumBands];
    SGRSpectrumRead(bands);
    CGFloat bass = 0;
    for (NSUInteger i = 0; i < 5; i++) bass += SGPEClamp((bands[i] + 62.0f) / 48.0f, 0, 1);
    bass /= 5.0;
    CGFloat risingEdge = bass - _previousBass;
    _previousBass = bass;
    _bassEnvelope += (bass - _bassEnvelope) * (bass > _bassEnvelope ? 0.32 : 0.095);
    if (_impactsEnabled && risingEdge > 0.13 && bass > 0.30) {
        _impact = MAX(_impact, SGPEClamp(risingEdge * 2.7 + bass * 0.45, 0.35, 1.0));
        _impactAge = 0;
    }
    _impactAge += dt;
    _impact *= exp(-dt * 3.2);
    _phase += dt * (0.20 + _bassEnvelope * 1.9);

    CGFloat strength = _bassEnvelope * _intensity;
    CGFloat cameraPush = _cameraEnabled ? strength * 1.25 + _impact * 0.8 : 0;
    CGFloat driftX = _cameraEnabled ? sin(_phase * 0.65) * strength * 0.38 : 0;
    CGFloat driftY = _cameraEnabled ? cos(_phase * 0.48) * strength * 0.25 : 0;
    _cameraNode.position = SCNVector3Make(driftX, driftY, 13.0 - cameraPush);
    _cameraNode.eulerAngles = SCNVector3Make(driftY * 0.055, driftX * 0.055, sin(_phase * 0.18) * strength * 0.018);

    CGFloat speed = 0.5 + strength * 2.4;
    for (NSUInteger i = 0; i < _stars.count; i++) {
        SCNNode *star = _stars[i];
        SCNVector3 p = star.position;
        p.z += (float)(dt * speed * (1.0 + (i % 5) * 0.3));
        if (p.z > 14) {
            p.z = -55;
            p.x = (float)(sin(_phase * 0.37 + i * 9.17) * 9.0);
            p.y = (float)(cos(_phase * 0.29 + i * 5.13) * 15.0);
        }
        star.position = p;
        star.opacity = _particlesEnabled ? (0.42 + 0.48 * (0.5 + 0.5 * sin(_phase * (0.8 + (i % 7) * 0.2) + i))) : 0;
    }

    for (NSUInteger i = 0; i < _environmentRings.count; i++) {
        SCNNode *ring = _environmentRings[i];
        ring.eulerAngles = SCNVector3Make(ring.eulerAngles.x + (float)(dt * (0.05 + i * 0.004)),
                                          ring.eulerAngles.y + (float)(dt * 0.025),
                                          ring.eulerAngles.z + (float)(dt * (0.08 + strength * 0.12)));
        if ([_environment isEqualToString:@"Wormhole"]) {
            SCNVector3 p = ring.position;
            p.z += (float)(dt * (2.0 + speed * 1.4));
            if (p.z > 14) p.z = -30;
            ring.position = p;
        } else {
            CGFloat pulse = 1.0 + strength * (0.08 + (i % 3) * 0.035);
            ring.scale = SCNVector3Make(pulse, pulse, 1.0);
        }
    }

    _coreNode.eulerAngles = SCNVector3Make(_phase * 0.08, _phase * 0.12, _phase * 0.18);
    CGFloat coreScale = 1.0 + strength * 0.22 + (_lightingEnabled ? _impact * 0.18 : 0);
    _coreNode.scale = SCNVector3Make(coreScale, coreScale, coreScale);
    _coreNode.opacity = _lightingEnabled ? 0.38 + strength * 0.5 : 0.25;

    for (NSUInteger i = 0; i < _impactRings.count; i++) {
        SCNNode *shockwave = _impactRings[i];
        CGFloat delay = i * 0.10;
        CGFloat age = MAX(0, _impactAge - delay);
        CGFloat progress = SGPEClamp(age / 0.72, 0, 1);
        CGFloat scale = 0.12 + progress * (2.2 + _impact * 1.4);
        shockwave.scale = SCNVector3Make(scale, scale, scale);
        shockwave.opacity = (_impactsEnabled && age < 0.72) ? (1.0 - progress) * _impact : 0;
    }
}
@end

static SGPlayerEffectsStage *sg_playerEffectsRetainedStage;
static __weak UIView *sg_playerEffectsField;
static BOOL sg_playerEffectsVisualizerShowing;
static CGRect sg_playerEffectsFrame;

static CGRect SGPEFallbackFrameForField(UIView *field) {
    CGSize bounds = field.bounds.size;
    CGFloat height = field.window.bounds.size.height > 0 ? field.window.bounds.size.height : bounds.height;
    CGFloat side = MIN(MAX(bounds.width - 32.0, 120.0), MAX(height * 0.48, 120.0));
    CGFloat x = (bounds.width - side) * 0.5;
    CGFloat y = (height - side) * 0.5;
    if (bounds.height > height * 1.15) {
        y = MAX(64.0, (height - side) * 0.34);
    }
    return CGRectMake(x, y, side, side);
}

void SGRPlayerEffectsUpdateForField(UIView *field, BOOL visualizerShowing, CGRect effectsFrame) {
    sg_playerEffectsField = field;
    sg_playerEffectsVisualizerShowing = visualizerShowing;
    sg_playerEffectsFrame = effectsFrame;
    SGRPlayerEffectsUpdate();
}

void SGRPlayerEffectsUpdate(void) {
    static dispatch_once_t observerOnce;
    dispatch_once(&observerOnce, ^{
        [NSNotificationCenter.defaultCenter addObserverForName:SGPlayerEffectsDidChangeNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            SGRPlayerEffectsUpdate();
        }];
    });
    id enabledObj = [NSUserDefaults.standardUserDefaults objectForKey:SGPlayerEffectsEnabledKey];
    BOOL enabled = enabledObj ? [enabledObj boolValue] : NO;
    SGPlayerEffectsStage *stage = sg_playerEffectsRetainedStage;
    UIView *field = sg_playerEffectsField;
    if (!enabled || !field) {
        if (stage) {
            stage.hidden = YES;
            [stage setRenderingActive:NO];
        }
        return;
    }

    if (!stage) {
        stage = [[SGPlayerEffectsStage alloc] initWithFrame:CGRectZero];
        sg_playerEffectsRetainedStage = stage;
    }

    // This engine yields to NOVA and the existing visualizer; it never replaces their renderer.
    if (sg_playerEffectsVisualizerShowing) {
        stage.hidden = YES;
        [stage setRenderingActive:NO];
        return;
    }

    if (stage.superview != field) [field addSubview:stage];
    else if (field.subviews.lastObject != stage) [field bringSubviewToFront:stage];
    stage.layer.zPosition = 250.0;

    CGRect bounds = CGRectMake(0, 0, field.bounds.size.width, field.bounds.size.height);
    CGRect frame = sg_playerEffectsFrame;
    if (CGRectIsNull(frame) || CGRectIsEmpty(frame) || frame.size.width < 40.0 || frame.size.height < 40.0) {
        frame = SGPEFallbackFrameForField(field);
    }
    CGRect clipped = CGRectIntersection(frame, bounds);
    if (CGRectIsNull(clipped) || CGRectIsEmpty(clipped) || clipped.size.width < 40.0 || clipped.size.height < 40.0) {
        frame = SGPEFallbackFrameForField(field);
        clipped = CGRectIntersection(frame, bounds);
    }
    if (CGRectIsNull(clipped) || CGRectIsEmpty(clipped)) {
        clipped = bounds;
    }
    if (!CGRectEqualToRect(stage.frame, clipped)) stage.frame = clipped;
    stage.hidden = NO;
    stage.alpha = 1.0;
    [stage refreshPreferences];
    [stage refreshRenderingState];
}
