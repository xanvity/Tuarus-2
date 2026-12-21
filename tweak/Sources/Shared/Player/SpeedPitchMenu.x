#import <objc/runtime.h>
#import <CoreText/SFNTLayoutTypes.h>
#import "Core/SGCore.h"
#import "Settings/SGPageStyle.h"
#import "Shared/AudioEffects/AudioEffects.h"
#import "Shared/Haptics/Haptics.h"
#import "SpeedPitch.h"

// A menu this soon after the more button's tap is the player's.
static const NSTimeInterval kMenuAfterTap = 3;
static const CGFloat kRowHeight = 56, kSliderBlockHeight = 72, kFollowHeight = 44, kPanelBottom = 12;
static const CGFloat kSideMargin = 16, kGrid = 8;
static const NSTimeInterval kOpenDuration = 0.45;

static UIColor *primary(void) {
    return UIColor.whiteColor;
}

// White at the weight the sheet's own secondary text is, a step firmer with Increase Contrast.
static UIColor *secondary(void) {
    return [UIColor colorWithWhite:1 alpha:UIAccessibilityDarkerSystemColorsEnabled() ? 0.80 : 0.65];
}

// The system font at a text style's size, which stops growing past `largest` so the row still fits.
static UIFont *font(UIFontTextStyle style, UIFontWeight weight, UIContentSizeCategory largest) {
    UIContentSizeCategory current = UIApplication.sharedApplication.preferredContentSizeCategory;
    if (largest && UIContentSizeCategoryCompareToCategory(current, largest) == NSOrderedDescending) current = largest;
    UITraitCollection *traits = [UITraitCollection traitCollectionWithPreferredContentSizeCategory:current];
    CGFloat size = [UIFont preferredFontForTextStyle:style compatibleWithTraitCollection:traits].pointSize;
    return [UIFont systemFontOfSize:size weight:weight];
}

// Digits of one width, so a value does not shuffle as it counts.
static UIFont *monospacedDigits(UIFont *base) {
    if (!base) return nil;
    NSArray *features = @[@{UIFontFeatureTypeIdentifierKey: @(kNumberSpacingType), UIFontFeatureSelectorIdentifierKey: @(kMonospacedNumbersSelector)}];
    UIFontDescriptor *descriptor = [base.fontDescriptor fontDescriptorByAddingAttributes:@{UIFontDescriptorFeatureSettingsAttribute: features}];
    return [UIFont fontWithDescriptor:descriptor size:base.pointSize];
}

static void animateOpen(void (^animations)(void), void (^completion)(BOOL finished)) {
    if (UIAccessibilityIsReduceMotionEnabled()) {
        [UIView performWithoutAnimation:animations];
        if (completion) completion(YES);
        return;
    }
    [UIView animateWithDuration:kOpenDuration delay:0 usingSpringWithDamping:1 initialSpringVelocity:0
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:animations completion:completion];
}
static const float kMinSpeed = 0.5f, kMaxSpeed = 2, kSpeedStep = 0.05f;
static const float kMaxPitch = 12;
// Speed is applied at most this often while the slider moves.
static const NSTimeInterval kSpeedInterval = 0.05;
static NSTimeInterval sg_moreTappedAt;
static BOOL sg_open;
static char kBlockKey, kDecidedKey, kWatchedKey, kShownAtKey, kRowsInKey, kAccessoryKey;

#pragma mark - the block

NSNotificationName const SGSpeedPitchChangedNotification = @"SGSpeedPitchChangedNotification";

@interface SGSpeedPitchView : UIView
@property (nonatomic, weak) UITableView *table;
@property (nonatomic) BOOL inFooter;
// The sliders alone: no row, the panel at the top and always open.
@property (nonatomic) BOOL panelOnly;
- (CGFloat)desiredHeight;
- (UIView *)accessoryView;
- (void)setAccessoryView:(UIView *)accessoryView;
@end

@implementation SGSpeedPitchView {
    UIControl *_row;
    UIImageView *_icon, *_chevron;
    UILabel *_title, *_summary;
    UIView *_panel;
    UILabel *_speedName, *_pitchName, *_followName, *_reverbName;
    UIButton *_speedValue, *_pitchValue, *_reverbValue;
    UISlider *_speed, *_pitch, *_reverb;
    UISwitch *_follow;
    UIView *_accessoryView;
    float _shownSpeed, _shownPitch, _shownReverb;
    NSTimeInterval _speedSentAt;
    BOOL _speedPending;
    NSUInteger _toggleGen;
}

static UIImage *symbol(NSString *name, CGFloat size, UIImageSymbolWeight weight) {
    return [UIImage systemImageNamed:name withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size weight:weight]];
}

