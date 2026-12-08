#import <QuartzCore/QuartzCore.h>
#import <SceneKit/SceneKit.h>
#import <MediaPlayer/MediaPlayer.h>
#import <math.h>
#import "App/Pages.h"
#import "Settings/SGPage.h"
#import "Shared/Audio/SGRSpectrum.h"

static NSString *const SGAUThemeKey = @"spotifyglass.albumUniverse.theme";

static UIColor *SGAUColor(uint32_t rgb, CGFloat alpha) {
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0
                           green:((rgb >> 8) & 255) / 255.0
                            blue:(rgb & 255) / 255.0 alpha:alpha];
}

static const uint32_t SGAUAccents[] = {0x7D72FF, 0x45D8C8, 0x28BCEB, 0xFF55B8};
static const uint32_t SGAUBackgrounds[] = {0x080817, 0x061713, 0x06121D, 0x18091B};
static NSString *const SGAUNames[] = {@"Cosmic", @"Aurora", @"Deep Ocean", @"Neon City"};
static NSString *const SGAUDetails[] = {@"A drifting galaxy of light", @"Northern lights in motion", @"An endless blue dimension", @"A glowing futuristic skyline"};

@interface SGAUThemeCard : UIControl
@property(nonatomic) NSInteger themeIndex;
@property(nonatomic) BOOL selectedTheme;
@property(nonatomic,strong) CAGradientLayer *gradient;
@property(nonatomic,strong) UIView *glow;
@property(nonatomic,strong) UILabel *nameLabel;
@property(nonatomic,strong) UILabel *detailLabel;
@property(nonatomic,strong) UIImageView *check;
- (instancetype)initWithTheme:(NSInteger)index;
- (void)refresh;
@end

@implementation SGAUThemeCard
- (instancetype)initWithTheme:(NSInteger)index {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _themeIndex = index;
    self.layer.cornerRadius = 19;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
    self.gradient = [CAGradientLayer layer];
    self.gradient.startPoint = CGPointMake(0, 0);
    self.gradient.endPoint = CGPointMake(1, 1);
    [self.layer insertSublayer:self.gradient atIndex:0];

    self.glow = [UIView new];
    self.glow.userInteractionEnabled = NO;
    self.glow.layer.cornerRadius = 34;
    self.glow.layer.shadowRadius = 24;
    self.glow.layer.shadowOffset = CGSizeZero;
    [self addSubview:self.glow];

    self.nameLabel = [UILabel new];
    self.nameLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    self.nameLabel.textColor = UIColor.whiteColor;
    self.detailLabel = [UILabel new];
    self.detailLabel.font = [UIFont systemFontOfSize:10 weight:UIFontWeightMedium];
    self.detailLabel.textColor = [UIColor colorWithWhite:1 alpha:0.66];
    self.check = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.circle.fill"]];
    self.check.tintColor = UIColor.whiteColor;
    [self addSubview:self.nameLabel];
    [self addSubview:self.detailLabel];
    [self addSubview:self.check];
    [self refresh];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.gradient.frame = self.bounds;
    self.glow.frame = CGRectMake(CGRectGetWidth(self.bounds)-62, -12, 76, 76);
    self.glow.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:self.glow.bounds].CGPath;
    self.nameLabel.frame = CGRectMake(13, CGRectGetHeight(self.bounds)-47, CGRectGetWidth(self.bounds)-26, 19);
    self.detailLabel.frame = CGRectMake(13, CGRectGetHeight(self.bounds)-27, CGRectGetWidth(self.bounds)-26, 14);
    self.check.frame = CGRectMake(CGRectGetWidth(self.bounds)-29, 11, 17, 17);
}
- (void)refresh {
    UIColor *accent = SGAUColor(SGAUAccents[self.themeIndex], 1);
    UIColor *background = SGAUColor(SGAUBackgrounds[self.themeIndex], 1);
    self.gradient.colors = @[(__bridge id)background.CGColor,
                             (__bridge id)[accent colorWithAlphaComponent:0.27].CGColor,
                             (__bridge id)background.CGColor];
    self.gradient.locations = @[@0, @0.62, @1];
    self.glow.backgroundColor = [accent colorWithAlphaComponent:0.24];
    self.glow.layer.shadowColor = accent.CGColor;
    self.nameLabel.text = SGAUNames[self.themeIndex];
    self.detailLabel.text = SGAUDetails[self.themeIndex];
    self.check.hidden = !self.selectedTheme;
    self.layer.borderWidth = self.selectedTheme ? 1.6 : 0.8;
    self.layer.borderColor = (self.selectedTheme ? accent : [UIColor colorWithWhite:1 alpha:0.11]).CGColor;
    [self.glow.layer removeAnimationForKey:@"taurus.albumUniverse.cardGlow"];
    if (!UIAccessibilityIsReduceMotionEnabled() && UIView.areAnimationsEnabled) {
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @0.42;
        pulse.toValue = @1.0;
        pulse.duration = 2.7;
        pulse.autoreverses = YES;
        pulse.repeatCount = HUGE_VALF;
        [self.glow.layer addAnimation:pulse forKey:@"taurus.albumUniverse.cardGlow"];
    }
}
@end

