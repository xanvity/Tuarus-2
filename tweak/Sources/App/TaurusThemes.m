#import <QuartzCore/QuartzCore.h>
#import "Pages.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRAccent.h"
#import "Native/Appearance/Appearance.h"

static NSString *const kSGThemePresetKey = @"spotifyglass.theme.preset";
static NSString *const kSGThemeAtmosphereKey = @"spotifyglass.theme.atmosphere";
static NSString *const kSGThemeRestartNote = @"Your selected palette is applied throughout Taurus and Spotify. Restart Spotify to refresh every native surface.";

static NSString *const kSGThemeNames[] = {
    @"Taurus", @"Midnight Rain", @"Ocean Abyss", @"Christmas",
    @"Sunset", @"Custom", @"Cyberpunk", @"Deep Space"
};
static NSString *const kSGThemeDescriptions[] = {
    @"Signature green · graphite",
    @"Violet glow · midnight",
    @"Arctic cyan · deep ocean",
    @"Evergreen · winter red",
    @"Amber glow · warm shadows",
    @"Your own accent colour",
    @"Neon magenta · dark city",
    @"Starlight blue · cosmic black"
};
static const uint32_t kSGThemeBackgrounds[] = {
    0x101410, 0x0C0B18, 0x07141B, 0x160D10,
    0x17100A, 0x101010, 0x12091B, 0x080D1A
};
static const uint32_t kSGThemeAccents[] = {
    0x1ED760, 0x8B7CFF, 0x25C7E8, 0xF0525F,
    0xFF9B55, 0x1ED760, 0xD65CFF, 0x658CFF
};

static UIColor *SGThemeColor(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 255) / 255.0
                           green:((rgb >> 8) & 255) / 255.0
                            blue:(rgb & 255) / 255.0 alpha:1];
}
static NSInteger SGThemeSelected(void) {
    return MAX(0, MIN(7, SGInt(kSGThemePresetKey, 0)));
}
static UIColor *SGThemeAccentAt(NSInteger index) {
    if (index == 5) {
        UIColor *custom = SGRedesignedUIStored() ? SGRAccentColor() : SGAccentColor();
        return custom ?: SGThemeColor(0x1ED760);
    }
    return SGThemeColor(kSGThemeAccents[MAX(0, MIN(7, index))]);
}
static BOOL SGThemeAtmosphereOn(void) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:kSGThemeAtmosphereKey];
    return value ? [value boolValue] : YES;
}

@interface SGTaurusThemeCard : UIControl
@property(nonatomic) NSInteger themeIndex;
@property(nonatomic) BOOL selectedTheme;
@property(nonatomic) BOOL atmosphere;
@property(nonatomic,strong) CAGradientLayer *gradient;
@property(nonatomic,strong) CAGradientLayer *specular;
@property(nonatomic,strong) CAGradientLayer *rimGradient;
@property(nonatomic,strong) CAShapeLayer *rimMask;
@property(nonatomic,strong) UIView *orb;
@property(nonatomic,strong) UILabel *nameLabel;
@property(nonatomic,strong) UILabel *detailLabel;
@property(nonatomic,strong) UIImageView *check;
- (instancetype)initWithTheme:(NSInteger)index;
- (void)refresh;
@end

