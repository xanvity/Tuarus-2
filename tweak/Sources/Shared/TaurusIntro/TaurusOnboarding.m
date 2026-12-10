
#import "TaurusOnboarding.h"
#import <QuartzCore/QuartzCore.h>

extern void SGOpenModSettings(UIView *source);
extern void SGChristmasGiveawayShowAfterTour(void);

static NSString * const kTaurusOnboardingCompleted =
    @"com.taurus2.onboarding.completed.v2";

static __weak TaurusOnboarding *sgTaurusActiveGuide = nil;

@interface TaurusOnboarding ()

@property (nonatomic, strong) CAGradientLayer *backgroundLayer;
@property (nonatomic, strong) UIStackView *contentStack;
@property (nonatomic, strong) UILabel *stepLabel;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *descriptionLabel;
@property (nonatomic, strong) UILabel *cardTitle;
@property (nonatomic, strong) UILabel *cardDescription;
@property (nonatomic, strong) UIImageView *featureIcon;
@property (nonatomic, strong) UILabel *progressLabel;
@property (nonatomic, strong) UIStackView *progressStack;
@property (nonatomic, strong) UIButton *primaryButton;
@property (nonatomic, strong) UIButton *skipButton;
@property (nonatomic, assign) NSInteger currentStep;
@property (nonatomic, assign, getter=isFinished) BOOL finished;

@end

@implementation TaurusOnboarding

#pragma mark - Presentation

+ (UIViewController *)topController:(UIViewController *)controller {
    if (controller.presentedViewController) {
        return [self topController:controller.presentedViewController];
    }

    if ([controller isKindOfClass:UINavigationController.class]) {
        return [self topController:
                ((UINavigationController *)controller).visibleViewController];
    }

    if ([controller isKindOfClass:UITabBarController.class]) {
        UIViewController *selected =
            ((UITabBarController *)controller).selectedViewController;

        if (selected) return [self topController:selected];
    }

    return controller;
}

+ (UIWindow *)activeWindow {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;

        UIWindowScene *windowScene = (UIWindowScene *)scene;

        for (UIWindow *window in windowScene.windows) {
            if (window.isKeyWindow && !window.hidden) {
                return window;
            }
        }
    }

    return nil;
}

+ (void)showIfNeededInWindow:(UIWindow *)window {
    if ([NSUserDefaults.standardUserDefaults
         boolForKey:kTaurusOnboardingCompleted]) {
        return;
    }

    [self showInWindow:window];
}

+ (void)showReplay {
    UIWindow *window = [self activeWindow];
    [self showInWindow:window];
}

+ (void)showInWindow:(UIWindow *)window {
    if (!window) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        TaurusOnboarding *existing = sgTaurusActiveGuide;
        if (existing && !existing.isFinished) {
            if (existing.superview != window) {
                [existing removeFromSuperview];
                existing.frame = window.bounds;
                existing.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
                [window addSubview:existing];
            } else {
                [window bringSubviewToFront:existing];
            }
            return;
        }

        TaurusOnboarding *guide = [[TaurusOnboarding alloc] initWithFrame:window.bounds];
        guide.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        sgTaurusActiveGuide = guide;
        [window addSubview:guide];
        [guide showAnimated];
    });
}

#pragma mark - Initialization

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];

    if (self) {
        self.backgroundColor = UIColor.blackColor;
        self.currentStep = 0;

        [self buildBackground];
        [self buildInterface];
        [self updateStep];
    }

    return self;
}

- (void)buildBackground {
    self.backgroundLayer = [CAGradientLayer layer];

    self.backgroundLayer.colors = @[
        (__bridge id)[UIColor colorWithRed:0.012
                                     green:0.016
                                      blue:0.027
                                     alpha:1].CGColor,

        (__bridge id)[UIColor colorWithRed:0.035
                                     green:0.045
                                      blue:0.068
                                     alpha:1].CGColor,

        (__bridge id)[UIColor blackColor].CGColor
    ];

    self.backgroundLayer.locations = @[@0, @0.55, @1];
    self.backgroundLayer.startPoint = CGPointMake(0.2, 0);
    self.backgroundLayer.endPoint = CGPointMake(0.8, 1);

    [self.layer addSublayer:self.backgroundLayer];

    UIVisualEffectView *blur =
        [[UIVisualEffectView alloc]
         initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleDark]];

    blur.alpha = 0.16;
    blur.frame = self.bounds;
    blur.autoresizingMask =
        UIViewAutoresizingFlexibleWidth |
        UIViewAutoresizingFlexibleHeight;

    [self addSubview:blur];
}

