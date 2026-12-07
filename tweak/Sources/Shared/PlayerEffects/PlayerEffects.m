#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <math.h>
#import "Core/SGCore.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Player/SGRSpectrum.h"
#import "Shared/Player/PlayerState.h"
#import "PlayerEffects.h"

static CGFloat SGPEClamp(CGFloat value, CGFloat low, CGFloat high) {
    return MIN(high, MAX(low, value));
}

static UIColor *SGPEColor(NSString *environment, CGFloat alpha) {
    if ([environment isEqualToString:@"Wormhole"]) return [UIColor colorWithRed:0.16 green:0.72 blue:1.0 alpha:alpha];
    if ([environment isEqualToString:@"Supernova"]) return [UIColor colorWithRed:1.0 green:0.30 blue:0.20 alpha:alpha];
    if ([environment isEqualToString:@"Cosmic Arena"]) return [UIColor colorWithRed:0.65 green:0.30 blue:1.0 alpha:alpha];
    return [UIColor colorWithRed:0.22 green:0.42 blue:1.0 alpha:alpha];
}

@interface SGPlayerEffectsStage : UIView
- (void)refreshPreferences;
- (void)setRenderingActive:(BOOL)active;
@end

@implementation SGPlayerEffectsStage {
    CALayer *_camera;
    CAGradientLayer *_spaceGlow;
    NSMutableArray<CALayer *> *_stars;
    NSMutableArray<CAShapeLayer *> *_rings;
    CADisplayLink *_displayLink;
    CFTimeInterval _lastTime;
    CGFloat _bassEnvelope;
    CGFloat _impact;
    CGFloat _phase;
    NSUInteger _frame;
    BOOL _spectrumHeld;
    BOOL _cameraEnabled;
    BOOL _particlesEnabled;
    BOOL _impactsEnabled;
    BOOL _lightingEnabled;
    CGFloat _intensity;
    NSString *_environment;
    NSString *_quality;
}

+ (Class)layerClass { return CALayer.class; }

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.accessibilityElementsHidden = YES;
    self.backgroundColor = UIColor.blackColor;
    self.opaque = YES;
    _camera = [CALayer layer];
    _camera.frame = self.bounds;
    [self.layer addSublayer:_camera];

    _spaceGlow = [CAGradientLayer layer];
    _spaceGlow.type = kCAGradientLayerRadial;
    _spaceGlow.startPoint = CGPointMake(0.5, 0.5);
    _spaceGlow.endPoint = CGPointMake(1, 1);
    _spaceGlow.colors = @[(id)[UIColor colorWithWhite:0.22 alpha:0.45].CGColor,
                          (id)[UIColor colorWithWhite:0.01 alpha:0.0].CGColor];
    _spaceGlow.locations = @[@0.0, @1.0];
    [_camera addSublayer:_spaceGlow];

    _stars = [NSMutableArray array];
    _rings = [NSMutableArray array];
    for (NSUInteger i = 0; i < 3; i++) {
        CAShapeLayer *ring = [CAShapeLayer layer];
        ring.fillColor = UIColor.clearColor.CGColor;
        ring.lineWidth = 1.5 + i * 0.7;
        ring.opacity = 0.0;
        [_camera addSublayer:ring];
        [_rings addObject:ring];
    }
    [self refreshPreferences];
    [self rebuildStars];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshPreferences) name:SGPlayerEffectsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshPreferences) name:UIAccessibilityReduceMotionStatusDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refreshPreferences) name:NSProcessInfoPowerStateDidChangeNotification object:nil];
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self setRenderingActive:NO];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _camera.frame = self.bounds;
    _spaceGlow.frame = CGRectInset(self.bounds, -self.bounds.size.width * 0.15, -self.bounds.size.height * 0.15);
    for (CAShapeLayer *ring in _rings) ring.frame = self.bounds;
}