@implementation SGTaurusThemeCard
- (instancetype)initWithTheme:(NSInteger)index {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _themeIndex = index;
    self.layer.cornerRadius = 19;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.masksToBounds = YES;
    self.gradient = [CAGradientLayer layer];
    [self.layer insertSublayer:self.gradient atIndex:0];
    self.gradient.startPoint = CGPointMake(0, 0);
    self.gradient.endPoint = CGPointMake(1, 1);

    // A restrained top reflection and theme-tinted metallic rim give each theme
    // its own glass object without adding another expensive blur surface.
    self.specular = [CAGradientLayer layer];
    self.specular.startPoint = CGPointMake(0.5, 0);
    self.specular.endPoint = CGPointMake(0.5, 1);
    self.specular.locations = @[@0, @0.38, @1];
    self.specular.cornerRadius = 19;
    self.specular.masksToBounds = YES;
    [self.layer addSublayer:self.specular];

    self.rimGradient = [CAGradientLayer layer];
    self.rimGradient.startPoint = CGPointMake(0, 0);
    self.rimGradient.endPoint = CGPointMake(1, 1);
    self.rimMask = [CAShapeLayer layer];
    self.rimMask.fillColor = UIColor.clearColor.CGColor;
    self.rimMask.strokeColor = UIColor.whiteColor.CGColor;
    self.rimMask.lineWidth = 0.9;
    self.rimGradient.mask = self.rimMask;
    [self.layer addSublayer:self.rimGradient];

    self.orb = [UIView new];
    self.orb.userInteractionEnabled = NO;
    self.orb.layer.cornerRadius = 32;
    self.orb.layer.shadowRadius = 25;
    self.orb.layer.shadowOffset = CGSizeZero;
    [self addSubview:self.orb];
    self.nameLabel = [UILabel new];
    self.nameLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    self.nameLabel.textColor = UIColor.whiteColor;
    self.detailLabel = [UILabel new];
    self.detailLabel.font = [UIFont systemFontOfSize:10 weight:UIFontWeightMedium];
    self.detailLabel.textColor = [UIColor colorWithWhite:1 alpha:0.64];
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
    self.specular.frame = self.bounds;
    self.rimGradient.frame = self.bounds;
    self.rimMask.frame = self.bounds;
    self.rimMask.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(self.bounds, 0.5, 0.5) cornerRadius:18.5].CGPath;
    self.orb.frame = CGRectMake(CGRectGetWidth(self.bounds)-64, -8, 72, 72);
    self.nameLabel.frame = CGRectMake(13, CGRectGetHeight(self.bounds)-48, CGRectGetWidth(self.bounds)-26, 19);
    self.detailLabel.frame = CGRectMake(13, CGRectGetHeight(self.bounds)-28, CGRectGetWidth(self.bounds)-26, 15);
    self.check.frame = CGRectMake(CGRectGetWidth(self.bounds)-29, 12, 17, 17);
    self.orb.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:self.orb.bounds].CGPath;
}
- (void)refresh {
    UIColor *accent = SGThemeAccentAt(self.themeIndex);
    UIColor *background = SGThemeColor(kSGThemeBackgrounds[self.themeIndex]);
    NSArray *nextColors = @[
        (__bridge id)[background colorWithAlphaComponent:1].CGColor,
        (__bridge id)[accent colorWithAlphaComponent:0.25].CGColor,
        (__bridge id)background.CGColor
    ];
    NSArray *oldColors = self.gradient.colors;
    self.gradient.colors = nextColors;
    if (oldColors.count == nextColors.count && self.atmosphere && !UIAccessibilityIsReduceMotionEnabled() && UIView.areAnimationsEnabled) {
        CABasicAnimation *blend = [CABasicAnimation animationWithKeyPath:@"colors"];
        blend.fromValue = oldColors; blend.toValue = nextColors; blend.duration = 0.38;
        [self.gradient addAnimation:blend forKey:@"taurus.theme.cardBlend"];
    }
    self.gradient.locations = @[@0, @0.58, @1];
    self.specular.colors = @[
        (__bridge id)[UIColor colorWithWhite:1 alpha:self.selectedTheme ? 0.13 : 0.085].CGColor,
        (__bridge id)[UIColor colorWithWhite:1 alpha:0.018].CGColor,
        (__bridge id)UIColor.clearColor.CGColor
    ];
    self.rimGradient.colors = @[
        (__bridge id)[accent colorWithAlphaComponent:self.selectedTheme ? 0.78 : 0.38].CGColor,
        (__bridge id)[UIColor colorWithWhite:1 alpha:0.24].CGColor,
        (__bridge id)[accent colorWithAlphaComponent:0.16].CGColor
    ];
    self.orb.backgroundColor = [accent colorWithAlphaComponent:0.24];
    self.orb.layer.shadowColor = accent.CGColor;
    self.nameLabel.text = kSGThemeNames[self.themeIndex];
    self.detailLabel.text = kSGThemeDescriptions[self.themeIndex];
    self.check.hidden = !self.selectedTheme;
    self.layer.borderWidth = self.selectedTheme ? 1.7 : 0.8;
    self.layer.borderColor = (self.selectedTheme ? accent : [UIColor colorWithWhite:1 alpha:0.10]).CGColor;
    self.accessibilityLabel = [NSString stringWithFormat:@"%@ theme%@", kSGThemeNames[self.themeIndex], self.selectedTheme ? @", selected" : @""];
    self.accessibilityTraits = self.selectedTheme ? UIAccessibilityTraitButton | UIAccessibilityTraitSelected : UIAccessibilityTraitButton;
    [self.orb.layer removeAnimationForKey:@"taurus.theme.orbPulse"];
    if (self.atmosphere && !UIAccessibilityIsReduceMotionEnabled() && UIView.areAnimationsEnabled) {
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @0.48; pulse.toValue = @1.0;
        pulse.duration = 2.4; pulse.autoreverses = YES; pulse.repeatCount = HUGE_VALF;
        [self.orb.layer addAnimation:pulse forKey:@"taurus.theme.orbPulse"];
    }
}
@end