// A glyph with its colour drawn in, so it never passes through a tint on its way to the screen.
static UIImage *paintedSymbol(NSString *name, CGFloat size, UIImageSymbolWeight weight, UIColor *color) {
    return [symbol(name, size, weight) imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
}

static UILabel *makeLabel(UIFont *font, UIColor *color) {
    UILabel *label = [UILabel new];
    label.font = font;
    label.textColor = color;
    label.adjustsFontForContentSizeCategory = NO;
    return label;
}

- (UIButton *)valueButton:(SEL)reset {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.titleLabel.font = monospacedDigits(font(UIFontTextStyleSubheadline, UIFontWeightSemibold, UIContentSizeCategoryExtraLarge));
    button.tintColor = primary();
    [button setTitleColor:primary() forState:UIControlStateNormal];
    [button setTitleColor:[primary() colorWithAlphaComponent:0.4] forState:UIControlStateHighlighted];
    [button setTitleColor:primary() forState:UIControlStateDisabled];
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentRight;
    button.accessibilityHint = @"Resets it";
    [button addTarget:self action:reset forControlEvents:UIControlEventTouchUpInside];
    return button;
}

// A glyph centred in a box of one size, so both sliders' tracks start and end at the same x.
static UIImage *endImage(NSString *name, CGFloat size) {
    UIImage *glyph = paintedSymbol(name, size, UIImageSymbolWeightMedium, secondary());
    CGSize box = CGSizeMake(24, 24);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:box] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [glyph drawAtPoint:CGPointMake((box.width - glyph.size.width) / 2, (box.height - glyph.size.height) / 2)];
    }];
}

