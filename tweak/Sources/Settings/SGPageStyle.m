#import <QuartzCore/QuartzCore.h>
#import "SGPageStyle.h"
#import "Core/SGCore.h"
#import "Core/SGGlass.h"

static UIFont *sg_titleFont, *sg_subtitleFont;

UIColor *SGGrey(void) { return [UIColor colorWithWhite:0xB3 / 255.0 alpha:1]; }
UIFont *SGTitleFont(void) { return sg_titleFont ?: [UIFont systemFontOfSize:13 weight:UIFontWeightBold]; }
UIFont *SGSubtitleFont(void) { return sg_subtitleFont ?: [UIFont systemFontOfSize:11]; }

UIImageView *SGSymbolView(NSString *name, CGFloat size, UIImageSymbolWeight weight, CGFloat box) {
    UIImage *image = [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:weight]];
    UIImageView *view = [[UIImageView alloc] initWithImage:image];
    view.tintColor = UIColor.whiteColor;
    view.contentMode = UIViewContentModeCenter;
    view.frame = CGRectMake(0, 0, box, box);
    return view;
}

// A grey note in a wrapper view, for the table header and footer.
UIView *SGNote(NSString *text) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = SGSubtitleFont();
    label.textColor = SGGrey();
    label.numberOfLines = 0;
    UIView *wrapper = [UIView new];
    [wrapper addSubview:label];
    return wrapper;
}

void SGFitNote(UITableView *table, UIView *wrapper, CGFloat top, CGFloat bottom) {
    UILabel *label = wrapper.subviews.firstObject;
    CGFloat inset = table.layoutMargins.left;
    CGFloat width = table.bounds.size.width - 2 * inset;
    CGFloat height = ceil([label sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height);
    label.frame = CGRectMake(inset, top, width, height);
    CGSize size = CGSizeMake(table.bounds.size.width, top + height + bottom);
    if (CGSizeEqualToSize(wrapper.bounds.size, size)) return;
    wrapper.frame = (CGRect){wrapper.frame.origin, size};
    if (wrapper == table.tableHeaderView) table.tableHeaderView = wrapper;
    else table.tableFooterView = wrapper;
}

static CGFloat barsHeight(UIView *view) {
    UIWindow *window = view.window;
    __block CGFloat top = window.bounds.size.height;
    SGForEachView(window, ^(UIView *v) {
        NSString *name = NSStringFromClass(v.class);
        BOOL bar = [name containsString:@"NowPlaying_BarPageImpl"] || [name isEqualToString:@"_TtC23NavigationUI_TabBarImpl10TabBarView"];
        if (!bar || v.hidden || v.alpha == 0 || v.bounds.size.height == 0) return;
        top = MIN(top, SGFrameIn(v, window).origin.y);
    });
    return window.bounds.size.height - top;
}

void SGInsetForBars(UITableView *table) {
    CGFloat bottom = MAX(0, barsHeight(table) - table.safeAreaInsets.bottom);
    if (table.contentInset.bottom == bottom) return;
    UIEdgeInsets inset = table.contentInset;
    inset.bottom = bottom;
    table.contentInset = inset;
    table.verticalScrollIndicatorInsets = inset;
}

static NSString *const kAmoledKey = @"spotifyglass.amoled";
static NSString *const kAccentKey = @"spotifyglass.accent";
static NSString *const kRedesignAccentKey = @"spotifyglass.redesign.accent";

static UIColor *rgbColor(uint32_t rgb) {
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0 alpha:1];
}

static NSInteger themePreset(void) {
    return MAX(0, MIN(7, SGInt(@"spotifyglass.theme.preset", 0)));
}

static UIColor *themeAccent(void) {
    static const uint32_t accents[] = {0x1ED760, 0x8B7CFF, 0x25C7E8, 0xF0525F, 0xFF9B55, 0x1ED760, 0xD65CFF, 0x658CFF};
    return rgbColor(accents[themePreset()]);
}
static UIColor *customThemeColor(NSString *key, uint32_t fallback) {
    NSInteger value = SGInt(key, -1);
    return value < 0 || value > 0xFFFFFF ? rgbColor(fallback) : rgbColor((uint32_t)value);
}

static UIColor *lookAccent(void) {
    if (themePreset() != 5) return themeAccent();
    NSInteger rgb = SGInt(SGRedesignedUI() ? kRedesignAccentKey : kAccentKey, -1);
    if (rgb < 0 || rgb > 0xFFFFFF) return themeAccent();
    return rgbColor((uint32_t)rgb);
}

