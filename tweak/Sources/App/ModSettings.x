#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Core/SGGlass.h"
#import "Diagnostics/Diagnostics.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Settings/SGModPage.h"
#import "spotifyglass-Swift.h"
#import "Settings/SGGlowSwitch.h"
#import "Native/Home/Home.h"
#import "Shared/AdBlock/AdBlock.h"
#import "Shared/Player/PlayerSettings.h"
#import "Redesigned/Album/Album.h"
#import "Redesigned/Artist/Artist.h"
#import "Redesigned/Lyrics/Sing.h"
#import "Shared/Sing/SGSingModel.h"
#import "Shared/Flags/Flags.h"
#import "Shared/AudioEffects/AudioEffectsPage.h"
#import "Shared/LiveActivity/LiveActivity.h"
#import "Shared/HeadGestures/HeadGestures.h"
#import "Shared/Haptics/Haptics.h"
#import "Shared/Downloads/Downloads.h"
#import "Shared/ListeningStats/ListeningStats.h"
#import "Shared/LosslessSoulseek/LosslessSoulseek.h"
#import "Shared/FlashlightSync/FlashlightSync.h"
#import "App/About/About.h"
#import "Pages.h"
#import "Shared/AutoMix/AutoMix.h"
#import "Shared/GameMode/GameMode.h"
#import "Shared/PlayerTitleColor/PlayerTitleColor.h"
#import "Redesigned/Player/Player.h"
#import "Redesigned/Playlist/PlaylistMotion.h"
#import "Shared/AirPlay/AirPlay.h"
#import "Shared/NOVA/NOVA.h"
#import "Shared/PlayerEffects/PlayerEffects.h"
#import "Shared/Ambient/SGAmbientAudio.h"
#import "Shared/CustomBackgrounds/CustomBackgrounds.h"
#import "Shared/TaurusIntro/TaurusOnboarding.h"
#import "Shared/AppTranslator/SGAppTranslator.h"
#import "Shared/BackgroundStickers/BackgroundStickers.h"

static const CGFloat kRowHeight = 56;
static char kInsetKey, kRowKey, kSettingsRowGlassKey;
static __weak UIView *sg_drawerRoot;

#define SGKeyHideDiscordBanner @"spotifyglass.hide.discordBanner"

#define SGKeyVisualizerStyle @"spotifyglass.taurus.visualizer.style"
#define SGKeyVisualizerSensitivity @"spotifyglass.taurus.visualizer.sensitivity"
#define SGKeyVisualizerSmoothness @"spotifyglass.taurus.visualizer.smoothness"
#define SGVisDidChangeNotification @"com.spotifyglass.taurus.visualizer.didChange"

static NSString *SGCurrentVisualizerStyle(void) {
    NSString *style = [NSUserDefaults.standardUserDefaults stringForKey:SGKeyVisualizerStyle];
    return style.length > 0 ? style : @"Hills";
}

static void SGSetVisualizerStyle(NSString *style) {
    NSString *clean = style.length > 0 ? style : @"Fluid Hills";
    [NSUserDefaults.standardUserDefaults setObject:clean forKey:SGKeyVisualizerStyle];
    [NSNotificationCenter.defaultCenter postNotificationName:SGVisDidChangeNotification object:clean];
}

static float SGCurrentVisualizerSensitivity(void) {
    id val = [NSUserDefaults.standardUserDefaults objectForKey:SGKeyVisualizerSensitivity];
    return val ? [val floatValue] : 1.0f;
}

static void SGSetVisualizerSensitivity(float val) {
    float clamped = MAX(0.2f, MIN(2.5f, val));
    [NSUserDefaults.standardUserDefaults setFloat:clamped forKey:SGKeyVisualizerSensitivity];
    [NSNotificationCenter.defaultCenter postNotificationName:SGVisDidChangeNotification object:nil];
}

static float SGCurrentVisualizerSmoothness(void) {
    id val = [NSUserDefaults.standardUserDefaults objectForKey:SGKeyVisualizerSmoothness];
    return val ? [val floatValue] : 0.65f;
}

static void SGSetVisualizerSmoothness(float val) {
    float clamped = MAX(0.05f, MIN(0.98f, val));
    [NSUserDefaults.standardUserDefaults setFloat:clamped forKey:SGKeyVisualizerSmoothness];
    [NSNotificationCenter.defaultCenter postNotificationName:SGVisDidChangeNotification object:nil];
}

static SGModRow *coloredPageRow(NSString *title, NSString *symbol, UIColor *badgeColor, UIViewController *(^page)(void)) {
    SGModRow *row = SGWithSymbol(SGPageRow(title, page), symbol);
    if (badgeColor) {
        row.color = badgeColor;
    }
    return row;
}

#pragma mark - Taurus 0.61.0 Visualizer & Shader Overlay + Style Picker

@interface SGTaurusVisualizerLayer : CALayer
@property (nonatomic, copy) NSString *styleName;
@property (nonatomic, assign) float sensitivity;
@property (nonatomic, assign) float smoothness;
@property (nonatomic, assign) CGFloat phase;
- (void)syncPreferences;
- (void)stepFrame:(CFTimeInterval)dt;
@end

@implementation SGTaurusVisualizerLayer {
    CGFloat _levels[16];
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    [self syncPreferences];
    for (int i = 0; i < 16; i++) {
        _levels[i] = 0.35 + 0.35 * sin(i * 0.6);
    }
    self.needsDisplayOnBoundsChange = YES;
    return self;
}

- (void)syncPreferences {
    _styleName = SGCurrentVisualizerStyle();
    _sensitivity = SGCurrentVisualizerSensitivity();
    _smoothness = SGCurrentVisualizerSmoothness();
    [self setNeedsDisplay];
}

- (void)stepFrame:(CFTimeInterval)dt {
    _styleName = SGCurrentVisualizerStyle();
    _sensitivity = SGCurrentVisualizerSensitivity();
    _smoothness = SGCurrentVisualizerSmoothness();
    _phase += dt * (1.45 + _sensitivity * 0.7);
    if (_phase > 10000.0) _phase = fmod(_phase, 2.0 * M_PI);

    CGFloat decay = MAX(0.05, MIN(0.92, _smoothness));
    for (int i = 0; i < 16; i++) {
        CGFloat wave = 0.5 + 0.5 * sin(_phase * (0.9 + i * 0.19) + i * 0.6);
        CGFloat target = MIN(1.0, wave * (0.55 + 0.55 * _sensitivity));
        _levels[i] = _levels[i] * decay + target * (1.0 - decay);
    }
    [self setNeedsDisplay];
}