@interface SGAlbumUniverseViewController : SGPage <SCNSceneRendererDelegate>
@end

@implementation SGAlbumUniverseViewController {
    UIScrollView *_scroll;
    UIStackView *_content;
    UIView *_previewShell;
    SCNView *_sceneView;
    SCNScene *_scene;
    SCNNode *_worldNode;
    SCNNode *_albumNode;
    SCNNode *_cameraNode;
    NSMutableArray<SCNNode *> *_rings;
    NSMutableArray<SCNNode *> *_stars;
    NSMutableArray<SGAUThemeCard *> *_cards;
    UILabel *_trackLabel;
    UILabel *_artistLabel;
    UILabel *_statusLabel;
    NSTimer *_metadataTimer;
    BOOL _spectrumHeld;
    NSInteger _selectedTheme;
    CFTimeInterval _lastRenderTime;
    CGFloat _bassEnvelope;
    CGFloat _midEnvelope;
    CGFloat _highEnvelope;
}

- (instancetype)initWithStyle:(UITableViewStyle)style {
    if (!(self = [super initWithStyle:style])) return nil;
    self.title = @"3D Album Universe";
    _selectedTheme = MAX(0, MIN(3, [[NSUserDefaults.standardUserDefaults objectForKey:SGAUThemeKey] integerValue]));
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.scrollEnabled = NO;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = UIColor.clearColor;
    self.tableView.showsVerticalScrollIndicator = NO;
    self.view.backgroundColor = [UIColor colorWithRed:0.025 green:0.027 blue:0.045 alpha:1];

    _scroll = [UIScrollView new];
    _scroll.alwaysBounceVertical = YES;
    _scroll.showsVerticalScrollIndicator = NO;
    // SGPage is a UITableViewController. Let UITableView own the page canvas;
    // attaching a second scroll view as a regular table subview can leave it
    // behind UITableView's private content view on some Spotify navigation stacks.
    _scroll.translatesAutoresizingMaskIntoConstraints = YES;
    _scroll.frame = self.tableView.bounds;
    _scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.tableView.backgroundView = _scroll;


    _content = [[UIStackView alloc] initWithFrame:CGRectZero];
    _content.translatesAutoresizingMaskIntoConstraints = NO;
    _content.axis = UILayoutConstraintAxisVertical;
    _content.spacing = 18;
    [_scroll addSubview:_content];

    [NSLayoutConstraint activateConstraints:@[
        [_content.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor constant:16],
        [_content.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor constant:-24],
        [_content.leadingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.leadingAnchor constant:16],
        [_content.trailingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.trailingAnchor constant:-16]
    ]];

    [self buildPreview];
    [self buildThemeCards];
    [self refreshMetadata];
}