static BOOL lookBlack(void) {
    return SGFlag(kAmoledKey, NO);
}

UIColor *SGGreen(void) { return lookAccent(); }
UIColor *SGAccentMark(void) { return SGGreen(); }
UIColor *SGOnAccent(void) {
    CGFloat r, g, b, a;
    if (![SGGreen() getRed:&r green:&g blue:&b alpha:&a]) return UIColor.whiteColor;
    CGFloat luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    return luma > 0.6 ? UIColor.blackColor : UIColor.whiteColor;
}
UIColor *SGRed(void) { return [UIColor colorWithRed:0xF1 / 255.0 green:0x5E / 255.0 blue:0x6B / 255.0 alpha:1]; }
UIColor *SGDiscordColor(void) { return [UIColor colorWithRed:0x58 / 255.0 green:0x65 / 255.0 blue:0xF2 / 255.0 alpha:1]; }
UIColor *SGPageBackground(void) {
    if (lookBlack()) return UIColor.blackColor;
    if (themePreset() == 5) return customThemeColor(@"spotifyglass.theme.custom.background", 0x101010);
    static const uint32_t backgrounds[] = {0x101410, 0x0C0B18, 0x07141B, 0x160D10, 0x17100A, 0x101010, 0x12091B, 0x080D1A};
    return rgbColor(backgrounds[themePreset()]);
}
// A slightly raised surface derived from the selected theme, rather than a generic grey.
UIColor *SGCardBackground(void) {
    if (lookBlack()) return [UIColor colorWithWhite:0x1C / 255.0 alpha:1];
    if (themePreset() == 5) return customThemeColor(@"spotifyglass.theme.custom.card", 0x242424);
    static const uint32_t cards[] = {0x1B241C, 0x1A1729, 0x102630, 0x2A171B, 0x2B1D12, 0x242424, 0x241332, 0x121D34};
    return rgbColor(cards[themePreset()]);
}

UIImage *SGTileImage(NSString *symbol) {
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightMedium];
    UIImage *glyph = [[UIImage systemImageNamed:symbol withConfiguration:config] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    CGRect box = CGRectMake(0, 0, 28, 28);
    UIImage *tile = [[[UIGraphicsImageRenderer alloc] initWithSize:box.size] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        [[UIColor colorWithWhite:1 alpha:0.12] setFill];
        [[UIBezierPath bezierPathWithRoundedRect:box cornerRadius:7] fill];
        CGSize size = glyph.size;
        [glyph drawInRect:CGRectMake((box.size.width - size.width) / 2, (box.size.height - size.height) / 2, size.width, size.height)];
    }];
    return [tile imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static char kTaurusSettingsCellGlassKey;

@interface SGSettingsCardBackground : UIView
@property(nonatomic,strong) UIView *surfaceView;
@property(nonatomic,strong) CAGradientLayer *gradient;
@property(nonatomic,strong) CAGradientLayer *glow;
@property(nonatomic,strong) CAShapeLayer *outline;
@property(nonatomic,strong) UIVisualEffectView *glass;
@property(nonatomic,strong) UIColor *lastAccent;
@property(nonatomic,strong) UIColor *lastSurface;
@property(nonatomic) BOOL configured;
- (void)refreshAppearance;
@end

@implementation SGSettingsCardBackground

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.userInteractionEnabled = NO;
    self.backgroundColor = UIColor.clearColor;

    _surfaceView = [UIView new];
    _surfaceView.userInteractionEnabled = NO;
    _surfaceView.layer.cornerRadius = 17;
    _surfaceView.layer.cornerCurve = kCACornerCurveContinuous;
    _surfaceView.layer.masksToBounds = YES;
    [self addSubview:_surfaceView];

    _gradient = [CAGradientLayer layer];
    _gradient.startPoint = CGPointMake(0, 0);
    _gradient.endPoint = CGPointMake(1, 1);
    _gradient.cornerRadius = 17;
    _gradient.masksToBounds = YES;
    [_surfaceView.layer insertSublayer:_gradient atIndex:0];

    _glow = [CAGradientLayer layer];
    _glow.type = kCAGradientLayerRadial;
    _glow.startPoint = CGPointMake(0.5, 0.5);
    _glow.endPoint = CGPointMake(1, 1);
    _glow.locations = @[@0, @1];
    [_surfaceView.layer addSublayer:_glow];

    _outline = [CAShapeLayer layer];
    _outline.fillColor = UIColor.clearColor.CGColor;
    _outline.lineWidth = 0.8;
    [_surfaceView.layer addSublayer:_outline];

    _glass = (UIVisualEffectView *)SGGlassFor(_surfaceView, &kTaurusSettingsCellGlassKey);
    _glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    _glass.alpha = 0.82;
    SGShapeGlass(_glass, 17, NO);
    [self refreshAppearance];
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.surfaceView.frame = CGRectInset(self.bounds, 0, 2.5);
    CGRect bounds = self.surfaceView.bounds;
    self.gradient.frame = bounds;
    CGFloat glowSize = MIN(116, MAX(82, CGRectGetHeight(bounds) + 34));
    self.glow.frame = CGRectMake(CGRectGetWidth(bounds) - glowSize * 0.72,
                                 -glowSize * 0.46, glowSize, glowSize);
    self.outline.frame = bounds;
    self.outline.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.45, 0.45)
                                                   cornerRadius:16.5].CGPath;
    self.glass.frame = bounds;
    SGShapeGlass(self.glass, 17, NO);
}

