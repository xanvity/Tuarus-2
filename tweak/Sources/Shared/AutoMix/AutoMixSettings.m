#import "Core/SGCore.h"
#import "Settings/SGModPage.h"
#import "Settings/SGPageStyle.h"
#import "AutoMix.h"

static SGModRow *contextRow(NSString *title, NSString *key) {
    SGModRow *row = SGSwitchRow(title, nil, key);
    if (![key isEqualToString:SGKeyAutoMixAvoidRepeats]) row.waitsOn = SGKeyAutoMix;
    row.changed = ^(BOOL on) { SGAutoMixSettingsChanged(); };
    return row;
}

static NSString *configLines(void) {
    NSURL *caches = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *file = [[caches URLByAppendingPathComponent:@"spoti.pw/AdBlock" isDirectory:YES] URLByAppendingPathComponent:@"live-config.txt"];
    NSString *text = [NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:nil];
    if (!text.length) return @"No config recorded yet: Spoof Premium off, or nothing fetched this launch.";
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        NSString *lower = line.lowercaseString;
        if (![lower containsString:@"crossfade"] && ![lower containsString:@"automix"] && ![lower containsString:@"gapless"]) continue;
        [lines addObject:line];
    }
    return lines.count ? [lines componentsJoinedByString:@"\n"] : @"The config says nothing about crossfade or automix.";
}


static NSString *const kAutoMixPresetsKey = @"spotifyglass.automix.savedMixPresets";