#pragma mark - Interface

- (UILabel *)labelWithText:(NSString *)text
                      size:(CGFloat)size
                    weight:(UIFontWeight)weight
                     color:(UIColor *)color {

    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = 0;

    return label;
}

- (void)buildInterface {
    self.contentStack = [[UIStackView alloc] init];
    self.contentStack.axis = UILayoutConstraintAxisVertical;
    self.contentStack.spacing = 0;
    self.contentStack.translatesAutoresizingMaskIntoConstraints = NO;

    [self addSubview:self.contentStack];

    UILayoutGuide *safe = self.safeAreaLayoutGuide;

    [NSLayoutConstraint activateConstraints:@[
        [self.contentStack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:25],
        [self.contentStack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-25],
        [self.contentStack.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [self.contentStack.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:18],
        [self.contentStack.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-18]
    ]];

    // Brand header

    UIStackView *brand = [[UIStackView alloc] init];
    brand.axis = UILayoutConstraintAxisHorizontal;
    brand.alignment = UIStackViewAlignmentCenter;
    brand.spacing = 10;

    UIView *brandMark = [UIView new];
    brandMark.backgroundColor =
        [UIColor colorWithRed:0.25 green:0.34 blue:0.48 alpha:0.8];
    brandMark.layer.cornerRadius = 12;
    brandMark.translatesAutoresizingMaskIntoConstraints = NO;

    UIImageView *brandIcon =
        [[UIImageView alloc] initWithImage:
         [UIImage systemImageNamed:@"waveform"]];

    brandIcon.tintColor = [UIColor colorWithWhite:0.92 alpha:1];
    brandIcon.contentMode = UIViewContentModeScaleAspectFit;
    brandIcon.translatesAutoresizingMaskIntoConstraints = NO;

    [brandMark addSubview:brandIcon];

    [NSLayoutConstraint activateConstraints:@[
        [brandMark.widthAnchor constraintEqualToConstant:42],
        [brandMark.heightAnchor constraintEqualToConstant:42],
        [brandIcon.centerXAnchor constraintEqualToAnchor:brandMark.centerXAnchor],
        [brandIcon.centerYAnchor constraintEqualToAnchor:brandMark.centerYAnchor],
        [brandIcon.widthAnchor constraintEqualToConstant:22],
        [brandIcon.heightAnchor constraintEqualToConstant:22]
    ]];

    UILabel *brandName =
        [self labelWithText:@"TAURUS II"
                       size:15
                     weight:UIFontWeightSemibold
                      color:[UIColor colorWithWhite:0.96 alpha:1]];

    brandName.attributedText = [[NSAttributedString alloc]
        initWithString:@"TAURUS II"
        attributes:@{
            NSKernAttributeName: @3.0,
            NSFontAttributeName:
                [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold],
            NSForegroundColorAttributeName:
                [UIColor colorWithWhite:0.96 alpha:1]
        }];

    [brand addArrangedSubview:brandMark];
    [brand addArrangedSubview:brandName];

    [self.contentStack addArrangedSubview:brand];
    [self.contentStack setCustomSpacing:43 afterView:brand];

    // Heading

    self.stepLabel =
        [self labelWithText:@"WELCOME TO TAURUS"
                       size:11
                     weight:UIFontWeightSemibold
                      color:[UIColor colorWithRed:0.62
                                            green:0.72
                                             blue:0.88
                                            alpha:1]];

    self.titleLabel =
        [self labelWithText:@"Your Spotify.\nYour rules."
                       size:35
                     weight:UIFontWeightBold
                      color:UIColor.whiteColor];

    self.titleLabel.adjustsFontSizeToFitWidth = YES;

    self.descriptionLabel =
        [self labelWithText:@"A quick introduction to your new listening experience."
                       size:15
                     weight:UIFontWeightRegular
                      color:[UIColor colorWithWhite:0.69 alpha:1]];

    [self.contentStack addArrangedSubview:self.stepLabel];
    [self.contentStack setCustomSpacing:13 afterView:self.stepLabel];

    [self.contentStack addArrangedSubview:self.titleLabel];
    [self.contentStack setCustomSpacing:13 afterView:self.titleLabel];

    [self.contentStack addArrangedSubview:self.descriptionLabel];
    [self.contentStack setCustomSpacing:30 afterView:self.descriptionLabel];

    // Feature card

    UIView *featureCard = [UIView new];
    featureCard.backgroundColor =
        [UIColor colorWithRed:0.075
                        green:0.09
                         blue:0.13
                        alpha:0.92];

    featureCard.userInteractionEnabled = YES;
    featureCard.layer.cornerRadius = 19;
    featureCard.layer.borderWidth = 1;
    featureCard.layer.borderColor =
        [UIColor colorWithWhite:1 alpha:0.10].CGColor;

    featureCard.translatesAutoresizingMaskIntoConstraints = NO;
    [featureCard.heightAnchor constraintGreaterThanOrEqualToConstant:155].active = YES;
    [featureCard addGestureRecognizer:[[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(openTaurusSettings)]];

    UIStackView *cardStack = [[UIStackView alloc] init];
    cardStack.axis = UILayoutConstraintAxisHorizontal;
    cardStack.alignment = UIStackViewAlignmentCenter;
    cardStack.spacing = 15;
    cardStack.translatesAutoresizingMaskIntoConstraints = NO;

    [featureCard addSubview:cardStack];

    [NSLayoutConstraint activateConstraints:@[
        [cardStack.leadingAnchor constraintEqualToAnchor:featureCard.leadingAnchor constant:18],
        [cardStack.trailingAnchor constraintEqualToAnchor:featureCard.trailingAnchor constant:-18],
        [cardStack.centerYAnchor constraintEqualToAnchor:featureCard.centerYAnchor]
    ]];

    UIView *iconBox = [UIView new];
    iconBox.backgroundColor =
        [UIColor colorWithRed:0.18 green:0.24 blue:0.34 alpha:1];
    iconBox.layer.cornerRadius = 15;
    iconBox.translatesAutoresizingMaskIntoConstraints = NO;

    [NSLayoutConstraint activateConstraints:@[
        [iconBox.widthAnchor constraintEqualToConstant:49],
        [iconBox.heightAnchor constraintEqualToConstant:49]
    ]];

    self.featureIcon = [[UIImageView alloc] init];
    self.featureIcon.image = [UIImage systemImageNamed:@"slider.horizontal.3"];
    self.featureIcon.tintColor = [UIColor colorWithRed:0.78 green:0.86 blue:1 alpha:1];
    self.featureIcon.contentMode = UIViewContentModeScaleAspectFit;
    self.featureIcon.translatesAutoresizingMaskIntoConstraints = NO;

    [iconBox addSubview:self.featureIcon];

    [NSLayoutConstraint activateConstraints:@[
        [self.featureIcon.centerXAnchor constraintEqualToAnchor:iconBox.centerXAnchor],
        [self.featureIcon.centerYAnchor constraintEqualToAnchor:iconBox.centerYAnchor],
        [self.featureIcon.widthAnchor constraintEqualToConstant:23],
        [self.featureIcon.heightAnchor constraintEqualToConstant:23]
    ]];

    UIStackView *cardText = [[UIStackView alloc] init];
    cardText.axis = UILayoutConstraintAxisVertical;
    cardText.spacing = 7;

    self.cardTitle =
        [self labelWithText:@"Find Taurus Settings"
                       size:16
                     weight:UIFontWeightSemibold
                      color:UIColor.whiteColor];

    self.cardDescription =
        [self labelWithText:@"Tap this card to open your Taurus control center."
                       size:13
                     weight:UIFontWeightRegular
                      color:[UIColor colorWithWhite:0.68 alpha:1]];

    [cardText addArrangedSubview:self.cardTitle];
    [cardText addArrangedSubview:self.cardDescription];

    [cardStack addArrangedSubview:iconBox];
    [cardStack addArrangedSubview:cardText];

    [self.contentStack addArrangedSubview:featureCard];
    [self.contentStack setCustomSpacing:28 afterView:featureCard];

    // Progress

    UIStackView *progressHeader = [[UIStackView alloc] init];
    progressHeader.axis = UILayoutConstraintAxisHorizontal;
    progressHeader.distribution = UIStackViewDistributionEqualSpacing;

    UILabel *progressTitle =
        [self labelWithText:@"YOUR INTRODUCTION"
                       size:10
                     weight:UIFontWeightSemibold
                      color:[UIColor colorWithWhite:0.60 alpha:1]];

    self.progressLabel =
        [self labelWithText:@"01 / 03"
                       size:10
                     weight:UIFontWeightSemibold
                      color:[UIColor colorWithWhite:0.78 alpha:1]];

    [progressHeader addArrangedSubview:progressTitle];
    [progressHeader addArrangedSubview:self.progressLabel];

    [self.contentStack addArrangedSubview:progressHeader];
    [self.contentStack setCustomSpacing:12 afterView:progressHeader];

    self.progressStack = [[UIStackView alloc] init];
    self.progressStack.axis = UILayoutConstraintAxisHorizontal;
    self.progressStack.spacing = 6;
    self.progressStack.distribution = UIStackViewDistributionFillEqually;

    [self.contentStack addArrangedSubview:self.progressStack];
    [self.contentStack setCustomSpacing:27 afterView:self.progressStack];

    // Buttons

    self.primaryButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.primaryButton.backgroundColor =
        [UIColor colorWithRed:0.85 green:0.89 blue:0.96 alpha:1];
    self.primaryButton.layer.cornerRadius = 15;
    self.primaryButton.titleLabel.font =
        [UIFont systemFontOfSize:13 weight:UIFontWeightBold];
    [self.primaryButton setTitleColor:
        [UIColor colorWithRed:0.055 green:0.075 blue:0.12 alpha:1]
        forState:UIControlStateNormal];

    [self.primaryButton addTarget:self
                           action:@selector(primaryTapped)
                 forControlEvents:UIControlEventTouchUpInside];

    [self.primaryButton.heightAnchor constraintEqualToConstant:55].active = YES;

    self.skipButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.skipButton setTitle:@"Maybe later"
                     forState:UIControlStateNormal];
    [self.skipButton setTitleColor:
        [UIColor colorWithWhite:0.66 alpha:1]
        forState:UIControlStateNormal];

    self.skipButton.titleLabel.font =
        [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];

    [self.skipButton addTarget:self
                        action:@selector(skipTapped)
              forControlEvents:UIControlEventTouchUpInside];

    [self.contentStack addArrangedSubview:self.primaryButton];
    [self.contentStack setCustomSpacing:9 afterView:self.primaryButton];
    [self.contentStack addArrangedSubview:self.skipButton];
}

#pragma mark - Steps

- (void)updateStep {
    NSArray *steps = @[
        @{
            @"eyebrow": @"WELCOME TO TAURUS",
            @"title": @"Your Spotify.\nYour rules.",
            @"description": @"A quick introduction to your new listening experience.",
            @"cardTitle": @"Find Taurus Settings",
            @"cardDescription": @"Your control center for every Taurus feature.",
            @"symbol": @"slider.horizontal.3",
            @"button": @"CONTINUE"
        },
        @{
            @"eyebrow": @"MAKE IT YOURS",
            @"title": @"Shape your sound.",
            @"description": @"Explore the tools that let you customize your listening experience.",
            @"cardTitle": @"Audio effects",
            @"cardDescription": @"Discover audio controls and personalize playback.",
            @"symbol": @"waveform",
            @"button": @"NEXT STEP"
        },
        @{
            @"eyebrow": @"EXPLORE MORE",
            @"title": @"There's more to discover.",
            @"description": @"Explore Taurus features at your own pace. Your settings are always there when you need them.",
            @"cardTitle": @"Your Taurus experience",
            @"cardDescription": @"Discover AutoMix, visualizers, and other available features.",
            @"symbol": @"sparkles",
            @"button": @"FINISH INTRODUCTION"
        }
    ];

    NSDictionary *step = steps[self.currentStep];

    self.stepLabel.text = step[@"eyebrow"];
    self.titleLabel.text = step[@"title"];
    self.descriptionLabel.text = step[@"description"];
    self.cardTitle.text = step[@"cardTitle"];
    self.cardDescription.text = step[@"cardDescription"];

    self.primaryButton.titleLabel.text = nil;
    [self.primaryButton setTitle:step[@"button"]
                        forState:UIControlStateNormal];

    self.featureIcon.image = [UIImage systemImageNamed:step[@"symbol"]];

    self.progressLabel.text =
        [NSString stringWithFormat:@"%02ld / 03",
         (long)self.currentStep + 1];

    [self.progressStack.arrangedSubviews
        makeObjectsPerformSelector:@selector(removeFromSuperview)];

    for (NSInteger i = 0; i < 3; i++) {
        UIView *bar = [UIView new];
        bar.backgroundColor = i <= self.currentStep
            ? [UIColor colorWithRed:0.75 green:0.84 blue:0.98 alpha:1]
            : [UIColor colorWithWhite:1 alpha:0.13];

        bar.layer.cornerRadius = 2;
        [bar.heightAnchor constraintEqualToConstant:3].active = YES;

        [self.progressStack addArrangedSubview:bar];
    }
}

#pragma mark - Actions

- (void)openTaurusSettings {
    [self finishTutorial];
    SGOpenModSettings(self);
}

- (void)primaryTapped {
    if (self.currentStep < 2) {
        self.currentStep++;
        [self updateStep];

        self.contentStack.alpha = 0.35;

        [UIView animateWithDuration:0.3 animations:^{
            self.contentStack.alpha = 1;
        }];

        return;
    }

    [self finishTutorial];
}

- (void)skipTapped {
    [self finishTutorial];
}

- (void)finishTutorial {
    if (self.finished) return;
    self.finished = YES;
    if (sgTaurusActiveGuide == self) sgTaurusActiveGuide = nil;
    [NSUserDefaults.standardUserDefaults
        setBool:YES
        forKey:kTaurusOnboardingCompleted];

    [UIView animateWithDuration:0.28
                     animations:^{
        self.alpha = 0;
        self.transform = CGAffineTransformMakeScale(1.025, 1.025);
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
        if (sgTaurusActiveGuide == self) sgTaurusActiveGuide = nil;
        SGChristmasGiveawayShowAfterTour();
    }];
}

#pragma mark - Entrance

- (void)showAnimated {
    self.alpha = 0;
    self.transform = CGAffineTransformMakeScale(0.97, 0.97);

    [UIView animateWithDuration:0.48
                          delay:0
         usingSpringWithDamping:0.88
          initialSpringVelocity:0.25
                        options:UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self.alpha = 1;
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.backgroundLayer.frame = self.bounds;
}

@end

#pragma mark - First-launch presentation

static BOOL sgTaurusOnboardingPresentedThisRun = NO;

static UIWindow *SGTaurusOnboardingLaunchWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow && !window.hidden && window.alpha > 0.01) return window;
        }
    }
    return nil;
}