- (UISlider *)slider:(float)min max:(float)max normal:(float)normal minImage:(NSString *)minImage maxImage:(NSString *)maxImage {
    UISlider *slider = [UISlider new];
    slider.minimumValue = min;
    slider.maximumValue = max;
    UIColor *track = [UIColor colorWithWhite:1 alpha:0.2];
    slider.minimumTrackTintColor = track;
    slider.maximumTrackTintColor = track;
    slider.minimumValueImage = endImage(minImage, 13);
    slider.maximumValueImage = endImage(maxImage, 17);
    UIView *tick = [UIView new];
    tick.backgroundColor = secondary();
    tick.layer.cornerRadius = 1;
    tick.userInteractionEnabled = NO;
    tick.tag = (NSInteger)(normal * 1000);
    [slider insertSubview:tick atIndex:0];
    [slider addTarget:self action:@selector(sliderMoved:) forControlEvents:UIControlEventValueChanged];
    [slider addTarget:self action:@selector(sliderReleased:) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    return slider;
}

// The tick at the normal value's x on the track, found the way the thumb is placed.
static void placeTick(UISlider *slider) {
    UIView *tick = slider.subviews.firstObject;
    if (tick.subviews.count || tick.class != UIView.class) return;
    CGRect track = [slider trackRectForBounds:slider.bounds];
    float normal = tick.tag / 1000.0f;
    CGRect thumb = [slider thumbRectForBounds:slider.bounds trackRect:track value:normal];
    tick.frame = CGRectMake(roundf(CGRectGetMidX(thumb)) - 1, CGRectGetMidY(track) - 6, 2, 12);
    [slider sendSubviewToBack:tick];
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    self.clipsToBounds = YES;
    self.backgroundColor = UIColor.clearColor;
    self.tintColor = primary();

    _row = [UIControl new];
    [_row addTarget:self action:@selector(toggle) forControlEvents:UIControlEventTouchUpInside];
    [_row addTarget:self action:@selector(rowHighlight) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [_row addTarget:self action:@selector(rowUnhighlight) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    _row.isAccessibilityElement = YES;
    _row.accessibilityTraits = UIAccessibilityTraitButton;
    [self addSubview:_row];

    _icon = [[UIImageView alloc] initWithImage:paintedSymbol(@"slider.horizontal.3", 20, UIImageSymbolWeightRegular, secondary())];
    _icon.contentMode = UIViewContentModeCenter;
    _title = makeLabel(font(UIFontTextStyleBody, UIFontWeightRegular, UIContentSizeCategoryExtraLarge), primary());
    _title.text = @"Speed, pitch and reverb";
    _summary = makeLabel(monospacedDigits(font(UIFontTextStyleSubheadline, UIFontWeightRegular, UIContentSizeCategoryExtraLarge)), secondary());
    _summary.textAlignment = NSTextAlignmentRight;
    _chevron = [[UIImageView alloc] initWithImage:paintedSymbol(@"chevron.down", 13, UIImageSymbolWeightSemibold, secondary())];
    _chevron.contentMode = UIViewContentModeCenter;
    for (UIView *view in @[_icon, _title, _summary, _chevron]) {
        view.userInteractionEnabled = NO;
        [_row addSubview:view];
    }

    _panel = [UIView new];
    _panel.clipsToBounds = NO;
    [self addSubview:_panel];
    UIFont *nameFont = font(UIFontTextStyleSubheadline, UIFontWeightRegular, UIContentSizeCategoryExtraLarge);
    _speedName = makeLabel(nameFont, secondary());
    _speedName.text = @"Speed";
    _pitchName = makeLabel(nameFont, secondary());
    _pitchName.text = @"Pitch";
    _speedValue = [self valueButton:@selector(resetSpeed)];
    _pitchValue = [self valueButton:@selector(resetPitch)];
    _speed = [self slider:kMinSpeed max:kMaxSpeed normal:1 minImage:@"tortoise.fill" maxImage:@"hare.fill"];
    _speed.accessibilityLabel = @"Speed";
    _pitch = [self slider:-kMaxPitch max:kMaxPitch normal:0 minImage:@"arrow.down" maxImage:@"arrow.up"];
    _pitch.accessibilityLabel = @"Pitch";
    _reverbName = makeLabel(nameFont, secondary());
    _reverbName.text = @"Reverb";
    _reverbValue = [self valueButton:@selector(resetReverb)];
    _reverb = [self slider:0 max:100 normal:0 minImage:@"speaker.slash.fill" maxImage:@"speaker.wave.3.fill"];
    _reverb.accessibilityLabel = @"Reverb";
    _followName = makeLabel(nameFont, secondary());
    _followName.text = @"Pitch follows speed";
    _followName.adjustsFontSizeToFitWidth = YES;
    _followName.minimumScaleFactor = 0.8;
    _followName.isAccessibilityElement = NO;
    _follow = [UISwitch new];
    _follow.onTintColor = SGGreen();
    _follow.accessibilityLabel = @"Pitch follows speed";
    _follow.accessibilityHint = @"Faster plays higher, as a record does";
    [_follow addTarget:self action:@selector(followChanged) forControlEvents:UIControlEventValueChanged];
    for (UIView *view in @[_speedName, _speedValue, _speed, _followName, _follow, _pitchName, _pitchValue, _pitch,
                           _reverbName, _reverbValue, _reverb]) [_panel addSubview:view];

    [self refresh];
    return self;
}

// The sliders' part: speed, the switch, and pitch unless it follows speed.
static CGFloat panelHeight(void) {
    return kSliderBlockHeight * 2 + kFollowHeight + (SGPlayerPitchFollowsSpeed() ? 0 : kSliderBlockHeight) + kPanelBottom;
}

+ (CGFloat)heightOpen:(BOOL)open {
    return kRowHeight + (open ? panelHeight() : 0);
}

- (void)setPanelOnly:(BOOL)panelOnly {
    if (_panelOnly == panelOnly) return;
    _panelOnly = panelOnly;
    [self refresh];
}

- (CGFloat)desiredHeight {
    return [SGSpeedPitchView heightOpen:sg_open] + (self.accessoryView ? kRowHeight : 0);
}

- (UIView *)accessoryView {
    return _accessoryView;
}

- (void)setAccessoryView:(UIView *)accessoryView {
    if (_accessoryView == accessoryView) return;
    [_accessoryView removeFromSuperview];
    _accessoryView = accessoryView;
    if (accessoryView) [self addSubview:accessoryView];
    CGRect frame = self.frame;
    frame.size.height = [self desiredHeight];
    self.frame = frame;
    [self setNeedsLayout];
    if (!self.table || self.panelOnly) return;
    if (self.inFooter) self.table.tableFooterView = self;
    else self.table.tableHeaderView = self;
    [self.table invalidateIntrinsicContentSize];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, side = kSideMargin;
    _row.frame = CGRectMake(0, 0, width, kRowHeight);
    _icon.frame = CGRectMake(side, (kRowHeight - 24) / 2, 24, 24);
    _chevron.frame = CGRectMake(width - side - 20, (kRowHeight - 20) / 2, 20, 20);
    CGFloat titleX = side + 24 + side;
    CGFloat titleWidth = MIN([_title sizeThatFits:CGSizeMake(CGFLOAT_MAX, kRowHeight)].width, CGRectGetMinX(_chevron.frame) - titleX - kGrid);
    _title.frame = CGRectMake(titleX, 0, titleWidth, kRowHeight);
    CGFloat summaryX = CGRectGetMaxX(_title.frame) + kGrid;
    _summary.frame = CGRectMake(summaryX, 0, MAX(0, CGRectGetMinX(_chevron.frame) - kGrid - summaryX), kRowHeight);

    _row.hidden = self.panelOnly;
    // Pitch stays laid out under the switch when it folds away, so it fades where it was rather than moving.
    _panel.frame = CGRectMake(0, self.panelOnly ? 0 : kRowHeight, width, panelHeight());
    CGFloat y = 0;
    for (NSArray<UIView *> *line in @[@[_speedName, _speedValue, _speed], @[_followName, _follow], @[_reverbName, _reverbValue, _reverb],
                                      @[_pitchName, _pitchValue, _pitch]]) {
        if (line.count == 2) {
            CGSize toggle = [_follow sizeThatFits:CGSizeZero];
            line[1].frame = CGRectMake(width - side - toggle.width, y + roundf((kFollowHeight - toggle.height) / 2), toggle.width, toggle.height);
            line[0].frame = CGRectMake(side, y, MAX(0, CGRectGetMinX(line[1].frame) - kGrid - side), kFollowHeight);
            y += kFollowHeight;
            continue;
        }
        line[0].frame = CGRectMake(side, y + 4, width / 2 - side, 24);
        line[1].frame = CGRectMake(width / 2, y + 4, width / 2 - side, 24);
        line[2].frame = CGRectMake(side, y + 30, width - 2 * side, 36);
        [line[2] layoutIfNeeded];
        placeTick((UISlider *)line[2]);
        y += kSliderBlockHeight;
    }
    if (self.accessoryView) {
        self.accessoryView.frame = CGRectMake(0, self.bounds.size.height - kRowHeight, width, kRowHeight);
        [self.accessoryView setNeedsLayout];
        [self.accessoryView layoutIfNeeded];
    }
}

#pragma mark state

static float snappedSpeed(float value) {
    float speed = roundf(value / kSpeedStep) * kSpeedStep;
    return fabsf(speed - 1) < kSpeedStep * 0.6f ? 1 : speed;
}

static NSString *speedText(float speed) {
    return [NSString stringWithFormat:@"%.2f×", speed];
}

static NSString *pitchText(float semitones) {
    return [NSString stringWithFormat:@"%+.0f st", semitones];
}

static NSString *summaryText(float speed, float pitch, float reverb) {
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    if (speed != 1) [parts addObject:speedText(speed)];
    if (pitch != 0 && !SGPlayerPitchFollowsSpeed()) [parts addObject:pitchText(pitch)];
    if (reverb > 0) [parts addObject:[NSString stringWithFormat:@"%.0f%% rev", reverb]];
    return parts.count ? [parts componentsJoinedByString:@" · "] : @"Normal";
}

// Public summary used by both player-menu implementations.
NSString *SGSpeedPitchSummary(void) {
    return summaryText((float)SGPlayerSpeed(), SGPlayerPitch(), (float)SGDSPNumber(SGKeyDSPReverbAmount));
}

- (void)refresh {
    float speed = (float)SGPlayerSpeed();
    float pitch = SGPlayerPitch();
    float reverb = (float)SGDSPNumber(SGKeyDSPReverbAmount);
    BOOL follows = SGPlayerPitchFollowsSpeed();
    _speed.value = speed;
    _pitch.value = pitch;
    _reverb.value = reverb;
    _follow.on = follows;
    _speedValue.enabled = speed != 1;
    _pitchValue.enabled = pitch != 0 && !follows;
    _reverbValue.enabled = reverb > 0;
    [_speedValue setTitle:speedText(speed) forState:UIControlStateNormal];
    [_pitchValue setTitle:pitchText(pitch) forState:UIControlStateNormal];
    [_reverbValue setTitle:[NSString stringWithFormat:@"%.0f%%", reverb] forState:UIControlStateNormal];
    _summary.text = summaryText(speed, pitch, reverb);
    _pitchName.alpha = _pitchValue.alpha = _pitch.alpha = follows ? 0 : 1;
    _pitch.userInteractionEnabled = !follows;
    _chevron.transform = sg_open ? CGAffineTransformMakeRotation((CGFloat)M_PI) : CGAffineTransformIdentity;
    _panel.hidden = !(sg_open || self.panelOnly);
    _panel.alpha = sg_open || self.panelOnly ? 1 : 0;
    _row.accessibilityValue = _summary.text;
    [_panel setNeedsLayout];
    [_panel layoutIfNeeded];
    _shownSpeed = speed;
    _shownPitch = pitch;
    _shownReverb = reverb;
}

static void postChanged(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:SGSpeedPitchChangedNotification object:nil];
}

- (void)applySpeed:(float)speed force:(BOOL)force {
    speed = snappedSpeed(speed);
    NSTimeInterval now = CACurrentMediaTime();
    if (!force && _speedPending && now - _speedSentAt < kSpeedInterval) return;
    _speedPending = NO;
    _speedSentAt = now;
    SGSetPlayerSpeed(speed);
    _speedValue.enabled = speed != 1;
    [_speedValue setTitle:speedText(speed) forState:UIControlStateNormal];
    _summary.text = summaryText(speed, _pitch.value, _reverb.value);
    postChanged();
}

- (void)sliderMoved:(UISlider *)slider {
    if (slider == _speed) {
        float speed = snappedSpeed(slider.value);
        _speedValue.enabled = speed != 1;
        [_speedValue setTitle:speedText(speed) forState:UIControlStateNormal];
        _summary.text = summaryText(speed, _pitch.value, _reverb.value);
        _speedPending = YES;
        [self applySpeed:speed force:NO];
        return;
    }
    if (slider == _pitch) {
        float pitch = roundf(slider.value);
        _pitchValue.enabled = pitch != 0;
        [_pitchValue setTitle:pitchText(pitch) forState:UIControlStateNormal];
        _summary.text = summaryText(_speed.value, pitch, _reverb.value);
        SGSetPlayerPitch(pitch);
        postChanged();
        return;
    }
    float reverb = roundf(slider.value);
    _reverbValue.enabled = reverb > 0;
    [_reverbValue setTitle:[NSString stringWithFormat:@"%.0f%%", reverb] forState:UIControlStateNormal];
    _summary.text = summaryText(_speed.value, _pitch.value, reverb);
    SGDSPSetReverbAmount(reverb);
    postChanged();
}

- (void)sliderReleased:(UISlider *)slider {
    if (slider == _speed) {
        [self applySpeed:slider.value force:YES];
    }
}

- (void)resetSpeed {
    _speed.value = 1;
    [self applySpeed:1 force:YES];
}

- (void)resetPitch {
    _pitch.value = 0;
    _pitchValue.enabled = NO;
    [_pitchValue setTitle:pitchText(0) forState:UIControlStateNormal];
    _summary.text = summaryText(_speed.value, 0, _reverb.value);
    SGSetPlayerPitch(0);
    postChanged();
}

- (void)resetReverb {
    _reverb.value = 0;
    _reverbValue.enabled = NO;
    [_reverbValue setTitle:@"0%" forState:UIControlStateNormal];
    _summary.text = summaryText(_speed.value, _pitch.value, 0);
    SGDSPSetReverbAmount(0);
    postChanged();
}

- (void)followChanged {
    BOOL follows = _follow.on;
    SGSetPlayerPitchFollowsSpeed(follows);
    if (follows) _pitch.value = 0;
    _pitchValue.enabled = _pitch.value != 0 && !follows;
    _pitch.userInteractionEnabled = !follows;
    _summary.text = summaryText(_speed.value, _pitch.value, _reverb.value);
    [UIView animateWithDuration:0.25 animations:^{
        self->_pitchName.alpha = self->_pitchValue.alpha = self->_pitch.alpha = follows ? 0 : 1;
        [self resize];
    }];
    postChanged();
}

- (void)rowHighlight {
    _row.backgroundColor = [UIColor colorWithWhite:1 alpha:0.06];
}

- (void)rowUnhighlight {
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
        self->_row.backgroundColor = UIColor.clearColor;
    } completion:nil];
}