- (void)refreshAppearance {
    UIColor *accent = SGGreen() ?: [UIColor colorWithRed:0.12 green:0.84 blue:0.38 alpha:1];
    UIColor *surface = SGCardBackground() ?: [UIColor colorWithWhite:0.12 alpha:1];
    NSArray *colors = @[
        (__bridge id)[surface colorWithAlphaComponent:0.88].CGColor,
        (__bridge id)[accent colorWithAlphaComponent:0.16].CGColor,
        (__bridge id)[surface colorWithAlphaComponent:0.72].CGColor
    ];
    BOOL themeChanged = !self.configured || ![self.lastAccent isEqual:accent] || ![self.lastSurface isEqual:surface];
    if (themeChanged) {
        NSArray *oldColors = self.gradient.colors;
        self.gradient.colors = colors;
        self.gradient.locations = @[@0, @0.56, @1];
        if (self.configured && oldColors.count == colors.count &&
            !UIAccessibilityIsReduceMotionEnabled() && UIView.areAnimationsEnabled) {
            CABasicAnimation *blend = [CABasicAnimation animationWithKeyPath:@"colors"];
            blend.fromValue = oldColors;
            blend.toValue = colors;
            blend.duration = 0.42;
            blend.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [self.gradient addAnimation:blend forKey:@"taurus.settings.cardThemeBlend"];
        }

        self.surfaceView.backgroundColor = [surface colorWithAlphaComponent:0.56];
        self.glow.colors = @[
            (__bridge id)[accent colorWithAlphaComponent:0.30].CGColor,
            (__bridge id)[accent colorWithAlphaComponent:0.0].CGColor
        ];
        self.outline.strokeColor = [accent colorWithAlphaComponent:0.24].CGColor;
        self.lastAccent = accent;
        self.lastSurface = surface;
        self.configured = YES;
    }

    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled() || !UIView.areAnimationsEnabled;
    if (reduceMotion) {
        [self.glow removeAnimationForKey:@"taurus.settings.cardGlow"];
        self.glow.opacity = 0.48;
    } else if (![self.glow animationForKey:@"taurus.settings.cardGlow"]) {
        CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
        pulse.fromValue = @0.34;
        pulse.toValue = @0.78;
        pulse.duration = 3.1;
        pulse.autoreverses = YES;
        pulse.repeatCount = HUGE_VALF;
        pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [self.glow addAnimation:pulse forKey:@"taurus.settings.cardGlow"];
    }
}

@end