static void SGTaurusOnboardingAttemptLaunchPresentation(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ SGTaurusOnboardingAttemptLaunchPresentation(); });
        return;
    }
    if ([NSUserDefaults.standardUserDefaults boolForKey:kTaurusOnboardingCompleted]) return;

    UIWindow *window = SGTaurusOnboardingLaunchWindow();
    if (!window || !window.rootViewController || window.bounds.size.width < 100 || window.bounds.size.height < 100) return;

    if (sgTaurusActiveGuide && !sgTaurusActiveGuide.isFinished) {
        [TaurusOnboarding showInWindow:window];
        return;
    }

    if (sgTaurusOnboardingPresentedThisRun) return;
    sgTaurusOnboardingPresentedThisRun = YES;
    [TaurusOnboarding showIfNeededInWindow:window];
}

static void SGTaurusOnboardingScheduleLaunchPresentation(void) {
    NSArray<NSNumber *> *delays = @[@1.0, @2.5, @4.5];
    for (NSNumber *delayNumber in delays) {
        NSTimeInterval delay = delayNumber.doubleValue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            SGTaurusOnboardingAttemptLaunchPresentation();
        });
    }
}

__attribute__((constructor))
static void SGTaurusOnboardingInstallLaunchPresentation(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *note) {
            SGTaurusOnboardingScheduleLaunchPresentation();
        }];

        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
            SGTaurusOnboardingScheduleLaunchPresentation();
        }
    });
}