- (void)refreshPreferences {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    _environment = [defaults stringForKey:SGPlayerEffectsEnvironmentKey] ?: @"Deep Space";
    _quality = [defaults stringForKey:SGPlayerEffectsQualityKey] ?: @"Balanced";
    _intensity = SGPEClamp([defaults objectForKey:SGPlayerEffectsIntensityKey] ? [defaults doubleForKey:SGPlayerEffectsIntensityKey] : 1.0, 0.25, 2.0);
    _cameraEnabled = [defaults objectForKey:SGPlayerEffectsCameraKey] ? [defaults boolForKey:SGPlayerEffectsCameraKey] : YES;
    _particlesEnabled = [defaults objectForKey:SGPlayerEffectsParticlesKey] ? [defaults boolForKey:SGPlayerEffectsParticlesKey] : YES;
    _impactsEnabled = [defaults objectForKey:SGPlayerEffectsImpactsKey] ? [defaults boolForKey:SGPlayerEffectsImpactsKey] : YES;
    _lightingEnabled = [defaults objectForKey:SGPlayerEffectsLightingKey] ? [defaults boolForKey:SGPlayerEffectsLightingKey] : YES;
    UIColor *glow = SGPEColor(_environment, 0.5);
    _spaceGlow.colors = @[(id)glow.CGColor, (id)[UIColor colorWithWhite:0.01 alpha:0.0].CGColor];
    [self rebuildStars];
}

- (void)rebuildStars {
    for (CALayer *star in _stars) [star removeFromSuperlayer];
    [_stars removeAllObjects];
    NSUInteger count = [_quality isEqualToString:@"Performance"] ? 34 : ([_quality isEqualToString:@"Ultra"] ? 112 : 72);
    for (NSUInteger i = 0; i < count; i++) {
        CALayer *star = [CALayer layer];
        CGFloat size = (i % 9 == 0) ? 2.4 : 1.2;
        star.bounds = CGRectMake(0, 0, size, size);
        star.cornerRadius = size * 0.5;
        star.backgroundColor = [UIColor colorWithWhite:1 alpha:(i % 5 == 0) ? 0.9 : 0.48].CGColor;
        star.opacity = 0.15 + (CGFloat)(i % 7) * 0.1;
        [_camera addSublayer:star];
        [_stars addObject:star];
    }
    [self setNeedsLayout];
}

