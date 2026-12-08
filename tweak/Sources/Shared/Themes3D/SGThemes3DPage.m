#import "SGThemes3DPage.h"
#import "SGTheme3DOverlay.h"
#import <QuartzCore/QuartzCore.h>

static NSString *const kSG3DThemeEnabledKey = @"com.spotifyglass.taurus.theme3d.enabled";
static NSString *const kSG3DThemeSelectedKey = @"com.spotifyglass.taurus.theme3d.selected";
static NSString *const kSG3DThemeCellID = @"SGTaurusThemeCard";

static UIImage *SGThemeParticleImage(void) {
    static UIImage *image;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        UIGraphicsBeginImageContextWithOptions(CGSizeMake(24, 24), NO, 0);
        NSString *glyph = @"✦";
        [glyph drawInRect:CGRectMake(0, 0, 24, 24)
           withAttributes:@{NSFontAttributeName:[UIFont systemFontOfSize:21 weight:UIFontWeightSemibold],
                            NSForegroundColorAttributeName:UIColor.whiteColor}];
        image = UIGraphicsGetImageFromCurrentImageContext();
        UIGraphicsEndImageContext();
    });
    return image;
}

@interface SGTaurusThemeCard : UICollectionViewCell
@property (nonatomic, strong) CAGradientLayer *gradient;
@property (nonatomic, strong) CAEmitterLayer *emitter;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIImageView *checkView;
@property (nonatomic, strong) UIView *selectionRing;
@property (nonatomic, strong) UIColor *themeAccent;
@property (nonatomic, strong) UIColor *themeSecondary;
@end

@implementation SGTaurusThemeCard
- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.contentView.backgroundColor = [UIColor colorWithWhite:0.075 alpha:1];
    self.contentView.layer.cornerRadius = 20;
    self.contentView.layer.cornerCurve = kCACornerCurveContinuous;
    self.contentView.layer.masksToBounds = YES;

    _gradient = [CAGradientLayer layer];
    _gradient.startPoint = CGPointMake(0, 0);
    _gradient.endPoint = CGPointMake(1, 1);
    _gradient.opacity = 0.9;
    [self.contentView.layer addSublayer:_gradient];

    _emitter = [CAEmitterLayer layer];
    _emitter.emitterShape = kCAEmitterLayerLine;
    _emitter.renderMode = kCAEmitterLayerOldestFirst;
    _emitter.emitterMode = kCAEmitterLayerSurface;
    _emitter.birthRate = 1;
    CAEmitterCell *particle = [CAEmitterCell emitterCell];
    particle.contents = (__bridge id)SGThemeParticleImage().CGImage;
    particle.birthRate = 2.2;
    particle.lifetime = 3.8;
    particle.lifetimeRange = 1.2;
    particle.velocity = 22;
    particle.velocityRange = 18;
    particle.yAcceleration = 8;
    particle.scale = 0.28;
    particle.scaleRange = 0.20;
    particle.alphaSpeed = -0.22;
    _emitter.emitterCells = @[particle];
    [self.contentView.layer addSublayer:_emitter];

    _selectionRing = [UIView new];
    _selectionRing.userInteractionEnabled = NO;
    _selectionRing.layer.cornerRadius = 20;
    _selectionRing.layer.borderWidth = 1.5;
    _selectionRing.backgroundColor = UIColor.clearColor;
    [self.contentView addSubview:_selectionRing];

    _nameLabel = [UILabel new];
    _nameLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightBold];
    _nameLabel.textColor = UIColor.whiteColor;
    _nameLabel.numberOfLines = 2;
    [self.contentView addSubview:_nameLabel];

    _detailLabel = [UILabel new];
    _detailLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    _detailLabel.textColor = [UIColor colorWithWhite:0.84 alpha:0.88];
    [self.contentView addSubview:_detailLabel];

    _checkView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.circle.fill"]];
    _checkView.contentMode = UIViewContentModeScaleAspectFit;
    [self.contentView addSubview:_checkView];
    return self;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    self.gradient.frame = self.contentView.bounds;
    self.emitter.frame = self.contentView.bounds;
    self.emitter.emitterPosition = CGPointMake(CGRectGetMidX(self.contentView.bounds), -4);
    self.emitter.emitterSize = CGSizeMake(self.contentView.bounds.size.width, 2);
    self.selectionRing.frame = self.contentView.bounds;
    self.nameLabel.frame = CGRectMake(14, self.contentView.bounds.size.height - 57, self.contentView.bounds.size.width - 54, 38);
    self.detailLabel.frame = CGRectMake(14, self.contentView.bounds.size.height - 23, self.contentView.bounds.size.width - 26, 15);
    self.checkView.frame = CGRectMake(self.contentView.bounds.size.width - 31, 12, 19, 19);
}
- (void)configureName:(NSString *)name selected:(BOOL)selected {
    UIColor *accent = [SGTheme3DOverlay accentColorForThemeNamed:name];
    UIColor *secondary = [SGTheme3DOverlay secondaryColorForThemeNamed:name];
    self.themeAccent = accent;
    self.themeSecondary = secondary;
    self.nameLabel.text = name;
    self.detailLabel.text = selected ? @"CURRENT THEME" : @"TAP TO APPLY";
    self.gradient.colors = @[
        (__bridge id)[accent colorWithAlphaComponent:0.44].CGColor,
        (__bridge id)[secondary colorWithAlphaComponent:0.20].CGColor,
        (__bridge id)[UIColor colorWithWhite:0.055 alpha:1].CGColor
    ];
    self.selectionRing.layer.borderColor = selected ? accent.CGColor : [UIColor colorWithWhite:1 alpha:0.08].CGColor;
    self.selectionRing.backgroundColor = selected ? [accent colorWithAlphaComponent:0.055] : UIColor.clearColor;
    self.checkView.tintColor = accent;
    self.checkView.hidden = !selected;
    self.detailLabel.textColor = selected ? accent : [UIColor colorWithWhite:0.78 alpha:0.8];
    for (CAEmitterCell *cell in self.emitter.emitterCells) {
        cell.color = [accent colorWithAlphaComponent:0.9].CGColor;
    }
}
@end

