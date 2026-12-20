#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

static NSString * const kSGChristmasGiveawayLastShownDay = @"com.taurus2.christmasGiveaway.lastShownDay.v3";
static NSString * const kSGChristmasGiveawayURL = @"https://discord.gg/KKVrbtSQXE";
static const NSInteger kSGChristmasGiveawayOverlayTag = 0x54425559;
static NSString * const kSGOnboardingCompletedKey = @"com.taurus2.onboarding.completed.v2";

static UIColor *SGChristmasColor(CGFloat r, CGFloat g, CGFloat b) {
    return [UIColor colorWithRed:r green:g blue:b alpha:1.0];
}

static UIWindow *SGChristmasActiveWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow && !window.hidden && window.alpha > 0.01) return window;
        }
    }
    return nil;
}

static NSString *SGChristmasTodayKey(void) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = NSTimeZone.localTimeZone;
    formatter.dateFormat = @"yyyy-MM-dd";
    return [formatter stringFromDate:NSDate.date];
}

static UIImage *SGChristmasSnowflakeImage(void) {
    CGSize size = CGSizeMake(12, 12);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(context, UIColor.whiteColor.CGColor);
    CGContextFillEllipseInRect(context, CGRectMake(3, 3, 6, 6));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

@interface SGChristmasGiveawayView : UIView
@property (nonatomic, strong) UIView *card;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIStackView *contentStack;
@property (nonatomic, strong) CAEmitterLayer *snowLayer;
@property (nonatomic, strong) CAGradientLayer *heroGradient;
@end

@implementation SGChristmasGiveawayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.82];
        self.alpha = 0;
        [self buildSnow];
        [self buildCard];
    }
    return self;
}

- (UILabel *)label:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color alignment:(NSTextAlignment)alignment {
    UILabel *label = [UILabel new];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = 0;
    label.textAlignment = alignment;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.82;
    return label;
}

- (void)styleEyebrow:(UILabel *)label {
    label.attributedText = [[NSAttributedString alloc] initWithString:label.text ?: @"" attributes:@{
        NSFontAttributeName:[UIFont systemFontOfSize:9 weight:UIFontWeightBold],
        NSKernAttributeName:@1.8,
        NSForegroundColorAttributeName:SGChristmasColor(0.82, 0.78, 0.58)
    }];
}