- (void)buildPreview {
    _previewShell = [UIView new];
    _previewShell.translatesAutoresizingMaskIntoConstraints = NO;
    _previewShell.layer.cornerRadius = 25;
    _previewShell.layer.cornerCurve = kCACornerCurveContinuous;
    _previewShell.layer.masksToBounds = YES;
    [_previewShell.heightAnchor constraintEqualToConstant:330].active = YES;

    _sceneView = [[SCNView alloc] initWithFrame:CGRectZero];
    _sceneView.translatesAutoresizingMaskIntoConstraints = NO;
    _sceneView.backgroundColor = SGAUColor(SGAUBackgrounds[_selectedTheme], 1);
    _sceneView.antialiasingMode = SCNAntialiasingModeNone;
    _sceneView.preferredFramesPerSecond = 30;
    _sceneView.rendersContinuously = NO;
    _sceneView.delegate = self;
    [_previewShell addSubview:_sceneView];
    [NSLayoutConstraint activateConstraints:@[
        [_sceneView.topAnchor constraintEqualToAnchor:_previewShell.topAnchor],
        [_sceneView.leadingAnchor constraintEqualToAnchor:_previewShell.leadingAnchor],
        [_sceneView.trailingAnchor constraintEqualToAnchor:_previewShell.trailingAnchor],
        [_sceneView.bottomAnchor constraintEqualToAnchor:_previewShell.bottomAnchor]
    ]];

    UIView *topShade = [UIView new];
    topShade.userInteractionEnabled = NO;
    CAGradientLayer *shade = [CAGradientLayer layer];
    shade.colors = @[(__bridge id)[UIColor colorWithWhite:0 alpha:0.52].CGColor,
                     (__bridge id)[UIColor clearColor].CGColor];
    shade.frame = CGRectMake(0, 0, 400, 110);
    [topShade.layer addSublayer:shade];
    topShade.translatesAutoresizingMaskIntoConstraints = NO;
    [_previewShell addSubview:topShade];
    [NSLayoutConstraint activateConstraints:@[
        [topShade.topAnchor constraintEqualToAnchor:_previewShell.topAnchor],
        [topShade.leadingAnchor constraintEqualToAnchor:_previewShell.leadingAnchor],
        [topShade.trailingAnchor constraintEqualToAnchor:_previewShell.trailingAnchor],
        [topShade.heightAnchor constraintEqualToConstant:110]
    ]];

    UILabel *eyebrow = [UILabel new];
    eyebrow.text = @"TAURUS 2  /  IMMERSIVE PLAYER";
    eyebrow.font = [UIFont systemFontOfSize:9 weight:UIFontWeightBold];
    eyebrow.textColor = [UIColor colorWithWhite:1 alpha:0.72];
    eyebrow.attributedText = [[NSAttributedString alloc] initWithString:eyebrow.text
        attributes:@{NSKernAttributeName:@1.35, NSForegroundColorAttributeName:eyebrow.textColor}];

    _trackLabel = [UILabel new];
    _trackLabel.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    _trackLabel.textColor = UIColor.whiteColor;
    _trackLabel.text = @"Play something in Spotify";
    _trackLabel.numberOfLines = 1;
    _artistLabel = [UILabel new];
    _artistLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    _artistLabel.textColor = [UIColor colorWithWhite:1 alpha:0.70];
    _artistLabel.text = @"Your album artwork will appear here";
    _statusLabel = [UILabel new];
    _statusLabel.font = [UIFont systemFontOfSize:10 weight:UIFontWeightMedium];
    _statusLabel.textColor = [UIColor colorWithWhite:1 alpha:0.62];
    _statusLabel.text = @"3D preview ready";

    UIStackView *metadata = [[UIStackView alloc] initWithArrangedSubviews:@[_trackLabel, _artistLabel, _statusLabel]];
    metadata.axis = UILayoutConstraintAxisVertical;
    metadata.spacing = 4;
    metadata.translatesAutoresizingMaskIntoConstraints = NO;
    eyebrow.translatesAutoresizingMaskIntoConstraints = NO;
    [_previewShell addSubview:eyebrow];
    [_previewShell addSubview:metadata];
    [NSLayoutConstraint activateConstraints:@[
        [eyebrow.topAnchor constraintEqualToAnchor:_previewShell.topAnchor constant:18],
        [eyebrow.leadingAnchor constraintEqualToAnchor:_previewShell.leadingAnchor constant:18],
        [metadata.leadingAnchor constraintEqualToAnchor:_previewShell.leadingAnchor constant:18],
        [metadata.trailingAnchor constraintLessThanOrEqualToAnchor:_previewShell.trailingAnchor constant:-18],
        [metadata.bottomAnchor constraintEqualToAnchor:_previewShell.bottomAnchor constant:-17]
    ]];

    [_content addArrangedSubview:_previewShell];
    [self buildScene];
}