static NSArray<NSDictionary *> *savedMixPresets(void) {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:kAutoMixPresetsKey];
    if (![value isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *valid = [NSMutableArray array];
    for (id item in (NSArray *)value) {
        if (![item isKindOfClass:NSDictionary.class]) continue;
        NSString *name = item[@"name"];
        NSNumber *style = item[@"style"], *length = item[@"length"];
        if (![name isKindOfClass:NSString.class] || !name.length ||
            ![style isKindOfClass:NSNumber.class] || ![length isKindOfClass:NSNumber.class]) continue;
        [valid addObject:@{@"name": name, @"style": @([style integerValue] == 0 ? 0 : 1),
                           @"length": @(MAX(1, MIN(12, [length integerValue])))}];
    }
    return valid;
}

static void storeMixPreset(NSString *name) {
    NSString *clean = [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!clean.length) return;
    NSMutableArray *presets = [savedMixPresets() mutableCopy];
    NSIndexSet *duplicates = [presets indexesOfObjectsPassingTest:^BOOL(NSDictionary *item, NSUInteger idx, BOOL *stop) {
        return [item[@"name"] caseInsensitiveCompare:clean] == NSOrderedSame;
    }];
    [presets removeObjectsAtIndexes:duplicates];
    [presets addObject:@{@"name": [clean copy], @"style": @(SGInt(SGKeyAutoMixStyle, 0)),
                         @"length": @(SGAutoMixBlendSeconds())}];
    if (presets.count > 20) [presets removeObjectAtIndex:0];
    [NSUserDefaults.standardUserDefaults setObject:presets forKey:kAutoMixPresetsKey];
}


@interface SGAutoMixPillPage : SGModPage
@property (nonatomic, strong) UISegmentedControl *enginePills;
@property (nonatomic, strong) UISegmentedControl *durationPills;
@end

@implementation SGAutoMixPillPage {
    UIView *_mixHeader;
    UIView *_engineCard;
    UIView *_durationCard;
    UILabel *_engineLabel;
    UILabel *_durationLabel;
}
- (UISegmentedControl *)pillControl:(NSArray<NSString *> *)items {
    UISegmentedControl *control = [[UISegmentedControl alloc] initWithItems:items];
    control.apportionsSegmentWidthsByContent = NO;
    control.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
    control.selectedSegmentTintColor = SGGreen();
    control.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    [control setTitleTextAttributes:@{NSForegroundColorAttributeName:[UIColor colorWithWhite:1 alpha:0.72], NSFontAttributeName:[UIFont systemFontOfSize:12 weight:UIFontWeightSemibold]} forState:UIControlStateNormal];
    [control setTitleTextAttributes:@{NSForegroundColorAttributeName:UIColor.blackColor, NSFontAttributeName:[UIFont systemFontOfSize:12 weight:UIFontWeightBold]} forState:UIControlStateSelected];
    return control;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = SGPageBackground();
    _mixHeader = [UIView new];
    _engineLabel = [UILabel new];
    _engineLabel.text = @"TRANSITION STYLE";
    _engineLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    _engineLabel.textColor = SGGrey();
    _durationLabel = [UILabel new];
    _durationLabel.text = @"QUICK DURATION";
    _durationLabel.font = [UIFont systemFontOfSize:11 weight:UIFontWeightBold];
    _durationLabel.textColor = SGGrey();
    _engineCard = [UIView new];
    _durationCard = [UIView new];
    for (UIView *card in @[_engineCard, _durationCard]) {
        card.backgroundColor = [UIColor colorWithWhite:1 alpha:0.045];
        card.layer.cornerRadius = 15;
        card.layer.borderWidth = 1;
        card.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.07].CGColor;
        card.clipsToBounds = YES;
        [_mixHeader addSubview:card];
    }
    [_engineCard addSubview:_engineLabel];
    [_durationCard addSubview:_durationLabel];
    [_engineCard addSubview:self.enginePills];
    [_durationCard addSubview:self.durationPills];
    self.tableView.tableHeaderView = _mixHeader;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.enginePills.selectedSegmentIndex = SGInt(SGKeyAutoMixStyle, 0) == 0 ? 0 : 1;
    NSArray<NSNumber *> *values = @[@1,@3,@5,@8,@12];
    NSInteger duration = SGAutoMixBlendSeconds(), nearest = 0;
    for (NSInteger i=1; i<(NSInteger)values.count; i++)
        if (labs(duration-values[(NSUInteger)i].integerValue) < labs(duration-values[(NSUInteger)nearest].integerValue)) nearest=i;
    self.durationPills.selectedSegmentIndex = nearest;
}
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    CGFloat width = self.tableView.bounds.size.width;
    CGFloat inset = self.tableView.layoutMargins.left;
    CGFloat content = MAX(0, width - inset * 2);
    BOOL wide = self.traitCollection.horizontalSizeClass == UIUserInterfaceSizeClassRegular && content >= 620;
    CGFloat gap = 12;
    CGFloat cardWidth = wide ? (content - gap) / 2.0 : content;
    CGFloat cardHeight = 112;
    CGFloat y = 12;

    _engineCard.frame = CGRectMake(inset, y, cardWidth, cardHeight);
    _durationCard.frame = CGRectMake(wide ? inset + cardWidth + gap : inset,
                                     wide ? y : y + cardHeight + gap,
                                     cardWidth, cardHeight);

    CGFloat labelX = 14, controlX = 12;
    CGFloat innerWidth = MAX(0, cardWidth - controlX * 2);
    _engineLabel.frame = CGRectMake(labelX, 13, innerWidth, 15);
    self.enginePills.frame = CGRectMake(controlX, 43, innerWidth, 36);
    _durationLabel.frame = CGRectMake(labelX, 13, innerWidth, 15);
    self.durationPills.frame = CGRectMake(controlX, 43, innerWidth, 36);

    CGFloat height = wide ? cardHeight + 2 * y : (cardHeight * 2) + gap + 2 * y;
    CGSize size = CGSizeMake(width, height);
    if (!CGSizeEqualToSize(_mixHeader.bounds.size, size)) {
        _mixHeader.frame = (CGRect){CGPointZero, size};
        self.tableView.tableHeaderView = _mixHeader;
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self.view setNeedsLayout];
    [self.tableView setNeedsLayout];
}

- (void)engineChanged {
    SGSetInt(SGKeyAutoMixStyle,self.enginePills.selectedSegmentIndex==0?0:1);
    SGAutoMixSettingsChanged();
}
- (void)durationChanged {
    NSArray<NSNumber *> *values=@[@1,@3,@5,@8,@12];
    NSInteger index=self.durationPills.selectedSegmentIndex;
    if(index<0||index>=(NSInteger)values.count)return;
    SGSetInt(SGKeyAutoMixLength,values[(NSUInteger)index].integerValue);
    SGAutoMixSettingsChanged();
}
@end