- (UIView *)makePrizeRowWithSymbol:(NSString *)symbol title:(NSString *)title detail:(NSString *)detail {
    UIView *row = [UIView new];
    row.translatesAutoresizingMaskIntoConstraints = NO;
    row.backgroundColor = UIColor.clearColor;
    row.layer.cornerRadius = 0;

    row.layer.borderWidth = 0;


    UIView *iconPlate = [UIView new];
    iconPlate.translatesAutoresizingMaskIntoConstraints = NO;
    iconPlate.backgroundColor = [UIColor colorWithRed:0.72 green:0.62 blue:0.34 alpha:0.12];
    iconPlate.layer.cornerRadius = 13;
    iconPlate.layer.cornerCurve = kCACornerCurveContinuous;
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    icon.tintColor = SGChristmasColor(0.88, 0.76, 0.48);
    icon.contentMode = UIViewContentModeScaleAspectFit;
    [iconPlate addSubview:icon];
    [row addSubview:iconPlate];

    UILabel *heading = [self label:title size:13 weight:UIFontWeightSemibold color:SGChristmasColor(0.95, 0.94, 0.87) alignment:NSTextAlignmentLeft];
    UILabel *caption = [self label:detail size:11 weight:UIFontWeightRegular color:SGChristmasColor(0.66, 0.72, 0.67) alignment:NSTextAlignmentLeft];
    UIStackView *labels = [[UIStackView alloc] initWithArrangedSubviews:@[heading, caption]];
    labels.translatesAutoresizingMaskIntoConstraints = NO;
    labels.axis = UILayoutConstraintAxisVertical;
    labels.spacing = 3;
    [row addSubview:labels];

    [NSLayoutConstraint activateConstraints:@[
        [row.heightAnchor constraintGreaterThanOrEqualToConstant:60],
        [iconPlate.leadingAnchor constraintEqualToAnchor:row.leadingAnchor constant:12],
        [iconPlate.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [iconPlate.widthAnchor constraintEqualToConstant:42],
        [iconPlate.heightAnchor constraintEqualToConstant:42],
        [icon.centerXAnchor constraintEqualToAnchor:iconPlate.centerXAnchor],
        [icon.centerYAnchor constraintEqualToAnchor:iconPlate.centerYAnchor],
        [icon.widthAnchor constraintEqualToConstant:19],
        [icon.heightAnchor constraintEqualToConstant:19],
        [labels.leadingAnchor constraintEqualToAnchor:iconPlate.trailingAnchor constant:12],
        [labels.trailingAnchor constraintEqualToAnchor:row.trailingAnchor constant:-12],
        [labels.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
        [labels.topAnchor constraintGreaterThanOrEqualToAnchor:row.topAnchor constant:10],
        [labels.bottomAnchor constraintLessThanOrEqualToAnchor:row.bottomAnchor constant:-10]
    ]];
    return row;
}

- (UIView *)makeHero {
    UIView *hero = [UIView new];
    hero.translatesAutoresizingMaskIntoConstraints = NO;
    hero.clipsToBounds = YES;
    hero.layer.cornerRadius = 20;
    hero.layer.cornerCurve = kCACornerCurveContinuous;

    self.heroGradient = [CAGradientLayer layer];
    self.heroGradient.colors = @[
        (id)SGChristmasColor(0.16, 0.28, 0.21).CGColor,
        (id)SGChristmasColor(0.07, 0.15, 0.12).CGColor,
        (id)SGChristmasColor(0.08, 0.11, 0.10).CGColor
    ];
    self.heroGradient.startPoint = CGPointMake(0.0, 0.0);
    self.heroGradient.endPoint = CGPointMake(1.0, 1.0);
    [hero.layer insertSublayer:self.heroGradient atIndex:0];

    UIView *orb = [UIView new];
    orb.translatesAutoresizingMaskIntoConstraints = NO;
    orb.backgroundColor = [UIColor colorWithRed:0.83 green:0.70 blue:0.39 alpha:0.10];
    orb.layer.cornerRadius = 90;
    [hero addSubview:orb];

    UILabel *eyebrow = [self label:@"TAURUS 2  /  COMMUNITY EVENT" size:9 weight:UIFontWeightBold color:SGChristmasColor(0.82, 0.78, 0.58) alignment:NSTextAlignmentCenter];
    [self styleEyebrow:eyebrow];
    [hero addSubview:eyebrow];

    UIImageView *gift = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"gift.fill"]];
    gift.translatesAutoresizingMaskIntoConstraints = NO;
    gift.tintColor = SGChristmasColor(0.88, 0.76, 0.48);
    gift.contentMode = UIViewContentModeScaleAspectFit;
    [hero addSubview:gift];

    UILabel *title = [self label:@"Christmas\\nGiveaway" size:30 weight:UIFontWeightBold color:SGChristmasColor(0.97, 0.95, 0.87) alignment:NSTextAlignmentCenter];
    title.font = [UIFont systemFontOfSize:30 weight:UIFontWeightBold];
    [hero addSubview:title];

    UILabel *subtitle = [self label:@"Nitro and cash prizes for the community." size:12 weight:UIFontWeightMedium color:SGChristmasColor(0.76, 0.82, 0.76) alignment:NSTextAlignmentCenter];
    [hero addSubview:subtitle];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close setImage:[UIImage systemImageNamed:@"xmark"] forState:UIControlStateNormal];
    close.tintColor = [UIColor colorWithWhite:1 alpha:0.72];
    close.backgroundColor = [UIColor colorWithWhite:1 alpha:0.09];
    close.layer.cornerRadius = 16;
    close.accessibilityLabel = @"Close giveaway";
    [close addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [hero addSubview:close];

    [NSLayoutConstraint activateConstraints:@[
        [orb.widthAnchor constraintEqualToConstant:180],
        [orb.heightAnchor constraintEqualToConstant:180],
        [orb.trailingAnchor constraintEqualToAnchor:hero.trailingAnchor constant:55],
        [orb.topAnchor constraintEqualToAnchor:hero.topAnchor constant:-85],
        [eyebrow.topAnchor constraintEqualToAnchor:hero.topAnchor constant:23],
        [eyebrow.centerXAnchor constraintEqualToAnchor:hero.centerXAnchor],
        [gift.topAnchor constraintEqualToAnchor:eyebrow.bottomAnchor constant:14],
        [gift.centerXAnchor constraintEqualToAnchor:hero.centerXAnchor],
        [gift.widthAnchor constraintEqualToConstant:25],
        [gift.heightAnchor constraintEqualToConstant:25],
        [title.topAnchor constraintEqualToAnchor:gift.bottomAnchor constant:9],
        [title.leadingAnchor constraintEqualToAnchor:hero.leadingAnchor constant:18],
        [title.trailingAnchor constraintEqualToAnchor:hero.trailingAnchor constant:-18],
        [subtitle.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:7],
        [subtitle.leadingAnchor constraintEqualToAnchor:hero.leadingAnchor constant:14],
        [subtitle.trailingAnchor constraintEqualToAnchor:hero.trailingAnchor constant:-14],
        [subtitle.bottomAnchor constraintEqualToAnchor:hero.bottomAnchor constant:-20],
        [close.topAnchor constraintEqualToAnchor:hero.topAnchor constant:12],
        [close.trailingAnchor constraintEqualToAnchor:hero.trailingAnchor constant:-12],
        [close.widthAnchor constraintEqualToConstant:32],
        [close.heightAnchor constraintEqualToConstant:32],
        [hero.heightAnchor constraintEqualToConstant:196]
    ]];
    return hero;
}