- (UIImage *)placeholderArtwork {
    CGSize size = CGSizeMake(512, 512);
    UIGraphicsBeginImageContextWithOptions(size, YES, 1);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat locations[] = {0, 1};
    NSArray *colors = @[(__bridge id)SGAUColor(SGAUAccents[_selectedTheme], 1).CGColor,
                        (__bridge id)SGAUColor(SGAUBackgrounds[_selectedTheme], 1).CGColor];
    CGGradientRef gradient = CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, locations);
    CGContextDrawLinearGradient(context, gradient, CGPointMake(0, 512), CGPointMake(512, 0), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);
    NSString *word = @"TAURUS";
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = NSTextAlignmentCenter;
    NSDictionary *attributes = @{NSFontAttributeName:[UIFont systemFontOfSize:54 weight:UIFontWeightBlack],
                                 NSForegroundColorAttributeName:[UIColor colorWithWhite:1 alpha:0.9],
                                 NSKernAttributeName:@7,
                                 NSParagraphStyleAttributeName:style};
    [word drawInRect:CGRectMake(30, 220, 452, 80) withAttributes:attributes];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

- (void)buildScene {
    _scene = [SCNScene scene];
    _scene.background.contents = SGAUColor(SGAUBackgrounds[_selectedTheme], 1);
    _worldNode = [SCNNode node];
    [_scene.rootNode addChildNode:_worldNode];

    SCNCamera *camera = [SCNCamera camera];
    camera.fieldOfView = 48;
    camera.zFar = 100;
    _cameraNode = [SCNNode node];
    _cameraNode.camera = camera;
    _cameraNode.position = SCNVector3Make(0, 0, 9.2);
    [_scene.rootNode addChildNode:_cameraNode];

    SCNNode *ambient = [SCNNode node];
    SCNLight *ambientLight = [SCNLight light];
    ambientLight.type = SCNLightTypeAmbient;
    ambientLight.color = [UIColor colorWithWhite:0.52 alpha:1];
    ambient.light = ambientLight;
    [_scene.rootNode addChildNode:ambient];

    SCNNode *keyLight = [SCNNode node];
    SCNLight *omni = [SCNLight light];
    omni.type = SCNLightTypeOmni;
    omni.color = SGAUColor(SGAUAccents[_selectedTheme], 1);
    omni.intensity = 720;
    keyLight.light = omni;
    keyLight.position = SCNVector3Make(3, 3, 5);
    [_scene.rootNode addChildNode:keyLight];

    SCNBox *cover = [SCNBox boxWithWidth:2.25 height:2.25 length:0.13 chamferRadius:0.09];
    SCNMaterial *coverMaterial = [SCNMaterial material];
    coverMaterial.diffuse.contents = self.placeholderArtwork;
    coverMaterial.specular.contents = [UIColor colorWithWhite:1 alpha:0.32];
    coverMaterial.shininess = 0.7;
    cover.materials = @[coverMaterial, coverMaterial, coverMaterial, coverMaterial, coverMaterial, coverMaterial];
    _albumNode = [SCNNode nodeWithGeometry:cover];
    _albumNode.position = SCNVector3Make(0, 0, 0);
    [_worldNode addChildNode:_albumNode];

    _rings = [NSMutableArray array];
    for (NSUInteger i = 0; i < 3; i++) {
        SCNTorus *torus = [SCNTorus torusWithRingRadius:1.72 + i * 0.32 pipeRadius:0.012 + i * 0.003];
        torus.ringSegmentCount = 72;
        SCNMaterial *material = [SCNMaterial material];
        material.diffuse.contents = SGAUColor(SGAUAccents[_selectedTheme], 0.18);
        material.emission.contents = SGAUColor(SGAUAccents[_selectedTheme], 0.95 - i * 0.2);
        material.lightingModelName = SCNLightingModelConstant;
        torus.firstMaterial = material;
        SCNNode *ring = [SCNNode nodeWithGeometry:torus];
        ring.eulerAngles = SCNVector3Make(0.55 + i * 0.42, 0.12 * i, i * 0.48);
        [_worldNode addChildNode:ring];
        [_rings addObject:ring];
    }

    _stars = [NSMutableArray array];
    for (NSUInteger i = 0; i < 64; i++) {
        CGFloat angle = (CGFloat)i * 2.39996323;
        CGFloat radius = 2.7 + (CGFloat)(i % 7) * 0.22;
        CGFloat z = -1.7 + (CGFloat)(i % 9) * 0.42;
        CGFloat x = cos(angle) * radius;
        CGFloat y = sin(angle) * radius * 0.72;
        CGFloat dot = 0.012 + (CGFloat)(i % 4) * 0.006;
        SCNSphere *sphere = [SCNSphere sphereWithRadius:dot];
        sphere.segmentCount = 6;
        SCNMaterial *starMaterial = [SCNMaterial material];
        starMaterial.diffuse.contents = UIColor.whiteColor;
        starMaterial.emission.contents = SGAUColor(SGAUAccents[_selectedTheme], 0.65);
        starMaterial.lightingModelName = SCNLightingModelConstant;
        sphere.firstMaterial = starMaterial;
        SCNNode *star = [SCNNode nodeWithGeometry:sphere];
        star.position = SCNVector3Make(x, y, z);
        [_worldNode addChildNode:star];
        [_stars addObject:star];
    }

    _sceneView.scene = _scene;
}