UIViewController *SGAutoMixSettingsPage(void) {
    SGModRow *enabled = SGSwitchRow(@"Taurus AutoMix", @"Use Taurus-managed transitions; Spotify's native AutoMix stays off", SGKeyAutoMix);
    enabled.changed = ^(BOOL on) {
        SGAutoMixSettingsChanged();
        if (!on) return;

        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;

        UIAlertController *alert = [UIAlertController alertControllerWithTitle:nil
                                                                       message:nil
                                                                preferredStyle:UIAlertControllerStyleAlert];
        NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:@"TAURUS AUTO MIX"
                                                                                   attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:18 weight:UIFontWeightBold],
            NSForegroundColorAttributeName: [UIColor colorWithRed:0.20 green:0.88 blue:0.56 alpha:1.0]
        }];
        NSMutableAttributedString *message = [[NSMutableAttributedString alloc] initWithString:@"Taurus AutoMix is enabled.\n\nSpotify needs one restart to load the new playback hooks and turn off its normal Mix engine. Spotify will close when you accept; reopen it to start using Taurus AutoMix."
                                                                                     attributes:@{
            NSFontAttributeName: [UIFont systemFontOfSize:14 weight:UIFontWeightRegular],
            NSForegroundColorAttributeName: UIColor.secondaryLabelColor
        }];
        [alert setValue:title forKey:@"attributedTitle"];
        [alert setValue:message forKey:@"attributedMessage"];
        alert.view.tintColor = [UIColor colorWithRed:0.20 green:0.88 blue:0.56 alpha:1.0];
        [alert addAction:[UIAlertAction actionWithTitle:@"Not Now" style:UIAlertActionStyleCancel handler:nil]];
        UIAlertAction *restart = [UIAlertAction actionWithTitle:@"Accept & Restart" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            SGRestartSpotify();
        }];
        [alert addAction:restart];
        alert.preferredAction = restart;
        [top presentViewController:alert animated:YES completion:nil];
    };

    SGModRow *length = SGSliderRow(@"Fine-tune duration", @"Adjust the transition from 1 to 12 seconds",
                                   1, 12, 1, ^double { return SGAutoMixBlendSeconds(); }, ^(double value) {
        SGSetInt(SGKeyAutoMixLength, (NSInteger)llround(value));
        SGAutoMixSettingsChanged();
    }, ^NSString *(double value) { return [NSString stringWithFormat:@"%.0f sec", value]; });
    length.waitsOn = SGKeyAutoMix;


    NSArray<NSDictionary *> *initialPresets = savedMixPresets();
    NSMutableArray<NSString *> *presetNames = [NSMutableArray arrayWithObject:@"Choose a saved mix"];
    for (NSDictionary *preset in initialPresets) [presetNames addObject:preset[@"name"]];
    SGModRow *presets = SGMenuRow(@"Saved mix presets", presetNames, ^NSString *{
        return @"Select a saved mix";
    }, ^(NSInteger index) {
        NSArray<NSDictionary *> *current = savedMixPresets();
        if (index <= 0 || index > (NSInteger)current.count) return;
        NSDictionary *preset = current[(NSUInteger)index - 1];
        SGSetInt(SGKeyAutoMixStyle, [preset[@"style"] integerValue]);
        SGSetInt(SGKeyAutoMixLength, [preset[@"length"] integerValue]);
        SGAutoMixSettingsChanged();
    });
    presets.waitsOn = SGKeyAutoMix;

    SGModRow *savePreset = SGActionRow(@"Save current mix", @"Save the transition engine and fallback duration as a reusable preset", ^{
        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Save mix preset"
                                                                       message:@"Give this transition setup a name."
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
            field.placeholder = @"My mix";
            field.clearButtonMode = UITextFieldViewModeWhileEditing;
            field.autocapitalizationType = UITextAutocapitalizationTypeWords;
            field.returnKeyType = UIReturnKeyDone;
        }];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Save" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
            storeMixPreset(alert.textFields.firstObject.text ?: @"");
            SGAutoMixSettingsChanged();
        }]];
        [top presentViewController:alert animated:YES completion:nil];
    });
    savePreset.waitsOn = SGKeyAutoMix;

    SGModRow *status = SGStatRow(@"Playback status", ^NSString *{ return SGAutoMixStatus(); });
    status.refreshOn = SGAutoMixStatusDidChangeNotification;
    SGModRow *last = SGStatRow(@"Last transition", ^NSString *{
        return SGAutoMixLastTransition() ?: @"No track change recorded this launch";
    });
    last.refreshOn = SGAutoMixStatusDidChangeNotification;

    SGModRow *apply = SGActionRow(@"Apply to current playlist", @"Apply the selected engine and fallback duration to active playback", ^{
        BOOL applied = SGAutoMixApplyCurrentPlayback();
        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:applied ? @"Mix settings applied" : @"Mix is waiting"
                                                                      message:applied ? @"Your selected transition engine is active for eligible playback. Spotify's native editor remains responsible for its per-track mix curves." : SGAutoMixStatus()
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:alert animated:YES completion:nil];
    });
    apply.waitsOn = SGKeyAutoMix;

    SGModRow *preview = SGActionRow(@"Audition next transition", @"Jump to the final 15 seconds of the current track", ^{
        BOOL started = SGAutoMixPreviewTransition();
        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:started ? @"Transition audition started" : @"Can't audition yet"
                                                                      message:started ? @"Listen for the queued track to enter during the ending. For a clear comparison, choose Clean crossfade and a 12-second fallback." : @"Start an eligible playlist or album with another track queued. The current track must be longer than 15 seconds."
                                                               preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:alert animated:YES completion:nil];
    });
    preview.waitsOn = SGKeyAutoMix;

    SGModRow *details = SGStatActionRow(@"Transition diagnostics", @"Inspect the metadata and playback plan Spotify supplied", nil, ^{
        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Transition diagnostics"
                                                                      message:SGAutoMixTransitionDetails() preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:alert animated:YES completion:nil];
    });
    SGModRow *config = SGStatActionRow(@"Spotify playback configuration", @"Inspect the crossfade and AutoMix flags received from Spotify", nil, ^{
        UIViewController *top = SGTopController();
        if (!top || top.presentedViewController) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Spotify playback configuration"
                                                                      message:configLines() preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Done" style:UIAlertActionStyleCancel handler:nil]];
        [top presentViewController:alert animated:YES completion:nil];
    });

    SGAutoMixPillPage *page = [[SGAutoMixPillPage alloc] initWithTitle:@"Mix Studio"
                                      intro:@"Taurus manages crossfades for eligible playback. While Taurus AutoMix is enabled, Spotify's native AutoMix engine is forced off; Taurus uses available transition metadata and your configured fallback duration instead."
                                   sections:@[
        SGSection(@"MIX ENGINE", @[enabled, length, presets, savePreset]),
        SGNotedSection(@"PLAYBACK SOURCES", @[
            contextRow(@"Playlists", SGKeyAutoMixPlaylists),
            contextRow(@"Albums", SGKeyAutoMixAlbums),
            contextRow(@"Liked Songs", SGKeyAutoMixLikedSongs),
            contextRow(@"Artists and radio", SGKeyAutoMixRadio),
            contextRow(@"Queued songs", SGKeyAutoMixQueue),
            contextRow(@"Autoplay", SGKeyAutoMixAutoplay),
            contextRow(@"Smart Shuffle · avoid repeats", SGKeyAutoMixAvoidRepeats),
        ], @"These switches control where Taurus AutoMix applies. Podcasts, audiobooks, local files and ads remain untouched."),
        SGSection(@"AUDITION", @[apply, preview]),
        SGSection(@"LIVE STATUS", @[status, last, details, config]),
    ] footer:@"Spotify's native AutoMix stays disabled while Taurus AutoMix is on. Taurus applies the selected crossfade duration to eligible playback; no synthetic waveform, BPM, key or per-track effect data is generated. Restart Spotify after enabling AutoMix. Changes to playback-source options apply to subsequent playback contexts."];
    page.enginePills = [page pillControl:@[@"Smart blend", @"Clean crossfade"]];
    page.durationPills = [page pillControl:@[@"1s", @"3s", @"5s", @"8s", @"12s"]];
    [page.enginePills addTarget:page action:@selector(engineChanged) forControlEvents:UIControlEventValueChanged];
    [page.durationPills addTarget:page action:@selector(durationChanged) forControlEvents:UIControlEventValueChanged];
    return page;
}