- (void)drawInContext:(CGContextRef)ctx {
    CGRect b = self.bounds;
    if (CGRectIsEmpty(b)) return;
    CGContextSetShouldAntialias(ctx, true);

    UIColor *accent = SGGreen() ?: [UIColor systemGreenColor];
    CGFloat r = 0, g = 0, bl = 0, a = 0;
    [accent getRed:&r green:&g blue:&bl alpha:&a];
    if (r + g + bl < 0.05) {
        r = 0.12; g = 0.84; bl = 0.38;
    }

    if ([_styleName isEqualToString:@"Bars"]) {
        const int bars = 24;
        CGFloat gap = 3.0;
        CGFloat barW = MAX(2.5, (b.size.width - gap * (bars + 1)) / bars);
        CGContextSetShadowWithColor(ctx, CGSizeZero, 7.0, [UIColor colorWithRed:r green:g blue:bl alpha:0.48].CGColor);
        for (int i = 0; i < bars; i++) {
            CGFloat sample = _levels[(i * 16) / bars];
            CGFloat h = MAX(7.0, (b.size.height * 0.70) * sample);
            CGFloat x = gap + i * (barW + gap);
            CGFloat y = b.size.height - h - 8.0;
            UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(x, y, barW, h) cornerRadius:barW * 0.5];
            CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:r green:g blue:bl alpha:0.82].CGColor);
            CGContextAddPath(ctx, pill.CGPath);
            CGContextFillPath(ctx);
        }
        CGContextSetShadowWithColor(ctx, CGSizeZero, 0, NULL);
    } else if ([_styleName isEqualToString:@"Halo"]) {
        CGPoint center = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
        CGFloat baseRadius = MIN(b.size.width, b.size.height) * 0.19;
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, center.x, center.y);
        CGContextRotateCTM(ctx, _phase * 0.12);
        for (int ring = 0; ring < 3; ring++) {
            CGFloat pulse = _levels[(ring * 5) % 16] * 18.0;
            CGFloat rad = baseRadius + ring * 15.0 + pulse;
            CGRect circleRect = CGRectMake(-rad, -rad, rad * 2.0, rad * 2.0);
            CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithRed:r green:g blue:bl alpha:0.78 - ring * 0.18].CGColor);
            CGContextSetLineWidth(ctx, 3.2 - ring * 0.6);
            CGContextSetShadowWithColor(ctx, CGSizeZero, 8.0, [UIColor colorWithRed:r green:g blue:bl alpha:0.45].CGColor);
            CGContextStrokeEllipseInRect(ctx, circleRect);
        }
        CGContextRestoreGState(ctx);
        CGContextSetShadowWithColor(ctx, CGSizeZero, 0, NULL);
    } else if ([_styleName isEqualToString:@"Nebula"]) {
        CGFloat baseY = b.size.height * 0.72;
        CGPoint points[16];
        for (int i = 0; i < 16; i++) {
            points[i] = CGPointMake((b.size.width / 15.0) * i, baseY - (_levels[i] * b.size.height * 0.42));
        }
        CGMutablePathRef wave = CGPathCreateMutable();
        CGPathMoveToPoint(wave, NULL, 0, b.size.height);
        CGPathAddLineToPoint(wave, NULL, points[0].x, points[0].y);
        for (int i = 0; i < 15; i++) {
            CGPoint mid = CGPointMake((points[i].x + points[i + 1].x) * 0.5, (points[i].y + points[i + 1].y) * 0.5);
            CGPathAddQuadCurveToPoint(wave, NULL, points[i].x, points[i].y, mid.x, mid.y);
        }
        CGPathAddLineToPoint(wave, NULL, points[15].x, points[15].y);
        CGPathAddLineToPoint(wave, NULL, b.size.width, b.size.height);
        CGPathCloseSubpath(wave);
        CGContextAddPath(ctx, wave);
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:r green:g blue:bl alpha:0.55].CGColor);
        CGContextSetShadowWithColor(ctx, CGSizeZero, 9.0, [UIColor colorWithRed:r green:g blue:bl alpha:0.32].CGColor);
        CGContextFillPath(ctx);
        CGPathRelease(wave);
        CGContextSetShadowWithColor(ctx, CGSizeZero, 0, NULL);
    } else if ([_styleName isEqualToString:@"Orbit"]) {
        CGPoint center = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
        CGContextSaveGState(ctx);
        CGContextTranslateCTM(ctx, center.x, center.y);
        CGContextRotateCTM(ctx, _phase * 0.10);
        for (int ring = 0; ring < 3; ring++) {
            CGFloat pulse = _levels[(ring * 5 + 2) % 16] * 8.0;
            CGFloat radiusX = MIN(b.size.width * 0.34, 42.0 + ring * 18.0 + pulse);
            CGFloat radiusY = MIN(b.size.height * 0.30, 18.0 + ring * 10.0 + pulse * 0.45);
            CGRect orbit = CGRectMake(-radiusX, -radiusY, radiusX * 2.0, radiusY * 2.0);
            CGContextSetStrokeColorWithColor(ctx, [UIColor colorWithRed:r green:g blue:bl alpha:0.62 - ring * 0.13].CGColor);
            CGContextSetLineWidth(ctx, 2.4 - ring * 0.35);
            CGContextStrokeEllipseInRect(ctx, orbit);
        }
        CGContextRestoreGState(ctx);
    } else {
        CGFloat midY = b.size.height * 0.76;
        CGMutablePathRef wave = CGPathCreateMutable();
        CGPathMoveToPoint(wave, NULL, 0, b.size.height);
        CGPathAddLineToPoint(wave, NULL, 0, midY);
        const int steps = 40;
        for (int i = 0; i <= steps; i++) {
            CGFloat frac = (CGFloat)i / (CGFloat)steps;
            CGFloat x = frac * b.size.width;
            CGFloat amp = _levels[(i * 16) / (steps + 1)] * 28.0;
            CGFloat y = midY - amp * (0.72 * sin(frac * M_PI * 2.0 + _phase) + 0.28 * sin(frac * M_PI * 4.0 - _phase * 0.63));
            CGPathAddLineToPoint(wave, NULL, x, y);
        }
        CGPathAddLineToPoint(wave, NULL, b.size.width, b.size.height);
        CGPathCloseSubpath(wave);
        CGContextAddPath(ctx, wave);
        CGContextSetFillColorWithColor(ctx, [UIColor colorWithRed:r green:g blue:bl alpha:0.58].CGColor);
        CGContextSetShadowWithColor(ctx, CGSizeZero, 10.0, [UIColor colorWithRed:r green:g blue:bl alpha:0.34].CGColor);
        CGContextFillPath(ctx);
        CGPathRelease(wave);
        CGContextSetShadowWithColor(ctx, CGSizeZero, 0, NULL);
    }
}
@end