- (void)buildThemeCards {
    UILabel *heading = [UILabel new];
    heading.text = @"Choose your universe";
    heading.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    heading.textColor = UIColor.whiteColor;
    [_content addArrangedSubview:heading];

    UIStackView *left = [[UIStackView alloc] initWithFrame:CGRectZero];
    UIStackView *right = [[UIStackView alloc] initWithFrame:CGRectZero];
    left.axis = right.axis = UILayoutConstraintAxisVertical;
    left.spacing = right.spacing = 12;
    left.distribution = right.distribution = UIStackViewDistributionFillEqually;
    UIStackView *grid = [[UIStackView alloc] initWithArrangedSubviews:@[left, right]];
    grid.axis = UILayoutConstraintAxisHorizontal;
    grid.spacing = 12;
    grid.distribution = UIStackViewDistributionFillEqually;
    _cards = [NSMutableArray array];

    for (NSInteger i = 0; i < 4; i++) {
        SGAUThemeCard *card = [[SGAUThemeCard alloc] initWithTheme:i];
        card.translatesAutoresizingMaskIntoConstraints = NO;
        [card.heightAnchor constraintEqualToConstant:112].active = YES;
        card.selectedTheme = (i == _selectedTheme);
        [card refresh];
        [card addTarget:self action:@selector(themeCardTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_cards addObject:card];
        [(i % 2 == 0 ? left : right) addArrangedSubview:card];
    }
    [_content addArrangedSubview:grid];

    UILabel *note = [UILabel new];
    note.text = @"The 3D world uses Spotify's live audio output while this page is open and pauses rendering when you leave.";
    note.textColor = [UIColor colorWithWhite:1 alpha:0.48];
    note.font = [UIFont systemFontOfSize:11];
    note.numberOfLines = 0;
    [_content addArrangedSubview:note];
}

- (void)themeCardTapped:(SGAUThemeCard *)card {
    _selectedTheme = card.themeIndex;
    [NSUserDefaults.standardUserDefaults setInteger:_selectedTheme forKey:SGAUThemeKey];
    for (SGAUThemeCard *item in _cards) {
        item.selectedTheme = item == card;
        [item refresh];
    }
    UIColor *accent = SGAUColor(SGAUAccents[_selectedTheme], 1);
    UIColor *background = SGAUColor(SGAUBackgrounds[_selectedTheme], 1);
    _scene.background.contents = background;
    _sceneView.backgroundColor = background;
    SCNMaterial *coverMaterial = _albumNode.geometry.materials.firstObject;
    coverMaterial.emission.contents = [accent colorWithAlphaComponent:0.12];
    for (SCNNode *ring in _rings) {
        SCNMaterial *material = ring.geometry.firstMaterial;
        material.diffuse.contents = [accent colorWithAlphaComponent:0.18];
        material.emission.contents = accent;
    }
    for (SCNNode *star in _stars) {
        star.geometry.firstMaterial.emission.contents = [accent colorWithAlphaComponent:0.65];
    }
    for (SCNNode *node in _scene.rootNode.childNodes) {
        if (node.light.type == SCNLightTypeOmni) node.light.color = accent;
    }
    [self refreshMetadata];
}

- (void)refreshMetadata {
    NSDictionary *info = MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo ?: @{};
    NSString *title = [info[MPMediaItemPropertyTitle] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyTitle] : nil;
    NSString *artist = [info[MPMediaItemPropertyArtist] isKindOfClass:NSString.class] ? info[MPMediaItemPropertyArtist] : nil;
    if (title.length) _trackLabel.text = title;
    else _trackLabel.text = @"Play something in Spotify";
    if (artist.length) _artistLabel.text = artist;
    else _artistLabel.text = @"Your album artwork will appear here";

    id artwork = info[MPMediaItemPropertyArtwork];
    UIImage *image = nil;
    if ([artwork respondsToSelector:@selector(imageWithSize:)]) {
        image = [artwork imageWithSize:CGSizeMake(512, 512)];
    }
    if (image && _albumNode.geometry.materials.count) {
        SCNMaterial *material = _albumNode.geometry.materials.firstObject;
        material.diffuse.contents = image;
    } else if (_albumNode.geometry.materials.count) {
        _albumNode.geometry.firstMaterial.diffuse.contents = self.placeholderArtwork;
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIEdgeInsets safe = self.view.safeAreaInsets;
    UIEdgeInsets inset = UIEdgeInsetsMake(safe.top + 8, 0, safe.bottom + 12, 0);
    if (!UIEdgeInsetsEqualToEdgeInsets(_scroll.contentInset, inset)) {
        _scroll.contentInset = inset;
        _scroll.scrollIndicatorInsets = inset;
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!_spectrumHeld) {
        SGRSpectrumPrepare();
        SGRSpectrumAcquire();
        _spectrumHeld = YES;
    }
    _sceneView.rendersContinuously = !UIAccessibilityIsReduceMotionEnabled() &&
        !NSProcessInfo.processInfo.lowPowerModeEnabled;
    if (!_metadataTimer) {
        _metadataTimer = [NSTimer scheduledTimerWithTimeInterval:1.0 target:self
            selector:@selector(refreshMetadata) userInfo:nil repeats:YES];
    }
    [self refreshMetadata];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [_metadataTimer invalidate];
    _metadataTimer = nil;
    _sceneView.rendersContinuously = NO;
    if (_spectrumHeld) {
        SGRSpectrumRelease();
        _spectrumHeld = NO;
    }
}

- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time {
    float levels[SGRSpectrumBands];
    SGRSpectrumRead(levels);
    CGFloat bass = 0, mids = 0, highs = 0;
    for (NSUInteger i = 0; i < 5; i++) bass += fmaxf(0, fminf(1, (levels[i] + 62.0f) / 48.0f));
    for (NSUInteger i = 7; i < 15; i++) mids += fmaxf(0, fminf(1, (levels[i] + 62.0f) / 48.0f));
    for (NSUInteger i = 16; i < 24; i++) highs += fmaxf(0, fminf(1, (levels[i] + 62.0f) / 48.0f));
    bass /= 5.0; mids /= 8.0; highs /= 8.0;

    CFTimeInterval dt = _lastRenderTime > 0 ? MIN(0.05, MAX(0.001, time - _lastRenderTime)) : 1.0 / 30.0;
    _lastRenderTime = time;
    _bassEnvelope += (bass - _bassEnvelope) * (bass > _bassEnvelope ? 0.34 : 0.10);
    _midEnvelope += (mids - _midEnvelope) * (mids > _midEnvelope ? 0.24 : 0.08);
    _highEnvelope += (highs - _highEnvelope) * (highs > _highEnvelope ? 0.28 : 0.09);

    CGFloat pulse = 1.0 + _bassEnvelope * 0.20;
    _albumNode.scale = SCNVector3Make(pulse, pulse, 1.0 + _bassEnvelope * 0.12);
    _albumNode.eulerAngles = SCNVector3Make((float)(sin(time * 0.23) * 0.10 + _midEnvelope * 0.06),
        (float)(sin(time * 0.31) * 0.12), (float)(sin(time * 0.18) * 0.07));
    for (NSUInteger i = 0; i < _rings.count; i++) {
        SCNNode *ring = _rings[i];
        float direction = (i % 2 == 0) ? 1.0f : -1.0f;
        SCNVector3 angles = ring.eulerAngles;
        angles.z += (float)(dt * direction * (0.12 + _midEnvelope * 0.9 + i * 0.05));
        angles.x += (float)(dt * (0.04 + _highEnvelope * 0.28));
        ring.eulerAngles = angles;
        CGFloat scale = 1.0 + _bassEnvelope * (0.08 + i * 0.025);
        ring.scale = SCNVector3Make(scale, scale, 1);
    }
    _worldNode.eulerAngles = SCNVector3Make((float)(sin(time * 0.11) * 0.035),
        (float)(cos(time * 0.13) * 0.045), (float)(sin(time * 0.09) * 0.025));
    _cameraNode.position = SCNVector3Make((float)(sin(time * 0.17) * (0.10 + _midEnvelope * 0.10)),
        (float)(cos(time * 0.14) * (0.08 + _highEnvelope * 0.08)),
        (float)(9.2 - _bassEnvelope * 0.22));
    for (NSUInteger i = 0; i < _stars.count; i++) {
        SCNNode *star = _stars[i];
        CGFloat twinkle = 0.55 + 0.35 * sin(time * (0.7 + (i % 5) * 0.12) + i);
        star.opacity = twinkle + _highEnvelope * 0.18;
    }
}

- (void)dealloc {
    [_metadataTimer invalidate];
    if (_spectrumHeld) SGRSpectrumRelease();
    _sceneView.delegate = nil;
    _sceneView.rendersContinuously = NO;
}
@end

UIViewController *SGAlbumUniversePage(void) {
    return [[SGAlbumUniverseViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
}