@interface SGTaurusFeatureCardSurface : UIView
@property(nonatomic,strong) CAGradientLayer *gradient;
@property(nonatomic,strong) CAGradientLayer *orb;
@property(nonatomic,strong) CAShapeLayer *edge;
@property(nonatomic,strong) UIVisualEffectView *glass;
@property(nonatomic,strong) UIColor *accent;
- (void)refresh;
@end
@implementation SGTaurusFeatureCardSurface
- (instancetype)initWithFrame:(CGRect)frame {
 if (!(self = [super initWithFrame:frame])) return nil;
 self.userInteractionEnabled = NO; self.backgroundColor = UIColor.clearColor;
 self.layer.cornerRadius = 21; self.layer.cornerCurve = kCACornerCurveContinuous; self.layer.masksToBounds = YES;
 _gradient = [CAGradientLayer layer]; _gradient.startPoint = CGPointMake(0.02,0); _gradient.endPoint = CGPointMake(0.98,1); [self.layer addSublayer:_gradient];
 _orb = [CAGradientLayer layer]; _orb.type = kCAGradientLayerRadial; _orb.startPoint = CGPointMake(0.5,0.5); _orb.endPoint = CGPointMake(1,1); [self.layer addSublayer:_orb];
 _glass = (UIVisualEffectView *)SGGlassFor(self, &kTaurusSettingsCellGlassKey); _glass.overrideUserInterfaceStyle = UIUserInterfaceStyleDark; _glass.alpha = 0.48; SGShapeGlass(_glass,21,NO);
 _edge = [CAShapeLayer layer]; _edge.fillColor = UIColor.clearColor.CGColor; _edge.lineWidth = 1; [self.layer addSublayer:_edge]; [self refresh]; return self;
}
- (void)layoutSubviews {
 [super layoutSubviews]; _gradient.frame=self.bounds;
 CGFloat d=MIN(180,MAX(112,CGRectGetHeight(self.bounds)+48)); _orb.frame=CGRectMake(CGRectGetWidth(self.bounds)-d*0.76,-d*0.42,d,d);
 _glass.frame=self.bounds; SGShapeGlass(_glass,21,NO); _edge.frame=self.bounds;
 _edge.path=[UIBezierPath bezierPathWithRoundedRect:CGRectInset(self.bounds,0.6,0.6) cornerRadius:20.4].CGPath;
}
- (void)refresh {
 UIColor *a=self.accent ?: SGGreen(); UIColor *surface=SGCardBackground();
 _gradient.colors=@[(__bridge id)[surface colorWithAlphaComponent:0.98].CGColor,(__bridge id)[a colorWithAlphaComponent:0.25].CGColor,(__bridge id)[surface colorWithAlphaComponent:0.90].CGColor]; _gradient.locations=@[@0,@0.48,@1];
 _orb.colors=@[(__bridge id)[a colorWithAlphaComponent:0.52].CGColor,(__bridge id)[a colorWithAlphaComponent:0].CGColor]; _edge.strokeColor=[a colorWithAlphaComponent:0.38].CGColor;
 if(UIAccessibilityIsReduceMotionEnabled() || !UIView.areAnimationsEnabled){[_orb removeAnimationForKey:@"taurus.featureCard.orb"];_orb.opacity=0.68;}
 else if(![_orb animationForKey:@"taurus.featureCard.orb"]){CABasicAnimation *p=[CABasicAnimation animationWithKeyPath:@"opacity"];p.fromValue=@0.42;p.toValue=@0.88;p.duration=3;p.autoreverses=YES;p.repeatCount=HUGE_VALF;p.timingFunction=[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];[_orb addAnimation:p forKey:@"taurus.featureCard.orb"];}
}
@end
void SGApplyTaurusFeatureCard(UITableViewCell *cell, UIColor *accent) {
 if(!cell)return; SGTaurusFeatureCardSurface *surface=nil;
 if([cell.backgroundView isKindOfClass:SGTaurusFeatureCardSurface.class])surface=(id)cell.backgroundView;
 else {surface=[[SGTaurusFeatureCardSurface alloc]initWithFrame:cell.bounds];surface.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;cell.backgroundView=surface;}
 surface.accent=accent ?: SGGreen();surface.frame=CGRectInset(cell.bounds,0,3);[surface refresh];
 cell.backgroundColor=UIColor.clearColor;cell.contentView.backgroundColor=UIColor.clearColor;cell.layer.masksToBounds=NO;cell.separatorInset=UIEdgeInsetsMake(0,CGRectGetWidth(cell.bounds),0,0);
}
@interface SGTaurusSettingsHeroView : UIView
@property(nonatomic,strong) CAGradientLayer *backgroundGradient;
@end

@implementation SGTaurusSettingsHeroView
- (void)layoutSubviews {
    [super layoutSubviews];
    self.backgroundGradient.frame = self.bounds;
}
@end

