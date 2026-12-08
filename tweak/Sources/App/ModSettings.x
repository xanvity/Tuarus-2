#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>
#import "Core/SGCore.h"
#import "Core/SGLog.h"
#import "Core/SGGlass.h"
#import "Diagnostics/Diagnostics.h"
#import "Settings/SGPage.h"
#import "Settings/SGPageStyle.h"
#import "Settings/SGModPage.h"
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
#import "Shared/TaurusIntro/TaurusOnboarding.h"

static const CGFloat kRowHeight = 56;
static char kInsetKey, kRowKey, kSettingsRowGlassKey;
static __weak UIView *sg_drawerRoot;

#define SGKeyHideDiscordBanner @"spotifyglass.hide.discordBanner"

static char kPlanBadgeLabelKey;
static char kPlanBadgeButtonKey;

static NSString *sidebarBadgeText(void) {
    NSString *text = [NSUserDefaults.standardUserDefaults stringForKey:SGKeySidebarBadgeText];
    return text.length ? text : @"Taurus 2";
}

static UIColor *planBadgeGreen(void) {
    return [UIColor colorWithRed:0.12 green:0.72 blue:0.34 alpha:1.0];
}

// Keep the pill on the exact text view. Guessing at and recoloring its
// ancestors can accidentally style a whole sidebar cell or navigation row.
static void stylePlanBadgeLabel(UILabel *label) {
    if (!label) return;
    label.attributedText = nil;
    label.text = sidebarBadgeText();
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = planBadgeGreen();
    label.layer.backgroundColor = planBadgeGreen().CGColor;
    label.layer.cornerRadius = MAX(6.0, MIN(14.0, CGRectGetHeight(label.bounds) * 0.5));
    label.layer.masksToBounds = YES;
    objc_setAssociatedObject(label, &kPlanBadgeLabelKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void stylePlanBadgeButton(UIButton *button) {
    if (!button) return;
    [button setTitle:sidebarBadgeText() forState:UIControlStateNormal];
    [button setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    button.backgroundColor = planBadgeGreen();
    button.layer.backgroundColor = planBadgeGreen().CGColor;
    button.layer.cornerRadius = MAX(6.0, MIN(14.0, CGRectGetHeight(button.bounds) * 0.5));
    button.layer.masksToBounds = YES;
    objc_setAssociatedObject(button, &kPlanBadgeButtonKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void updatePlanBadge(UIView *root) {
    if (!root) return;

    if ([root isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)root;

        NSString *text = label.attributedText
            ? label.attributedText.string
            : label.text;

        if ([text isEqualToString:@"Spotify Free"] ||
            objc_getAssociatedObject(label, &kPlanBadgeLabelKey)) {
            stylePlanBadgeLabel(label);
        }
    }

    if ([root isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)root;
        NSString *text = [button titleForState:UIControlStateNormal];
        if ([text isEqualToString:@"Spotify Free"] ||
            objc_getAssociatedObject(button, &kPlanBadgeButtonKey)) {
            stylePlanBadgeButton(button);
        }
        return;
    }

    for (UIView *child in root.subviews) updatePlanBadge(child);
}

%hook UILabel

- (void)setText:(NSString *)text {
    %orig;

    if ([text isEqualToString:@"Spotify Free"]) {
        stylePlanBadgeLabel(self);
    }
}

- (void)setAttributedText:(NSAttributedString *)text {
    %orig;

    if ([text.string isEqualToString:@"Spotify Free"]) {
        stylePlanBadgeLabel(self);
    }
}

%end

%hook UIButton

- (void)setTitle:(NSString *)title forState:(UIControlState)state {
    %orig;
    if (state == UIControlStateNormal && [title isEqualToString:@"Spotify Free"]) {
        stylePlanBadgeButton(self);
    }
}

%end

static SGModRow *coloredPageRow(NSString *title, NSString *symbol, UIColor *badgeColor, UIViewController *(^page)(void)) {
    SGModRow *row = SGWithSymbol(SGPageRow(title, page), symbol);
    // Page cards follow the active Taurus theme instead of retaining category colors.
    // Keep the parameter for existing call sites; the selected theme owns this accent.
    (void)badgeColor;
    row.color = SGGreen();
    return row;
}

#pragma mark - Taurus Settings Page (Control Center)

@interface SGTaurusSettingsPage : SGModPage
- (instancetype)initWithSections:(NSArray<SGModSection *> *)sections;
@end

@implementation SGTaurusSettingsPage {
    UIView *_masthead;
    UIView *_mastheadRule;
    UILabel *_mastheadEyebrow, *_mastheadTitle, *_mastheadByline, *_mastheadMeta, *_compactTitle;
    BOOL _compactTitleVisible;
}

- (instancetype)initWithSections:(NSArray<SGModSection *> *)sections {
    return [super initWithTitle:@"taurus" intro:nil sections:sections footer:@"Taurus 2  ·  Built by the contributors"];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    UIBarButtonItem *backBtn = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"chevron.left"]
                                                                style:UIBarButtonItemStylePlain
                                                               target:self action:@selector(sg_exitPage)];
    backBtn.tintColor = UIColor.whiteColor;
    self.navigationItem.leftBarButtonItem = backBtn;

    _masthead = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.tableView.bounds.size.width, 166)];
    _masthead.backgroundColor = SGPageBackground();
    _masthead.clipsToBounds = YES;
    _masthead.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;

    _mastheadEyebrow = [UILabel new];
    _mastheadEyebrow.text = @"TAURUS 2   /   CONTROL CENTER";
    _mastheadEyebrow.font = [UIFont systemFontOfSize:10 weight:UIFontWeightSemibold];
    _mastheadEyebrow.textColor = SGGreen();
    _mastheadEyebrow.attributedText = [[NSAttributedString alloc] initWithString:_mastheadEyebrow.text
        attributes:@{NSKernAttributeName:@1.15, NSForegroundColorAttributeName:SGGreen()}];

    _mastheadTitle = [UILabel new];
    _mastheadTitle.text = @"taurus";
    _mastheadTitle.font = [UIFont systemFontOfSize:39 weight:UIFontWeightBold];
    _mastheadTitle.textColor = SGGreen();

    _mastheadByline = [UILabel new];
    _mastheadByline.text = @"Make Spotify feel like yours.";
    _mastheadByline.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    _mastheadByline.textColor = [UIColor colorWithWhite:1 alpha:0.68];

    _mastheadMeta = [UILabel new];
    _mastheadMeta.text = [NSString stringWithFormat:@"VERSION  %@", [NSString stringWithUTF8String:SG_VERSION]];
    _mastheadMeta.font = [UIFont monospacedSystemFontOfSize:9 weight:UIFontWeightMedium];
    _mastheadMeta.textColor = [UIColor colorWithWhite:1 alpha:0.42];
    _mastheadMeta.textAlignment = NSTextAlignmentRight;

    _mastheadRule = [UIView new];
    _mastheadRule.backgroundColor = [UIColor colorWithWhite:1 alpha:0.10];
    for (UIView *view in @[_mastheadEyebrow, _mastheadTitle, _mastheadByline, _mastheadMeta, _mastheadRule]) {
        [_masthead addSubview:view];
    }
    self.tableView.tableHeaderView = _masthead;

    _compactTitle = [UILabel new];
    _compactTitle.text = @"taurus";
    _compactTitle.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [_compactTitle sizeToFit];
    _compactTitle.textColor = SGGreen();
    _compactTitle.alpha = 0;
    _compactTitle.isAccessibilityElement = YES;
    _compactTitle.accessibilityElementsHidden = YES;
    self.navigationItem.titleView = _compactTitle;

}

- (void)sg_exitPage {
    if (self.navigationController && self.navigationController.viewControllers.firstObject != self) {
        [self.navigationController popViewControllerAnimated:YES];
    } else if (self.presentingViewController) {
        [self dismissViewControllerAnimated:YES completion:nil];
    }
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _masthead.backgroundColor = SGPageBackground();
    _mastheadEyebrow.textColor = SGGreen();
    _mastheadEyebrow.attributedText = [[NSAttributedString alloc] initWithString:_mastheadEyebrow.text
        attributes:@{NSKernAttributeName:@1.15, NSForegroundColorAttributeName:SGGreen()}];
    _mastheadTitle.textColor = SGGreen();
    _compactTitle.textColor = SGGreen();
    self.tableView.backgroundColor = SGPageBackground();
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat width = self.tableView.bounds.size.width;
    if (width > 0) {
        CGFloat height = 166;
        BOOL sizeChanged = _masthead.bounds.size.width != width || _masthead.bounds.size.height != height;
        _masthead.frame = CGRectMake(0, 0, width, height);
        if (sizeChanged || self.tableView.tableHeaderView != _masthead) self.tableView.tableHeaderView = _masthead;
        _mastheadEyebrow.frame = CGRectMake(22, 22, width - 44, 15);
        _mastheadTitle.frame = CGRectMake(20, 43, width - 40, 48);
        _mastheadByline.frame = CGRectMake(22, 94, width - 44, 20);
        _mastheadMeta.frame = CGRectMake(22, 133, width - 44, 13);
        _mastheadRule.frame = CGRectMake(20, height - 1, width - 40, 1);
    }
    updatePlanBadge(self.view);
    [self updateCompactTitleForScrollView:self.tableView];
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    [self updateCompactTitleForScrollView:scrollView];
}

- (void)updateCompactTitleForScrollView:(UIScrollView *)scrollView {
    CGFloat scrolled = scrollView.contentOffset.y + scrollView.adjustedContentInset.top;
    BOOL show = scrolled >= CGRectGetHeight(_masthead.bounds);
    if (show == _compactTitleVisible) return;
    _compactTitleVisible = show;
    _compactTitle.accessibilityElementsHidden = !show;
    [UIView animateWithDuration:0.18 animations:^{ self->_compactTitle.alpha = show ? 1 : 0; }];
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

    UIColor *purple = [UIColor colorWithRed:0.46 green:0.25 blue:0.95 alpha:1];
    UIColor *blue = [UIColor colorWithRed:0.12 green:0.48 blue:0.96 alpha:1];
    UIColor *orange = [UIColor colorWithRed:0.88 green:0.36 blue:0.10 alpha:1];
    UIColor *red = [UIColor colorWithRed:0.86 green:0.16 blue:0.26 alpha:1];
    UIColor *amber = [UIColor colorWithRed:0.74 green:0.45 blue:0.08 alpha:1];
    UIColor *green = [UIColor colorWithRed:0.10 green:0.65 blue:0.32 alpha:1];
    UIColor *teal = [UIColor colorWithRed:0.09 green:0.56 blue:0.62 alpha:1];
    UIColor *magenta = [UIColor colorWithRed:0.76 green:0.16 blue:0.46 alpha:1];
    UIColor *gold = [UIColor colorWithRed:0.72 green:0.52 blue:0.06 alpha:1];
    UIColor *indigo = [UIColor colorWithRed:0.20 green:0.36 blue:0.92 alpha:1];
    UIColor *brown = [UIColor colorWithRed:0.56 green:0.28 blue:0.10 alpha:1];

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
        coloredPageRow(@"Customization Center", @"square.grid.2x2.fill", purple, ^UIViewController *{ return SGTaurusCustomizationCenterPage(); }),
        coloredPageRow(@"Taurus Themes", @"paintpalette", purple, ^UIViewController *{ return SGTaurusThemesPage(); }),
        coloredPageRow(@"3D Album Universe", @"cube.transparent", purple, ^UIViewController *{ return SGAlbumUniversePage(); }),
        coloredPageRow(@"Appearance", @"slider.horizontal.3", blue, ^UIViewController *{ return SGAppearanceSettingsPage(); }),
        coloredPageRow(@"Tab bar", @"dock.rectangle", blue, ^UIViewController *{ return SGNavbarPage(); }),
    ]];
    [sections addObject:SGNotedSection(@"INTERFACE", topUiRows, @"Changes apply after you restart Spotify.")];

    NSMutableArray<SGModRow *> *mainPages = [NSMutableArray arrayWithArray:@[
        coloredPageRow(@"Home", @"house", orange, ^UIViewController *{ return SGHomeSettingsPage(); }),
        coloredPageRow(@"Player", @"play.circle", red, ^UIViewController *{ return SGPlayerSettingsPage(); }),
        coloredPageRow(@"Lyrics", @"quote.bubble", amber, ^UIViewController *{ return SGLyricsSettingsPage(); }),
    ]];
    if (SGRedesignedUIStored()) {
        [mainPages addObject:coloredPageRow(@"Albums", @"square.stack", green, ^UIViewController *{ return SGRAlbumSettingsPage(); })];
        [mainPages addObject:coloredPageRow(@"Artists", @"person.2", teal, ^UIViewController *{ return SGRArtistSettingsPage(); })];
    }
    [sections addObject:SGSection(@"YOUR SPOTIFY", mainPages)];

    SGModRow *downloads = coloredPageRow(@"Downloads", @"arrow.down.circle", orange, ^UIViewController *{ return SGDownloadsSettingsPage(); });
    downloads.value = ^NSString *{ return SGDownloadsRowSummary(); };
    downloads.refreshOn = SGDownloadsDidChangeNotification;

    SGModRow *audioEffects = coloredPageRow(@"Audio effects", @"slider.vertical.3", red, ^UIViewController *{ return SGDSPSettingsPage(); });
    audioEffects.value = ^NSString *{ return SGDSPSummary(); };

    SGModRow *nova = coloredPageRow(@"NOVA AI DJ", @"sparkles", purple, ^UIViewController *{ return SGNOVAPage(); });

    SGModRow *playerEffects = coloredPageRow(@"Player Effects", @"sparkles.rectangle.stack", [UIColor colorWithRed:0.20 green:0.55 blue:0.95 alpha:1], ^UIViewController *{ return SGPlayerEffectsSettingsPage(); });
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
        audioEffects,
        nova,
        playerEffects,
        autoMix,
        gameMode,
        titleColor,
        playlistMotion,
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
    if (SGRedesignedUIStored()) {
        SGModRow *karaoke = coloredPageRow(@"Karaoke", @"music.mic", purple, ^UIViewController *{ return SGRKaraokeSettingsPage(); });
        karaoke.value = ^NSString *{ return SGRKaraokeSummary(); };
        karaoke.refreshOn = SGSingModelDidChangeNotification;
        [mediaRows addObject:karaoke];
    }
    [mediaRows addObject:ambient];
    [mediaRows addObject:losslessSoulseek];
    [sections addObject:SGSection(@"PLAYBACK & AUDIO", mediaRows)];

    [sections addObject:SGSection(@"DEVICE", @[
        coloredPageRow(@"Lock screen", @"lock.iphone", blue, ^UIViewController *{ return SGLockScreenSettingsPage(); }),
        coloredPageRow(@"Vibrations", @"iphone.radiowaves.left.and.right", green, ^UIViewController *{ return SGVibrationsSettingsPage(); }),
        coloredPageRow(@"Privacy & clutter", @"hand.raised", blue, ^UIViewController *{ return SGAdsSettingsPage(); }),
    ])];

    [sections addObject:SGSection(@"ADVANCED", @[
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
    inspectElement.color = [UIColor colorWithRed:0.12 green:0.72 blue:0.38 alpha:1];

    [sections addObject:SGSection(@"Developer Tools", @[inspectElement])];

    SGModRow *copyDiagnostics = SGActionRow(
        @"Copy crash & bug diagnostics",
        @"Copies the last recorded exception and recent Taurus logs. No separate page is opened.",
        ^{
            NSString *report = [NSString stringWithFormat:
                @"== TAURUS CRASH REPORT ==\n%@\n\n== RECENT TAURUS LOGS ==\n%@",
                SGDiagnosticsLastCrash(), SGLogContents()];
            UIPasteboard.generalPasteboard.string = report ?: @"";
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Diagnostics copied"
                message:@"The report and recent Taurus logs are on your clipboard."
                preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
            UIViewController *top = SGTopController();
            if (top && !top.presentedViewController) [top presentViewController:alert animated:YES completion:nil];
        }
    );
    copyDiagnostics.symbol = @"doc.on.doc";
    copyDiagnostics.color = teal;
    SGModRow *diagnosticsStatus = SGStatRow(@"Last crash report", ^NSString *{
        NSString *report = SGDiagnosticsLastCrash();
        return [report hasPrefix:@"No uncaught Objective-C exception"] ? @"No exception captured" : @"Report available";
    });
    [sections addObject:SGSection(@"DIAGNOSTICS", @[diagnosticsStatus, copyDiagnostics])];

    NSMutableArray<SGModRow *> *bottomRows = [NSMutableArray array];
    SGModRow *tutorial = SGActionRow(
        @"Replay Taurus tutorial",
        @"Take a quick tour of Taurus features",
        ^{
            [TaurusOnboarding showReplay];
        }
    );
    tutorial.symbol = @"sparkles";
    tutorial.color = [UIColor colorWithRed:0.55
                                     green:0.68
                                      blue:0.90
                                     alpha:1];
    [bottomRows addObject:tutorial];

    SGModRow *update = SGActionRow(@"Taurus update available", @"Tap to view the latest release", ^{
        NSString *url = SGUpdateNewestRelease().url;
        if (url.length) SGOpenURL(url);
    });
    update.symbol = @"arrow.down.circle.fill";
    update.color = SGGreen();
    update.visible = ^BOOL { return SGUpdateVersion() != nil; };
    update.refreshOn = SGUpdateCheckedNotification;
    [bottomRows addObject:update];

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
    [sections addObject:SGSection(@"TAURUS", bottomRows)];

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
    _icon = SGSymbolView(@"slider.horizontal.3", 20, UIImageSymbolWeightRegular, 24);
    _title = [UILabel new];
    _title.text = @"taurus settings";
    _title.textColor = SGGreen();
    _icon.tintColor = SGGreen();
    _chevron = SGSymbolView(@"chevron.right", 11, UIImageSymbolWeightSemibold, 12);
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
    _title.font = SGTitleFont();
    _title.textColor = SGGreen();
    _icon.tintColor = SGGreen();
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height, lead = self.drawer ? 4 : 0;
    _icon.frame = CGRectMake(12 + lead, (height - 24) / 2, 24, 24);
    _title.frame = CGRectMake(48 + lead, 0, width - 96, height);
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
        updatePlanBadge(list);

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
    updatePlanBadge(sg_drawerRoot);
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
        updatePlanBadge(self);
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
    [NSNotificationCenter.defaultCenter addObserverForName:SGSidebarBadgeTextDidChangeNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if (![scene isKindOfClass:UIWindowScene.class]) continue;
                UIWindowScene *windowScene = (UIWindowScene *)scene;
                for (UIWindow *window in windowScene.windows) {
                    updatePlanBadge(window);
                }
            }
        }];
}