@interface SGVisualizerStylePickerController : UITableViewController
@end

@implementation SGVisualizerStylePickerController {
    NSArray<NSString *> *_styles;
}

- (instancetype)init {
    if (!(self = [super initWithStyle:UITableViewStyleInsetGrouped])) return nil;
    self.title = @"Visualizer style";
    _styles = @[ @"Hills", @"Nebula", @"Bars", @"Halo", @"Orbit" ];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = [UIColor colorWithRed:0.025 green:0.065 blue:0.10 alpha:1];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? (NSInteger)_styles.count : 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return section == 0 ? @"Visualizer style" : @"Preview response";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section {
    if (section == 0) {
        return @"These styles are shared with the player's visualizer. This page shows a lightweight animated preview.";
    }
    return @"Sensitivity and smoothing affect this settings-page preview only.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"SGVisStyleCell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"SGVisStyleCell"];
    }
    cell.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    cell.textLabel.textColor = UIColor.whiteColor;
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    cell.accessoryView = nil;

    if (indexPath.section == 0) {
        NSString *style = _styles[indexPath.row];
        cell.textLabel.text = style;
        BOOL selected = [SGCurrentVisualizerStyle() isEqualToString:style];
        cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        cell.tintColor = SGAquaColor();
    } else if (indexPath.row == 0) {
        cell.textLabel.text = @"Preview sensitivity";
        cell.accessoryType = UITableViewCellAccessoryNone;
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 120, 28)];
        slider.minimumValue = 0.2f;
        slider.maximumValue = 2.5f;
        slider.value = SGCurrentVisualizerSensitivity();
        slider.tintColor = SGGreen() ?: UIColor.systemGreenColor;
        [slider addTarget:self action:@selector(sensitivityChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%.1fx", SGCurrentVisualizerSensitivity()];
    } else {
        cell.textLabel.text = @"Preview smoothing";
        cell.accessoryType = UITableViewCellAccessoryNone;
        UISlider *slider = [[UISlider alloc] initWithFrame:CGRectMake(0, 0, 120, 28)];
        slider.minimumValue = 0.05f;
        slider.maximumValue = 0.98f;
        slider.value = SGCurrentVisualizerSmoothness();
        slider.tintColor = SGGreen() ?: UIColor.systemGreenColor;
        [slider addTarget:self action:@selector(smoothnessChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = slider;
        cell.detailTextLabel.text = [NSString stringWithFormat:@"%d%%", (int)llround(SGCurrentVisualizerSmoothness() * 100.0)];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        SGSetVisualizerStyle(_styles[indexPath.row]);
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
    }
}

- (void)sensitivityChanged:(UISlider *)sender {
    SGSetVisualizerSensitivity(sender.value);
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:1]] withRowAnimation:UITableViewRowAnimationNone];
}

- (void)smoothnessChanged:(UISlider *)sender {
    SGSetVisualizerSmoothness(sender.value);
    [self.tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:1 inSection:1]] withRowAnimation:UITableViewRowAnimationNone];
}
@end

static NSHashTable<SGTaurusVisualizerLayer *> *sg_activeVisLayers;

@interface SGTaurusVisDriver : NSObject
+ (instancetype)shared;
- (void)resume;
- (void)tick:(CADisplayLink *)link;
@end

static UIColor *SGAquaColor(void);

@implementation SGTaurusVisDriver {

+ (instancetype)shared {
    static SGTaurusVisDriver *d;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ d = [SGTaurusVisDriver new]; });
    return d;
}

- (instancetype)init {
    if (!(self = [super init])) return nil;
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    _link.preferredFrameRateRange = CAFrameRateRangeMake(24, 30, 30);
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(sg_pause)
        name:UIApplicationWillResignActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(resume)
        name:UIApplicationDidBecomeActiveNotification object:nil];
    return self;
}

- (void)sg_pause {
    _link.paused = YES;
    _last = 0;
}

- (void)resume {
    if (!_link) {
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
        _link.preferredFrameRateRange = CAFrameRateRangeMake(24, 30, 30);
        [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
    _link.paused = NO;
    _last = 0;
}

- (void)tick:(CADisplayLink *)link {
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) return;
    CFTimeInterval dt = _last > 0 ? MIN(MAX(link.timestamp - _last, 0), 1.0 / 20.0) : (1.0 / 30.0);
    _last = link.timestamp;
    if (!sg_activeVisLayers) return;
    for (SGTaurusVisualizerLayer *layer in sg_activeVisLayers.allObjects) {
        if (layer.superlayer && !layer.hidden && layer.opacity > 0.001) {
            [layer stepFrame:dt];
        } else if (!layer.superlayer) {
            [sg_activeVisLayers removeObject:layer];
        }
    }
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_link invalidate];
}
@end

#pragma mark - Taurus Settings Page

static UIColor *SGAquaColor(void) {
    return [UIColor colorWithRed:0.20 green:0.76 blue:0.94 alpha:1];
}
static CAGradientLayer *SGAquaGradient(CGRect frame) {
    CAGradientLayer *gradient = [CAGradientLayer layer];
    gradient.frame = frame;
    gradient.colors = @[
        (id)[UIColor colorWithRed:0.48 green:0.91 blue:1 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.12 green:0.60 blue:0.86 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.035 green:0.25 blue:0.48 alpha:1].CGColor
    ];
    gradient.startPoint = CGPointMake(0.5, 0);
    gradient.endPoint = CGPointMake(0.5, 1);
    return gradient;
}
@interface SGTaurusBrandHeaderView : UIView
@property (nonatomic, strong) CAGradientLayer *washLayer;
@property (nonatomic, strong) CAGradientLayer *sheenLayer;
@end