- (void)resize {
    CGRect frame = self.frame;
    frame.size.height = [self desiredHeight];
    self.frame = frame;
    if (self.panelOnly) {
        [self setNeedsLayout];
        [self layoutIfNeeded];
        return;
    }
    if (!self.table) return;
    if (self.inFooter) self.table.tableFooterView = self;
    else self.table.tableHeaderView = self;
    [self.table beginUpdates];
    [self.table endUpdates];
    [self.table invalidateIntrinsicContentSize];
    [self.table layoutIfNeeded];
}

- (void)toggle {
    sg_open = !sg_open;
    NSUInteger gen = ++_toggleGen;
    _panel.hidden = NO;
    if (sg_open) {
        [_panel setNeedsLayout];
        [_panel layoutIfNeeded];
    }
    [self resize];
    animateOpen(^{
        self->_chevron.transform = sg_open ? CGAffineTransformMakeRotation((CGFloat)M_PI) : CGAffineTransformIdentity;
        self->_panel.alpha = sg_open ? 1 : 0;
    }, ^(BOOL finished) {
        if (gen != self->_toggleGen) return;
        self->_panel.hidden = !sg_open;
        self->_panel.alpha = sg_open ? 1 : 0;
    });
}

@end

#pragma mark - standalone panel

UIView *SGSpeedPitchPanelMake(void) {
    SGSpeedPitchView *panel = [[SGSpeedPitchView alloc] initWithFrame:CGRectMake(0, 0, 320, panelHeight())];
    panel.panelOnly = YES;
    return panel;
}