@interface SGThemes3DPageViewController () <UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIView *contentView;
@property (nonatomic, strong) UIView *heroView;
@property (nonatomic, strong) CAGradientLayer *heroGradient;
@property (nonatomic, strong) CAEmitterLayer *heroEmitter;
@property (nonatomic, strong) UILabel *heroEyebrow;
@property (nonatomic, strong) UILabel *heroTitle;
@property (nonatomic, strong) UILabel *heroSubtitle;
@property (nonatomic, strong) UISwitch *themeSwitch;
@property (nonatomic, strong) UILabel *toggleLabel;
@property (nonatomic, strong) UICollectionView *collectionView;
@property (nonatomic, strong) NSArray<NSString *> *themes;
@property (nonatomic, copy) NSString *selectedTheme;
@property (nonatomic, assign) BOOL themeEnabled;
@end

@implementation SGThemes3DPageViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Taurus Themes";
    self.view.backgroundColor = UIColor.blackColor;
    if (@available(iOS 13.0, *)) self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    self.themes = [SGTheme3DOverlay availableThemeNames] ?: @[];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    self.themeEnabled = [defaults boolForKey:kSG3DThemeEnabledKey];
    self.selectedTheme = [defaults stringForKey:kSG3DThemeSelectedKey] ?: (self.themes.firstObject ?: @"Christmas");

    self.scrollView = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    self.scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.scrollView.alwaysBounceVertical = YES;
    self.scrollView.showsVerticalScrollIndicator = NO;
    [self.view addSubview:self.scrollView];

    self.contentView = [UIView new];
    [self.scrollView addSubview:self.contentView];

    [self buildHero];
    [self buildThemeGrid];
    [self refreshThemeAppearance];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = self.view.bounds.size.width;
    CGFloat side = 20;
    self.contentView.frame = CGRectMake(0, 0, width, 1);
    self.heroView.frame = CGRectMake(side, 18, width - side * 2, 218);
    self.heroEyebrow.frame = CGRectMake(18, 22, width - side * 2 - 36, 16);
    self.heroTitle.frame = CGRectMake(18, 51, width - side * 2 - 36, 42);
    self.heroSubtitle.frame = CGRectMake(18, 98, width - side * 2 - 36, 36);
    self.toggleLabel.frame = CGRectMake(18, 169, 180, 28);
    self.themeSwitch.frame = CGRectMake(width - side * 2 - 72, 164, 52, 32);
    self.heroGradient.frame = self.heroView.bounds;
    self.heroEmitter.frame = self.heroView.bounds;
    self.heroEmitter.emitterPosition = CGPointMake(CGRectGetMidX(self.heroView.bounds), -5);
    self.heroEmitter.emitterSize = CGSizeMake(self.heroView.bounds.size.width, 2);
    CGFloat gridY = CGRectGetMaxY(self.heroView.frame) + 28;
    CGFloat gridWidth = width - side * 2;
    self.collectionView.frame = CGRectMake(side, gridY, gridWidth, 1);
    [self.collectionView.collectionViewLayout invalidateLayout];
    [self.collectionView layoutIfNeeded];
    CGFloat gridHeight = self.collectionView.collectionViewLayout.collectionViewContentSize.height;
    self.collectionView.frame = CGRectMake(side, gridY, gridWidth, gridHeight);
    CGFloat total = CGRectGetMaxY(self.collectionView.frame) + 28;
    self.contentView.frame = CGRectMake(0, 0, width, total);
    self.scrollView.contentSize = CGSizeMake(width, total + 12);
}
- (void)buildHero {
    self.heroView = [UIView new];
    self.heroView.layer.cornerRadius = 26;
    self.heroView.layer.cornerCurve = kCACornerCurveContinuous;
    self.heroView.layer.masksToBounds = YES;
    self.heroView.backgroundColor = [UIColor colorWithWhite:0.08 alpha:1];
    [self.contentView addSubview:self.heroView];

    self.heroGradient = [CAGradientLayer layer];
    self.heroGradient.startPoint = CGPointMake(0, 0);
    self.heroGradient.endPoint = CGPointMake(1, 1);
    [self.heroView.layer addSublayer:self.heroGradient];

    // A gentle opacity pulse keeps the ambient motion subtle and battery-friendly.
    CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
    pulse.fromValue = @0.72;
    pulse.toValue = @1.0;
    pulse.duration = 4.8;
    pulse.autoreverses = YES;
    pulse.repeatCount = HUGE_VALF;
    [self.heroGradient addAnimation:pulse forKey:@"taurus.theme.glow"];

    self.heroEmitter = [CAEmitterLayer layer];
    self.heroEmitter.emitterShape = kCAEmitterLayerLine;
    self.heroEmitter.renderMode = kCAEmitterLayerOldestFirst;
    CAEmitterCell *cell = [CAEmitterCell emitterCell];
    cell.contents = (__bridge id)SGThemeParticleImage().CGImage;
    cell.birthRate = 4;
    cell.lifetime = 5;
    cell.lifetimeRange = 1;
    cell.velocity = 28;
    cell.velocityRange = 20;
    cell.yAcceleration = 10;
    cell.scale = 0.38;
    cell.scaleRange = 0.22;
    cell.alphaSpeed = -0.16;
    self.heroEmitter.emitterCells = @[cell];
    [self.heroView.layer addSublayer:self.heroEmitter];

    self.heroEyebrow = [UILabel new];
    self.heroEyebrow.text = @"TAURUS  /  ATMOSPHERE";
    self.heroEyebrow.font = [UIFont systemFontOfSize:10 weight:UIFontWeightBold];
    self.heroEyebrow.textColor = [UIColor colorWithWhite:1 alpha:0.72];
    self.heroEyebrow.layer.zPosition = 3;
    [self.heroView addSubview:self.heroEyebrow];

    self.heroTitle = [UILabel new];
    self.heroTitle.font = [UIFont systemFontOfSize:31 weight:UIFontWeightHeavy];
    self.heroTitle.textColor = [SGTheme3DOverlay accentColorForThemeNamed:self.selectedTheme];
    self.heroTitle.layer.zPosition = 3;
    [self.heroView addSubview:self.heroTitle];

    self.heroSubtitle = [UILabel new];
    self.heroSubtitle.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    self.heroSubtitle.textColor = [UIColor colorWithWhite:1 alpha:0.72];
    self.heroSubtitle.text = @"A little atmosphere, everywhere you listen.";
    self.heroSubtitle.layer.zPosition = 3;
    [self.heroView addSubview:self.heroSubtitle];

    self.toggleLabel = [UILabel new];
    self.toggleLabel.text = @"Ambient particles";
    self.toggleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    self.toggleLabel.textColor = UIColor.whiteColor;
    self.toggleLabel.layer.zPosition = 3;
    [self.heroView addSubview:self.toggleLabel];

    self.themeSwitch = [UISwitch new];
    self.themeSwitch.layer.zPosition = 3;
    [self.themeSwitch addTarget:self action:@selector(toggleChanged:) forControlEvents:UIControlEventValueChanged];
    [self.heroView addSubview:self.themeSwitch];

}
- (void)buildThemeGrid {
    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.minimumInteritemSpacing = 10;
    layout.minimumLineSpacing = 10;
    self.collectionView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    self.collectionView.backgroundColor = UIColor.clearColor;
    self.collectionView.scrollEnabled = NO;
    self.collectionView.dataSource = self;
    self.collectionView.delegate = self;
    [self.collectionView registerClass:SGTaurusThemeCard.class forCellWithReuseIdentifier:kSG3DThemeCellID];
    [self.contentView addSubview:self.collectionView];
}
- (void)refreshThemeAppearance {
    UIColor *accent = [SGTheme3DOverlay accentColorForThemeNamed:self.selectedTheme];
    UIColor *secondary = [SGTheme3DOverlay secondaryColorForThemeNamed:self.selectedTheme];
    self.navigationController.navigationBar.tintColor = accent;
    self.heroGradient.colors = @[
        (__bridge id)[accent colorWithAlphaComponent:0.62].CGColor,
        (__bridge id)[secondary colorWithAlphaComponent:0.30].CGColor,
        (__bridge id)[UIColor colorWithWhite:0.035 alpha:1].CGColor
    ];
    self.heroTitle.text = @"Taurus";
    self.heroTitle.textColor = accent;
    self.themeSwitch.onTintColor = accent;
    [self.themeSwitch setOn:self.themeEnabled animated:YES];
    for (CAEmitterCell *cell in self.heroEmitter.emitterCells) cell.color = [accent colorWithAlphaComponent:0.95].CGColor;
    [self.collectionView reloadData];
    [self.view setNeedsLayout];
}
- (void)toggleChanged:(UISwitch *)sender {
    self.themeEnabled = sender.isOn;
    [NSUserDefaults.standardUserDefaults setBool:self.themeEnabled forKey:kSG3DThemeEnabledKey];
    if (self.themeEnabled) [SGThemes3DMenu attachOverlayToKeyWindow];
    else [SGThemes3DMenu detachOverlayFromKeyWindow];
}
- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return (NSInteger)self.themes.count;
}
- (__kindof UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    SGTaurusThemeCard *cell = [collectionView dequeueReusableCellWithReuseIdentifier:kSG3DThemeCellID forIndexPath:indexPath];
    if ((NSUInteger)indexPath.item < self.themes.count) {
        NSString *name = self.themes[(NSUInteger)indexPath.item];
        [cell configureName:name selected:[name isEqualToString:self.selectedTheme]];
    }
    return cell;
}
- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)indexPath {
    CGFloat width = (collectionView.bounds.size.width - 10) / 2.0;
    return CGSizeMake(floor(width), 132);
}
- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath {
    if ((NSUInteger)indexPath.item >= self.themes.count) return;
    self.selectedTheme = self.themes[(NSUInteger)indexPath.item];
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:self.selectedTheme forKey:kSG3DThemeSelectedKey];
    if (!self.themeEnabled) {
        self.themeEnabled = YES;
        [defaults setBool:YES forKey:kSG3DThemeEnabledKey];
    }
    [self refreshThemeAppearance];
    [SGThemes3DMenu attachOverlayToKeyWindow];
}
@end