- (void)setRenderingActive:(BOOL)active {
    if (active) {
        if (!_spectrumHeld) {
            SGRSpectrumPrepare();
            SGRSpectrumAcquire();
            _spectrumHeld = YES;
        }
        if (!_displayLink) {
            _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
            _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(24, 30, 30);
            [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        }
        _displayLink.paused = NO;
    } else {
        _displayLink.paused = YES;
        if (_spectrumHeld) {
            SGRSpectrumRelease();
            _spectrumHeld = NO;
        }
    }
}

- (void)step:(CADisplayLink *)link {
    if (!self.window || self.hidden || UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    BOOL lowPower = NSProcessInfo.processInfo.lowPowerModeEnabled;
    if (reduceMotion || lowPower) {
        _camera.transform = CATransform3DIdentity;
        _impact *= 0.82;
        return;
    }

    CFTimeInterval dt = _lastTime > 0 ? SGPEClamp(link.timestamp - _lastTime, 0.001, 0.05) : 1.0 / 30.0;
    _lastTime = link.timestamp;
    float bands[SGRSpectrumBands];
    SGRSpectrumRead(bands);
    CGFloat bass = 0;
    for (NSUInteger i = 0; i < 5; i++) bass += SGPEClamp((bands[i] + 62.0f) / 48.0f, 0, 1);
    bass /= 5.0;
    _bassEnvelope += (bass - _bassEnvelope) * (bass > _bassEnvelope ? 0.34 : 0.10);
    CGFloat hit = MAX(0, _bassEnvelope - bass) * 0.0;
    if (_bassEnvelope > 0.34 && _bassEnvelope > _impact) hit = _bassEnvelope;
    if (_impactsEnabled && hit > 0.58) _impact = MAX(_impact, hit);
    _impact *= exp(-dt * 3.8);
    _phase += dt * (0.18 + _bassEnvelope * 1.6);
    _frame++;

    CGFloat strength = _bassEnvelope * _intensity;
    CGFloat cameraScale = _cameraEnabled ? 1.0 + strength * 0.13 + _impact * 0.08 : 1.0;
    CGFloat driftX = _cameraEnabled ? sin(_phase * 0.72) * strength * 9.0 : 0;
    CGFloat driftY = _cameraEnabled ? cos(_phase * 0.58) * strength * 7.0 : 0;
    _camera.transform = CATransform3DConcat(CATransform3DMakeScale(cameraScale, cameraScale, 1),
        CATransform3DMakeTranslation(driftX, driftY, 0));

    UIColor *accent = SGPEColor(_environment, 0.3 + strength * 0.38);
    if (_lightingEnabled) {
        _spaceGlow.opacity = SGPEClamp(0.35 + strength * 0.9 + _impact * 0.4, 0.2, 1.0);
        _spaceGlow.backgroundColor = accent.CGColor;
    } else {
        _spaceGlow.opacity = 0.22;
    }

    CGSize size = self.bounds.size;
    NSUInteger index = 0;
    for (CALayer *star in _stars) {
        CGFloat seed = (CGFloat)(index * 37u % 101u) / 101.0;
        CGFloat speed = 0.012 + seed * 0.035 + strength * 0.06;
        CGFloat x = fmod(seed + 0.5 + sin(_phase * (0.3 + seed) + seed * 8.0) * 0.08 + 1.0, 1.0);
        CGFloat y = fmod(seed * 1.73 + _phase * speed + 1.0, 1.0);
        star.position = CGPointMake(x * size.width, y * size.height);
        star.opacity = _particlesEnabled ? (0.22 + 0.58 * (0.5 + 0.5 * sin(_phase * (1.0 + seed * 4.0) + seed * 20.0))) : 0;
        index++;
    }

    CGFloat dimension = MIN(size.width, size.height);
    for (NSUInteger i = 0; i < _rings.count; i++) {
        CAShapeLayer *ring = _rings[i];
        CGFloat phase = fmod(_phase * (0.11 + i * 0.045) + i * 0.32, 1.0);
        CGFloat radius = dimension * (0.10 + phase * 0.72) * (1.0 + strength * 0.12);
        CGPoint center = CGPointMake(size.width * 0.5 + driftX * 0.5, size.height * 0.48 + driftY * 0.5);
        ring.path = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(center.x - radius, center.y - radius, radius * 2, radius * 2)].CGPath;
        ring.strokeColor = SGPEColor(_environment, 0.18 + strength * 0.42).CGColor;
        ring.lineWidth = 1.0 + strength * 2.0;
        ring.opacity = [_environment isEqualToString:@"Deep Space"] ? 0.16 : 0.36 + strength * 0.32;
    }
}

@end

static __weak SGPlayerEffectsStage *sg_playerEffectsStage;
static SGPlayerEffectsStage *sg_playerEffectsRetainedStage;

void SGRPlayerEffectsUpdate(void) {
    BOOL enabled = [[NSUserDefaults.standardUserDefaults objectForKey:SGPlayerEffectsEnabledKey] boolValue];
    SGPlayerEffectsStage *stage = sg_playerEffectsRetainedStage;
    SGRArtworkField *field = SGRPlayerField();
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
        sg_playerEffectsStage = stage;
    }

    // Player Effects deliberately yields to NOVA and the existing visualizer rather than
    // taking over their stage or changing their settings.
    if (SGRPlayerVisualiserShowing()) {
        stage.hidden = YES;
        [stage setRenderingActive:NO];
        return;
    }

    if (stage.superview != field) [field addSubview:stage];
    else if (field.subviews.lastObject != stage) [field bringSubviewToFront:stage];

    CGSize size = field.bounds.size;
    CGFloat screen = field.window.bounds.size.height ?: size.height;
    CGRect frame = CGRectMake(0, 0, size.width, MAX(size.height, screen) + field.bleed.bottom);
    if (!CGRectEqualToRect(stage.frame, frame)) stage.frame = frame;
    stage.hidden = NO;
    [stage setRenderingActive:YES];
}