CGFloat SGSpeedPitchPanelHeight(void) {
    return panelHeight();
}

UIView *SGSpeedPitchPanelCreate(void) {
    return SGSpeedPitchPanelMake();
}

void SGSpeedPitchPanelRefresh(UIView *panel) {
    if ([panel isKindOfClass:SGSpeedPitchView.class]) [(SGSpeedPitchView *)panel refresh];
}

void SGSpeedPitchPanelLayout(UIView *panel, CGFloat width) {
    if (![panel isKindOfClass:SGSpeedPitchView.class]) return;
    SGSpeedPitchView *view = (SGSpeedPitchView *)panel;
    CGRect frame = view.frame;
    frame.size.width = width;
    frame.size.height = panelHeight();
    view.frame = frame;
    [view setNeedsLayout];
    [view layoutIfNeeded];
}

void SGSpeedPitchApplyPreset(double speed, float semitones, float reverbAmount, BOOL reverbEnabled) {
    SGSetPlayerSpeed(speed);
    SGSetPlayerPitch(semitones);
    SGDSPSetReverbAmount(reverbAmount);
    SGDSPSetSwitch(SGKeyDSPReverb, reverbEnabled);
}

void SGSpeedPitchResetPreset(void) {
    SGSpeedPitchApplyPreset(1.0, 0.0f, 0.0f, NO);
}