- (void)buildCard {
    self.card = [UIView new];
    self.card.translatesAutoresizingMaskIntoConstraints = NO;
    self.card.backgroundColor = SGChristmasColor(0.035, 0.055, 0.047);
    self.card.layer.cornerRadius = 27;
    self.card.layer.cornerCurve = kCACornerCurveContinuous;
    self.card.layer.borderWidth = 1;
    self.card.layer.borderColor = [UIColor colorWithRed:0.77 green:0.72 blue:0.51 alpha:0.17].CGColor;
    self.card.layer.shadowColor = UIColor.blackColor.CGColor;
    self.card.layer.shadowOpacity = 0.48;
    self.card.layer.shadowRadius = 30;
    self.card.layer.shadowOffset = CGSizeMake(0, 16);
    self.card.layer.zPosition = 2;
    [self addSubview:self.card];

    self.scrollView = [UIScrollView new];
    self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    self.scrollView.alwaysBounceVertical = YES;
    self.scrollView.showsVerticalScrollIndicator = NO;
    self.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    [self.card addSubview:self.scrollView];

    self.contentStack = [UIStackView new];
    self.contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    self.contentStack.axis = UILayoutConstraintAxisVertical;
    self.contentStack.alignment = UIStackViewAlignmentFill;
    self.contentStack.spacing = 0;
    [self.scrollView addSubview:self.contentStack];

    UIView *hero = [self makeHero];
    [self.contentStack addArrangedSubview:hero];
    [self.contentStack setCustomSpacing:18 afterView:hero];

    UILabel *section = [self label:@"THE PRIZES" size:9 weight:UIFontWeightBold color:SGChristmasColor(0.75, 0.72, 0.57) alignment:NSTextAlignmentLeft];
    [self styleEyebrow:section];
    [self.contentStack addArrangedSubview:section];
    [self.contentStack setCustomSpacing:11 afterView:section];

    [self.contentStack addArrangedSubview:[self makePrizeRowWithSymbol:@"sparkles" title:@"DISCORD NITRO" detail:@"A little premium upgrade for the holidays."]];
    [self.contentStack setCustomSpacing:8 afterView:self.contentStack.arrangedSubviews.lastObject];
    [self.contentStack addArrangedSubview:[self makePrizeRowWithSymbol:@"giftcard.fill" title:@"CASH PRIZES" detail:@"A chance to take home a little extra."]];
    [self.contentStack setCustomSpacing:17 afterView:self.contentStack.arrangedSubviews.lastObject];

    UIView *datePanel = [UIView new];
    datePanel.translatesAutoresizingMaskIntoConstraints = NO;
    datePanel.backgroundColor = [UIColor colorWithRed:0.55 green:0.18 blue:0.17 alpha:0.11];
    datePanel.layer.cornerRadius = 14;
    datePanel.layer.borderWidth = 1;
    datePanel.layer.borderColor = [UIColor colorWithRed:0.78 green:0.40 blue:0.34 alpha:0.14].CGColor;

    UILabel *date = [self label:@"DECEMBER 25" size:15 weight:UIFontWeightBold color:SGChristmasColor(0.94, 0.79, 0.58) alignment:NSTextAlignmentCenter];
    UILabel *dateCaption = [self label:@"GIVEAWAY DAY  •  DETAILS IN OUR DISCORD" size:8 weight:UIFontWeightSemibold color:SGChristmasColor(0.76, 0.70, 0.62) alignment:NSTextAlignmentCenter];
    [datePanel addSubview:date];
    [datePanel addSubview:dateCaption];
    [NSLayoutConstraint activateConstraints:@[
        [date.topAnchor constraintEqualToAnchor:datePanel.topAnchor constant:12],
        [date.leadingAnchor constraintEqualToAnchor:datePanel.leadingAnchor constant:8],
        [date.trailingAnchor constraintEqualToAnchor:datePanel.trailingAnchor constant:-8],
        [dateCaption.topAnchor constraintEqualToAnchor:date.bottomAnchor constant:4],
        [dateCaption.leadingAnchor constraintEqualToAnchor:datePanel.leadingAnchor constant:8],
        [dateCaption.trailingAnchor constraintEqualToAnchor:datePanel.trailingAnchor constant:-8],
        [dateCaption.bottomAnchor constraintEqualToAnchor:datePanel.bottomAnchor constant:-12],
        [datePanel.heightAnchor constraintGreaterThanOrEqualToConstant:65]
    ]];
    [self.contentStack addArrangedSubview:datePanel];
    [self.contentStack setCustomSpacing:16 afterView:datePanel];

    UIButton *join = [UIButton buttonWithType:UIButtonTypeSystem];
    join.translatesAutoresizingMaskIntoConstraints = NO;
    join.backgroundColor = SGChristmasColor(0.82, 0.72, 0.48);
    join.layer.cornerRadius = 15;
    join.layer.cornerCurve = kCACornerCurveContinuous;
    UIButtonConfiguration *joinConfiguration = [UIButtonConfiguration plainButtonConfiguration];
    joinConfiguration.attributedTitle = [[NSAttributedString alloc] initWithString:@"ENTER ON DISCORD" attributes:@{
        NSFontAttributeName:[UIFont systemFontOfSize:12 weight:UIFontWeightBold]
    }];
    joinConfiguration.image = [UIImage systemImageNamed:@"arrow.up.right"];
    joinConfiguration.imagePlacement = NSDirectionalRectEdgeTrailing;
    joinConfiguration.imagePadding = 8;
    joinConfiguration.baseForegroundColor = SGChristmasColor(0.08, 0.12, 0.09);
    joinConfiguration.contentInsets = NSDirectionalEdgeInsetsMake(0, 14, 0, 14);
    joinConfiguration.background.backgroundColor = SGChristmasColor(0.82, 0.72, 0.48);
    joinConfiguration.background.cornerRadius = 15;
    join.configuration = joinConfiguration;
    [join.heightAnchor constraintEqualToConstant:52].active = YES;
    join.accessibilityHint = @"Opens the Taurus Discord giveaway details";
    [join addTarget:self action:@selector(joinDiscord) forControlEvents:UIControlEventTouchUpInside];
    [self.contentStack addArrangedSubview:join];
    [self.contentStack setCustomSpacing:8 afterView:join];

    UILabel *footnote = [self label:@"Join the server to see the giveaway rules and enter." size:10 weight:UIFontWeightRegular color:SGChristmasColor(0.59, 0.66, 0.60) alignment:NSTextAlignmentCenter];
    [self.contentStack addArrangedSubview:footnote];
    [self.contentStack setCustomSpacing:6 afterView:footnote];

    UIButton *later = [UIButton buttonWithType:UIButtonTypeSystem];
    [later setTitle:@"Maybe later" forState:UIControlStateNormal];
    [later setTitleColor:[UIColor colorWithWhite:0.72 alpha:1] forState:UIControlStateNormal];
    later.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightMedium];
    [later.heightAnchor constraintEqualToConstant:38].active = YES;
    [later addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [self.contentStack addArrangedSubview:later];

    [NSLayoutConstraint activateConstraints:@[
        [self.card.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [self.card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.card.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:18],
        [self.card.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-18],
        [self.card.widthAnchor constraintLessThanOrEqualToConstant:390],
        [self.card.heightAnchor constraintGreaterThanOrEqualToConstant:300],
        [self.card.heightAnchor constraintLessThanOrEqualToAnchor:self.heightAnchor constant:-48],
        [self.scrollView.topAnchor constraintEqualToAnchor:self.card.topAnchor constant:10],
        [self.scrollView.leadingAnchor constraintEqualToAnchor:self.card.leadingAnchor constant:10],
        [self.scrollView.trailingAnchor constraintEqualToAnchor:self.card.trailingAnchor constant:-10],
        [self.scrollView.bottomAnchor constraintEqualToAnchor:self.card.bottomAnchor constant:-10],
        [self.contentStack.topAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.topAnchor constant:0],
        [self.contentStack.leadingAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.leadingAnchor constant:0],
        [self.contentStack.trailingAnchor constraintEqualToAnchor:self.scrollView.frameLayoutGuide.trailingAnchor constant:0],
        [self.contentStack.bottomAnchor constraintEqualToAnchor:self.scrollView.contentLayoutGuide.bottomAnchor constant:0]
    ]];
    NSLayoutConstraint *preferredCardWidth = [self.card.widthAnchor constraintEqualToAnchor:self.widthAnchor constant:-36];
    preferredCardWidth.priority = UILayoutPriorityDefaultHigh;
    preferredCardWidth.active = YES;
}

- (void)buildSnow {
    self.snowLayer = [CAEmitterLayer layer];
    self.snowLayer.emitterShape = kCAEmitterLayerLine;
    self.snowLayer.emitterMode = kCAEmitterLayerSurface;
    self.snowLayer.renderMode = kCAEmitterLayerUnordered;
    self.snowLayer.emitterPosition = CGPointMake(CGRectGetMidX(self.bounds), -8);
    self.snowLayer.emitterSize = CGSizeMake(MAX(self.bounds.size.width, 320), 1);

    CAEmitterCell *snow = [CAEmitterCell emitterCell];
    snow.name = @"snow";
    snow.contents = (id)SGChristmasSnowflakeImage().CGImage;
    snow.birthRate = UIAccessibilityIsReduceMotionEnabled() ? 0 : 1.7;
    snow.lifetime = 9;
    snow.lifetimeRange = 2;
    snow.velocity = 24;
    snow.velocityRange = 16;
    snow.yAcceleration = 10;
    snow.xAcceleration = 3;
    snow.scale = 0.34;
    snow.scaleRange = 0.24;
    snow.alphaSpeed = -0.025;
    snow.spinRange = 0.8;
    self.snowLayer.emitterCells = @[snow];
    self.snowLayer.zPosition = 0;
    [self.layer insertSublayer:self.snowLayer atIndex:0];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.snowLayer.frame = self.bounds;
    self.snowLayer.emitterPosition = CGPointMake(CGRectGetMidX(self.bounds), -8);
    self.snowLayer.emitterSize = CGSizeMake(MAX(self.bounds.size.width, 320), 1);
    self.heroGradient.frame = self.contentStack.arrangedSubviews.firstObject.bounds;
}

- (void)show {
    self.transform = UIAccessibilityIsReduceMotionEnabled() ? CGAffineTransformIdentity : CGAffineTransformMakeScale(0.975, 0.975);
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0.18 : 0.38 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 1;
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)joinDiscord {
    NSURL *url = [NSURL URLWithString:kSGChristmasGiveawayURL];
    if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}

- (void)dismiss {
    [UIView animateWithDuration:0.24 animations:^{
        self.alpha = 0;
        self.transform = CGAffineTransformMakeScale(0.985, 0.985);
    } completion:^(__unused BOOL finished) {
        [self removeFromSuperview];
    }];
}

@end

static BOOL SGChristmasOnboardingIsVisible(UIView *view) {
    if (!view) return NO;
    if ([NSStringFromClass(view.class) isEqualToString:@"TaurusOnboarding"]) return YES;
    for (UIView *child in view.subviews) if (SGChristmasOnboardingIsVisible(child)) return YES;
    return NO;
}

static void SGChristmasGiveawayPresentIfNeeded(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ SGChristmasGiveawayPresentIfNeeded(); });
        return;
    }

    if (![NSUserDefaults.standardUserDefaults boolForKey:kSGOnboardingCompletedKey]) return;
    UIWindow *window = SGChristmasActiveWindow();
    if (!window || SGChristmasOnboardingIsVisible(window)) return;
    NSString *today = SGChristmasTodayKey();
    NSString *lastShown = [NSUserDefaults.standardUserDefaults stringForKey:kSGChristmasGiveawayLastShownDay];
    if ([lastShown isEqualToString:today]) return;

    if (window.bounds.size.width < 100 || window.bounds.size.height < 100) return;
    if ([window viewWithTag:kSGChristmasGiveawayOverlayTag]) return;

    SGChristmasGiveawayView *popup = [[SGChristmasGiveawayView alloc] initWithFrame:window.bounds];
    popup.tag = kSGChristmasGiveawayOverlayTag;
    popup.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [window addSubview:popup];

    [popup show];
    [NSUserDefaults.standardUserDefaults setObject:today forKey:kSGChristmasGiveawayLastShownDay];
    [NSUserDefaults.standardUserDefaults synchronize];
}

static void SGChristmasGiveawaySchedulePresentation(void) {
    NSArray<NSNumber *> *delays = @[@0.45, @1.25, @2.5, @4.5];
    for (NSNumber *delayNumber in delays) {
        NSTimeInterval delay = delayNumber.doubleValue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            SGChristmasGiveawayPresentIfNeeded();
        });
    }
}

void SGChristmasGiveawayShowAfterTour(void) {
    SGChristmasGiveawaySchedulePresentation();
}

__attribute__((constructor))
static void SGChristmasGiveawayInstall(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *note) {
            SGChristmasGiveawaySchedulePresentation();
        }];
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
            SGChristmasGiveawaySchedulePresentation();
        }
    });
}