@implementation SGThemes3DMenu
+ (UIViewController *)makePageViewController { return [SGThemes3DPageViewController new]; }
+ (void)sg_runOnMain:(dispatch_block_t)block {
    if (!block) return;
    if (NSThread.isMainThread) block();
    else dispatch_async(dispatch_get_main_queue(), block);
}
+ (nullable UIWindow *)findBestTargetWindow {
    UIWindow *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        BOOL active = ws.activationState == UISceneActivationStateForegroundActive;
        for (UIWindow *win in ws.windows) {
            if (win.hidden || win.alpha <= 0.01) continue;
            if (active && win.isKeyWindow) return win;
            if (!fallback) fallback = win;
        }
    }
    return fallback;
}
+ (void)attachOverlayToKeyWindow {
    [self sg_runOnMain:^{
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        BOOL enabled = [defaults boolForKey:kSG3DThemeEnabledKey];
        NSString *theme = [defaults stringForKey:kSG3DThemeSelectedKey] ?: @"Christmas";
        UIWindow *window = [self findBestTargetWindow];
        if (window) [SGTheme3DOverlay applyThemeNamed:theme toView:window enabled:enabled];
    }];
}
+ (void)detachOverlayFromKeyWindow {
    [self sg_runOnMain:^{
        UIWindow *window = [self findBestTargetWindow];
        if (window) [SGTheme3DOverlay removeFromView:window];
    }];
}
@end