void SGSpeedPitchSetReverb(float amount, BOOL enabled) {
    SGDSPSetReverbAmount(amount);
    SGDSPSetSwitch(SGKeyDSPReverb, enabled);
}

void SGSpeedPitchCurrentPreset(double *speed, float *semitones, float *reverbAmount, BOOL *reverbEnabled) {
    if (speed) *speed = SGPlayerSpeed();
    if (semitones) *semitones = SGPlayerPitch();
    if (reverbAmount) *reverbAmount = (float)SGDSPNumber(SGKeyDSPReverbAmount);
    if (reverbEnabled) *reverbEnabled = SGDSPSwitch(SGKeyDSPReverb);
}

void SGSpeedPitchSyncDSP(void) {
    SGDSPSetReverbAmount(SGDSPNumber(SGKeyDSPReverbAmount));
    SGDSPSetSwitch(SGKeyDSPReverb, SGDSPSwitch(SGKeyDSPReverb));
}

#pragma mark - the player's more button

@interface SGMoreTapWatcher : NSObject <UIGestureRecognizerDelegate>
@end

@implementation SGMoreTapWatcher
- (void)tapped {
    sg_moreTappedAt = CACurrentMediaTime();
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)recognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return YES;
}
@end

void SGPlayerMenuWatchMoreButton(UIView *button) {
    if (!button || objc_getAssociatedObject(button, &kWatchedKey)) return;
    static SGMoreTapWatcher *watcher;
    if (!watcher) watcher = [SGMoreTapWatcher new];
    objc_setAssociatedObject(button, &kWatchedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if ([button isKindOfClass:UIControl.class]) {
        [(UIControl *)button addTarget:watcher action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside | UIControlEventPrimaryActionTriggered];
    }
    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:watcher action:@selector(tapped)];
    tap.cancelsTouchesInView = NO;
    tap.delaysTouchesEnded = NO;
    tap.delegate = watcher;
    [button addGestureRecognizer:tap];
}

#pragma mark - the menu

static BOOL presentedFromPlayer(UIViewController *menu) {
    UIViewController *presenter = menu.navigationController.presentingViewController ?: menu.presentingViewController;
    for (UIViewController *vc = presenter; vc; vc = vc.parentViewController) {
        if ([NSStringFromClass(vc.class) containsString:@"NowPlaying"]) return YES;
    }
    return NO;
}

static void logStructure(UIView *view, int depth, NSMutableString *out) {
    if (depth > 6 || out.length > 3000) return;
    [out appendFormat:@"\n%*s%@ %@", depth * 2, "", NSStringFromClass(view.class), NSStringFromCGRect(view.frame)];
    for (UIView *child in view.subviews) {
        if ([child isKindOfClass:UITableViewCell.class]) {
            [out appendFormat:@"\n%*scell %@", (depth + 1) * 2, "", NSStringFromCGRect(child.frame)];
            continue;
        }
        logStructure(child, depth + 1, out);
    }
}