UIView *SGTaurusSettingsHero(NSString *title, NSString *subtitle, NSString *symbol) {
 SGTaurusSettingsHeroView *hero=[SGTaurusSettingsHeroView new];hero.backgroundColor=SGCardBackground();hero.layer.cornerRadius=25;hero.layer.cornerCurve=kCACornerCurveContinuous;hero.layer.masksToBounds=YES;hero.translatesAutoresizingMaskIntoConstraints=NO;[hero.heightAnchor constraintGreaterThanOrEqualToConstant:158].active=YES;
 CAGradientLayer *g=[CAGradientLayer layer];g.startPoint=CGPointMake(0,0);g.endPoint=CGPointMake(1,1);g.colors=@[(__bridge id)SGCardBackground().CGColor,(__bridge id)[SGGreen() colorWithAlphaComponent:0.38].CGColor,(__bridge id)SGPageBackground().CGColor];g.frame=hero.bounds;hero.backgroundGradient=g;[hero.layer addSublayer:g];
 UIView *orb=[UIView new];orb.userInteractionEnabled=NO;orb.backgroundColor=[SGGreen() colorWithAlphaComponent:0.24];orb.layer.cornerRadius=52;orb.layer.shadowColor=SGGreen().CGColor;orb.layer.shadowOpacity=0.72;orb.layer.shadowRadius=32;orb.layer.shadowOffset=CGSizeZero;orb.frame=CGRectMake(250,-22,104,104);orb.autoresizingMask=UIViewAutoresizingFlexibleLeftMargin|UIViewAutoresizingFlexibleBottomMargin;[hero addSubview:orb];
 UIImageView *mark=SGSymbolView(symbol ?: @"sparkles",22,UIImageSymbolWeightSemibold,48);mark.tintColor=UIColor.whiteColor;mark.backgroundColor=[SGGreen() colorWithAlphaComponent:0.22];mark.layer.cornerRadius=15;mark.frame=CGRectMake(18,17,48,48);mark.autoresizingMask=UIViewAutoresizingFlexibleBottomMargin;[hero addSubview:mark];
 UILabel *eyebrow=[UILabel new];eyebrow.text=@"TAURUS 2  /  SETTINGS";eyebrow.font=[UIFont systemFontOfSize:9 weight:UIFontWeightBold];eyebrow.textColor=[UIColor colorWithWhite:1 alpha:0.58];eyebrow.attributedText=[[NSAttributedString alloc]initWithString:eyebrow.text attributes:@{NSKernAttributeName:@1.35,NSForegroundColorAttributeName:eyebrow.textColor}];eyebrow.frame=CGRectMake(18,78,280,13);eyebrow.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleBottomMargin;[hero addSubview:eyebrow];
 UILabel *heading=[UILabel new];heading.text=title;heading.font=[UIFont systemFontOfSize:23 weight:UIFontWeightBold];heading.textColor=UIColor.whiteColor;heading.frame=CGRectMake(18,93,330,29);heading.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleBottomMargin;[hero addSubview:heading];
 UILabel *detail=[UILabel new];detail.text=subtitle;detail.font=[UIFont systemFontOfSize:11 weight:UIFontWeightMedium];detail.textColor=[UIColor colorWithWhite:1 alpha:0.68];detail.numberOfLines=2;detail.frame=CGRectMake(18,122,330,30);detail.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleBottomMargin;[hero addSubview:detail];return hero;
}
void SGApplyLiquidGlassToCell(UITableViewCell *cell) {
    if (!cell) return;
    SGSettingsCardBackground *background = nil;
    if ([cell.backgroundView isKindOfClass:SGSettingsCardBackground.class]) {
        background = (SGSettingsCardBackground *)cell.backgroundView;
    } else {
        UIView *previous = cell.backgroundView;
        background = [[SGSettingsCardBackground alloc] initWithFrame:cell.bounds];
        background.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        if (previous) {
            previous.frame = background.bounds;
            previous.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [background addSubview:previous];
        }
        cell.backgroundView = background;
    }
    background.frame = cell.bounds;
    [background refreshAppearance];
    cell.separatorInset = UIEdgeInsetsMake(0, CGRectGetWidth(cell.bounds), 0, 0);
    cell.backgroundColor = UIColor.clearColor;
    cell.contentView.backgroundColor = UIColor.clearColor;
}

const CGFloat SGSectionHeaderHeight = 38;
const CGFloat SGSectionGap = 20;

