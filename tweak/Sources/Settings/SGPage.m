#import <objc/runtime.h>
#import <QuartzCore/QuartzCore.h>
#import "SGPage.h"
#import "SGPageStyle.h"
#import "Core/SGCore.h"
#import "Diagnostics/Diagnostics.h"

static char kSGPageDefaultHeroKey;
static char kSGIsolatedNavigationKey;

static NSString *SGPageHeroSymbol(NSString *title) {
    NSString *name = title.lowercaseString ?: @"";
    if ([name containsString:@"audio"] || [name containsString:@"equalizer"]) return @"slider.horizontal.3";
    if ([name containsString:@"lyric"] || [name containsString:@"karaoke"]) return @"quote.bubble.fill";
    if ([name containsString:@"player"] || [name containsString:@"playback"]) return @"play.rectangle.fill";
    if ([name containsString:@"playlist"]) return @"music.note.list";
    if ([name containsString:@"album"]) return @"square.stack.fill";
    if ([name containsString:@"artist"]) return @"person.crop.circle.fill";
    if ([name containsString:@"theme"] || [name containsString:@"appearance"]) return @"paintpalette.fill";
    if ([name containsString:@"download"]) return @"arrow.down.circle.fill";
    if ([name containsString:@"privacy"] || [name containsString:@"security"]) return @"lock.shield.fill";
    if ([name containsString:@"flashlight"]) return @"flashlight.on.fill";
    if ([name containsString:@"mix"]) return @"waveform";
    if ([name containsString:@"game"]) return @"gamecontroller.fill";
    if ([name containsString:@"gesture"]) return @"hand.draw.fill";
    if ([name containsString:@"haptic"]) return @"hand.tap.fill";
    if ([name containsString:@"search"]) return @"magnifyingglass";
    if ([name containsString:@"font"] || [name containsString:@"text"]) return @"textformat";
    return @"sparkles";
}

static NSString *SGPageHeroSubtitle(NSString *title) {
    NSString *name = title.lowercaseString ?: @"";
    if ([name containsString:@"audio"]) return @"Shape your sound with Taurus audio controls and effects.";
    if ([name containsString:@"lyric"] || [name containsString:@"karaoke"]) return @"Make lyrics and sing-along playback feel right.";
    if ([name containsString:@"player"] || [name containsString:@"playback"]) return @"Tune the now-playing experience to your style.";
    if ([name containsString:@"playlist"]) return @"Customize the way your playlists look and behave.";
    if ([name containsString:@"theme"] || [name containsString:@"appearance"]) return @"Choose the visual identity of your Taurus experience.";
    if ([name containsString:@"download"]) return @"Manage your offline music experience.";
    if ([name containsString:@"privacy"]) return @"Control the information and links Spotify handles.";
    if ([name containsString:@"flashlight"]) return @"Tune music-synchronized lighting and its behavior.";
    if ([name containsString:@"mix"]) return @"Control transitions and the flow between tracks.";
    if ([name containsString:@"game"]) return @"Tune performance behavior while you listen and play.";
    return [NSString stringWithFormat:@"Fine-tune %@ with Taurus 2.", title ?: @"your settings"];
}

@implementation SGPage

// Keep page appearance refreshes passive. Rebuilding cell background layers during
// view transitions can race UITableView's own reuse/layout work.
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.tableView.backgroundColor = SGPageBackground();
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];
}

// Inset grouped cards on Spotify's dark grey, a hairline between the rows of a card.
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.tableView.backgroundColor = SGPageBackground();
    self.tableView.separatorColor = [UIColor colorWithWhite:1 alpha:0.1];
    self.tableView.sectionHeaderTopPadding = 0;

}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    SGDiagnosticsRecordPage(self.title ?: NSStringFromClass(self.class));

    // Do not query subclass table data sources from the base viewDidLoad:
    // many pages finish preparing their data in their own viewDidLoad.
    // At this point the complete subclass lifecycle has run, so the optional
    // shared hero can be installed without calling into half-initialized pages.
    if (self.tableView.tableHeaderView || !self.title.length) return;

    BOOL hasSettingsRows = NO;
    NSInteger sections = [self numberOfSectionsInTableView:self.tableView];
    for (NSInteger section = 0; section < sections && !hasSettingsRows; section++) {
        hasSettingsRows = [self tableView:self.tableView numberOfRowsInSection:section] > 0;
    }
    if (!hasSettingsRows) return;

    UIView *hero = SGTaurusSettingsHero(self.title, SGPageHeroSubtitle(self.title), SGPageHeroSymbol(self.title));
    objc_setAssociatedObject(self, &kSGPageDefaultHeroKey, hero, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    self.tableView.tableHeaderView = hero;
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    UIView *hero = objc_getAssociatedObject(self, &kSGPageDefaultHeroKey);
    if (!hero || self.tableView.tableHeaderView != hero) return;
    CGFloat width = MAX(0, self.tableView.bounds.size.width - 36);
    CGRect frame = CGRectMake(18, 0, width, 158);
    if (!CGRectEqualToRect(hero.frame, frame)) {
        hero.frame = frame;
        self.tableView.tableHeaderView = hero;
    }
}

// Static Taurus card styling only. Avoid per-cell Core Animation and
// interactive animator lifecycles in Spotify's reused settings tables.
- (void)tableView:(UITableView *)table willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    SGApplyTaurusFeatureCard(cell, nil);
}

- (NSString *)spt_pageIdentifier {
    return @"spotifyglass";
}

// Keep Taurus feature pages inside Spotify's native Liquid Glass navigation layer on iOS 26+.
// The page-transition hook otherwise honors Spotify pages that request a hidden navigation bar.
- (BOOL)prefersLiquidGlassNavigationBar {
    if (@available(iOS 26.0, *)) return YES;
    return NO;
}

- (NSURL *)spt_pageURI {
    return [NSURL URLWithString:@"spotify:internal:spotifyglass"];
}

@end

void SGRegisterPages(void) {
    // Keep Taurus controllers out of Spotify's private Swift page-routing system.
    // Its page protocol is version-specific; treating every custom controller as
    // an SPTPageController can crash during Spotify's navigation transition.
    SGLog(@"Taurus settings use an isolated UIKit navigation stack");
}

void SGShowPage(UIViewController *owner, UIViewController *page) {
    if (!page) return;

    void (^show)(void) = ^{
        UIViewController *presenter = owner;
        if (!presenter || !presenter.viewIfLoaded.window) presenter = SGTopController();
        if (!presenter) return;

        while (presenter.presentedViewController &&
               !presenter.presentedViewController.isBeingDismissed) {
            presenter = presenter.presentedViewController;
        }
        while ([presenter isKindOfClass:UIAlertController.class] && presenter.presentingViewController) {
            presenter = presenter.presentingViewController;
        }
        if (!presenter || presenter.isBeingDismissed || !presenter.viewIfLoaded.window) return;

        // Pages opened from an existing Taurus page stay in that Taurus stack.
        UINavigationController *existingNavigation = presenter.navigationController;
        if ([presenter isKindOfClass:SGPage.class] && existingNavigation &&
            objc_getAssociatedObject(existingNavigation, &kSGIsolatedNavigationKey)) {
            [existingNavigation pushViewController:page animated:YES];
            return;
        }

        UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:page];
        objc_setAssociatedObject(navigation, &kSGIsolatedNavigationKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        navigation.modalPresentationStyle = UIModalPresentationFullScreen;
        navigation.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        [presenter presentViewController:navigation animated:YES completion:nil];
    };

    if (NSThread.isMainThread) show();
    else dispatch_async(dispatch_get_main_queue(), show);
}