static UITableView *findTable(UIView *root, int depth) {
    if ([root isKindOfClass:UITableView.class]) return (UITableView *)root;
    if (depth > 5) return nil;
    for (UIView *child in root.subviews) {
        UITableView *table = findTable(child, depth + 1);
        if (table) return table;
    }
    return nil;
}

static BOOL isPlayerMenu(UIViewController *menu) {
    NSNumber *decided = objc_getAssociatedObject(menu, &kDecidedKey);
    if (decided) return decided.boolValue;
    BOOL tapped = sg_moreTappedAt && CACurrentMediaTime() - sg_moreTappedAt < kMenuAfterTap;
    BOOL fromPlayer = presentedFromPlayer(menu);
    BOOL ours = tapped || fromPlayer;
    if (tapped) sg_moreTappedAt = 0;
    objc_setAssociatedObject(menu, &kDecidedKey, @(ours), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIViewController *presenter = menu.navigationController.presentingViewController ?: menu.presentingViewController;
    SGLog(@"speed and pitch: a context menu, %@ (tapped %d, presented by %@)", ours ? @"the player's" : @"not the player's", tapped,
          presenter ? NSStringFromClass(presenter.class) : @"nothing");
    return ours;
}

static void clearDimmingInContainer(UIView *container, int depth) {
    if (!container || depth > 4) return;
    for (UIView *subview in container.subviews) {
        NSString *className = NSStringFromClass(subview.class);
        BOOL looksLikeDimming = [className containsString:@"Dimming"] ||
                                [className containsString:@"Backdrop"] ||
                                (subview.userInteractionEnabled && subview.alpha > 0 && subview.backgroundColor &&
                                 ![subview isKindOfClass:UITableView.class] &&
                                 ![subview isKindOfClass:UITableViewCell.class] &&
                                 ![subview isKindOfClass:SGSpeedPitchView.class]);
        if (looksLikeDimming && ![className containsString:@"Navigation"] && ![className containsString:@"LayoutContainer"]) {
            subview.alpha = 0;
            subview.backgroundColor = UIColor.clearColor;
        }
        clearDimmingInContainer(subview, depth + 1);
    }
}

static void clearSheetBackdrop(UIViewController *menu) {
    if (!isPlayerMenu(menu)) return;
    UIPresentationController *pc = menu.navigationController.presentationController ?: menu.presentationController;
    UIView *container = pc.containerView;
    if (!container) return;
    container.backgroundColor = UIColor.clearColor;
    clearDimmingInContainer(container, 0);
}

BOOL SGSpeedPitchMenuIsPlayer(UIViewController *menu) {
    return menu && isPlayerMenu(menu);
}

BOOL SGSpeedPitchMenuSetAccessory(UIViewController *menu, UIView *accessory) {
    if (!menu || !accessory) return NO;
    SGSpeedPitchView *block = objc_getAssociatedObject(menu, &kBlockKey);
    if (!block) {
        UITableView *table = findTable(menu.viewIfLoaded, 0);
        if (!table) return NO;
        BOOL headerFree = !table.tableHeaderView || table.tableHeaderView.bounds.size.height < 1;
        BOOL footerFree = !table.tableFooterView || table.tableFooterView.bounds.size.height < 1;
        if (!headerFree && !footerFree) return NO;
    }
    objc_setAssociatedObject(menu, &kAccessoryKey, accessory, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [block setAccessoryView:accessory];
    return YES;
}

#pragma mark - Spotify's rows

static NSInteger rowCount(UITableView *table) {
    NSInteger rows = 0;
    for (NSInteger section = 0; section < table.numberOfSections; section++) rows += [table numberOfRowsInSection:section];
    return rows;
}

static BOOL spinning(UIView *view, int depth) {
    if ([view isKindOfClass:UIActivityIndicatorView.class]) return ((UIActivityIndicatorView *)view).isAnimating && !view.isHidden && view.alpha > 0.01;
    if (depth > 6) return NO;
    for (UIView *child in view.subviews) {
        if (spinning(child, depth + 1)) return YES;
    }
    return NO;
}

// Once, when the rows are first seen, and said only when they were late.
static void noteRows(UIViewController *menu, UITableView *table) {
    NSNumber *shownAt = objc_getAssociatedObject(menu, &kShownAtKey);
    if (!shownAt || objc_getAssociatedObject(menu, &kRowsInKey) || !table || rowCount(table) == 0) return;
    objc_setAssociatedObject(menu, &kRowsInKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    NSTimeInterval after = CACurrentMediaTime() - shownAt.doubleValue;
    if (after > 0.5) SGLog(@"speed and pitch: Spotify's rows came in %.1f s after the menu appeared", after);
}

static void watchRows(UIViewController *menu) {
    if (objc_getAssociatedObject(menu, &kShownAtKey)) return;
    objc_setAssociatedObject(menu, &kShownAtKey, @(CACurrentMediaTime()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UITableView *table = findTable(menu.view, 0);
    if (table && rowCount(table)) {
        objc_setAssociatedObject(menu, &kRowsInKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    __weak UIViewController *weakMenu = menu;
    for (NSNumber *wait in @[@2, @6, @15, @40]) {
        CFTimeInterval due = CACurrentMediaTime() + wait.doubleValue;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIViewController *shown = weakMenu;
            if (!shown.viewIfLoaded.window || objc_getAssociatedObject(shown, &kRowsInKey)) return;
            UITableView *rows = findTable(shown.view, 0);
            noteRows(shown, rows);
            if (objc_getAssociatedObject(shown, &kRowsInKey)) return;
            SGLog(@"speed and pitch: no rows of Spotify's %@ s after the menu appeared (this check ran %.2f s late), spinner %@, table %.0fx%.0f holding %.0f",
                  wait, CACurrentMediaTime() - due, spinning(shown.view, 0) ? @"spinning" : @"not spinning",
                  rows.bounds.size.width, rows.bounds.size.height, rows.contentSize.height);
        });
    }
}

static void install(UIViewController *menu) {
    UIView *root = menu.viewIfLoaded;
    if (!root || !isPlayerMenu(menu)) return;
    UITableView *table = findTable(root, 0);
    SGSpeedPitchView *block = objc_getAssociatedObject(menu, &kBlockKey);
    if (!table) {
        static int logged;
        if (logged++ < 3) SGLog(@"speed and pitch: no table in %@, speed and pitch left out", NSStringFromClass(menu.class));
        return;
    }
    CGFloat width = table.bounds.size.width;
    if (width <= 0) return;
    if (!block) {
        static BOOL described;
        if (!described) {
            described = YES;
            NSMutableString *structure = [NSMutableString string];
            logStructure(root, 0, structure);
            SGLog(@"speed and pitch: table %@ header %@ footer %@, structure:%@", NSStringFromClass(table.class),
                  table.tableHeaderView ? NSStringFromClass(table.tableHeaderView.class) : @"none",
                  table.tableFooterView ? NSStringFromClass(table.tableFooterView.class) : @"none", structure);
        }
        BOOL headerFree = !table.tableHeaderView || table.tableHeaderView.bounds.size.height < 1;
        BOOL footerFree = !table.tableFooterView || table.tableFooterView.bounds.size.height < 1;
        if (!headerFree && !footerFree) {
            SGLog(@"speed and pitch: the table's header and footer are both Spotify's, speed and pitch left out");
            objc_setAssociatedObject(menu, &kDecidedKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        block = [[SGSpeedPitchView alloc] initWithFrame:CGRectMake(0, 0, width, [SGSpeedPitchView heightOpen:sg_open])];
        block.inFooter = !headerFree;
        [block setAccessoryView:objc_getAssociatedObject(menu, &kAccessoryKey)];
        block.table = table;
        objc_setAssociatedObject(menu, &kBlockKey, block, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (block.inFooter) table.tableFooterView = block;
        else table.tableHeaderView = block;
        [table invalidateIntrinsicContentSize];
        return;
    }
    noteRows(menu, table);
    // Spotify replaced the view, or the table changed width: put it back at the table's width.
    UIView *placed = block.inFooter ? table.tableFooterView : table.tableHeaderView;
    if (placed != block) {
        static int logged;
        if (logged++ < 3) SGLog(@"speed and pitch: the table's %@ became %@, speed and pitch put back", block.inFooter ? @"footer" : @"header",
                                placed ? NSStringFromClass(placed.class) : @"nothing");
    }
    if (placed != block || fabs(block.frame.size.width - width) > 0.5) {
        block.frame = CGRectMake(0, block.frame.origin.y, width, [SGSpeedPitchView heightOpen:sg_open]);
        if (block.inFooter) table.tableFooterView = block;
        else table.tableHeaderView = block;
        [table invalidateIntrinsicContentSize];
    }
}

%hook _TtC24ContextMenu_InternalImpl25ContextMenuViewController
- (void)viewDidLayoutSubviews {
    %orig;
    install((UIViewController *)self);
    clearSheetBackdrop((UIViewController *)self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    clearSheetBackdrop((UIViewController *)self);
    SGSpeedPitchView *block = objc_getAssociatedObject(self, &kBlockKey);
    [block refresh];
    if (block) watchRows((UIViewController *)self);
}
%end

%ctor {
    %init;
    SGRequireClasses(@[@"_TtC24ContextMenu_InternalImpl25ContextMenuViewController"]);
}