void SGFillCell(UITableViewCell *cell, NSString *title, NSString *subtitle, UIColor *color, NSString *symbolName) {
    UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
    content.text = title;
    content.secondaryText = subtitle;
    content.textProperties.font = SGTitleFont();
    content.textProperties.color = color ?: UIColor.whiteColor;
    content.secondaryTextProperties.font = SGSubtitleFont();
    content.secondaryTextProperties.color = SGGrey();
    content.textToSecondaryTextVerticalPadding = 0;
    content.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(10, 16, 10, 16);
    if (symbolName) {
        content.image = [UIImage systemImageNamed:symbolName withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightRegular]];
        content.imageProperties.tintColor = color ?: UIColor.whiteColor;
        content.imageToTextPadding = 14;
    }
    cell.contentConfiguration = content;
    cell.backgroundColor = UIColor.clearColor;
    cell.contentView.backgroundColor = UIColor.clearColor;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
}

UIView *SGSectionHeader(UITableView *table, NSString *title) {
    UILabel *label = [UILabel new];
    label.text = title.uppercaseString;
    label.font = [UIFont systemFontOfSize:10 weight:UIFontWeightSemibold];
    label.textColor = [UIColor colorWithWhite:1 alpha:0.48];
    label.attributedText = [[NSAttributedString alloc] initWithString:label.text
        attributes:@{NSKernAttributeName:@1.05, NSForegroundColorAttributeName:label.textColor}];
    label.frame = CGRectMake(16, 19, table.bounds.size.width - 32, 15);
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, table.bounds.size.width, SGSectionHeaderHeight)];
    [header addSubview:label];
    return header;
}

static const CGFloat kFooterTop = 8, kFooterBottom = 4;

static CGFloat footerTextHeight(UITableView *table, NSString *text) {
    // An inset grouped table narrows its footers by its side margins, and the label wraps at that width.
    CGFloat inset = table.style == UITableViewStyleInsetGrouped ? table.layoutMargins.left + table.layoutMargins.right : 0;
    CGFloat width = MAX(table.bounds.size.width - inset - 32, 100);
    return ceil([text boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX)
                                   options:NSStringDrawingUsesLineFragmentOrigin
                                attributes:@{NSFontAttributeName: SGSubtitleFont()}
                                   context:nil].size.height);
}

UIView *SGSectionFooter(UITableView *table, NSString *text) {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = SGSubtitleFont();
    label.textColor = SGGrey();
    label.numberOfLines = 0;
    label.frame = CGRectMake(16, kFooterTop, table.bounds.size.width - 32, footerTextHeight(table, text));
    label.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, table.bounds.size.width, SGSectionFooterHeight(table, text))];
    [footer addSubview:label];
    return footer;
}

CGFloat SGSectionFooterHeight(UITableView *table, NSString *text) {
    return kFooterTop + footerTextHeight(table, text) + kFooterBottom;
}

UITableViewCell *SGDequeueCell(UITableView *table, NSString *identifier) {
    return [table dequeueReusableCellWithIdentifier:identifier]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
}

static CGFloat brightness(UIColor *color) {
    CGFloat white = 0;
    [color getWhite:&white alpha:NULL];
    return white;
}

// Spotify's list labels carry its typeface: 13pt titles and 11pt grey subtitles.
void SGAdoptFonts(UIView *list, UIView *row) {
    if (sg_titleFont && sg_subtitleFont) return;
    SGForEachView(list, ^(UIView *v) {
        if (![v isKindOfClass:UILabel.class] || SGIsInside(v, row)) return;
        UILabel *label = (UILabel *)v;
        if (label.text.length < 2) return;
        CGFloat size = label.font.pointSize, white = brightness(label.textColor);
        if (size == 13 && !sg_titleFont) sg_titleFont = label.font;
        if (size == 11 && !sg_subtitleFont && white > 0.3 && white < 0.95) sg_subtitleFont = label.font;
    });
}

UIViewController *SGTopController(void) {
    UIViewController *top = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden) continue;
            if (!top || window.isKeyWindow) top = window.rootViewController;
        }
    }
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}

NSString *const SGRepoURL = @"https://github.com/samj-exe/taurus";
NSString *const SGDiscordURL = @"https://discord.gg/NsY79sGXny";

void SGOpenURL(NSString *url) {
    NSURL *target = url ? [NSURL URLWithString:url] : nil;
    if (!target) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIApplication.sharedApplication openURL:target options:@{} completionHandler:nil];
    });
}

void SGPresentDark(UIViewController *vc) {
    if (vc) vc.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
}
