#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>

static NSString * const kSGChristmasGiveawayLastShownDay = @"com.taurus2.christmasGiveaway.lastShownDay";
static NSString * const kSGChristmasGiveawayURL = @"https://discord.gg/KKVrbtSQXE";
static const NSInteger kSGChristmasGiveawayOverlayTag = 0x54425559;
static NSString * const kSGOnboardingCompletedKey = @"com.taurus2.onboarding.completed";

static UIWindow *SGChristmasActiveWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow && !window.hidden && window.alpha > 0.01) return window;
        }
    }
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.isKeyWindow && !window.hidden && window.alpha > 0.01) return window;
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
@property (nonatomic, strong) CAEmitterLayer *snowLayer;
@end

@implementation SGChristmasGiveawayView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.76];
        self.alpha = 0;
        [self buildCard];
        [self buildSnow];
    }
    return self;
}

- (UILabel *)label:(NSString *)text size:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = [UIFont systemFontOfSize:size weight:weight];
    label.textColor = color;
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    return label;
}

- (void)buildCard {
    self.card = [UIView new];
    self.card.translatesAutoresizingMaskIntoConstraints = NO;
    self.card.backgroundColor = [UIColor colorWithRed:0.055 green:0.082 blue:0.075 alpha:0.98];
    self.card.layer.cornerRadius = 23;
    self.card.layer.cornerCurve = kCACornerCurveContinuous;
    self.card.layer.borderWidth = 1;
    self.card.layer.borderColor = [UIColor colorWithRed:0.70 green:0.80 blue:0.70 alpha:0.24].CGColor;
    self.card.layer.shadowColor = UIColor.blackColor.CGColor;
    self.card.layer.shadowOpacity = 0.35;
    self.card.layer.shadowRadius = 28;
    self.card.layer.shadowOffset = CGSizeMake(0, 14);
    [self addSubview:self.card];

    UIStackView *stack = [UIStackView new];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 0;
    [self.card addSubview:stack];

    UILabel *eyebrow = [self label:@"TAURUS 2  /  HOLIDAY EVENT" size:10 weight:UIFontWeightBold color:[UIColor colorWithRed:0.72 green:0.83 blue:0.73 alpha:1]];
    eyebrow.attributedText = [[NSAttributedString alloc] initWithString:@"TAURUS 2  /  HOLIDAY EVENT" attributes:@{
        NSFontAttributeName:[UIFont systemFontOfSize:10 weight:UIFontWeightBold],
        NSKernAttributeName:@1.8,
        NSForegroundColorAttributeName:[UIColor colorWithRed:0.72 green:0.83 blue:0.73 alpha:1]
    }];
    [stack addArrangedSubview:eyebrow];
    [stack setCustomSpacing:18 afterView:eyebrow];

    UIView *rule = [UIView new];
    rule.backgroundColor = [UIColor colorWithRed:0.70 green:0.80 blue:0.70 alpha:0.28];
    [rule.heightAnchor constraintEqualToConstant:1].active = YES;
    [stack addArrangedSubview:rule];
    [stack setCustomSpacing:21 afterView:rule];

    UILabel *title = [self label:@"Christmas\nGiveaway" size:32 weight:UIFontWeightBold color:[UIColor colorWithRed:0.96 green:0.97 blue:0.93 alpha:1]];
    title.font = [UIFont systemFontOfSize:32 weight:UIFontWeightBold];
    [stack addArrangedSubview:title];
    [stack setCustomSpacing:11 afterView:title];

    UILabel *subtitle = [self label:@"A little something for the holidays." size:15 weight:UIFontWeightMedium color:[UIColor colorWithRed:0.79 green:0.84 blue:0.79 alpha:1]];
    [stack addArrangedSubview:subtitle];
    [stack setCustomSpacing:13 afterView:subtitle];

    UILabel *details = [self label:@"We're giving away free Discord Nitro and cash prizes on December 25." size:14 weight:UIFontWeightRegular color:[UIColor colorWithWhite:0.78 alpha:1]];
    details.textAlignment = NSTextAlignmentCenter;
    [stack addArrangedSubview:details];
    [stack setCustomSpacing:22 afterView:details];

    UIButton *join = [UIButton buttonWithType:UIButtonTypeSystem];
    join.translatesAutoresizingMaskIntoConstraints = NO;
    join.backgroundColor = [UIColor colorWithRed:0.79 green:0.87 blue:0.77 alpha:1];
    join.layer.cornerRadius = 13;
    join.layer.cornerCurve = kCACornerCurveContinuous;
    [join setTitle:@"JOIN THE DISCORD" forState:UIControlStateNormal];
    [join setTitleColor:[UIColor colorWithRed:0.055 green:0.10 blue:0.075 alpha:1] forState:UIControlStateNormal];
    join.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    join.titleLabel.attributedText = [[NSAttributedString alloc] initWithString:@"JOIN THE DISCORD" attributes:@{
        NSFontAttributeName:[UIFont systemFontOfSize:12 weight:UIFontWeightBold],
        NSKernAttributeName:@1.1,
        NSForegroundColorAttributeName:[UIColor colorWithRed:0.055 green:0.10 blue:0.075 alpha:1]
    }];
    [join.heightAnchor constraintEqualToConstant:50].active = YES;
    [join addTarget:self action:@selector(joinDiscord) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:join];
    [stack setCustomSpacing:8 afterView:join];

    UIButton *later = [UIButton buttonWithType:UIButtonTypeSystem];
    [later setTitle:@"Maybe later" forState:UIControlStateNormal];
    [later setTitleColor:[UIColor colorWithWhite:0.72 alpha:1] forState:UIControlStateNormal];
    later.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    [later.heightAnchor constraintEqualToConstant:38].active = YES;
    [later addTarget:self action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:later];

    [NSLayoutConstraint activateConstraints:@[
        [self.card.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [self.card.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [self.card.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.leadingAnchor constant:22],
        [self.card.trailingAnchor constraintLessThanOrEqualToAnchor:self.trailingAnchor constant:-22],
        [self.card.widthAnchor constraintLessThanOrEqualToConstant:360],
        [stack.topAnchor constraintEqualToAnchor:self.card.topAnchor constant:27],
        [stack.leadingAnchor constraintEqualToAnchor:self.card.leadingAnchor constant:25],
        [stack.trailingAnchor constraintEqualToAnchor:self.card.trailingAnchor constant:-25],
        [stack.bottomAnchor constraintEqualToAnchor:self.card.bottomAnchor constant:-19]
    ]];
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
    snow.birthRate = 3.2;
    snow.lifetime = 10;
    snow.lifetimeRange = 3;
    snow.velocity = 34;
    snow.velocityRange = 22;
    snow.yAcceleration = 12;
    snow.xAcceleration = 4;
    snow.scale = 0.34;
    snow.scaleRange = 0.30;
    snow.alphaSpeed = -0.025;
    snow.spinRange = 1.2;
    self.snowLayer.emitterCells = @[snow];
    self.snowLayer.zPosition = 20;
    [self.layer addSublayer:self.snowLayer];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.snowLayer.frame = self.bounds;
    self.snowLayer.emitterPosition = CGPointMake(CGRectGetMidX(self.bounds), -8);
    self.snowLayer.emitterSize = CGSizeMake(MAX(self.bounds.size.width, 320), 1);
}

- (void)show {
    self.transform = CGAffineTransformMakeScale(0.975, 0.975);
    [UIView animateWithDuration:0.42 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        self.alpha = 1;
        self.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)joinDiscord {
    NSURL *url = [NSURL URLWithString:kSGChristmasGiveawayURL];
    if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}

- (void)dismiss {
    [UIView animateWithDuration:0.22 animations:^{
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

    [NSUserDefaults.standardUserDefaults setObject:today forKey:kSGChristmasGiveawayLastShownDay];
    [NSUserDefaults.standardUserDefaults synchronize];
    [popup show];
}

void SGChristmasGiveawayShowAfterTour(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        SGChristmasGiveawayPresentIfNeeded();
    });
}

__attribute__((constructor))
static void SGChristmasGiveawayInstall(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                          object:nil
                                                           queue:NSOperationQueue.mainQueue
                                                      usingBlock:^(__unused NSNotification *note) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                SGChristmasGiveawayPresentIfNeeded();
            });
        }];
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateActive) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                SGChristmasGiveawayPresentIfNeeded();
            });
        }
    });
}