@implementation SGTaurusBrandHeaderView
- (void)layoutSubviews {
    [super layoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.washLayer.frame = self.bounds;
    self.sheenLayer.frame = CGRectMake(0, 0, CGRectGetWidth(self.bounds), MIN(42, CGRectGetHeight(self.bounds)));
    [CATransaction commit];
}
@end

static UIView *SGTaurusBrandHeader(CGFloat width) {
    SGTaurusBrandHeaderView *header = [[SGTaurusBrandHeaderView alloc] initWithFrame:CGRectMake(0, 0, width, 116)];
    header.backgroundColor = [UIColor colorWithRed:0.025 green:0.075 blue:0.12 alpha:1];
    CAGradientLayer *wash = [CAGradientLayer layer];
    wash.frame = header.bounds;
    wash.colors = @[
        (id)[UIColor colorWithRed:0.07 green:0.27 blue:0.39 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.025 green:0.10 blue:0.17 alpha:1].CGColor,
        (id)[UIColor colorWithRed:0.018 green:0.055 blue:0.09 alpha:1].CGColor
    ];
    wash.startPoint = CGPointMake(0.1, 0);
    wash.endPoint = CGPointMake(0.9, 1);
    [header.layer insertSublayer:wash atIndex:0];
    header.washLayer = wash;
    CAGradientLayer *sheen = [CAGradientLayer layer];
    sheen.frame = CGRectMake(0, 0, width, 42);
    sheen.colors = @[
        (id)[UIColor colorWithWhite:1 alpha:0.13].CGColor,
        (id)[UIColor colorWithWhite:1 alpha:0.025].CGColor,
        (id)[UIColor clearColor].CGColor
    ];
    sheen.startPoint = CGPointMake(0.5, 0);
    sheen.endPoint = CGPointMake(0.5, 1);
    [header.layer addSublayer:sheen];
    header.sheenLayer = sheen;
    UIView *mark = [UIView new];
    mark.layer.cornerRadius = 2;
    mark.layer.borderWidth = 0.7;
    mark.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
    mark.layer.shadowColor = SGAquaColor().CGColor;
    mark.layer.shadowOpacity = 0.35;
    mark.layer.shadowRadius = 5;
    mark.layer.shadowOffset = CGSizeZero;
    mark.translatesAutoresizingMaskIntoConstraints = NO;
    CAGradientLayer *markGradient = SGAquaGradient(CGRectMake(0, 0, 4, 34));
    [mark.layer insertSublayer:markGradient atIndex:0];
    [header addSubview:mark];

    UILabel *title = [UILabel new];
    title.text = @"Taurus";
    title.font = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];
    title.textColor = UIColor.whiteColor;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:title];

    UILabel *version = [UILabel new];
    version.text = [NSString stringWithFormat:@"v%@", @(SG_VERSION)];
    version.font = [UIFont monospacedDigitSystemFontOfSize:11 weight:UIFontWeightMedium];
    version.textColor = [UIColor colorWithWhite:1 alpha:0.48];
    version.textAlignment = NSTextAlignmentRight;
    version.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:version];

    UIView *rule = [UIView new];
    rule.backgroundColor = [UIColor colorWithWhite:1 alpha:0.075];
    rule.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:rule];

    [NSLayoutConstraint activateConstraints:@[
        [mark.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
        [mark.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [mark.widthAnchor constraintEqualToConstant:4],
        [mark.heightAnchor constraintEqualToConstant:34],
        [title.leadingAnchor constraintEqualToAnchor:mark.trailingAnchor constant:12],
        [title.topAnchor constraintEqualToAnchor:header.topAnchor constant:24],
        [version.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
        [version.centerYAnchor constraintEqualToAnchor:title.centerYAnchor],
        [version.leadingAnchor constraintGreaterThanOrEqualToAnchor:title.trailingAnchor constant:12],
        [rule.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
        [rule.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
        [rule.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-1],
        [rule.heightAnchor constraintEqualToConstant:1],
    ]];
    return header;
}

@interface SGTaurusSettingsPage : SGModPage <UISearchResultsUpdating>
- (instancetype)initWithSections:(NSArray<SGModSection *> *)sections;
@end

@implementation SGTaurusSettingsPage {
    UIView *_brandHeader;
}

- (instancetype)initWithSections:(NSArray<SGModSection *> *)sections {
    if (!(self = [super initWithTitle:@"Taurus" intro:nil sections:sections footer:nil])) return nil;
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = @"Taurus";
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    self.tableView.backgroundColor = [UIColor colorWithRed:0.025 green:0.065 blue:0.10 alpha:1];
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleSingleLine;
    self.tableView.separatorColor = [UIColor colorWithRed:0.28 green:0.66 blue:0.79 alpha:0.16];
    _brandHeader = SGTaurusBrandHeader(self.tableView.bounds.size.width);
    self.tableView.tableHeaderView = _brandHeader;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 54;
    self.tableView.sectionHeaderTopPadding = 8;

    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.hidesNavigationBarDuringPresentation = NO;
    search.searchBar.placeholder = @"Search";
    search.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    search.searchBar.tintColor = SGAquaColor();
    search.searchBar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    self.searchQuery = searchController.searchBar.text ?: @"";
    [self refreshVisibility];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    self.navigationController.navigationBar.prefersLargeTitles = NO;
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = [UIColor colorWithRed:0.025 green:0.065 blue:0.10 alpha:1];
}

- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)path {
    UIBackgroundConfiguration *background = [UIBackgroundConfiguration listGroupedCellConfiguration];
    background.backgroundColor = [UIColor colorWithRed:0.055 green:0.13 blue:0.19 alpha:1];
    cell.backgroundConfiguration = background;
    cell.backgroundView = nil;
    cell.backgroundColor = UIColor.clearColor;
    cell.contentView.backgroundColor = UIColor.clearColor;
    cell.tintColor = SGAquaColor();

    UIListContentConfiguration *content = (UIListContentConfiguration *)cell.contentConfiguration;
    if (content) {
        content.textProperties.font = [UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
        content.textProperties.color = UIColor.whiteColor;
        content.secondaryTextProperties.font = [UIFont systemFontOfSize:12 weight:UIFontWeightRegular];
        content.secondaryTextProperties.color = [UIColor colorWithWhite:1 alpha:0.48];
        content.textToSecondaryTextVerticalPadding = 2;
        content.imageToTextPadding = 12;
        if (content.image) content.imageProperties.preferredSymbolConfiguration =
            [UIImageSymbolConfiguration configurationWithPointSize:17 weight:UIImageSymbolWeightMedium];
        cell.contentConfiguration = content;
    }

    if ([cell.accessoryView isKindOfClass:UISwitch.class]) {
        UISwitch *toggle = (UISwitch *)cell.accessoryView;
        toggle.onTintColor = SGGreen() ?: UIColor.systemGreenColor;
    } else if ([cell.accessoryView isKindOfClass:UILabel.class]) {
        UILabel *value = (UILabel *)cell.accessoryView;
        value.font = [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
        value.textColor = UIColor.secondaryLabelColor;
    }
}

- (UIView *)tableView:(UITableView *)table viewForHeaderInSection:(NSInteger)section {
    UIView *header = [super tableView:table viewForHeaderInSection:section];
    for (UIView *subview in header.subviews) {
        if (![subview isKindOfClass:UILabel.class]) continue;
        UILabel *label = (UILabel *)subview;
        label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
        label.textColor = [UIColor colorWithRed:0.48 green:0.79 blue:0.89 alpha:0.82];
        label.frame = CGRectMake(20, 12, MAX(0, table.bounds.size.width - 40), 18);
    }
    return header;
}

- (CGFloat)tableView:(UITableView *)table heightForHeaderInSection:(NSInteger)section {
    CGFloat height = [super tableView:table heightForHeaderInSection:section];
    return height <= CGFLOAT_MIN ? height : 34.0;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    SGInsetForBars(self.tableView);
    CGFloat width = self.tableView.bounds.size.width;
    if (_brandHeader && fabs(_brandHeader.bounds.size.width - width) > 0.5) {
        _brandHeader.frame = CGRectMake(0, 0, width, 116);
        self.tableView.tableHeaderView = _brandHeader;
    }
}

@end

static UIViewController *miscSettingsPage(void) {
    SGModRow *hideSigning = SGHideRow(@"Hide the lock screen alert", @"Hide the notice that this build cannot be opened from the lock screen", SGKeyHideSigningWarning);
    SGModRow *hideDiscord = SGHideRow(@"Hide the Discord banner", @"Hide the row here that advertises the Discord server", SGKeyHideDiscordBanner);
    SGModSection *banners = SGSection(nil, @[
        SGWithSymbol(hideSigning, @"lock.slash"),
        SGWithSymbol(hideDiscord, @"bubble.left.and.bubble.right"),
    ]);
    return [[SGModPage alloc] initWithTitle:@"Misc" intro:SGRestartNote sections:@[banners] footer:nil];
}

static UIViewController *modSettingsPage(void) {
    SGCheckForUpdate();
    NSMutableArray<SGModSection *> *sections = [NSMutableArray array];

    UIColor *purple = [UIColor colorWithRed:0.36 green:0.69 blue:0.91 alpha:1];
    UIColor *blue = [UIColor colorWithRed:0.24 green:0.72 blue:0.91 alpha:1];
    UIColor *orange = [UIColor colorWithRed:0.32 green:0.78 blue:0.88 alpha:1];
    UIColor *red = [UIColor colorWithRed:0.30 green:0.66 blue:0.84 alpha:1];
    UIColor *green = [UIColor colorWithRed:0.30 green:0.78 blue:0.82 alpha:1];
    UIColor *teal = [UIColor colorWithRed:0.22 green:0.72 blue:0.78 alpha:1];
    UIColor *magenta = [UIColor colorWithRed:0.42 green:0.68 blue:0.88 alpha:1];
    UIColor *gold = [UIColor colorWithRed:0.48 green:0.77 blue:0.87 alpha:1];
    UIColor *indigo = [UIColor colorWithRed:0.30 green:0.61 blue:0.86 alpha:1];
    UIColor *brown = [UIColor colorWithRed:0.38 green:0.68 blue:0.78 alpha:1];

    SGModRow *redesignedUI = SGOptionRow(@"Redesigned UI", nil, SGKeyRedesign);
    redesignedUI.symbol = @"sparkles";
    redesignedUI.glows = YES;
    redesignedUI.color = purple;
    redesignedUI.info = SGRedesignedUIInfo;
    redesignedUI.changed = ^(BOOL on) {
        SGSetRedesignedUI(on);
    };

    NSMutableArray<SGModRow *> *topUiRows = [NSMutableArray array];
    if (SGRedesignAvailable()) {
        [topUiRows addObject:redesignedUI];
    }
    [topUiRows addObjectsFromArray:@[
        coloredPageRow(@"Taurus Themes", @"paintpalette", purple, ^UIViewController *{ return SGTaurusThemesPage(); }),
        coloredPageRow(@"Appearance", @"slider.horizontal.3", blue, ^UIViewController *{ return SGAppearanceSettingsPage(); }),
        coloredPageRow(@"Tab bar", @"dock.rectangle", blue, ^UIViewController *{ return SGNavbarPage(); }),
    ]];
    [sections addObject:SGNotedSection(@"Interface", topUiRows, @"Changes apply after you restart Spotify.")];
    [sections addObject:SGSection(@"Language", @[coloredPageRow(@"App Translator", @"character.bubble", teal, ^UIViewController *{ return SGTranslatorSettingsPage(); })])];

    SGModRow *visualizerStyle = coloredPageRow(@"Visualizer style", @"sparkles", teal, ^UIViewController *{
        return [[SGVisualizerStylePickerController alloc] init];
    });
    visualizerStyle.value = ^NSString *{ return SGCurrentVisualizerStyle(); };
    visualizerStyle.refreshOn = SGVisDidChangeNotification;

    NSMutableArray<SGModRow *> *mainPages = [NSMutableArray arrayWithArray:@[
        coloredPageRow(@"Home", @"house", orange, ^UIViewController *{ return SGHomeSettingsPage(); }),
        coloredPageRow(@"Custom Backgrounds", @"rectangle.stack.badge.play", purple, ^UIViewController *{ return SGCustomBackgroundSettingsPage(); }),
        coloredPageRow(@"Player", @"play.circle", green, ^UIViewController *{ return SGPlayerSettingsPage(); }),
    ]];
    if (SGRedesignedUIStored()) {
        [mainPages addObject:coloredPageRow(@"Albums", @"square.stack", green, ^UIViewController *{ return SGRAlbumSettingsPage(); })];
        [mainPages addObject:coloredPageRow(@"Artists", @"person.2", teal, ^UIViewController *{ return SGRArtistSettingsPage(); })];
    }
    [sections addObject:SGSection(@"Your Spotify", mainPages)];

    SGModRow *downloads = coloredPageRow(@"Downloads", @"arrow.down.circle", orange, ^UIViewController *{ return SGDownloadsSettingsPage(); });
    downloads.value = ^NSString *{ return SGDownloadsRowSummary(); };
    downloads.refreshOn = SGDownloadsDidChangeNotification;

    SGModRow *audioEffects = coloredPageRow(@"Audio effects", @"slider.vertical.3", red, ^UIViewController *{ return SGDSPSettingsPage(); });
    audioEffects.value = ^NSString *{ return SGDSPSummary(); };

    SGModRow *nova = coloredPageRow(@"NOVA AI DJ", @"sparkles", purple, ^UIViewController *{ return SGNOVAPage(); });

    SGModRow *playerEffects = coloredPageRow(@"Player Effects", @"sparkles.rectangle.stack", green, ^UIViewController *{ return SGPlayerEffectsSettingsPage(); });
    playerEffects.value = ^NSString *{ return SGPlayerEffectsSummary(); };
    playerEffects.refreshOn = SGPlayerEffectsDidChangeNotification;
    nova.value = ^NSString *{ return SGNOVASummary(); };

    SGModRow *autoMix = coloredPageRow(@"Mix Studio", @"waveform.path", magenta, ^UIViewController *{ return SGAutoMixSettingsPage(); });
    autoMix.value = ^NSString *{ return SGFlag(SGKeyAutoMix, NO) ? SGAutoMixStatus() : @"Off"; };
    autoMix.refreshOn = SGAutoMixStatusDidChangeNotification;

    SGModRow *gameMode = coloredPageRow(@"Game Mode", @"gamecontroller.fill", teal, ^UIViewController *{ return SGGameModeSettingsPage(); });
    gameMode.value = ^NSString *{ return SGGameModeSummary(); };
    gameMode.refreshOn = SGGameModeDidChangeNotification;

    SGModRow *titleColor = coloredPageRow(@"Player title color", @"textformat", purple, ^UIViewController *{ return SGPlayerTitleColorSettingsPage(); });
    titleColor.value = ^NSString *{ return SGInt(SGKeyPlayerTitleColorMode, 0) == 1 ? @"Rainbow" : @"Custom color"; };
    titleColor.refreshOn = SGPlayerTitleColorDidChangeNotification;

    SGModRow *playlistMotion = coloredPageRow(@"Animated playlist cover", @"photo.artframe", purple, ^UIViewController *{ return SGPlaylistMotionSettingsPage(); });
    playlistMotion.value = ^NSString *{ return SGPlaylistMotionEnabled() ? @"On" : @"Off"; };
    playlistMotion.refreshOn = SGPlaylistMotionDidChangeNotification;

    SGModRow *backgroundStickers = coloredPageRow(@"Background Stickers", @"sparkles.rectangle.stack", pink, ^UIViewController *{ return SGBackgroundStickersSettingsPage(); });
    backgroundStickers.value = ^NSString *{ return SGBackgroundStickersSummary(); };
    backgroundStickers.refreshOn = SGBackgroundStickersDidChangeNotification;

    SGModRow *airPlay = coloredPageRow(@"TV / AirPlay", @"airplayvideo", teal, ^UIViewController *{ return SGAirPlaySettingsPage(); });
    airPlay.value = ^NSString *{ return SGAirPlayOutputActive() ? @"Connected" : @"Settings"; };
    airPlay.refreshOn = SGAirPlayRouteDidChangeNotification;

    SGModRow *carPlay = coloredPageRow(@"CarPlay Support", @"carplay", teal, ^UIViewController *{ return SGCarPlaySettingsPage(); });
    carPlay.value = ^NSString *{ return SGCarPlayOutputActive() ? @"Connected" : @"Settings"; };
    carPlay.refreshOn = SGAirPlayRouteDidChangeNotification;

    SGModRow *flashlightSync = coloredPageRow(
        @"Flashlight Sync",
        @"flashlight.on.fill",
        gold,
        ^UIViewController *{
            return SGFlashlightSyncSettingsPage();
        }
    );
    flashlightSync.value = ^NSString *{
        return SGFlashlightSyncSummary();
    };
    flashlightSync.refreshOn = SGFlashlightSyncDidChangeNotification;

    SGModRow *losslessSoulseek = coloredPageRow(@"Lossless Audio", @"waveform.path.ecg", indigo, ^UIViewController *{ return SGLosslessSoulseekPage(); });
    losslessSoulseek.value = ^NSString *{ return [[SGLosslessSoulseekManager sharedManager] menuSummaryText]; };
    losslessSoulseek.refreshOn = SGLosslessSoulseekDidUpdateNotification;

    SGModRow *ambient = coloredPageRow(@"Ambient", @"cloud.moon.rain.fill", purple, ^UIViewController *{
        return [SGAmbientMenu makePageViewController];
    });
    ambient.value = ^NSString *{
        return [SGAmbientAudioEngine sharedEngine].isPlaying ? @"Playing" : @"Mix your soundscape";
    };

    NSMutableArray<SGModRow *> *mediaRows = [NSMutableArray arrayWithArray:@[
        downloads,
        visualizerStyle,
        audioEffects,
        nova,
        autoMix,
        gameMode,
        titleColor,
        playlistMotion,
        backgroundStickers,
        playerEffects,
        airPlay,
        carPlay,
        flashlightSync,
    ]];
    if (@available(iOS 17.0, *)) {
        SGModRow *liveActivity = coloredPageRow(@"Live Activity", @"platter.filled.top.iphone", gold, ^UIViewController *{ return SGLiveActivitySettingsPage(); });
        liveActivity.value = ^NSString *{ return SGLiveActivitySummary(); };
        [mediaRows addObject:liveActivity];
    }
    [mediaRows addObjectsFromArray:@[
        coloredPageRow(@"AirPods gestures", @"airpods.pro", teal, ^UIViewController *{ return SGHeadGesturesSettingsPage(); }),
        coloredPageRow(@"Listening stats", @"chart.bar", indigo, ^UIViewController *{ return SGListeningStatsPage(); }),
    ]];
    SGModRow *karaoke = coloredPageRow(@"Karaoke", @"music.mic", purple, ^UIViewController *{ return SGRKaraokeSettingsPage(); });
    karaoke.value = ^NSString *{ return SGRKaraokeSummary(); };
    karaoke.refreshOn = SGSingModelDidChangeNotification;

    // Chroma owns its lyric and karaoke controls; shared playback controls stay below.
    SGModRow *chromaIdentity = SGStatRow(@"Chroma", ^NSString *{ return @"Taurus 2"; });
    chromaIdentity.image = [UIImage imageWithContentsOfFile:@"/Library/MobileSubstrate/DynamicLibraries/chroma.png"];
    [sections addObject:SGSection(@"Chroma", @[
        chromaIdentity,
        coloredPageRow(@"Lyrics", @"quote.bubble", green, ^UIViewController *{ return SGLyricsSettingsPage(); }),
        karaoke,
    ])];
    [mediaRows addObject:ambient];
    [mediaRows addObject:losslessSoulseek];
    [sections addObject:SGSection(@"Playback & Audio", mediaRows)];

    NSMutableArray<SGModRow *> *connectivityRows = [NSMutableArray arrayWithArray:@[
        airPlay,
        carPlay,
        flashlightSync,
        coloredPageRow(@"AirPods gestures", @"airpods.pro", teal, ^UIViewController *{ return SGHeadGesturesSettingsPage(); }),
    ]];
    if (@available(iOS 17.0, *)) {
        SGModRow *liveActivity = coloredPageRow(@"Live Activity", @"platter.filled.top.iphone", gold, ^UIViewController *{ return SGLiveActivitySettingsPage(); });
        liveActivity.value = ^NSString *{ return SGLiveActivitySummary(); };
        [connectivityRows addObject:liveActivity];
    }
    [sections addObject:SGSection(@"Output & Integrations", connectivityRows)];

    [sections addObject:SGSection(@"Device", @[
        coloredPageRow(@"Lock screen", @"lock.iphone", blue, ^UIViewController *{ return SGLockScreenSettingsPage(); }),
        coloredPageRow(@"Vibrations", @"iphone.radiowaves.left.and.right", green, ^UIViewController *{ return SGVibrationsSettingsPage(); }),
        coloredPageRow(@"Privacy & clutter", @"hand.raised", blue, ^UIViewController *{ return SGAdsSettingsPage(); }),
    ])];

    [sections addObject:SGSection(@"Advanced", @[
        coloredPageRow(@"Labs", @"testtube.2", green, ^UIViewController *{ return SGLabsPage(); }),
        coloredPageRow(@"All flags", @"flag", brown, ^UIViewController *{ return SGAllFlagsPage(); }),
        coloredPageRow(@"Misc", @"ellipsis.circle", teal, ^UIViewController *{ return miscSettingsPage(); }),
    ])];

    SGModRow *inspectElement = SGActionRow(
        @"Inspect Element",
        @"Select and inspect live Spotify and Taurus interface elements on your iPhone",
        ^{
            SGInspectElementPresent();
        }
    );
    inspectElement.symbol = @"viewfinder";
    inspectElement.color = SGGreen();

    [sections addObject:SGSection(@"Developer Tools", @[inspectElement])];

    NSMutableArray<SGModRow *> *bottomRows = [NSMutableArray array];
    SGModRow *tutorial = SGActionRow(
        @"Replay Taurus tutorial",
        @"Take a quick tour of Taurus features",
        ^{
            [TaurusOnboarding showReplay];
        }
    );
    tutorial.symbol = @"sparkles";
    tutorial.color = SGGreen();
    [bottomRows addObject:tutorial];

    SGModRow *updates = coloredPageRow(@"Updates", @"arrow.down.circle", SGGreen(), ^UIViewController *{
        return SGUpdatesPage();
    });
    updates.subtitle = @"Release notes and version history";
    updates.value = ^NSString *{
        if (SGUpdateVersion()) return @"Update available";
        return SGUpdateNewestRelease() ? @"Up to date" : @"Checking";
    };
    updates.refreshOn = SGUpdateCheckedNotification;
    [bottomRows addObject:updates];

    SGModRow *discord = SGLinkRow(@"Join the Discord", @"Release pings, help and previews", SGDiscordURL);
    discord.image = SGDiscordIcon();
    discord.color = SGDiscordColor();
    discord.visible = ^BOOL { return !SGFlag(SGKeyHideDiscordBanner, NO); };
    [bottomRows addObject:discord];

    SGModRow *mod = coloredPageRow(@"Mod", @"info.circle", blue, ^UIViewController *{ return SGAboutPage(); });
    mod.value = ^NSString *{ return @(SG_VERSION); };
    [bottomRows addObject:mod];

    SGModRow *signing = SGSigningWarningRow();
    if (signing) {
        signing.visible = ^BOOL { return !SGFlag(SGKeyHideSigningWarning, NO); };
        [bottomRows addObject:signing];
    }
    [sections addObject:SGSection(@"Taurus", bottomRows)];

    return [[SGTaurusSettingsPage alloc] initWithSections:sections];
}

#pragma mark - row in the settings list

@interface SGModSettingsRow : UIControl
@property (nonatomic) BOOL drawer;
@end

@implementation SGModSettingsRow {
    UIImageView *_icon;
    UILabel *_title;
    UIImageView *_chevron;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    _icon = SGSymbolView(@"drop.fill", 17, UIImageSymbolWeightSemibold, 24);
    _title = [UILabel new];
    _title.text = @"Taurus";
    _title.textColor = UIColor.labelColor;
    _icon.tintColor = UIColor.whiteColor;
    _chevron = SGSymbolView(@"chevron.right", 11, UIImageSymbolWeightSemibold, 12);
    _chevron.tintColor = UIColor.tertiaryLabelColor;
    UIView *iconPlate = [[UIView alloc] initWithFrame:CGRectZero];
    iconPlate.tag = 72601;
    iconPlate.layer.cornerRadius = 9;
    iconPlate.layer.borderWidth = 0.8;
    iconPlate.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.42].CGColor;
    iconPlate.layer.shadowColor = SGAquaColor().CGColor;
    iconPlate.layer.shadowOpacity = 0.32;
    iconPlate.layer.shadowRadius = 5;
    iconPlate.layer.shadowOffset = CGSizeMake(0, 2);
    CAGradientLayer *plateGradient = SGAquaGradient(CGRectMake(0, 0, 30, 30));
    plateGradient.name = @"TaurusAquaIconGradient";
    [iconPlate.layer insertSublayer:plateGradient atIndex:0];
    [self addSubview:iconPlate];
    for (UIView *v in @[_icon, _title, _chevron]) [self addSubview:v];
    [self addTarget:self action:@selector(open) forControlEvents:UIControlEventTouchUpInside];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (@available(iOS 26.0, *)) {
        UIVisualEffectView *glass = SGGlassFor(self, &kSettingsRowGlassKey);
        glass.frame = CGRectInset(self.bounds, 4, 4);
        SGShapeGlass(glass, 16, NO);
        if (glass.overrideUserInterfaceStyle != UIUserInterfaceStyleDark) glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    }
    _title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightRegular];
    _title.textColor = UIColor.labelColor;
    _icon.tintColor = UIColor.whiteColor;
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height, lead = self.drawer ? 4 : 0;
    UIView *iconPlate = [self viewWithTag:72601];
    iconPlate.frame = CGRectMake(9 + lead, (height - 30) / 2, 30, 30);
    for (CALayer *layer in iconPlate.layer.sublayers) {
        if ([layer.name isEqualToString:@"TaurusAquaIconGradient"]) layer.frame = iconPlate.bounds;
    }
    _icon.frame = CGRectMake(12 + lead, (height - 24) / 2, 24, 24);
    _title.frame = CGRectMake(49 + lead, 0, width - 97, height);
    _chevron.frame = CGRectMake(width - 24, (height - 12) / 2, 12, 12);
    _chevron.hidden = self.drawer;
}

- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.5 : 1;
}

static UINavigationController *navigationIn(UIViewController *page) {
    if ([page isKindOfClass:UINavigationController.class]) return (UINavigationController *)page;
    for (UIViewController *child in page.childViewControllers) {
        UINavigationController *found = navigationIn(child);
        if (found) return found;
    }
    return nil;
}

- (void)open {
    UIViewController *owner = nil;
    for (UIResponder *r = self; r && !owner; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) owner = (UIViewController *)r;
    }
    UIViewController *presenting = self.drawer ? owner.presentingViewController : nil;
    if (presenting) {
        [presenting dismissViewControllerAnimated:YES completion:^{
            SGShowPage(navigationIn(presenting).topViewController ?: presenting, modSettingsPage());
        }];
        return;
    }
    SGShowPage(owner, modSettingsPage());
}
@end

void SGOpenModSettings(UIView *source) {
    UIViewController *owner = nil;
    for (UIResponder *r = source; r && !owner; r = r.nextResponder) {
        if ([r isKindOfClass:UIViewController.class]) owner = (UIViewController *)r;
    }
    UINavigationController *nav = nil;
    for (UIViewController *page = owner; page && !nav; page = page.parentViewController) nav = navigationIn(page);
    SGShowPage(nav.topViewController ?: SGTopController(), modSettingsPage());
}

static void placeRow(UICollectionView *list, SGModSettingsRow *row) {
    if (!list || !row) return;

    SGAdoptFonts(list, row);

    CGFloat bottom = MAX(
        list.contentSize.height,
        list.collectionViewLayout.collectionViewContentSize.height
    );

    row.hidden = !row.drawer && bottom <= 0;

    row.frame = CGRectMake(
        0,
        row.drawer ? -kRowHeight : bottom,
        list.bounds.size.width,
        kRowHeight
    );

    [list bringSubviewToFront:row];

    NSValue *baseValue =
        objc_getAssociatedObject(list, &kInsetKey);

    if (!baseValue) {
        baseValue = [NSValue valueWithUIEdgeInsets:list.contentInset];

        objc_setAssociatedObject(
            list,
            &kInsetKey,
            baseValue,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC
        );
    }

    UIEdgeInsets target = baseValue.UIEdgeInsetsValue;

    if (row.drawer) {
        target.top += kRowHeight;
    } else {
        target.bottom += kRowHeight;
    }

    if (!UIEdgeInsetsEqualToEdgeInsets(list.contentInset, target)) {
        list.contentInset = target;
    }
}

static SGModSettingsRow *ensureDrawerRow(UICollectionView *list) {
    SGModSettingsRow *row = objc_getAssociatedObject(list, &kRowKey);
    if (!row) {
        row = [[SGModSettingsRow alloc] initWithFrame:CGRectZero];
        row.drawer = YES;
        objc_setAssociatedObject(
            list,
            &kRowKey,
            row,
            OBJC_ASSOCIATION_RETAIN_NONATOMIC
        );
    }
    if (row.superview != list) {
        [list addSubview:row];
    }
    return row;
}

static UIViewController *settingsListIn(UIViewController *page, Class kind) {
    if ([page isKindOfClass:kind]) return page;
    for (UIViewController *child in page.childViewControllers) {
        UIViewController *found = settingsListIn(child, kind);
        if (found) return found;
    }
    return nil;
}

static void SGFindSettingsCollections(
    UIView *view,
    NSMutableArray<UICollectionView *> *results
) {
    if (!view) return;

    if ([view isKindOfClass:UICollectionView.class]) {
        [results addObject:(UICollectionView *)view];
        return;
    }

    for (UIView *child in view.subviews) {
        SGFindSettingsCollections(child, results);
    }
}

static BOOL isSettingsRoot(UIViewController *list) {
    for (UIViewController *page in list.navigationController.viewControllers) {
        UIViewController *found = settingsListIn(page, list.class);
        if (found) return found == list;
    }
    return YES;
}

%hook _TtC21Settings_PlatformImpl26SettingsListViewController

- (void)viewDidLayoutSubviews {
    %orig;

    UIViewController *controller = (UIViewController *)self;
    BOOL root = isSettingsRoot(controller);

    NSMutableArray<UICollectionView *> *collections =
        [NSMutableArray array];

    SGFindSettingsCollections(controller.view, collections);

    for (UICollectionView *list in collections) {


        SGModSettingsRow *row =
            objc_getAssociatedObject(list, &kRowKey);

        if (!root) {
            [row removeFromSuperview];

            objc_setAssociatedObject(
                list,
                &kRowKey,
                nil,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC
            );

            objc_setAssociatedObject(
                list,
                &kInsetKey,
                nil,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC
            );

            continue;
        }

        if (!row) {
            row = [[SGModSettingsRow alloc] initWithFrame:CGRectZero];

            objc_setAssociatedObject(
                list,
                &kRowKey,
                row,
                OBJC_ASSOCIATION_RETAIN_NONATOMIC
            );
        }

        if (row.superview != list) {
            [list addSubview:row];
        }

        placeRow(list, row);
    }
}

%end

%hook _TtC23SideDrawer_ListPageImpl18ListViewController
- (void)viewDidLayoutSubviews {
    %orig;
    sg_drawerRoot = ((UIViewController *)self).view;

    SGForEachView(sg_drawerRoot, ^(UIView *view) {
        if (![view isKindOfClass:UICollectionView.class]) return;
        if (![NSStringFromClass(view.class)
              containsString:@"SideDrawerListCollectionView"]) {
            return;
        }
        ensureDrawerRow((UICollectionView *)view);
    });
}
%end

%hook UICollectionView
- (void)layoutSubviews {
    %orig;
    SGModSettingsRow *row =
        objc_getAssociatedObject(self, &kRowKey);
    BOOL drawerList =
        [NSStringFromClass(self.class)
         containsString:@"SideDrawerListCollectionView"];
    if (drawerList) {

    }
    if (!row && drawerList) {
        row = ensureDrawerRow(self);
    }
    if (row && row.superview != self) {
        [self addSubview:row];
    }
    if (row) {
        placeRow(self, row);
    }
}
%end

%ctor {
    %init;
}