@interface SGTaurusThemesViewController : SGPage
@end

@implementation SGTaurusThemesViewController {
    UIScrollView *_scroll;
    UIStackView *_content;
    UIView *_hero;
    CAGradientLayer *_heroGradient;
    UIView *_heroGlow;
    UILabel *_heroName;
    UILabel *_heroSubtitle;
    UIStackView *_leftColumn;
    UIStackView *_rightColumn;
    UISwitch *_atmosphereSwitch;
    NSMutableArray<SGTaurusThemeCard *> *_cards;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Taurus Themes";
    self.tableView.scrollEnabled = NO;
    self.tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
    self.tableView.backgroundColor = UIColor.clearColor;
    self.tableView.showsVerticalScrollIndicator = NO;
    self.view.backgroundColor = SGPageBackground();

    _scroll = [UIScrollView new];
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;
    _scroll.alwaysBounceVertical = YES;
    _scroll.showsVerticalScrollIndicator = NO;
    [self.view addSubview:_scroll];
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [_scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
    ]];

    _content = [[UIStackView alloc] initWithFrame:CGRectZero];
    _content.translatesAutoresizingMaskIntoConstraints = NO;
    _content.axis = UILayoutConstraintAxisVertical;
    _content.spacing = 19;
    [_scroll addSubview:_content];
    [NSLayoutConstraint activateConstraints:@[
        [_content.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor constant:17],
        [_content.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor constant:-26],
        [_content.leadingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.leadingAnchor constant:17],
        [_content.trailingAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.trailingAnchor constant:-17]
    ]];

    [self buildHero];
    [self buildThemeGrid];
    [self buildAtmosphereControl];
    UILabel *note = [UILabel new];
    note.text = kSGThemeRestartNote;
    note.textColor = [UIColor colorWithWhite:1 alpha:0.48];
    note.font = [UIFont systemFontOfSize:11];
    note.numberOfLines = 0;
    [_content addArrangedSubview:note];
    [self refreshSelection];
}
- (void)buildHero {
    _hero = [UIView new];
    _hero.translatesAutoresizingMaskIntoConstraints = NO;
    _hero.layer.cornerRadius = 25;
    _hero.layer.cornerCurve = kCACornerCurveContinuous;
    _hero.layer.masksToBounds = YES;
    [_hero.heightAnchor constraintEqualToConstant:205].active = YES;
    _heroGradient = [CAGradientLayer layer];
    _heroGradient.startPoint = CGPointMake(0, 0);
    _heroGradient.endPoint = CGPointMake(1, 1);
    [_hero.layer insertSublayer:_heroGradient atIndex:0];
    _heroGlow = [UIView new];
    _heroGlow.userInteractionEnabled = NO;
    _heroGlow.layer.cornerRadius = 75;
    _heroGlow.layer.shadowRadius = 45;
    _heroGlow.layer.shadowOffset = CGSizeZero;
    [_hero addSubview:_heroGlow];

    UILabel *eyebrow = [UILabel new];
    eyebrow.text = @"TAURUS COLLECTION";
    eyebrow.font = [UIFont systemFontOfSize:9 weight:UIFontWeightBold];
    eyebrow.textColor = [UIColor colorWithWhite:1 alpha:0.64];
    eyebrow.attributedText = [[NSAttributedString alloc] initWithString:eyebrow.text attributes:@{NSKernAttributeName:@1.8, NSForegroundColorAttributeName:eyebrow.textColor}];
    _heroName = [UILabel new];
    _heroName.font = [UIFont systemFontOfSize:26 weight:UIFontWeightBold];
    _heroName.textColor = UIColor.whiteColor;
    _heroSubtitle = [UILabel new];
    _heroSubtitle.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    _heroSubtitle.textColor = [UIColor colorWithWhite:1 alpha:0.72];

    UIView *miniPlayer = [UIView new];
    miniPlayer.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    miniPlayer.layer.cornerRadius = 16;
    miniPlayer.layer.borderWidth = 0.7;
    miniPlayer.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.15].CGColor;
    UIView *art = [UIView new];
    art.layer.cornerRadius = 9;
    art.backgroundColor = [UIColor colorWithWhite:1 alpha:0.22];
    UIView *line1 = [UIView new], *line2 = [UIView new];
    line1.backgroundColor = UIColor.whiteColor; line1.alpha = 0.88;
    line2.backgroundColor = UIColor.whiteColor; line2.alpha = 0.38;
    for (UIView *line in @[line1,line2]) line.layer.cornerRadius = 3;
    UIView *play = [UIView new];
    play.backgroundColor = UIColor.whiteColor;
    play.layer.cornerRadius = 13;
    UIImageView *playIcon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"play.fill"]];
    playIcon.tintColor = UIColor.blackColor;
    playIcon.contentMode = UIViewContentModeScaleAspectFit;
    [play addSubview:playIcon];
    [miniPlayer addSubview:art]; [miniPlayer addSubview:line1]; [miniPlayer addSubview:line2]; [miniPlayer addSubview:play];
    miniPlayer.tag = 701; art.tag = 702; line1.tag = 703; line2.tag = 704; play.tag = 705; playIcon.tag = 706;
    for (UIView *v in @[eyebrow,_heroName,_heroSubtitle,miniPlayer]) { v.translatesAutoresizingMaskIntoConstraints = NO; [_hero addSubview:v]; }
    [NSLayoutConstraint activateConstraints:@[
        [eyebrow.topAnchor constraintEqualToAnchor:_hero.topAnchor constant:19],
        [eyebrow.leadingAnchor constraintEqualToAnchor:_hero.leadingAnchor constant:20],
        [_heroName.topAnchor constraintEqualToAnchor:eyebrow.bottomAnchor constant:8],
        [_heroName.leadingAnchor constraintEqualToAnchor:eyebrow.leadingAnchor],
        [_heroSubtitle.topAnchor constraintEqualToAnchor:_heroName.bottomAnchor constant:3],
        [_heroSubtitle.leadingAnchor constraintEqualToAnchor:eyebrow.leadingAnchor],
        [miniPlayer.leadingAnchor constraintEqualToAnchor:_hero.leadingAnchor constant:18],
        [miniPlayer.trailingAnchor constraintEqualToAnchor:_hero.trailingAnchor constant:-18],
        [miniPlayer.bottomAnchor constraintEqualToAnchor:_hero.bottomAnchor constant:-15],
        [miniPlayer.heightAnchor constraintEqualToConstant:56]
    ]];
    [NSLayoutConstraint activateConstraints:@[
        [art.leadingAnchor constraintEqualToAnchor:miniPlayer.leadingAnchor constant:9],
        [art.centerYAnchor constraintEqualToAnchor:miniPlayer.centerYAnchor],
        [art.widthAnchor constraintEqualToConstant:38], [art.heightAnchor constraintEqualToConstant:38],
        [line1.leadingAnchor constraintEqualToAnchor:art.trailingAnchor constant:10],
        [line1.topAnchor constraintEqualToAnchor:miniPlayer.topAnchor constant:17],
        [line1.widthAnchor constraintEqualToConstant:72], [line1.heightAnchor constraintEqualToConstant:6],
        [line2.leadingAnchor constraintEqualToAnchor:line1.leadingAnchor],
        [line2.topAnchor constraintEqualToAnchor:line1.bottomAnchor constant:6],
        [line2.widthAnchor constraintEqualToConstant:48], [line2.heightAnchor constraintEqualToConstant:4],
        [play.trailingAnchor constraintEqualToAnchor:miniPlayer.trailingAnchor constant:-10],
        [play.centerYAnchor constraintEqualToAnchor:miniPlayer.centerYAnchor],
        [play.widthAnchor constraintEqualToConstant:28], [play.heightAnchor constraintEqualToConstant:28],
        [playIcon.centerXAnchor constraintEqualToAnchor:play.centerXAnchor],
        [playIcon.centerYAnchor constraintEqualToAnchor:play.centerYAnchor],
        [playIcon.widthAnchor constraintEqualToConstant:10], [playIcon.heightAnchor constraintEqualToConstant:10]
    ]];
    [_content addArrangedSubview:_hero];
}
- (void)buildThemeGrid {
    UILabel *heading = [UILabel new];
    heading.text = @"Choose your atmosphere";
    heading.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    heading.textColor = UIColor.whiteColor;
    [_content addArrangedSubview:heading];

    _leftColumn = [[UIStackView alloc] initWithFrame:CGRectZero];
    _rightColumn = [[UIStackView alloc] initWithFrame:CGRectZero];
    _leftColumn.axis = _rightColumn.axis = UILayoutConstraintAxisVertical;
    _leftColumn.spacing = _rightColumn.spacing = 12;
    _leftColumn.distribution = _rightColumn.distribution = UIStackViewDistributionFillEqually;
    UIStackView *grid = [[UIStackView alloc] initWithArrangedSubviews:@[_leftColumn,_rightColumn]];
    grid.axis = UILayoutConstraintAxisHorizontal;
    grid.spacing = 12;
    grid.alignment = UIStackViewAlignmentFill;
    grid.distribution = UIStackViewDistributionFillEqually;
    _cards = [NSMutableArray array];
    for (NSInteger i = 0; i < 8; i++) {
        SGTaurusThemeCard *card = [[SGTaurusThemeCard alloc] initWithTheme:i];
        card.translatesAutoresizingMaskIntoConstraints = NO;
        [card.heightAnchor constraintEqualToConstant:116].active = YES;
        card.atmosphere = SGThemeAtmosphereOn();
        [card addTarget:self action:@selector(themeCardTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_cards addObject:card];
        [(i % 2 == 0 ? _leftColumn : _rightColumn) addArrangedSubview:card];
    }
    [_content addArrangedSubview:grid];
}
- (void)buildAtmosphereControl {
    UIView *panel = [UIView new];
    panel.backgroundColor = [UIColor colorWithWhite:1 alpha:0.055];
    panel.layer.cornerRadius = 17;
    panel.layer.borderWidth = 0.7;
    panel.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.09].CGColor;
    UILabel *title = [UILabel new];
    title.text = @"Animated atmosphere";
    title.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    title.textColor = UIColor.whiteColor;
    UILabel *subtitle = [UILabel new];
    subtitle.text = @"Animate the live preview and the glow on each theme card";
    subtitle.font = [UIFont systemFontOfSize:10];
    subtitle.textColor = [UIColor colorWithWhite:1 alpha:0.55];
    subtitle.numberOfLines = 2;
    _atmosphereSwitch = [UISwitch new];
    _atmosphereSwitch.on = SGThemeAtmosphereOn();
    _atmosphereSwitch.onTintColor = SGGreen();
    [_atmosphereSwitch addTarget:self action:@selector(atmosphereChanged:) forControlEvents:UIControlEventValueChanged];
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[title,subtitle]];
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 4;
    labels.translatesAutoresizingMaskIntoConstraints = NO;
    _atmosphereSwitch.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:labels]; [panel addSubview:_atmosphereSwitch];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [panel.heightAnchor constraintGreaterThanOrEqualToConstant:78],
        [labels.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:15],
        [labels.centerYAnchor constraintEqualToAnchor:panel.centerYAnchor],
        [labels.trailingAnchor constraintLessThanOrEqualToAnchor:_atmosphereSwitch.leadingAnchor constant:-10],
        [_atmosphereSwitch.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-14],
        [_atmosphereSwitch.centerYAnchor constraintEqualToAnchor:panel.centerYAnchor]
    ]];
    [_content addArrangedSubview:panel];
}
- (void)layoutHero {
    _heroGradient.frame = _hero.bounds;
    _heroGlow.frame = CGRectMake(CGRectGetWidth(_hero.bounds)-100, -15, 145, 145);
    _heroGlow.layer.shadowPath = [UIBezierPath bezierPathWithOvalInRect:_heroGlow.bounds].CGPath;

}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self layoutHero];
}
- (void)themeCardTapped:(SGTaurusThemeCard *)card {
    SGSetInt(kSGThemePresetKey, card.themeIndex);
    [NSNotificationCenter.defaultCenter postNotificationName:@"spotifyglass.playerTitleColor.didChange" object:nil];
    [self refreshSelection];
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback prepare]; [feedback impactOccurred];
}
- (void)atmosphereChanged:(UISwitch *)sender {
    [NSUserDefaults.standardUserDefaults setBool:sender.isOn forKey:kSGThemeAtmosphereKey];
    for (SGTaurusThemeCard *card in _cards) {
        card.atmosphere = sender.isOn;
        [card refresh];
    }
    [self refreshSelection];
}
- (void)refreshSelection {
    NSInteger selected = SGThemeSelected();
    UIColor *accent = SGThemeAccentAt(selected);
    UIColor *background = SGThemeColor(kSGThemeBackgrounds[selected]);
    _atmosphereSwitch.onTintColor = accent;
    _heroName.text = kSGThemeNames[selected];
    _heroSubtitle.text = kSGThemeDescriptions[selected];
    _hero.backgroundColor = background;
    NSArray *nextHeroColors = @[
        (__bridge id)[background colorWithAlphaComponent:1].CGColor,
        (__bridge id)[accent colorWithAlphaComponent:0.28].CGColor,
        (__bridge id)background.CGColor
    ];
    NSArray *oldHeroColors = _heroGradient.colors;
    _heroGradient.colors = nextHeroColors;
    if (oldHeroColors.count == nextHeroColors.count && SGThemeAtmosphereOn() && !UIAccessibilityIsReduceMotionEnabled() && UIView.areAnimationsEnabled) {
        CABasicAnimation *blend = [CABasicAnimation animationWithKeyPath:@"colors"];
        blend.fromValue = oldHeroColors; blend.toValue = nextHeroColors; blend.duration = 0.48;
        [_heroGradient addAnimation:blend forKey:@"taurus.theme.heroBlend"];
    }
    UIView *previewArt = [_hero viewWithTag:702];
    UIView *previewLine = [_hero viewWithTag:703];
    previewArt.backgroundColor = [accent colorWithAlphaComponent:0.88];
    previewLine.backgroundColor = accent;
    _heroGlow.backgroundColor = [accent colorWithAlphaComponent:0.25];
    _heroGlow.layer.shadowColor = accent.CGColor;
    for (SGTaurusThemeCard *card in _cards) {
        card.selectedTheme = card.themeIndex == selected;
        [card refresh];
    }
    if (SGThemeAtmosphereOn() && !UIAccessibilityIsReduceMotionEnabled() && UIView.areAnimationsEnabled) {
        CABasicAnimation *breathe = [CABasicAnimation animationWithKeyPath:@"shadowOpacity"];
        breathe.fromValue = @0.25; breathe.toValue = @0.75;
        breathe.duration = 2.6; breathe.autoreverses = YES; breathe.repeatCount = HUGE_VALF;
        [_heroGlow.layer removeAnimationForKey:@"taurus.theme.heroBreathe"];
        [_heroGlow.layer addAnimation:breathe forKey:@"taurus.theme.heroBreathe"];
    } else {
        [_heroGlow.layer removeAnimationForKey:@"taurus.theme.heroBreathe"];
    }
    if (!UIAccessibilityIsReduceMotionEnabled() && UIView.areAnimationsEnabled) {
        UIViewPropertyAnimator *transition = [[UIViewPropertyAnimator alloc] initWithDuration:0.34 dampingRatio:0.82 animations:^{
            _hero.transform = CGAffineTransformMakeScale(1.0, 1.0);
        }];
        _hero.transform = CGAffineTransformMakeScale(0.985, 0.985);
        [transition startAnimation];
    }
}
@end

UIViewController *SGTaurusThemesPage(void) {
    return [[SGTaurusThemesViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
}
